// Package store 是 gateway 服务的会话持久化访问层。
//
// 边界（45 号 §5）：
//   - 会话只属于一个场次，结束不可逆
//   - control_version 单调递增，用于丢弃迟到的旧指令
//   - 结束操作可重复调用且只生效一次（幂等）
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
	ErrMatchNotFound   = errors.New("match not found")
	ErrSessionNotFound = errors.New("session not found")
)

// Session 是本场会话。
type Session struct {
	ID             string     `json:"session_id"`
	MatchID        string     `json:"match_id"`
	SubjectKind    string     `json:"subject_kind"`
	State          string     `json:"state"`
	Mode           string     `json:"mode"`
	ControlVersion int        `json:"control_version"`
	StartedAt      time.Time  `json:"started_at"`
	EndedAt        *time.Time `json:"ended_at"`
}

const sessionColumns = `session_id, match_id, subject_kind, state, mode, control_version, started_at, ended_at`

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

// GetSession 读取会话；不存在时返回 ErrSessionNotFound。
func (s *Store) GetSession(ctx context.Context, sessionID string) (*Session, error) {
	row := s.pool.QueryRow(ctx,
		`select `+sessionColumns+` from app.watch_sessions where session_id = $1`, sessionID)
	sess, err := scanSession(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSessionNotFound
	}
	return sess, err
}

func scanSession(row pgx.Row) (*Session, error) {
	var s Session
	if err := row.Scan(&s.ID, &s.MatchID, &s.SubjectKind, &s.State, &s.Mode,
		&s.ControlVersion, &s.StartedAt, &s.EndedAt); err != nil {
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
