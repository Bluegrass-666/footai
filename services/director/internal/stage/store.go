package stage

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// View 是读取结果。
type View struct {
	SessionID          string      `json:"session_id"`
	Visibility         string      `json:"visibility"`
	State              string      `json:"state"`
	Version            int         `json:"version"`
	DerivedFromSession string      `json:"derived_from_session"`
	DegradedReason     *string     `json:"degraded_reason"`
	LastAction         *string     `json:"last_action"`
	Degradation        string      `json:"degradation"`
	Characters         []Character `json:"characters"`
	CharacterID        string      `json:"character_id"`
}

// Store 是舞台配置的持久层。
type Store struct {
	pool *pgxpool.Pool
}

// Open 建立连接池。
func Open(ctx context.Context, dsn string) (*Store, error) {
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		return nil, err
	}
	return &Store{pool: pool}, nil
}

// Close 释放连接池。
func (s *Store) Close() { s.pool.Close() }

// Ping 检查数据库可达性。
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

// sessionRow 是派生状态所需的会话字段。
type sessionRow struct {
	ControlVersion    int
	SpoilerMode       string
	State             string
	MatchID           string
	DisplayMode       string
	VisibilityProfile string
	Quiet             bool
	TextOnly          bool
	LowMotion         bool
}

// sessionContext 读取派生所需的会话条件；会话不存在返回 pgx.ErrNoRows。
func (s *Store) sessionContext(ctx context.Context, sessionID string) (sessionRow, error) {
	var row sessionRow
	err := s.pool.QueryRow(ctx, `
		select state, match_id, display_mode, visibility_profile, quiet, text_only, low_motion, control_version, spoiler_mode
		from app.watch_sessions where session_id = $1`, sessionID).
		Scan(&row.State, &row.MatchID, &row.DisplayMode, &row.VisibilityProfile,
			&row.Quiet, &row.TextOnly, &row.LowMotion, &row.ControlVersion, &row.SpoilerMode)
	return row, err
}

// Get 读取当前舞台视图。
//
// 没有行时按默认 static 返回（首次进入即默认最保守的可见形式）。
func (s *Store) Get(ctx context.Context, sessionID string) (*View, Control, string, error) {
	row, err := s.sessionContext(ctx, sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, Control{}, "", pgx.ErrNoRows
	}
	if err != nil {
		return nil, Control{}, "", err
	}

	stored := Static
	character := DefaultCharacterID
	var version int
	var reason *string
	err = s.pool.QueryRow(ctx, `
		select visibility, character_id, version, degraded_reason
		from app.stage_config where session_id = $1`, sessionID).
		Scan(&stored, &character, &version, &reason)
	if errors.Is(err, pgx.ErrNoRows) {
		version = 0
		character = DefaultCharacterID
	} else if err != nil {
		return nil, Control{}, "", err
	}

	vis, from := Derive(stored, row.State, row.DisplayMode, row.VisibilityProfile)
	character = resolveCharacter(character, vis)
	v := &View{
		SessionID:          sessionID,
		Visibility:         string(vis),
		Version:            version,
		DerivedFromSession: from,
		DegradedReason:     reason,
		Characters:         Characters(),
		CharacterID:        character,
	}
	ctrl := Control{
		ControlVersion: row.ControlVersion,
		SpoilerStrict:  row.SpoilerMode == "strict",
		Ended:          row.State == "ended" || row.State == "expired" || row.State == "deleted",
		Quiet:          row.Quiet,
		TextOnly:       row.TextOnly,
		LowMotion:      row.LowMotion,
		Visibility:     vis,
	}
	switch from {
	case FromDeleted:
		r := ReasonSessionDeleted
		v.DegradedReason = &r
	case FromEnded:
		r := ReasonSessionEnded
		v.DegradedReason = &r
	case FromSharedDisplay:
		r := ReasonSharedDisplay
		v.DegradedReason = &r
	}
	return v, ctrl, row.MatchID, nil
}

// Update 是一次舞台写入：可见性与角色可以分开或一起写，至少给一项。
type Update struct {
	Visibility      *Visibility
	CharacterID     *string
	ExpectedVersion int
}

// setStageConfigSQL 是唯一的写入口：只写 app.stage_config，
// 不触碰 watch_sessions、资料域或会话控制字段。
const setStageConfigSQL = `
	insert into app.stage_config (session_id, visibility, character_id, version)
	values ($1, coalesce($2::text, 'static'), coalesce($3::text, 'lixiaozhi'), 1)
	on conflict (session_id) do update
	    set visibility = coalesce($2::text, app.stage_config.visibility),
	        character_id = coalesce($3::text, app.stage_config.character_id),
	        version = app.stage_config.version + 1,
	        updated_at = now()
	returning visibility, character_id, version`

// resolveCharacter 把存储值收敛为客户端可渲染的角色 id。
//
// 会话已删除或结束、角色已下架、存的是未知 id 时一律回到默认角色：
// 不把无法渲染的 id 交给客户端，也不在删除后继续读取本场选择。
func resolveCharacter(stored string, vis Visibility) string {
	if vis == Closed {
		return DefaultCharacterID
	}
	if c, ok := SelectableCharacter(stored); ok {
		return c.ID
	}
	return DefaultCharacterID
}

// Set 写入用户选择并推进版本。
//
// expectedVersion > 0 时校验版本；会话已结束或删除时拒绝写入。
func (s *Store) Set(ctx context.Context, sessionID string, u Update) (*View, error) {
	if u.Visibility == nil && u.CharacterID == nil {
		return nil, ErrEmptyUpdate
	}
	if u.Visibility != nil && !Selectable(*u.Visibility) {
		return nil, ErrInvalidVisibility
	}
	if u.CharacterID != nil {
		if _, ok := SelectableCharacter(*u.CharacterID); !ok {
			return nil, ErrInvalidCharacter
		}
	}
	row, err := s.sessionContext(ctx, sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, pgx.ErrNoRows
	}
	if err != nil {
		return nil, err
	}
	if row.State == "deleted" || row.State == "ended" || row.State == "expired" {
		return nil, ErrStageClosed
	}
	if row.DisplayMode == "shared" || row.VisibilityProfile == "shared" {
		return nil, ErrStageClosed
	}

	var current int
	err = s.pool.QueryRow(ctx, `
		select version from app.stage_config where session_id = $1`, sessionID).Scan(&current)
	if errors.Is(err, pgx.ErrNoRows) {
		current = 0
	} else if err != nil {
		return nil, err
	}
	if u.ExpectedVersion > 0 && u.ExpectedVersion != current {
		return nil, ErrVersionConflict
	}

	var visibility *string
	if u.Visibility != nil {
		v := string(*u.Visibility)
		visibility = &v
	}
	var version int
	var stored string
	var character string
	if err := s.pool.QueryRow(ctx, setStageConfigSQL,
		sessionID, visibility, u.CharacterID).
		Scan(&stored, &character, &version); err != nil {
		return nil, err
	}
	return &View{
		SessionID:          sessionID,
		Visibility:         stored,
		Version:            version,
		DerivedFromSession: FromSelf,
		Characters:         Characters(),
		CharacterID:        character,
	}, nil
}
