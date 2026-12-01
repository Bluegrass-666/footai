package store

import (
	"context"
	"os"
	"testing"
	"time"
)

// TestIdempotencyWindow 验证 7 天窗口：过期记录不再被当作首次结果。
// 需要可写数据库；设置 FACTS_TEST_DSN 才会运行。
func TestIdempotencyWindow(t *testing.T) {
	dsn := os.Getenv("FACTS_TEST_DSN")
	if dsn == "" {
		t.Skip("未设置 FACTS_TEST_DSN，跳过数据库窗口测试")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	st, err := Open(ctx, dsn)
	if err != nil {
		t.Fatalf("连接数据库失败: %v", err)
	}
	defer st.Close()

	key := "test-idem-window-" + time.Now().Format("20060102150405.000000000")
	t.Cleanup(func() {
		_, _ = st.pool.Exec(context.Background(),
			`delete from app.operator_idempotency where operation_key = $1`, key)
	})

	if err := st.SaveIdempotency(ctx, IdempotencyRecord{
		OperationKey: key, Scope: "test", OperatorID: "op-test",
		Digest: "digest", Status: 200, Body: []byte(`{"ok":true}`),
	}); err != nil {
		t.Fatalf("写入幂等记录失败: %v", err)
	}
	rec, err := st.LookupIdempotency(ctx, key)
	if err != nil || rec == nil {
		t.Fatalf("窗口内应命中: rec=%v err=%v", rec, err)
	}

	if _, err := st.pool.Exec(ctx,
		`update app.operator_idempotency set created_at = now() - interval '8 days' where operation_key = $1`,
		key); err != nil {
		t.Fatalf("调整时间失败: %v", err)
	}
	rec, err = st.LookupIdempotency(ctx, key)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if rec != nil {
		t.Fatal("超过 7 天应按新请求处理")
	}
}
