package delivery

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"example.com/football-companion/services/director/internal/store"
)

// 需要真实数据库：设置 POSTGRES_DSN 时运行，否则跳过。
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

	if _, err := st.pool.Exec(ctx, `
		insert into app.matches (match_id, home_team, away_team, kickoff_at, status)
		values ('m-da-test', '测试主队', '测试客队', now(), 'live')
		on conflict (match_id) do nothing`); err != nil {
		t.Fatalf("准备场次失败: %v", err)
	}
	sessionID := "ws-da-" + time.Now().Format("150405.000000")
	if _, err := st.pool.Exec(ctx, `
		insert into app.watch_sessions (session_id, match_id, subject_kind, state, mode,
			started_at, last_seen_at, expires_at, display_mode, visibility_profile, spoiler_mode)
		values ($1, 'm-da-test', 'guest', 'active', 'quiet', now(), now(),
			now() + interval '1 hour', 'personal', 'private', 'strict')`, sessionID); err != nil {
		t.Fatalf("准备会话失败: %v", err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_, _ = st.pool.Exec(ctx, `delete from app.watch_sessions where session_id = $1`, sessionID)
		_, _ = st.pool.Exec(ctx, `delete from app.decision_record where session_id = $1`, sessionID)
	})
	return st, sessionID
}

func rec(sessionID, decision string) store.Record {
	return store.Record{
		SessionID: sessionID, MatchID: "m-da-test", FactVersion: 7, ControlVersion: 3,
		SpoilerMode: "strict", FrontierSource: "unknown", Decision: decision,
		ReasonCode: "test", ExpiresAt: time.Now().UTC().Add(90 * time.Second),
	}
}

func TestRecordWritesDecisionAndActionOnlyWhenDeliver(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	held, recordID, err := st.Record(ctx, rec(sessionID, "hold"), EnqueueInput{Intent: IntentKeyFact})
	if err != nil {
		t.Fatalf("hold 判定应成功写记录: %v", err)
	}
	if held != nil {
		t.Fatal("非 deliver 不得产生动作")
	}
	if recordID == 0 {
		t.Fatal("判定记录必须写入")
	}

	action, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact, Level: "F1"})
	if err != nil {
		t.Fatalf("deliver 应入队: %v", err)
	}
	if action == nil || action.State != StateQueued {
		t.Fatalf("deliver 应产生 queued 动作，得到 %+v", action)
	}
	if action.ControlVersion != 3 || action.FactVersion != 7 {
		t.Fatalf("动作必须记录建立时的版本: %+v", action)
	}
	if action.ExpiresAt.Before(time.Now()) {
		t.Fatal("动作必须有未来时效")
	}
}

func TestRecordRollsBackBothInserts(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	before := countDecisions(t, st, sessionID)
	// intent 为空会触发动作表 CHECK，从而让整个事务回滚。
	_, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: Intent("bogus")})
	if err == nil {
		t.Fatal("非法 intent 应失败")
	}
	if after := countDecisions(t, st, sessionID); after != before {
		t.Fatalf("动作写入失败时判定记录也必须回滚: before=%d after=%d", before, after)
	}
}

func TestListOnlyReturnsOwnSession(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	if _, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact}); err != nil {
		t.Fatal(err)
	}
	own, err := st.List(ctx, sessionID, 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(own) != 1 {
		t.Fatalf("本会话应有 1 条，得到 %d", len(own))
	}
	other, err := st.List(ctx, "ws-not-exists", 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(other) != 0 {
		t.Fatalf("别的会话不应看到动作，得到 %d", len(other))
	}
}

func TestCancelIsIdempotent(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	action, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact})
	if err != nil {
		t.Fatal(err)
	}
	first, err := st.Cancel(ctx, sessionID, action.ActionID, "user_mute")
	if err != nil {
		t.Fatal(err)
	}
	second, err := st.Cancel(ctx, sessionID, action.ActionID, "user_mute")
	if err != nil {
		t.Fatal(err)
	}
	if first.State != StateCancelled || second.State != StateCancelled {
		t.Fatalf("两次取消都应返回 cancelled: %s / %s", first.State, second.State)
	}
	if first.CreatedAt != second.CreatedAt || *first.ReasonCode != *second.ReasonCode {
		t.Fatal("重复取消不得改写记录")
	}
}

