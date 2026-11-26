package store

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"example.com/football-companion/services/facts/internal/ledger"
)

// querier 是 pgxpool.Pool 与 pgx.Tx 的公共子集，便于回放与写入复用同一段读取逻辑。
type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

// loadEntries 读取场次条目；upTo 为 0 时读全部，否则只读 position <= upTo。
func loadEntries(ctx context.Context, q querier, matchID string, upTo int64) ([]ledger.Entry, error) {
	sql := `
		select entry_id, match_id, position, entry_type, slot, payload,
		       source_id, source_version, operation_id, related_entry_id, actor, reason, created_at
		from app.fact_ledger_entries where match_id = $1`
	args := []any{matchID}
	if upTo > 0 {
		sql += ` and position <= $2`
		args = append(args, upTo)
	}
	sql += ` order by position`

	rows, err := q.Query(ctx, sql, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]ledger.Entry, 0, 16)
	for rows.Next() {
		var e ledger.Entry
		var payload []byte
		if err := rows.Scan(&e.ID, &e.MatchID, &e.Position, &e.Type, &e.Slot, &payload,
			&e.SourceID, &e.SourceVersion, &e.OperationID, &e.RelatedEntryID,
			&e.Actor, &e.Reason, &e.CreatedAt); err != nil {
			return nil, err
		}
		e.Payload = payload
		out = append(out, e)
	}
	return out, rows.Err()
}

// openConflictSlots 返回该场次未关闭的冲突槽位。
func openConflictSlots(ctx context.Context, q querier, matchID string) (map[ledger.Slot]bool, error) {
	rows, err := q.Query(ctx, `
		select slot from app.conflict_clusters
		where match_id = $1 and status in ('collecting', 'waiting')`, matchID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	open := map[ledger.Slot]bool{}
	for rows.Next() {
		var slot ledger.Slot
		if err := rows.Scan(&slot); err != nil {
			return nil, err
		}
		open[slot] = true
	}
	return open, rows.Err()
}

// Replay 从 position 0 重放该场次全部条目（upTo 为 0）或截至某位置，不写库。
func (s *Store) Replay(ctx context.Context, matchID string, upTo int64) (*ledger.Snapshot, error) {
	entries, err := loadEntries(ctx, s.pool, matchID, upTo)
	if err != nil {
		return nil, err
	}
	open, err := openConflictSlots(ctx, s.pool, matchID)
	if err != nil {
		return nil, err
	}
	snap := ledger.Project(matchID, entries, open)
	return &snap, nil
}

// NextVersion 返回该场次下一个快照版本号。
func (s *Store) NextVersion(ctx context.Context, matchID string) (int, error) {
	var v int
	err := s.pool.QueryRow(ctx, `
		select coalesce(max(version), 0) + 1 from app.match_snapshots where match_id = $1`,
		matchID).Scan(&v)
	return v, err
}

// WriteSnapshot 把回放结果写成新版本快照。
func (s *Store) WriteSnapshot(ctx context.Context, snap *ledger.Snapshot) error {
	_, err := s.pool.Exec(ctx, `
		insert into app.match_snapshots
		    (match_id, version, state, score_home, score_away, ledger_position, completeness, note)
		values ($1,$2,$3,$4,$5,$6,$7,$8)`,
		snap.MatchID, snap.Version, snap.State, snap.ScoreHome, snap.ScoreAway,
		snap.LedgerPos, snap.Completeness, nullIfEmpty(snap.Note))
	return err
}

// ResolveMatchID 接受内部场次 ID，或按外部 ID 映射解析。
func (s *Store) ResolveMatchID(ctx context.Context, idOrExternal string) (string, error) {
	var id string
	err := s.pool.QueryRow(ctx, `select match_id from app.matches where match_id = $1`, idOrExternal).Scan(&id)
	if err == nil {
		return id, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return "", err
	}
	return resolveMatchByExternal(ctx, s.pool, idOrExternal)
}
