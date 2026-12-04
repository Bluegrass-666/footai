// Package store 是 gateway 服务的会话持久化访问层。
//
// 边界（45 号 §5，施工设计 D2）：
//   - 会话只属于一个场次，结束不可逆
//   - 访客会话有绝对期限与空闲超时；到期即结束，paused 也不例外
//   - control_version 单调递增，用于丢弃迟到的旧指令
//   - 结束/暂停/恢复可重复调用且只生效一次（幂等）
//   - 结束后拒绝任何控制写入与设备环境写入
//   - 设备环境（显示方式、可见性档位）是会话属性，不是身份切换
package store

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// 首轮时间参数（施工设计 §10.1）。改值需新决策记录，不得静默调整。
const (
	DefaultIdleTimeout = 30 * time.Minute
	DefaultMaxLifetime = 6 * time.Hour
)

// Config 是会话期限配置。
type Config struct {
	IdleTimeout time.Duration
	MaxLifetime time.Duration
	// VoiceCapability 是本进程允许的语音能力：off｜stub｜local。默认 off。
	VoiceCapability string
}

// DefaultConfig 返回首轮默认期限。语音能力默认关闭。
func DefaultConfig() Config {
	return Config{IdleTimeout: DefaultIdleTimeout, MaxLifetime: DefaultMaxLifetime, VoiceCapability: VoiceCapabilityOff}
}

// 语音能力取值。
const (
	VoiceCapabilityOff   = "off"
	VoiceCapabilityStub  = "stub"
	VoiceCapabilityLocal = "local"
)

// 领域错误。
var (
	ErrMatchNotFound         = errors.New("match not found")
	ErrSessionNotFound       = errors.New("session not found")
	ErrSessionDeleted        = errors.New("session deleted")
	ErrSessionEnded          = errors.New("session ended")
	ErrVersionConflict       = errors.New("control version conflict")
	ErrCapabilityUnavailable = errors.New("capability unavailable")
	ErrInvalidEnvironment    = errors.New("invalid environment")
)

// Session 是本场会话。
type Session struct {
	ID                string     `json:"session_id"`
	MatchID           string     `json:"match_id"`
	SubjectKind       string     `json:"subject_kind"`
	SubjectID         string     `json:"-"`
	State             string     `json:"state"`
	Mode              string     `json:"mode"`
	Quiet             bool       `json:"quiet"`
	TextOnly          bool       `json:"text_only"`
	LowMotion         bool       `json:"low_motion"`
	AllowProactive    bool       `json:"allow_proactive"`
	ProactiveKinds    []string   `json:"proactive_kinds"`
	SpoilerMode       string     `json:"spoiler_mode"`
	ControlVersion    int        `json:"control_version"`
	StartedAt         time.Time  `json:"started_at"`
	EndedAt           *time.Time `json:"ended_at"`
	EndedReason       *string    `json:"ended_reason"`
	ExpiresAt         time.Time  `json:"expires_at"`
	LastSeenAt        time.Time  `json:"last_seen_at"`
	DisplayMode       string     `json:"display_mode"`
	VisibilityProfile string     `json:"visibility_profile"`
	RetainedUntil     time.Time  `json:"retained_until"`
	VoiceCapability   string     `json:"voice_capability"`
	// SupportedSide 是本场「我的主队」：home/away；未选为 nil。
	SupportedSide *string `json:"supported_side"`
}

const sessionColumns = `session_id, match_id, subject_kind, state, mode, quiet, text_only,
	low_motion, allow_proactive, proactive_kinds, spoiler_mode, control_version, started_at, ended_at, ended_reason,
	expires_at, last_seen_at, display_mode, visibility_profile, coalesce(subject_id, ''), supported_side`

// Store 持有连接池与期限配置。
type Store struct {
	pool *pgxpool.Pool
	cfg  Config
}

// Open 建立连接池。
func Open(ctx context.Context, dsn string, cfg Config) (*Store, error) {
	if cfg.IdleTimeout <= 0 {
		cfg.IdleTimeout = DefaultIdleTimeout
	}
	if cfg.MaxLifetime <= 0 {
		cfg.MaxLifetime = DefaultMaxLifetime
	}
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		return nil, err
	}
	return &Store{pool: pool, cfg: cfg}, nil
}

// Close 释放连接池。
func (s *Store) Close() { s.pool.Close() }

// Ping 检查数据库可达性。
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

type rowQuerier interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