func TestDeliverChecksVersions(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	cases := []struct {
		name           string
		control, fact  int
		wantState      string
		wantReasonPart string
	}{
		{"控制版本前进", 4, 7, StateCancelled, "control_version_changed"},
		{"事实版本前进", 3, 8, StateReplaced, "fact_superseded"},
		{"版本一致", 3, 7, StateDelivered, ""},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			action, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact})
			if err != nil {
				t.Fatal(err)
			}
			got, err := st.Deliver(ctx, sessionID, action.ActionID, c.control, c.fact)
			if err != nil {
				t.Fatal(err)
			}
			if got.State != c.wantState {
				t.Fatalf("期望 %s，得到 %s", c.wantState, got.State)
			}
			if c.wantReasonPart != "" {
				if got.ReasonCode == nil || !strings.Contains(*got.ReasonCode, c.wantReasonPart) {
					t.Fatalf("原因码应为 %s，得到 %v", c.wantReasonPart, got.ReasonCode)
				}
			}
			if got.State == StateDelivered && got.DeliveredAt == nil {
				t.Fatal("送达必须记录时刻")
			}
		})
	}
}

func TestExpireQueuedOnlyTouchesExpired(t *testing.T) {
	st, sessionID := openTestStore(t)
	ctx := context.Background()

	old, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact})
	if err != nil {
		t.Fatal(err)
	}
	fresh, _, err := st.Record(ctx, rec(sessionID, "deliver"), EnqueueInput{Intent: IntentKeyFact})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.pool.Exec(ctx, `
		update app.delivery_actions set expires_at = now() - interval '1 minute' where action_id = $1`,
		old.ActionID); err != nil {
		t.Fatal(err)
	}
	if _, err := st.ExpireQueued(ctx); err != nil {
		t.Fatal(err)
	}
	gotOld, _ := st.Get(ctx, sessionID, old.ActionID)
	if gotOld.State != StateExpired {
		t.Fatalf("过期动作应收敛为 expired，得到 %s", gotOld.State)
	}
	gotFresh, _ := st.Get(ctx, sessionID, fresh.ActionID)
	if gotFresh.State != StateQueued {
		t.Fatalf("未过期动作不应被影响，得到 %s", gotFresh.State)
	}
}

func TestActionJSONHasNoLeakyFields(t *testing.T) {
	level := "F1"
	reason := "expired"
	a := Action{
		ActionID: "da-1", SessionID: "ws-1", MatchID: "m-1", Intent: IntentKeyFact,
		Level: &level, State: StateExpired, ReasonCode: &reason,
		ExpiresAt: time.Now(), CreatedAt: time.Now(),
	}
	raw, err := json.Marshal(a)
	if err != nil {
		t.Fatal(err)
	}
	payload := string(raw)
	for _, banned := range []string{"payload", "source_id", "observation", "text", "content"} {
		if strings.Contains(payload, banned) {
			t.Fatalf("动作响应不得包含 %q: %s", banned, payload)
		}
	}
}

func TestTTLDefaults(t *testing.T) {
	if TTL(IntentImmediateControl) != 0 {
		t.Fatal("立即控制不排队")
	}
	if TTL(IntentLowDisturbance) != 30*time.Second || TTL(IntentKeyFact) != 90*time.Second || TTL(IntentAmbience) != 15*time.Second {
		t.Fatal("时效默认值必须与 design.md 一致")
	}
}

func countDecisions(t *testing.T, st *Store, sessionID string) int {
	t.Helper()
	var n int
	if err := st.pool.QueryRow(context.Background(),
		`select count(*) from app.decision_record where session_id = $1`, sessionID).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

var _ = errors.Is
