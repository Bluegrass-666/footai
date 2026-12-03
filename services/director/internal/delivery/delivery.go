// Package delivery 是投递动作与取消链的持久层。
//
// 约束（design.md 决策 1、2、3；48 §3.3、§6.3）：
//   - 一次 deliver 判定产生一条动作，判定记录与动作在同一事务内写入；
//   - 动作记录建立时的控制版本与事实版本，送达前必须重新核对；
//   - 四类失效（控制、事实、时效、运行）收敛为同一组终态，且幂等。
package delivery

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"example.com/football-companion/services/director/internal/store"
)

// Intent 是动作的时效类别（48 §8.3）。
type Intent string

// 四类时效预算。
const (
	IntentImmediateControl Intent = "immediate_control"
	IntentLowDisturbance   Intent = "low_disturbance"
	IntentKeyFact          Intent = "key_fact"
	IntentAmbience         Intent = "ambience"
)

// 终态。
const (
	StateQueued    = "queued"
	StateDelivered = "delivered"
	StateCancelled = "cancelled"
	StateReplaced  = "replaced"
	StateExpired   = "expired"
	StateSilent    = "silent"
)

// 访问层错误。
var (
	// ErrNotDeliverable 表示判定结果不是 deliver，不建立动作。
	ErrNotDeliverable = errors.New("decision is not deliver")
	// ErrActionNotFound 表示动作不存在或不属于该会话。
	ErrActionNotFound = errors.New("action not found")
	// ErrSessionMissing 表示会话不存在。
	ErrSessionMissing = errors.New("session missing")
)

// TTL 返回各类别的保守默认时效。立即控制不排队，直接记为已送达。
func TTL(i Intent) time.Duration {
	switch i {
	case IntentImmediateControl:
		return 0
	case IntentLowDisturbance:
		return 30 * time.Second
	case IntentAmbience:
		return 15 * time.Second
	default:
		return 90 * time.Second
	}
}

// Action 是对外可见的投递动作，只含意图、版本与终态。
type Action struct {
	ActionID         string     `json:"action_id"`
	SessionID        string     `json:"session_id"`
	MatchID          string     `json:"match_id"`
	Copy             *string    `json:"copy"`
	EventKey         *string    `json:"event_key"`
	Intent           Intent     `json:"intent"`
	Level            *string    `json:"level"`
	State            string     `json:"state"`
	ReasonCode       *string    `json:"reason_code"`
	FactVersion      int        `json:"fact_version"`
	ControlVersion   int        `json:"control_version"`
	DecisionRecordID *int64     `json:"decision_record_id"`
	ExpiresAt        time.Time  `json:"expires_at"`
	DeliveredAt      *time.Time `json:"delivered_at"`
	CreatedAt        time.Time  `json:"created_at"`
}

