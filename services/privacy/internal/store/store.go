// Package store 是 privacy 服务的删除与撤回屏障访问层。
//
// 顺序不可颠倒（38 号 §6.3、56 号 §5.3）：
//   1. 先写撤回屏障（墓碑）
//   2. 再删除对象本身
//   3. 最后把请求标记为完成
//
// 这样任何迟到写入、缓存回填或恢复流程在尝试重新创建该对象时，
// 都能看到墓碑并拒绝。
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

// ErrSessionNotFound 表示请求删除的会话从未存在。
var ErrSessionNotFound = errors.New("session not found")

// DeletionRequest 是用户可见的删除状态。
type DeletionRequest struct {
	RequestID   string     `json:"request_id"`
	SessionID   string     `json:"session_id"`
	Scope       string     `json:"scope"`
	State       string     `json:"state"`
	CreatedAt   time.Time  `json:"created_at"`
	CompletedAt *time.Time `json:"completed_at"`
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

// RequestDeletion 删除整场会话数据。重复调用返回同一条请求记录。
func (s *Store) RequestDeletion(ctx context.Context, sessionID string) (*DeletionRequest, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var exists bool
	if err := tx.QueryRow(ctx,
		`select exists(select 1 from app.watch_sessions where session_id = $1)`,
		sessionID).Scan(&exists); err != nil {
		return nil, err
	}
	if !exists {
		// 已删除过的会话：返回既有请求，保持幂等（38 号 §6.4：重复提交只生效一次）
		existing, err := scanRequest(tx.QueryRow(ctx, `
			select request_id, session_id, scope, state, created_at, completed_at
			from app.privacy_requests
			where session_id = $1 and scope = 'session'`, sessionID))
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrSessionNotFound
		}
		if err != nil {
			return nil, err
		}
		return existing, nil
	}

	// 1. 屏障先于清理
	if _, err := tx.Exec(ctx, `
		insert into app.privacy_tombstones (object_type, object_id, reason)
		values ('watch_session', $1, 'user_deletion')
		on conflict (object_type, object_id) do nothing`, sessionID); err != nil {
		return nil, err
	}

	// 2. 删除对象本体的可识别内容（会话行）
	if _, err := tx.Exec(ctx,
		`delete from app.watch_sessions where session_id = $1`, sessionID); err != nil {
		return nil, err
	}

	// 3. 记录请求并标记完成（本轮无异步清理任务）
	requestID, err := newID()
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `
		insert into app.privacy_requests (request_id, session_id, scope, state, completed_at)
		values ($1, $2, 'session', 'completed', now())
		on conflict (session_id, scope) do nothing`, requestID, sessionID); err != nil {
		return nil, err
	}

	req, err := scanRequest(tx.QueryRow(ctx, `
		select request_id, session_id, scope, state, created_at, completed_at
		from app.privacy_requests
		where session_id = $1 and scope = 'session'`, sessionID))
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return req, nil
}

// GetRequest 读取删除请求状态。
func (s *Store) GetRequest(ctx context.Context, requestID string) (*DeletionRequest, error) {
	return scanRequest(s.pool.QueryRow(ctx, `
		select request_id, session_id, scope, state, created_at, completed_at
		from app.privacy_requests
		where request_id = $1`, requestID))
}

// HasTombstone 判断某会话是否已被撤回（供其他服务查屏障用）。
func (s *Store) HasTombstone(ctx context.Context, sessionID string) (bool, error) {
	var exists bool
	err := s.pool.QueryRow(ctx, `
		select exists(select 1 from app.privacy_tombstones
		              where object_type = 'watch_session' and object_id = $1)`,
		sessionID).Scan(&exists)
	return exists, err
}

func scanRequest(row pgx.Row) (*DeletionRequest, error) {
	var r DeletionRequest
	if err := row.Scan(&r.RequestID, &r.SessionID, &r.Scope, &r.State,
		&r.CreatedAt, &r.CompletedAt); err != nil {
		return nil, err
	}
	return &r, nil
}

func newID() (string, error) {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}
