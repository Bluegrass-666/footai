package httpapi

import (
	"context"
	"strings"
	"testing"

	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
	"example.com/football-companion/services/companion/internal/store"
)

func lastReply(t *testing.T, h *runHarnessEnv, turnID string) (string, string) {
	t.Helper()
	ev, ok := h.server.broker.lastEvent(turnID)
	if !ok {
		t.Fatalf("回合 %s 没有已呈现事件", turnID)
	}
	m, ok := ev.data.(map[string]any)
	if !ok {
		t.Fatalf("事件数据不是 map: %T", ev.data)
	}
	text, _ := m["text"].(string)
	class, _ := m["class"].(string)
	return text, class
}

func assertShort(t *testing.T, text string) {
	t.Helper()
	if text == plan.CopyFactPending || text == plan.CopyFactConflict {
		t.Fatalf("不得回固定待确认文案: %q", text)
	}
	if strings.Contains(text, "这条信息还在核对，我先不把它当作结论。") {
		t.Fatalf("不得回固定待确认文案: %q", text)
	}
	if n := len([]rune(text)); n < plan.ShortMinChars || n > plan.ShortMaxChars {
		t.Fatalf("短回应应为 %d–%d 字，得到 %d: %q", plan.ShortMinChars, plan.ShortMaxChars, n, text)
	}
}

func TestRunTurnPendingRepliesShort(t *testing.T) {
	pending := `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active",
		"pending_slots":[{"slot":"goal_event","reason":"conflict"}]}`
	h := newRunHarness(t, 200, pending)
	t1 := h.seedTurn()

	h.run(t1, "刚才进了吗")

	text, class := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
	if class != "fact_pending" {
		t.Fatalf("待确认回应类别应为 fact_pending，得到 %q", class)
	}
}

func TestRunTurnChatRepliesShort(t *testing.T) {
	h := newRunHarness(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`)
	t1 := h.seedTurn()

	h.run(t1, "今天穿哪件球衣好看")

	text, class := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
	if class != "chat" {
		t.Fatalf("一般陪聊类别应为 chat，得到 %q", class)
	}
}

type fixedCompleter struct {
	reply string
	calls int
}

func (f *fixedCompleter) Complete(context.Context, llm.Request) (string, error) {
	f.calls++
	return f.reply, nil
}

// moodCompleter 同时实现 Complete 与 Labeler，用来验证情绪标签的路由与提示词输入。
type moodCompleter struct {
	label string
	err   error
	reqs  []llm.Request
	sides []string
}

func (c *moodCompleter) Label(_ context.Context, _ string, side string) (string, error) {
	c.sides = append(c.sides, side)
	if c.err != nil {
		return "", c.err
	}
	return c.label, nil
}

func (c *moodCompleter) Complete(_ context.Context, req llm.Request) (string, error) {
	c.reqs = append(c.reqs, req)
	if plan.IsShortKind(req.Plan.Kind) {
		unc := "false"
		if len(req.Snapshot.PendingSlots) > 0 {
			unc = "true"
		}
		return `{"reply_text":"这场我们慢慢看，别急着下结论。","reply_class":"` +
			string(req.Plan.Kind) + `","fact_claims":[],"contains_uncertainty":` + unc + `,` +
			`"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`, nil
	}
	return `{"reply_text":"现在比分是 1 比 0。","reply_class":"fact_query",` +
		`"fact_claims":[{"slot":"match_stage","value":"score"}],"contains_uncertainty":false,` +
		`"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`, nil
}

func TestRunTurnCelebrationLabelRoutesSupport(t *testing.T) {
	c := &moodCompleter{label: plan.LabelCelebration}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "好配合")

	if len(c.sides) != 1 || c.sides[0] != "none" {
		t.Fatalf("未选主队也应提取情绪，标签输入应为 none，实际 %v", c.sides)
	}
	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindSupport {
		t.Fatalf("celebration 应路由到 support，实际 %+v", c.reqs)
	}
	if c.reqs[0].UserMood != plan.LabelCelebration {
		t.Fatalf("生成请求应携带 celebration，实际 %q", c.reqs[0].UserMood)
	}
	text, class := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
	if class != "support" {
		t.Fatalf("celebration 回应类别应为 support，得到 %q", class)
	}
}

