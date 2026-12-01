package llm

import (
	"context"
	"encoding/json"
	"errors"
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/plan"
)

func TestParseAcceptsStructuredReply(t *testing.T) {
	raw := `{"reply_text":"比分是 1 比 0。","reply_class":"fact_query","fact_claims":[{"slot":"match_stage"}],
		"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`
	r, err := Parse(raw)
	if err != nil {
		t.Fatalf("应可解析: %v", err)
	}
	if r.ReplyText != "比分是 1 比 0。" || len(r.FactClaims) != 1 {
		t.Fatalf("字段不对: %+v", r)
	}
}

func TestParseRejectsBadShapes(t *testing.T) {
	cases := []string{
		`这段是散文，不是 JSON`,
		`{"reply_class":"fact_query"}`,
		`{"reply_text":"有文字但没类别"}`,
		`{"reply_text":"x","reply_class":"fact_query","suggested_presentation":"voice"}`,
		`{"reply_text":"x","reply_class":"fact_query","unexpected":1}`,
	}
	for _, raw := range cases {
		if _, err := Parse(raw); !errors.Is(err, ErrParse) {
			t.Fatalf("应判为解析失败: %s", raw)
		}
	}
}

func TestStubIsDeterministicAndGateFriendly(t *testing.T) {
	home, away := 2, 1
	snap := factsclient.Snapshot{
		SnapshotVersion: "fact-v9",
		Score:           factsclient.Score{Home: &home, Away: &away},
		ConfirmedSlots:  []factsclient.Slot{{Slot: "match_stage", Position: 4}},
	}
	req := Request{Plan: plan.Build("ct-1", plan.KindFactQuery, "fact-v9", 3), Snapshot: snap, Text: "比分多少"}

	first, err := Stub{}.Complete(context.Background(), req)
	if err != nil {
		t.Fatal(err)
	}
	second, _ := Stub{}.Complete(context.Background(), req)
	if first != second {
		t.Fatal("桩必须是确定性的")
	}
	r, err := Parse(first)
	if err != nil {
		t.Fatalf("桩输出必须可解析: %v", err)
	}
	if !r.Stub {
		t.Fatal("桩输出必须带 stub 标记")
	}
	if len(r.FactClaims) != 1 || r.FactClaims[0].Slot != "match_stage" {
		t.Fatalf("桩应声明已确认槽位，得到 %+v", r.FactClaims)
	}
}

func TestStubMarksUncertaintyWhenPending(t *testing.T) {
	snap := factsclient.Snapshot{
		SnapshotVersion: "fact-v10",
		PendingSlots:    []factsclient.PendingSlot{{Slot: "goal_event", Reason: "conflict"}},
	}
	raw, err := Stub{}.Complete(context.Background(), Request{Snapshot: snap, Text: "刚才进了吗"})
	if err != nil {
		t.Fatal(err)
	}
	r, err := Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	if !r.ContainsUncertainty || len(r.FactClaims) != 0 {
		t.Fatalf("待确认时不得给事实断言: %s", raw)
	}
	var probe map[string]any
	if err := json.Unmarshal([]byte(raw), &probe); err != nil {
		t.Fatal(err)
	}
}

func TestParseMode(t *testing.T) {
	if m, err := ParseMode(""); err != nil || m != ModeOff {
		t.Fatalf("空值应为 off，得到 %s %v", m, err)
	}
	if m, err := ParseMode("stub"); err != nil || m != ModeStub {
		t.Fatalf("stub 应被接受，得到 %s %v", m, err)
	}
	if _, err := ParseMode("gpt"); err == nil {
		t.Fatal("非法模式必须报错")
	}
}

// 模型偶尔把 follow_up 写成 false/null；这不该让整轮降级。
func TestParseToleratesFollowUpNonString(t *testing.T) {
	cases := []struct {
		raw  string
		want FollowUp
	}{
		{`{"reply_text":"比分 1 比 0。","reply_class":"fact_answer","fact_claims":[],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":false,"safety_flags":[]}`, "none"},
		{`{"reply_text":"比分 1 比 0。","reply_class":"fact_answer","fact_claims":[],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":null,"safety_flags":[]}`, "none"},
		{`{"reply_text":"比分 1 比 0。","reply_class":"fact_answer","fact_claims":[],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"再问一句？","safety_flags":[]}`, "再问一句？"},
	}
	for _, c := range cases {
		r, err := Parse(c.raw)
		if err != nil {
			t.Fatalf("不应解析失败: %v", err)
		}
		if r.FollowUp != c.want {
			t.Fatalf("follow_up 归一化错误: got %q want %q", r.FollowUp, c.want)
		}
	}
}
