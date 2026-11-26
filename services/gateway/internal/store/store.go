// Package store 是 gateway 服务的会话持久化访问层。
//
// 边界（45 号 §5）：
//   - 会话只属于一个场次，结束不可逆
//   - control_version 单调递增，用于丢弃迟到的旧指令
//   - 结束操作可重复调用且只生效一次（幂等）
//   - 结束后拒绝任何控制写入
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// 领域错误。
var (
	ErrMatchNotFound         = errors.New("match not found")
	ErrSessionNotFound       = errors.New("session not found")
	ErrSessionDeleted        = errors.New("session deleted")
	ErrSessionEnded          = errors.New("session ended")
	ErrVersionConflict       = errors.New("control version conflict")
	ErrCapabilityUnavailable = errors.New("capability unavailable")
)

// Session 是本场会话。
type Session struct {
	ID             string     `json:"session_id"`
	MatchID        string     `json:"match_id"`
	SubjectKind    string     `json:"subject_kind"`
	State          string     `json:"state"`
	Mode           string     `json:"mode"`
	Quiet          bool       `json:"quiet"`
	TextOnly       bool       `json:"text_only"`
	LowMotion      bool       `json:"low_motion"`
	ControlVersion int        `json:"control_version"`
	StartedAt      time.Time  `json:"started_at"`
	EndedAt        *time.Time `json:"ended_at"`
}

const sessionColumns = `session_id, match_id, subject_kind, state, mode, quiet, text_only,
	low_motion, control_version, started_at, ended_at`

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

// CreateSession 为一场比赛建立访客本场会话。
func (s *Store) CreateSession(ctx context.Context, matchID, mode string) (*Session, error) {
	var exists bool
	if err := s.pool.QueryRow(ctx,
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

	row := s.pool.QueryRow(ctx, `
		insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode)
		values ($1, $2, 'guest', 'active', $3)
		returning `+sessionColumns, id, matchID, mode)

	return scanSession(row)
}

// EndSession 结束会话。重复调用返回同一结果，不产生第二次副作用。
func (s *Store) EndSession(ctx context.Context, sessionID string) (*Session, error) {
	_, err := s.pool.Exec(ctx, `
		update app.watch_sessions
		set state = 'ended',
		    ended_at = coalesce(ended_at, now()),
		    control_version = control_version + 1
		where session_id = $1 and state = 'active'`, sessionID)
	if err != nil {
		return nil, err
	}
	return s.GetSession(ctx, sessionID)
}

// GetSession 读取会话；不存在时区分"从未存在"与"已删除"。
func (s *Store) GetSession(ctx context.Context, sessionID string) (*Session, error) {
	row := s.pool.QueryRow(ctx,
		`select `+sessionColumns+` from app.watch_sessions where session_id = $1`, sessionID)
	sess, err := scanSession(row)
	if errors.Is(err, pgx.ErrNoRows) {
		// 行已消失时检查撤回屏障：已删除 ≠ 从未存在
		if deleted, terr := s.hasTombstone(ctx, sessionID); terr == nil && deleted {
			return nil, ErrSessionDeleted
		}
		return nil, ErrSessionNotFound
	}
	return sess, err
}

// hasTombstone 查询撤回屏障。privacy 服务建立屏障后，本服务据此拒绝一切读写。
func (s *Store) hasTombstone(ctx context.Context, sessionID string) (bool, error) {
	var exists bool
	err := s.pool.QueryRow(ctx, `
		select exists(select 1 from app.privacy_tombstones
		              where object_type = 'watch_session' and object_id = $1)`,
		sessionID).Scan(&exists)
	return exists, err
}

// ControlUpdate 是一次控制变更；nil 表示该项不变。
type ControlUpdate struct {
	Quiet           *bool
	TextOnly        *bool
	LowMotion       *bool
	ExpectedVersion *int
}

// UpdateControls 更新本场控制并递增 control_version。
//
// 规则（45 号 §5.1 / §8.1）：
//   - 只有 active 会话可改；已结束返回 ErrSessionEnded
//   - 传入 ExpectedVersion 时不匹配返回 ErrVersionConflict（乐观并发）
//   - text_only 设为 false 时返回 ErrCapabilityUnavailable——本版本没有声音输出，
//     不得假装支持，也不得静默忽略用户的意图
func (s *Store) UpdateControls(ctx context.Context, sessionID string, u ControlUpdate) (*Session, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state string
	var version int
	err = tx.QueryRow(ctx,
		`select state, control_version from app.watch_sessions where session_id = $1 for update`,
		sessionID).Scan(&state, &version)
	if errors.Is(err, pgx.ErrNoRows) {
		var deleted bool
		_ = tx.QueryRow(ctx, `
			select exists(select 1 from app.privacy_tombstones
			              where object_type = 'watch_session' and object_id = $1)`,
			sessionID).Scan(&deleted)
		if deleted {
			return nil, ErrSessionDeleted
		}
		return nil, ErrSessionNotFound
	}
	if err != nil {
		return nil, err
	}
	if state == "ended" {
		return nil, ErrSessionEnded
	}
	if u.ExpectedVersion != nil && *u.ExpectedVersion != version {
		return nil, ErrVersionConflict
	}
	if u.TextOnly != nil && !*u.TextOnly {
		return nil, ErrCapabilityUnavailable
	}

	row := tx.QueryRow(ctx, `
		update app.watch_sessions
		set quiet = coalesce($2, quiet),
		    text_only = coalesce($3, text_only),
		    low_motion = coalesce($4, low_motion),
		    control_version = control_version + 1
		where session_id = $1
		returning `+sessionColumns, sessionID, u.Quiet, u.TextOnly, u.LowMotion)

	sess, err := scanSession(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

func scanSession(row pgx.Row) (*Session, error) {
	var s Session
	if err := row.Scan(&s.ID, &s.MatchID, &s.SubjectKind, &s.State, &s.Mode,
		&s.Quiet, &s.TextOnly, &s.LowMotion, &s.ControlVersion, &s.StartedAt, &s.EndedAt); err != nil {
		return nil, err
	}
	return &s, nil
}

func newID() (string, error) {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}
