// Package store 是 companion 服务的持久层。
//
// 约束（施工设计 §4、附录 A）：
//   - 不保存回复原文，只留类别、字数与摘要指纹；
//   - 幂等靠 (session_id, client_nonce) 唯一约束，重复提交返回原回合；
//   - 状态迁移用 from 条件做乐观并发，失败即冲突，不做补偿写入。
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"example.com/football-companion/services/companion/internal/turn"
)

// 访问层错误。
var (
	// ErrTurnNotFound 表示回合不存在。
	ErrTurnNotFound = errors.New("turn not found")
	// ErrStateConflict 表示当前状态不允许这次迁移（含已被取消）。
	ErrStateConflict = errors.New("state conflict")
	// ErrSessionMissing 表示外键指向的会话不存在。
	ErrSessionMissing = errors.New("session missing")
)

const turnColumns = `turn_id, session_id, origin, state, input_disposition,
	presentation_policy, control_version, coalesce(fact_snapshot_version, ''),
	coalesce(source_voice_turn_id, ''), coalesce(reply_class, ''), coalesce(reply_chars, 0),
	coalesce(blocked_reason, ''), opened_at, presented_at`

// Turn 是对外可见的回合状态。不含回复正文。
type Turn struct {
	TurnID              string     `json:"turn_id"`
	SessionID           string     `json:"session_id"`
	Origin              string     `json:"origin"`
	State               string     `json:"state"`
	InputDisposition    string     `json:"input_disposition"`
	PresentationPolicy  string     `json:"presentation_policy"`
	ControlVersion      int        `json:"control_version"`
	FactSnapshotVersion *string    `json:"fact_snapshot_version"`
	SourceVoiceTurnID   *string    `json:"source_voice_turn_id"`
	ReplyClass          *string    `json:"reply_class"`
	ReplyChars          *int       `json:"reply_chars"`
	BlockedReason       *string    `json:"blocked_reason"`
	OpenedAt            time.Time  `json:"opened_at"`
	PresentedAt         *time.Time `json:"presented_at"`
}

// Store 持有连接池。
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

// CreateInput 是建立回合所需的最小输入。
type CreateInput struct {
	SessionID           string
	ClientNonce         string
	Origin              string
	ControlVersion      int
	SourceVoiceTurnID   string
	FactSnapshotVersion string
	// PresentationPolicy 是本回合的呈现策略；空值按 text_only 落库。
	PresentationPolicy string
}

