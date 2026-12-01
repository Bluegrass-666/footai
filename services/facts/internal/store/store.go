// Package store 是 facts 服务的只读持久化访问层。
//
// 边界（45 号 §7.1）：
//   - 只读 matches 与 match_snapshots
//   - 不接收用户观察，不写入公共事实
//   - 快照由事实投影产生，用户端不可写入
package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Match 是场次元信息。
type Match struct {
	ID             string     `json:"match_id"`
	Home           string     `json:"home_team"`
	Away           string     `json:"away_team"`
	KickoffAt      *time.Time `json:"kickoff_at"`
	KickoffCurrent *time.Time `json:"kickoff_current"`
	TimeStatus     string     `json:"time_status"`
	UpdatedAt      time.Time  `json:"updated_at"`
	Stale          bool       `json:"stale"`
	Status         string     `json:"status"`
}

// Snapshot 是当前公开最小状态。
type Snapshot struct {
	MatchID        string       `json:"match_id"`
	Version        int          `json:"version"`
	State          string       `json:"state"`
	LedgerPosition int64        `json:"ledger_position"`
	Completeness   string       `json:"completeness"`
	Note           *string      `json:"note"`
	UpdatedAt      time.Time    `json:"updated_at"`
	ScoreHome      *int         `json:"score_home"`
	ScoreAway      *int         `json:"score_away"`
	Safety         *SafetyState `json:"safety,omitempty"`
}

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

// Ping 检查数据库可达性，供 /readyz 使用。
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

// ListMatches 返回全部场次（按开球时间排序）。
func (s *Store) ListMatches(ctx context.Context) ([]Match, error) {
	rows, err := s.pool.Query(ctx, `
		select match_id, home_team, away_team, kickoff_at, kickoff_current,
		       time_status, coalesce(fetched_at, created_at),
		       (fetched_at is null or fetched_at < now() - interval '6 hours'),
		       status
		from app.matches
		order by coalesce(kickoff_current, kickoff_at, created_at)`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]Match, 0, 4)
	for rows.Next() {
		var m Match
		if err := rows.Scan(&m.ID, &m.Home, &m.Away, &m.KickoffAt,
			&m.KickoffCurrent, &m.TimeStatus, &m.UpdatedAt, &m.Stale, &m.Status); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// LatestSnapshot 返回某场次的最新快照；不存在时返回 pgx.ErrNoRows。
func (s *Store) LatestSnapshot(ctx context.Context, matchID string) (*Snapshot, error) {
	var sn Snapshot
	err := s.pool.QueryRow(ctx, `
		select match_id, version, state, ledger_position, completeness, note,
		       updated_at, score_home, score_away
		from app.match_snapshots
		where match_id = $1
		order by version desc
		limit 1`, matchID).Scan(&sn.MatchID, &sn.Version, &sn.State,
		&sn.LedgerPosition, &sn.Completeness, &sn.Note, &sn.UpdatedAt,
		&sn.ScoreHome, &sn.ScoreAway)
	if err != nil {
		return nil, err
	}
	return &sn, nil
}