// expireDueTx 把已到期或超时未活动的会话结算为 ended/expired。
// 对 active 与 paused 同时生效：暂停不是延长保留的理由。
func (s *Store) expireDueTx(ctx context.Context, tx pgx.Tx, sessionID string) (bool, error) {
	tag, err := tx.Exec(ctx, `
		update app.watch_sessions
		set state = 'ended',
		    ended_at = now(),
		    ended_reason = 'expired',
		    control_version = control_version + 1
		where session_id = $1
		  and state in ('active', 'paused')
		  and (now() >= expires_at or now() - last_seen_at >= make_interval(secs => $2))`,
		sessionID, int(s.cfg.IdleTimeout.Seconds()))
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() > 0, nil
}

// CreateSession 为一场比赛建立访客本场会话，并同时建立短生命周期的访客主体。
func (s *Store) CreateSession(ctx context.Context, matchID, mode string) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var exists bool
	if err := tx.QueryRow(ctx,
		`select exists(select 1 from app.matches where match_id = $1)`, matchID).Scan(&exists); err != nil {
		return nil, err
	}
	if !exists {
		return nil, ErrMatchNotFound
	}

	id, err := newID()
	if err != nil {
		return nil, err
	}
	subjectID, err := newID()
	if err != nil {
		return nil, err
	}
	maxSeconds := int(s.cfg.MaxLifetime.Seconds())

	// 访客主体与会话同期限；会话结束后由清理任务回收（当前只保证不跨场关联）
	if _, err := tx.Exec(ctx, `
		insert into app.subjects (subject_id, kind, state, expires_at)
		values ($1, 'guest', 'active', now() + make_interval(secs => $2))`,
		subjectID, maxSeconds); err != nil {
		return nil, err
	}

	row := tx.QueryRow(ctx, `
		insert into app.watch_sessions
		    (session_id, match_id, subject_kind, state, mode,
		     expires_at, last_seen_at, display_mode, visibility_profile, subject_id)
		values ($1, $2, 'guest', 'active', $3,
		        now() + make_interval(secs => $4), now(), 'personal', 'private', $5)
		returning `+sessionColumns,
		id, matchID, mode, maxSeconds, subjectID)

	sess, err := s.scanSession(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

// EndSession 结束会话。重复调用返回同一结果，不产生第二次副作用。
// 到期结算先于用户结束：已过期会话保持 ended/expired，不被改写成 user。
func (s *Store) EndSession(ctx context.Context, sessionID string) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := s.expireDueTx(ctx, tx, sessionID); err != nil {
		return nil, err
	}
	_, err = tx.Exec(ctx, `
		update app.watch_sessions
		set state = 'ended',
		    ended_at = coalesce(ended_at, now()),
		    ended_reason = coalesce(ended_reason, 'user'),
		    control_version = control_version + 1,
		    last_seen_at = now()
		where session_id = $1 and state in ('active', 'paused')`, sessionID)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return s.GetSession(ctx, sessionID)
}

// SetPaused 暂停或恢复会话。重复设置返回当前状态，不产生额外副作用。
func (s *Store) SetPaused(ctx context.Context, sessionID string, paused bool) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := s.expireDueTx(ctx, tx, sessionID); err != nil {
		return nil, err
	}

	target := "active"
	if paused {
		target = "paused"
	}

	row := tx.QueryRow(ctx, `
		update app.watch_sessions
		set state = $2, last_seen_at = now()
		where session_id = $1 and state in ('active', 'paused')
		returning `+sessionColumns, sessionID, target)

	sess, err := s.scanSession(row)
	if errors.Is(err, pgx.ErrNoRows) {
		var state string
		qerr := tx.QueryRow(ctx,
			`select state from app.watch_sessions where session_id = $1`, sessionID).Scan(&state)
		if errors.Is(qerr, pgx.ErrNoRows) {
			return nil, s.diagnoseMissing(ctx, tx, sessionID)
		}
		if qerr != nil {
			return nil, qerr
		}
		switch state {
		case "ended":
			return nil, ErrSessionEnded
		case "deleted":
			return nil, ErrSessionDeleted
		}
		return nil, ErrSessionEnded
	}
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

// EnvironmentUpdate 是一次设备环境变更；nil 表示该项不变。
type EnvironmentUpdate struct {
	DisplayMode       *string
	VisibilityProfile *string
}