// Create 建立回合。已存在同一 (session_id, client_nonce) 时返回原回合，created=false。
func (s *Store) Create(ctx context.Context, in CreateInput) (*Turn, bool, error) {
	id, err := newTurnID()
	if err != nil {
		return nil, false, err
	}
	policy := in.PresentationPolicy
	if policy == "" {
		policy = "text_only"
	}
	var src, snap *string
	if in.SourceVoiceTurnID != "" {
		src = &in.SourceVoiceTurnID
	}
	if in.FactSnapshotVersion != "" {
		snap = &in.FactSnapshotVersion
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()

	tag, err := s.pool.Exec(ctx, `
		INSERT INTO app.companion_turns
			(turn_id, session_id, client_nonce, origin, state, control_version,
			 source_voice_turn_id, fact_snapshot_version, presentation_policy)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
		ON CONFLICT (session_id, client_nonce) DO NOTHING`,
		id, in.SessionID, in.ClientNonce, in.Origin, string(turn.StateReceived), in.ControlVersion, src, snap, policy)
	if err != nil {
		// 外键失败说明会话不存在；交给上层映射成 404。
		if isForeignKeyViolation(err) {
			return nil, false, ErrSessionMissing
		}
		return nil, false, err
	}
	if tag.RowsAffected() == 1 {
		t, err := s.Get(ctx, id)
		return t, true, err
	}
	t, err := s.getByNonce(ctx, in.SessionID, in.ClientNonce)
	return t, false, err
}

// Get 读取回合。
func (s *Store) Get(ctx context.Context, turnID string) (*Turn, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	return scanTurn(s.pool.QueryRow(ctx,
		`SELECT `+turnColumns+` FROM app.companion_turns WHERE turn_id = $1`, turnID))
}

func (s *Store) getByNonce(ctx context.Context, sessionID, nonce string) (*Turn, error) {
	return scanTurn(s.pool.QueryRow(ctx,
		`SELECT `+turnColumns+` FROM app.companion_turns WHERE session_id = $1 AND client_nonce = $2`,
		sessionID, nonce))
}

func scanTurn(row pgx.Row) (*Turn, error) {
	var t Turn
	var snapVersion, srcVoice, replyClass, blocked string
	var replyChars int
	var presentedAt *time.Time
	err := row.Scan(&t.TurnID, &t.SessionID, &t.Origin, &t.State, &t.InputDisposition,
		&t.PresentationPolicy, &t.ControlVersion, &snapVersion, &srcVoice, &replyClass,
		&replyChars, &blocked, &t.OpenedAt, &presentedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}
	t.FactSnapshotVersion = optional(snapVersion)
	t.SourceVoiceTurnID = optional(srcVoice)
	t.ReplyClass = optional(replyClass)
	t.BlockedReason = optional(blocked)
	if replyChars > 0 {
		t.ReplyChars = &replyChars
	}
	t.PresentedAt = presentedAt
	return &t, nil
}

// Transition 按 from 做乐观并发迁移。状态已被别人改掉时返回 ErrStateConflict。
// 终态不可逆：从 presented/rejected/degraded/cancelled 出发的迁移一律拒绝。
func (s *Store) Transition(ctx context.Context, turnID string, from, to turn.State) error {
	if err := turn.Validate(from, to); err != nil {
		return ErrStateConflict
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns SET state = $3, updated_at = now()
		WHERE turn_id = $1 AND state = $2
		  AND state NOT IN ('presented','rejected','degraded','cancelled')`,
		turnID, string(from), string(to))
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrStateConflict
	}
	return nil
}

// Cancel 让回合进入 cancelled。已是终态时保持原样（幂等）。
func (s *Store) Cancel(ctx context.Context, turnID string) (*Turn, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	_, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns SET state = $2, updated_at = now()
		WHERE turn_id = $1 AND state NOT IN ('presented','rejected','degraded','cancelled')`,
		turnID, string(turn.StateCancelled))
	if err != nil {
		return nil, err
	}
	return s.Get(ctx, turnID)
}

// SetSnapshotVersion 记录本回合引用的快照版本。
func (s *Store) SetSnapshotVersion(ctx context.Context, turnID, version string) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	_, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns SET fact_snapshot_version = $2, updated_at = now()
		WHERE turn_id = $1`, turnID, version)
	return err
}

// MarkPresented 记录呈现结果：类别、字数与摘要指纹，不存正文。
// 已进入终态（含已取消）的回合不得被迟到的结果覆盖，此时返回 ErrStateConflict。
func (s *Store) MarkPresented(ctx context.Context, turnID, class string, chars int, sha string) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns
		SET state = $2, reply_class = $3, reply_chars = $4, reply_sha256 = $5,
		    presented_at = now(), updated_at = now()
		WHERE turn_id = $1 AND state NOT IN ('presented','rejected','degraded','cancelled')`,
		turnID, string(turn.StatePresented), class, chars, sha)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrStateConflict
	}
	return nil
}

// MarkBlocked 记录被门禁拦截的终态与原因。已取消的回合不得被改写成拒绝或降级。
func (s *Store) MarkBlocked(ctx context.Context, turnID string, to turn.State, reason string) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns SET state = $2, blocked_reason = $3, updated_at = now()
		WHERE turn_id = $1 AND state NOT IN ('presented','rejected','degraded','cancelled')`,
		turnID, string(to), reason)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrStateConflict
	}
	return nil
}

// ExpireStale 把超时未呈现的回合收敛为 cancelled，返回受影响行数。
func (s *Store) ExpireStale(ctx context.Context, olderThan time.Duration) (int64, error) {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		UPDATE app.companion_turns
		SET state = $1, blocked_reason = 'timeout', updated_at = now()
		WHERE state IN ('received','deciding','planning','generating','text_ready')
		  AND opened_at < now() - $2::interval`,
		string(turn.StateCancelled), fmt.Sprintf("%d seconds", int(olderThan.Seconds())))
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

func newTurnID() (string, error) {
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return "ct-" + hex.EncodeToString(b), nil
}

func optional(s string) *string {
	if s == "" {
		return nil
	}
	v := s
	return &v
}

func isForeignKeyViolation(err error) bool {
	var pgErr interface{ SQLState() string }
	if errors.As(err, &pgErr) {
		return pgErr.SQLState() == "23503"
	}
	return false
}