// EnqueueInput 是入队所需的动作字段。
type EnqueueInput struct {
	Intent Intent
	Level  string
	// Copy 是系统模板文案；为空时不展示正文。
	Copy *string
	// EventKey 关联事件身份；更正提醒据此判断是否推送过原事件。
	EventKey *string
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

const actionColumns = `action_id, session_id, match_id, copy, event_key, intent, level, state, reason_code,
	fact_version, control_version, decision_record_id, expires_at, delivered_at, created_at`

// Record 在一个事务里写判定记录，并在判定为 deliver 时写入动作。
// 非 deliver 时只写判定记录，动作返回 nil。
func (s *Store) Record(ctx context.Context, rec store.Record, in EnqueueInput) (*Action, int64, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()

	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, 0, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var recordID int64
	err = tx.QueryRow(ctx, `
		insert into app.decision_record
		    (session_id, match_id, fact_version, control_version, spoiler_mode,
		     frontier_at, frontier_source, decision, reason_code, expires_at)
		values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
		returning record_id`,
		rec.SessionID, rec.MatchID, rec.FactVersion, rec.ControlVersion, rec.SpoilerMode,
		rec.FrontierAt, rec.FrontierSource, rec.Decision, rec.ReasonCode, rec.ExpiresAt).Scan(&recordID)
	if err != nil {
		if isForeignKeyViolation(err) {
			return nil, 0, ErrSessionMissing
		}
		return nil, 0, err
	}

	if rec.Decision != "deliver" {
		if err := tx.Commit(ctx); err != nil {
			return nil, 0, err
		}
		return nil, recordID, nil
	}

	id, err := newActionID()
	if err != nil {
		return nil, 0, err
	}
	ttl := TTL(in.Intent)
	expires := time.Now().UTC().Add(ttl)
	state := StateQueued
	var deliveredAt *time.Time
	if ttl == 0 {
		// 立即控制不排队：建立即视为送达，避免它被队列延迟。
		state = StateDelivered
		now := time.Now().UTC()
		deliveredAt = &now
	}
	var level *string
	if in.Level != "" {
		level = &in.Level
	}

	_, err = tx.Exec(ctx, `
		insert into app.delivery_actions
		    (action_id, session_id, match_id, copy, event_key, decision_record_id, fact_version, control_version,
		     intent, level, state, expires_at, delivered_at)
		values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)`,
		id, rec.SessionID, rec.MatchID, in.Copy, in.EventKey, recordID, rec.FactVersion, rec.ControlVersion,
		string(in.Intent), level, state, expires, deliveredAt)
	if err != nil {
		return nil, 0, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, 0, err
	}

	a, err := s.Get(ctx, rec.SessionID, id)
	if err != nil {
		return nil, recordID, err
	}
	return a, recordID, nil
}

// List 返回本会话的动作，按创建时间倒序。已删除的会话查询为空。
// HasFactVersion 报告本会话是否已经为同一事实版本建立过关键投递。
// 用于服务重启后的去重，避免同一进球再次提醒。
func (s *Store) HasFactVersion(ctx context.Context, sessionID string, factVersion int) (bool, error) {
	var exists bool
	err := s.pool.QueryRow(ctx, `
		select exists(
			select 1 from app.delivery_actions
			where session_id = $1 and fact_version = $2 and intent = 'key_fact')`,
		sessionID, factVersion).Scan(&exists)
	return exists, err
}

// HasEventDelivery 报告本会话是否已为某事件建立过投递（排队或已送达）。
// 更正提醒只对已推送过的事件产生。
func (s *Store) HasEventDelivery(ctx context.Context, sessionID, eventKey string) (bool, error) {
	var exists bool
	err := s.pool.QueryRow(ctx, `
		select exists(
			select 1 from app.delivery_actions
			where session_id = $1 and event_key = $2 and state in ('queued', 'delivered'))`,
		sessionID, eventKey).Scan(&exists)
	return exists, err
}

// HasReasonDelivery 报告本会话是否已为同一事件与原因码建立过投递。
func (s *Store) HasReasonDelivery(ctx context.Context, sessionID, eventKey, reasonCode string) (bool, error) {
	var exists bool
	err := s.pool.QueryRow(ctx, `
		select exists(
			select 1 from app.delivery_actions
			where session_id = $1 and event_key = $2 and reason_code = $3)`,
		sessionID, eventKey, reasonCode).Scan(&exists)
	return exists, err
}

func (s *Store) List(ctx context.Context, sessionID string, limit int) ([]Action, error) {
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	rows, err := s.pool.Query(ctx, `
		select `+actionColumns+`
		from app.delivery_actions
		where session_id = $1
		order by created_at desc
		limit $2`, sessionID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]Action, 0, limit)
	for rows.Next() {
		a, err := scanAction(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *a)
	}
	return out, rows.Err()
}

// Get 读取单条动作。
func (s *Store) Get(ctx context.Context, sessionID, actionID string) (*Action, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	return scanAction(s.pool.QueryRow(ctx, `
		select `+actionColumns+` from app.delivery_actions
		where action_id = $1 and session_id = $2`, actionID, sessionID))
}

