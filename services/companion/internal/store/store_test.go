package store

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"example.com/football-companion/services/companion/internal/turn"
)

// 需要真实数据库的分支：设置 POSTGRES_DSN 时运行，否则跳过。
// 本地跑法：从 .env.local 取 DSN，见 docs/acceptance/CP1 的执行命令。
func openTestStore(t *testing.T) (*Store, string) {
	t.Helper()
	dsn := os.Getenv("POSTGRES_DSN")
	if dsn == "" {
		t.Skip("未设置 POSTGRES_DSN，跳过数据库用例")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	st, err := Open(ctx, dsn)
	if err != nil {
		t.Fatalf("连接失败: %v", err)
	}
	t.Cleanup(st.Close)

	sessionID := "s-test-" + time.Now().Format("150405.000000")
	if _, err := st.pool.Exec(ctx, `
		INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
		VALUES ('m-test', '测试主队', '测试客队', now(), 'live')
		ON CONFLICT (match_id) DO NOTHING`); err != nil {
		t.Fatalf("准备场次失败: %v", err)
	}
	_, err = st.pool.Exec(ctx, `
		INSERT INTO app.watch_sessions (session_id, match_id, subject_kind, state, mode,
			started_at, last_seen_at, expires_at, display_mode, visibility_profile, spoiler_mode)
		VALUES ($1, 'm-test', 'guest', 'active', 'quiet', now(), now(),
			now() + interval '1 hour', 'personal', 'private', 'strict')`,
		sessionID)
	if err != nil {
		t.Fatalf("准备会话失败: %v", err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_, _ = st.pool.Exec(ctx, `DELETE FROM app.watch_sessions WHERE session_id = $1`, sessionID)
	})
	return st, sessionID
}

func TestCreateIsIdempotentByNonce(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	in := CreateInput{SessionID: sessionID, ClientNonce: "n-1", Origin: "user_text", ControlVersion: 3}
	first, created, err := st.Create(ctx, in)
	if err != nil || !created {
		t.Fatalf("首次创建应成功: created=%v err=%v", created, err)
	}
	second, created, err := st.Create(ctx, in)
	if err != nil {
		t.Fatalf("重复创建不应报错: %v", err)
	}
	if created {
		t.Fatal("重复创建不得再插入一行")
	}
	if first.TurnID != second.TurnID {
		t.Fatalf("应返回同一回合: %s vs %s", first.TurnID, second.TurnID)
	}

	var n int
	if err := st.pool.QueryRow(ctx,
		`SELECT count(*) FROM app.companion_turns WHERE session_id = $1`, sessionID).Scan(&n); err != nil {
		t.Fatal(err)
	}
	if n != 1 {
		t.Fatalf("应只有一行，实际 %d", n)
	}
}

func TestCancelIsIdempotentAndTerminal(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	created, _, err := st.Create(ctx, CreateInput{SessionID: sessionID, ClientNonce: "n-2", Origin: "user_text", ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		got, err := st.Cancel(ctx, created.TurnID)
		if err != nil {
			t.Fatalf("第 %d 次取消失败: %v", i+1, err)
		}
		if got.State != string(turn.StateCancelled) {
			t.Fatalf("状态应为 cancelled，得到 %s", got.State)
		}
	}
	if err := st.Transition(ctx, created.TurnID, turn.StateCancelled, turn.StateDeciding); !errors.Is(err, ErrStateConflict) {
		t.Fatalf("终态迁移必须冲突，得到 %v", err)
	}
}

func TestExpireStaleOnlyTouchesOldOpenTurns(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	old, _, err := st.Create(ctx, CreateInput{SessionID: sessionID, ClientNonce: "n-old", Origin: "user_text", ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	fresh, _, err := st.Create(ctx, CreateInput{SessionID: sessionID, ClientNonce: "n-fresh", Origin: "user_text", ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.pool.Exec(ctx,
		`UPDATE app.companion_turns SET opened_at = now() - interval '10 minutes' WHERE turn_id = $1`, old.TurnID); err != nil {
		t.Fatal(err)
	}

	if _, err := st.ExpireStale(ctx, 90*time.Second); err != nil {
		t.Fatalf("收敛失败: %v", err)
	}

	gotOld, _ := st.Get(ctx, old.TurnID)
	if gotOld.State != string(turn.StateCancelled) {
		t.Fatalf("旧回合应被收敛为 cancelled，得到 %s", gotOld.State)
	}
	gotFresh, _ := st.Get(ctx, fresh.TurnID)
	if gotFresh.State != string(turn.StateReceived) {
		t.Fatalf("新回合不应被影响，得到 %s", gotFresh.State)
	}
}

func TestMarkPresentedStoresNoBody(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	created, _, err := st.Create(ctx, CreateInput{SessionID: sessionID, ClientNonce: "n-3", Origin: "user_text", ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	if err := st.MarkPresented(ctx, created.TurnID, "fact_query", 12, "abc123"); err != nil {
		t.Fatal(err)
	}
	got, err := st.Get(ctx, created.TurnID)
	if err != nil {
		t.Fatal(err)
	}
	if got.State != string(turn.StatePresented) || got.ReplyClass == nil || *got.ReplyClass != "fact_query" {
		t.Fatalf("呈现结果未写入: %+v", got)
	}
	var bodyColumns int
	if err := st.pool.QueryRow(ctx, `
		SELECT count(*) FROM information_schema.columns
		WHERE table_schema = 'app' AND table_name = 'companion_turns'
		  AND data_type IN ('text','jsonb') AND column_name IN ('reply_text','reply_body','text','body')`).Scan(&bodyColumns); err != nil {
		t.Fatal(err)
	}
	if bodyColumns != 0 {
		t.Fatalf("不允许存在正文列，实际 %d 个", bodyColumns)
	}
}

func TestMarkPresentedRejectsCancelledTurn(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	created, _, err := st.Create(ctx, CreateInput{SessionID: sessionID, ClientNonce: "n-late", Origin: "user_text", ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Cancel(ctx, created.TurnID); err != nil {
		t.Fatal(err)
	}
	// 迟到的生成结果不得把 cancelled 改写成 presented。
	if err := st.MarkPresented(ctx, created.TurnID, "fact_query", 10, "deadbeef"); !errors.Is(err, ErrStateConflict) {
		t.Fatalf("期望 ErrStateConflict，得到 %v", err)
	}
	got, err := st.Get(ctx, created.TurnID)
	if err != nil {
		t.Fatal(err)
	}
	if got.State != string(turn.StateCancelled) || got.PresentedAt != nil {
		t.Fatalf("取消后不得被覆盖: state=%s presented=%v", got.State, got.PresentedAt)
	}

	// 门禁拦截同样不得覆盖已取消。
	if err := st.MarkBlocked(ctx, created.TurnID, turn.StateDegraded, "late"); !errors.Is(err, ErrStateConflict) {
		t.Fatalf("期望 ErrStateConflict，得到 %v", err)
	}
}