// UpdateEnvironment 更新设备环境。共享可见性只在共享显示下成立；
// 切回个人显示而不同时收缩可见性时返回 ErrInvalidEnvironment。
func (s *Store) UpdateEnvironment(ctx context.Context, sessionID string, u EnvironmentUpdate) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := s.expireDueTx(ctx, tx, sessionID); err != nil {
		return nil, err
	}

	var state, display, visibility string
	err = tx.QueryRow(ctx, `
		select state, display_mode, visibility_profile
		from app.watch_sessions where session_id = $1 for update`, sessionID).
		Scan(&state, &display, &visibility)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, tx, sessionID)
	}
	if err != nil {
		return nil, err
	}
	switch state {
	case "ended":
		return nil, ErrSessionEnded
	case "deleted":
		return nil, ErrSessionDeleted
	}

	newDisplay := display
	if u.DisplayMode != nil {
		newDisplay = *u.DisplayMode
	}
	newVisibility := visibility
	if u.VisibilityProfile != nil {
		newVisibility = *u.VisibilityProfile
	} else if u.DisplayMode != nil {
		// 切换显示方式时同步收缩/恢复可见性，避免出现"个人显示 + 共享可见"
		if newDisplay == "shared" {
			newVisibility = "shared"
		} else {
			newVisibility = "private"
		}
	}
	if newDisplay == "personal" && newVisibility == "shared" {
		return nil, ErrInvalidEnvironment
	}

	row := tx.QueryRow(ctx, `
		update app.watch_sessions
		set display_mode = $2, visibility_profile = $3, last_seen_at = now()
		where session_id = $1
		returning `+sessionColumns, sessionID, newDisplay, newVisibility)

	sess, err := s.scanSession(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

// GetSession 读取会话并刷新最后活动时间；到期会话先结算为 ended/expired。
// 不存在时区分"从未存在"与"已删除"。
func (s *Store) GetSession(ctx context.Context, sessionID string) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := s.expireDueTx(ctx, tx, sessionID); err != nil {
		return nil, err
	}

	row := tx.QueryRow(ctx, `
		update app.watch_sessions
		set last_seen_at = now()
		where session_id = $1 and state in ('active', 'paused')
		returning `+sessionColumns, sessionID)

	sess, err := s.scanSession(row)
	if errors.Is(err, pgx.ErrNoRows) {
		row = tx.QueryRow(ctx,
			`select `+sessionColumns+` from app.watch_sessions where session_id = $1`, sessionID)
		sess, err = s.scanSession(row)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, s.diagnoseMissing(ctx, tx, sessionID)
		}
	}
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

// ControlUpdate 是一次控制变更；nil 表示该项不变。
type ControlUpdate struct {
	Quiet           *bool
	TextOnly        *bool
	LowMotion       *bool
	AllowProactive  *bool
	ProactiveKinds  *[]string
	SpoilerMode *string
	// SupportedSide 为 nil 表示不修改；指向 "none" 表示清除；home/away 表示设定。
	SupportedSide   *string
	ExpectedVersion *int
}

// GetSessionReadOnly 读取会话但不刷新 last_seen_at，也不结算到期。
//
// 导演台用它判断"用户最近是否活跃"：如果读取也刷新活动时间，
// 导演台自己的轮询就会把用户伪装成刚刚活跃。
func (s *Store) GetSessionReadOnly(ctx context.Context, sessionID string) (*Session, error) {
	row := s.pool.QueryRow(ctx, `select `+sessionColumns+` from app.watch_sessions where session_id = $1`, sessionID)
	sess, err := s.scanSession(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, s.pool, sessionID)
	}
	if err != nil {
		return nil, err
	}
	return sess, nil
}

// UpdateControls 更新本场控制并递增 control_version。
//
// 规则（45 号 §5.1 / §8.1）：
// updateControlsSQL 是控制项的唯一写入口：只写 app.watch_sessions 的控制列。
//
// supported_side 用 CASE 表达三态：参数为 NULL 不修改、'none' 清除、否则设值。
const updateControlsSQL = `
	update app.watch_sessions
	set quiet = coalesce($2, quiet),
	    text_only = coalesce($3, text_only),
	    low_motion = coalesce($4, low_motion),
	    allow_proactive = coalesce($5, allow_proactive),
	    proactive_kinds = coalesce($6::jsonb, proactive_kinds),
	    spoiler_mode = coalesce($7, spoiler_mode),
	    supported_side = case
	        when $8::text is null then supported_side
	        when $8::text = 'none' then null
	        else $8::text end,
	    control_version = control_version + 1,
	    last_seen_at = now()
	where session_id = $1
	returning ` + sessionColumns