// Cancel 把未送达动作收敛为 cancelled。已是终态时原样返回（幂等）。
func (s *Store) Cancel(ctx context.Context, sessionID, actionID, reason string) (*Action, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	_, err := s.pool.Exec(ctx, `
		update app.delivery_actions
		set state = $3, reason_code = $4, updated_at = now()
		where action_id = $1 and session_id = $2 and state = 'queued'`,
		actionID, sessionID, StateCancelled, reason)
	if err != nil {
		return nil, err
	}
	return s.Get(ctx, sessionID, actionID)
}

// Deliver 在核对当前控制版本与事实版本后把动作标记为送达。
// 版本不一致时按差异收敛：控制变化取消，事实推进替换。
func (s *Store) Deliver(ctx context.Context, sessionID, actionID string, curControl, curFact int) (*Action, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()

	cur, err := s.Get(ctx, sessionID, actionID)
	if err != nil {
		return nil, err
	}
	if cur.State != StateQueued {
		return cur, nil
	}
	if time.Now().UTC().After(cur.ExpiresAt) {
		_, err = s.pool.Exec(ctx, `
			update app.delivery_actions set state = $3, reason_code = 'expired', updated_at = now()
			where action_id = $1 and session_id = $2 and state = 'queued'`,
			actionID, sessionID, StateExpired)
		if err != nil {
			return nil, err
		}
		return s.Get(ctx, sessionID, actionID)
	}
	if curControl != cur.ControlVersion {
		_, err = s.pool.Exec(ctx, `
			update app.delivery_actions set state = $3, reason_code = 'control_version_changed', updated_at = now()
			where action_id = $1 and session_id = $2 and state = 'queued'`,
			actionID, sessionID, StateCancelled)
		if err != nil {
			return nil, err
		}
		return s.Get(ctx, sessionID, actionID)
	}
	if curFact != cur.FactVersion {
		_, err = s.pool.Exec(ctx, `
			update app.delivery_actions set state = $3, reason_code = 'fact_superseded', updated_at = now()
			where action_id = $1 and session_id = $2 and state = 'queued'`,
			actionID, sessionID, StateReplaced)
		if err != nil {
			return nil, err
		}
		return s.Get(ctx, sessionID, actionID)
	}

	_, err = s.pool.Exec(ctx, `
		update app.delivery_actions
		set state = $3, delivered_at = now(), updated_at = now()
		where action_id = $1 and session_id = $2 and state = 'queued'`,
		actionID, sessionID, StateDelivered)
	if err != nil {
		return nil, err
	}
	return s.Get(ctx, sessionID, actionID)
}

// ExpireQueued 把过期未送达的动作收敛为 expired，返回受影响行数。
func (s *Store) ExpireQueued(ctx context.Context) (int64, error) {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		update app.delivery_actions
		set state = 'expired', reason_code = 'expired', updated_at = now()
		where state = 'queued' and expires_at < now()`)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

// CancelSession 取消本会话所有排队动作，返回受影响行数。
func (s *Store) CancelSession(ctx context.Context, sessionID, reason string) (int64, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tag, err := s.pool.Exec(ctx, `
		update app.delivery_actions
		set state = 'cancelled', reason_code = $2, updated_at = now()
		where session_id = $1 and state = 'queued'`, sessionID, reason)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

func scanAction(row pgx.Row) (*Action, error) {
	var a Action
	var intent, state string
	err := row.Scan(&a.ActionID, &a.SessionID, &a.MatchID, &a.Copy, &a.EventKey, &intent, &a.Level, &state,
		&a.ReasonCode, &a.FactVersion, &a.ControlVersion, &a.DecisionRecordID,
		&a.ExpiresAt, &a.DeliveredAt, &a.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrActionNotFound
	}
	if err != nil {
		return nil, err
	}
	a.Intent = Intent(intent)
	a.State = state
	return &a, nil
}

func newActionID() (string, error) {
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		return "", fmt.Errorf("生成动作标识失败: %w", err)
	}
	return "da-" + hex.EncodeToString(b), nil
}

func isForeignKeyViolation(err error) bool {
	var pgErr interface{ SQLState() string }
	if errors.As(err, &pgErr) {
		return pgErr.SQLState() == "23503"
	}
	return false
}