func TestRunTurnComfortLabelRoutesSupport(t *testing.T) {
	c := &moodCompleter{label: plan.LabelComfort}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "对面开始追分了")

	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindSupport {
		t.Fatalf("comfort 应路由到 support，实际 %+v", c.reqs)
	}
	if c.reqs[0].UserMood != plan.LabelComfort {
		t.Fatalf("生成请求应携带 comfort，实际 %q", c.reqs[0].UserMood)
	}
	text, _ := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
}

func TestRunTurnOtherLabelRoutesChat(t *testing.T) {
	c := &moodCompleter{label: plan.LabelOther}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "今天穿哪件球衣好看")

	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindChat {
		t.Fatalf("other 应路由到一般陪聊，实际 %+v", c.reqs)
	}
	text, class := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
	if class != "chat" {
		t.Fatalf("other 回应类别应为 chat，得到 %q", class)
	}
}

func TestRunTurnFactLabelUsesPendingPath(t *testing.T) {
	pending := `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active",
		"pending_slots":[{"slot":"substitution","reason":"conflict"}]}`
	c := &moodCompleter{label: plan.LabelFactQuery}
	h := newRunHarnessWithLLM(t, 200, pending, c)
	t1 := h.seedTurn()

	h.run(t1, "谁被换下了")

	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindFactPending {
		t.Fatalf("相关槽位待确认的事实提问应走 fact_pending，实际 %+v", c.reqs)
	}
	if c.reqs[0].UserMood != plan.LabelFactQuery {
		t.Fatalf("生成请求应携带 fact_query，实际 %q", c.reqs[0].UserMood)
	}
	text, class := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
	if class != "fact_pending" {
		t.Fatalf("待确认事实回应类别应为 fact_pending，得到 %q", class)
	}
}

func TestRunTurnLabelUnavailableFallsBack(t *testing.T) {
	c := &moodCompleter{err: context.DeadlineExceeded}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "对面开始追分了")

	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindSupport {
		t.Fatalf("标签不可用应按确定性线索路由到 support，实际 %+v", c.reqs)
	}
	if c.reqs[0].UserMood != plan.LabelComfort {
		t.Fatalf("确定性回落应得到 comfort，实际 %q", c.reqs[0].UserMood)
	}
	text, _ := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
}

func TestRunTurnInvalidLabelFallsBack(t *testing.T) {
	c := &moodCompleter{label: "angry"}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "好配合")

	if len(c.reqs) == 0 || c.reqs[0].Plan.Kind != plan.KindSupport {
		t.Fatalf("非法标签应按确定性线索路由到 support，实际 %+v", c.reqs)
	}
	text, _ := lastReply(t, h, t1.TurnID)
	assertShort(t, text)
}

func TestRunTurnSafetySkipsMoodLabel(t *testing.T) {
	c := &moodCompleter{label: plan.LabelCelebration}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, c)
	t1 := h.seedTurn()

	h.run(t1, "这场我该下注吗")

	if len(c.sides) != 0 {
		t.Fatalf("安全路径不得调用情绪标签，实际 %v", c.sides)
	}
	if got := h.fs.turns[t1.TurnID]; got.BlockedReason == nil || *got.BlockedReason != "safety_refusal" {
		t.Fatalf("风险请求仍应被拒绝，得到 %+v", got)
	}
}

// 同会话连续两次拿到同一句时，服务端必须重生成一次，最后不能与上一句相同。
func TestRunTurnRepeatedShortReplyIsNotIdentical(t *testing.T) {
	fixed := `{"reply_text":"这场看着真舒服，咱们慢慢看着。","reply_class":"chat","fact_claims":[],` +
		`"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`
	completer := &fixedCompleter{reply: fixed}
	h := newRunHarnessWithLLM(t, 200, `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active"}`, completer)

	t1 := h.seedTurn()
	h.run(t1, "这场怎么样")
	first, _ := lastReply(t, h, t1.TurnID)

	t2 := &store.Turn{
		TurnID: "ct-2", SessionID: "s-1", State: "received", ControlVersion: 7,
	}
	h.fs.turns[t2.TurnID] = t2
	h.run(t2, "这场怎么样")
	second, _ := lastReply(t, h, t2.TurnID)

	if completer.calls != 3 {
		t.Fatalf("第二次相同回应应触发一次重生成，模型调用应为 3 次，实际 %d", completer.calls)
	}
	if first == second {
		t.Fatalf("连续两次回应不得完全相同: %q", first)
	}
	assertShort(t, second)
}
