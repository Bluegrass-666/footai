package store

import (
	"context"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// 回放前重置本场（演示专用）。
//
// 合同（openspec: replay-control，add-replay-reset）：
//   - 只重置请求里的那一场；表名是硬编码白名单，不接受参数。
//   - 单事务完成：任何一步失败都回滚，不留半个账本。
//   - 重置后写入一条 waiting 快照，房间从 0:0 开始。
//
// 这是演示库的破坏性操作，只在 REPLAY_RESET_BEFORE_START=true 时由回放入口调用；
// 不得带入生产环境。

// 表名白名单：只允许这三张表，且每条语句都必须按 match_id 过滤。
const (
	resetConflictClustersSQL = `delete from app.conflict_clusters where match_id = $1`
	resetLedgerEntriesSQL    = `delete from app.fact_ledger_entries where match_id = $1`
	resetSnapshotsSQL        = `delete from app.match_snapshots where match_id = $1`
	insertWaitingSnapshotSQL = `insert into app.match_snapshots
    (match_id, version, state, score_home, score_away)
values ($1, 1, 'waiting', null, null)`
)

// txExecer 是重置所需的最小事务接口；*pgx.Tx 满足它。
type txExecer interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

// ResetMatchFacts 把某一场恢复到开赛前：清空冲突簇、账本与快照，再写入 waiting 快照。
func (s *Store) ResetMatchFacts(ctx context.Context, matchID string) error {
	if matchID == "" {
		return fmt.Errorf("重置场次需要 match_id")
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("开启重置事务失败: %w", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := resetMatchFactsTx(ctx, tx, matchID); err != nil {
		return err
	}
	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("提交重置事务失败: %w", err)
	}
	return nil
}

// resetMatchFactsTx 在给定事务里执行四步；任何一步失败立即返回，由调用方回滚。
func resetMatchFactsTx(ctx context.Context, tx txExecer, matchID string) error {
	steps := []struct {
		name string
		sql  string
	}{
		{"清空冲突簇", resetConflictClustersSQL},
		{"清空账本", resetLedgerEntriesSQL},
		{"清空快照", resetSnapshotsSQL},
		{"写入开赛前快照", insertWaitingSnapshotSQL},
	}
	for _, step := range steps {
		if _, err := tx.Exec(ctx, step.sql, matchID); err != nil {
			return fmt.Errorf("%s失败: %w", step.name, err)
		}
	}
	return nil
}

// 让 *pgx.Tx 的签名与 txExecer 对齐的编译期断言。
var _ txExecer = (pgx.Tx)(nil)
