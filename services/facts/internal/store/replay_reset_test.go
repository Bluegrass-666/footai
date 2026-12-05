package store

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
)

type execCall struct {
	sql  string
	args []any
}

type fakeTx struct {
	calls  []execCall
	failAt int // 第几次调用（0 起）返回错误；-1 表示不失败
}

func (f *fakeTx) Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error) {
	f.calls = append(f.calls, execCall{sql: sql, args: args})
	if f.failAt >= 0 && len(f.calls)-1 == f.failAt {
		return pgconn.CommandTag{}, errors.New("boom")
	}
	return pgconn.NewCommandTag("DELETE 1"), nil
}

func TestResetMatchFactsScopeAndOrder(t *testing.T) {
	tx := &fakeTx{failAt: -1}
	if err := resetMatchFactsTx(context.Background(), tx, "m-1"); err != nil {
		t.Fatalf("重置应成功: %v", err)
	}
	if len(tx.calls) != 4 {
		t.Fatalf("应执行四步，实际 %d", len(tx.calls))
	}
	wantTables := []string{"app.conflict_clusters", "app.fact_ledger_entries",
		"app.match_snapshots", "app.match_snapshots"}
	for i, c := range tx.calls {
		if !strings.Contains(c.sql, wantTables[i]) {
			t.Fatalf("第 %d 步应作用于 %s，实际 %q", i+1, wantTables[i], c.sql)
		}
		if len(c.args) != 1 || c.args[0] != "m-1" {
			t.Fatalf("第 %d 步必须只按 match_id=%q 过滤，实际 %v", i+1, "m-1", c.args)
		}
	}
	if !strings.Contains(tx.calls[3].sql, "'waiting'") {
		t.Fatalf("最后一步应写入 waiting 快照: %q", tx.calls[3].sql)
	}
}

func TestResetMatchFactsAbortsOnError(t *testing.T) {
	tx := &fakeTx{failAt: 1}
	err := resetMatchFactsTx(context.Background(), tx, "m-1")
	if err == nil {
		t.Fatal("第二步失败时应返回错误")
	}
	if len(tx.calls) != 2 {
		t.Fatalf("失败后不应继续执行，实际调用 %d 次", len(tx.calls))
	}
}

// SQL 白名单：不得出现其它表名，且不允许无条件 DELETE。
func TestResetSQLWhitelist(t *testing.T) {
	stmts := []string{
		resetConflictClustersSQL,
		resetLedgerEntriesSQL,
		resetSnapshotsSQL,
		insertWaitingSnapshotSQL,
	}
	for _, sql := range stmts {
		low := strings.ToLower(sql)
		for _, table := range []string{"app.watch_sessions", "app.users", "app.user_", "app.privacy",
			"app.operator_", "app.reminders", "app.shared_records", "app.user_observations"} {
			if strings.Contains(low, table) {
				t.Fatalf("重置语句不得触及 %s: %q", table, sql)
			}
		}
		if strings.HasPrefix(strings.TrimSpace(low), "delete from") &&
			!strings.Contains(low, "where match_id = $1") {
			t.Fatalf("删除语句必须按 match_id 过滤: %q", sql)
		}
	}
	if !strings.Contains(resetWaitingHost(), "'waiting'") {
		t.Fatal("快照语句应写入 waiting 状态")
	}
}

// resetWaitingHost 只是让上面那条断言读起来顺一点。
func resetWaitingHost() string { return insertWaitingSnapshotSQL }