// UpdateControls 更新本场控制项并推进版本号。
//
//   - active 与 paused 可改；ended/deleted 返回对应错误
//   - 到期先结算，过期后不得再改
//   - 传入 ExpectedVersion 时不匹配返回 ErrVersionConflict（乐观并发）
//   - text_only 设为 false 时返回 ErrCapabilityUnavailable——本版本没有声音输出
func (s *Store) UpdateControls(ctx context.Context, sessionID string, u ControlUpdate) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := s.expireDueTx(ctx, tx, sessionID); err != nil {
		return nil, err
	}

	var state string
	var version int
	err = tx.QueryRow(ctx,
		`select state, control_version from app.watch_sessions where session_id = $1 for update`,
		sessionID).Scan(&state, &version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, tx, sessionID)
	}
	if err != nil {
		return nil, err
	}
	switch state {
	case "ended":
		return nil, ErrSessionEnded
	case "deleted":
		return nil, ErrSessionDeleted
	}
	if state != "active" && state != "paused" {
		return nil, ErrSessionEnded
	}
	if u.ExpectedVersion != nil && *u.ExpectedVersion != version {
		return nil, ErrVersionConflict
	}
	if u.TextOnly != nil && !*u.TextOnly && s.cfg.VoiceCapability == VoiceCapabilityOff {
		return nil, ErrCapabilityUnavailable
	}

	var kindsParam []byte
	if u.ProactiveKinds != nil {
		b, err := json.Marshal(*u.ProactiveKinds)
		if err != nil {
			return nil, err
		}
		kindsParam = b
	}
	row := tx.QueryRow(ctx, updateControlsSQL, sessionID, u.Quiet, u.TextOnly, u.LowMotion,
		u.AllowProactive, kindsParam, u.SpoilerMode, u.SupportedSide)

	sess, err := s.scanSession(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

// diagnoseMissing 区分"已删除"与"从未存在"。调用方须持有事务。
func (s *Store) diagnoseMissing(ctx context.Context, q rowQuerier, sessionID string) error {
	var deleted bool
	err := q.QueryRow(ctx, `
		select exists(select 1 from app.privacy_tombstones
		              where object_type = 'watch_session' and object_id = $1)`,
		sessionID).Scan(&deleted)
	if err == nil && deleted {
		return ErrSessionDeleted
	}
	return ErrSessionNotFound
}

func (s *Store) scanSession(row pgx.Row) (*Session, error) {
	var sess Session
	var kinds []byte
	var side sql.NullString
	if err := row.Scan(&sess.ID, &sess.MatchID, &sess.SubjectKind, &sess.State, &sess.Mode,
		&sess.Quiet, &sess.TextOnly, &sess.LowMotion, &sess.AllowProactive, &kinds,
		&sess.SpoilerMode, &sess.ControlVersion,
		&sess.StartedAt, &sess.EndedAt, &sess.EndedReason,
		&sess.ExpiresAt, &sess.LastSeenAt, &sess.DisplayMode, &sess.VisibilityProfile,
		&sess.SubjectID, &side); err != nil {
		return nil, err
	}
	if side.Valid && side.String != "" {
		v := side.String
		sess.SupportedSide = &v
	}
	if len(kinds) > 0 {
		if err := json.Unmarshal(kinds, &sess.ProactiveKinds); err != nil {
			return nil, err
		}
	}
	if sess.ProactiveKinds == nil {
		sess.ProactiveKinds = []string{}
	}
	sess.VoiceCapability = s.cfg.VoiceCapability
	if sess.VoiceCapability == "" {
		sess.VoiceCapability = VoiceCapabilityOff
	}
	// 失败关闭：能力关掉后，库里残留的 text_only=false 也按仅文字呈现。
	if sess.VoiceCapability == VoiceCapabilityOff {
		sess.TextOnly = true
	}
	// 用户可见的保留时刻取绝对期限与空闲期限的较早者
	idleCut := sess.LastSeenAt.Add(s.cfg.IdleTimeout)
	sess.RetainedUntil = sess.ExpiresAt
	if idleCut.Before(sess.RetainedUntil) {
		sess.RetainedUntil = idleCut
	}
	return &sess, nil
}

func newID() (string, error) {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}
