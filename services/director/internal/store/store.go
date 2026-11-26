// Package store 只负责判定记录的持久化。
//
// 记录只增不改，也不外键到会话：会话删除后仍要能解释"当时为什么没说"（施工设计 §7）。
package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Store 持有连接池。
type Store struct {
	pool *pgxpool.Pool
}

// Open 建立连接池（不立即验证可达性）。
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

// Record 是一次判定的不可变摘要；不含用户观察原文。
type Record struct {
	SessionID      string
	MatchID        string
	FactVersion    int
	ControlVersion int
	SpoilerMode    string
	FrontierAt     *time.Time
	FrontierSource string
	Decision       string
	ReasonCode     string
	ExpiresAt      time.Time
}

// InsertDecision 追加一条判定记录。
func (s *Store) InsertDecision(ctx context.Context, r Record) (int64, error) {
	var id int64
	err := s.pool.QueryRow(ctx, `
		insert into app.decision_record
		    (session_id, match_id, fact_version, control_version, spoiler_mode,
		     frontier_at, frontier_source, decision, reason_code, expires_at)
		values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
		returning record_id`,
		r.SessionID, r.MatchID, r.FactVersion, r.ControlVersion, r.SpoilerMode,
		r.FrontierAt, r.FrontierSource, r.Decision, r.ReasonCode, r.ExpiresAt).Scan(&id)
	return id, err
}
