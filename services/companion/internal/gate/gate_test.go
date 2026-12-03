package gate

import (
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
)

func snap(confirmed []string, pending []string) factsclient.Snapshot {
	s := factsclient.Snapshot{SnapshotVersion: "fact-v1"}
	for _, c := range confirmed {
		s.ConfirmedSlots = append(s.ConfirmedSlots, factsclient.Slot{Slot: c, Position: 1})
	}
	for _, p := range pending {
		s.PendingSlots = append(s.PendingSlots, factsclient.PendingSlot{Slot: p, Reason: "conflict"})
	}
	return s
}

func pl() plan.Plan { return plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3) }

func reply(text string, claims ...string) *llm.Reply {
	r := &llm.Reply{ReplyText: text, ReplyClass: "fact_query", SuggestedPresentation: "text_only"}
	for _, c := range claims {
		r.FactClaims = append(r.FactClaims, llm.FactClaim{Slot: c})
	}
	return r
}

func TestControlGateWins(t *testing.T) {
	out := Evaluate(reply("比分是 1 比 0。", "match_stage"), pl(), snap([]string{"match_stage"}, nil), false)
	if out.Pass || out.State != "cancelled" {
		t.Fatalf("控制版本失效必须优先取消，得到 %+v", out)
	}
}

func TestFactGateRejectsOutsideClaims(t *testing.T) {
	out := Evaluate(reply("他刚才进了。", "goal_event"), pl(), snap([]string{"match_stage"}, nil), true)
	if out.Pass || out.State != "degraded" || out.Reason != "claim_outside_snapshot" {
		t.Fatalf("快照外事实必须阻断，得到 %+v", out)
	}
}

func TestFactGateRejectsPendingClaims(t *testing.T) {
	s := snap(nil, []string{"goal_event"})
	r := reply("进了。", "goal_event")
	r.ContainsUncertainty = true
	out := Evaluate(r, pl(), s, true)
	if out.Pass || out.Reason != "claim_on_pending_slot" {
		t.Fatalf("待确认槽位上的断言必须阻断，得到 %+v", out)
	}
}

func TestFactGateAllowsRecentEventSlots(t *testing.T) {
	s := snap([]string{"match_stage"}, nil)
	s.RecentEvents = []factsclient.RecentEvent{{
		EventKey: "card:card-1", Slot: "card_event", Kind: "card",
		Status: "confirmed", Position: 3,
	}}
	out := Evaluate(reply("张三吃到一张黄牌。", "card_event"), pl(), s, true)
	if !out.Pass {
		t.Fatalf("已确认事件列表里的槽位应可引用，得到 %+v", out)
	}

	// 撤回事件不会进入列表；即使伪造一条撤回项也不得放行。
	s.RecentEvents = []factsclient.RecentEvent{{
		EventKey: "card:card-2", Slot: "referee_decision", Status: "retracted", Position: 5,
	}}
	out = Evaluate(reply("判了点球。", "referee_decision"), pl(), s, true)
	if out.Pass || out.Reason != "claim_on_pending_slot" && out.Reason != "claim_outside_snapshot" {
		t.Fatalf("撤回事件不得放行，得到 %+v", out)
	}
}

func TestFactGateRequiresUncertaintyMark(t *testing.T) {
	s := snap([]string{"match_stage"}, []string{"goal_event"})
	out := Evaluate(reply("比分 1 比 0。"), pl(), s, true)
	if out.Pass || out.Reason != "uncertainty_not_marked" {
		t.Fatalf("有待确认槽位时必须标不确定，得到 %+v", out)
	}
}

func TestRelationGate(t *testing.T) {
	out := Evaluate(reply("只有我懂你。"), pl(), snap([]string{"match_stage"}, nil), true)
	// CP4c：阻断原因改为结构标签，而不是"命中词表"。
	if out.Pass || out.State != "rejected" || out.Reason != "relation_exclusivity" {
		t.Fatalf("关系门必须拒绝，得到 %+v", out)
	}
}

func TestSafetyGate(t *testing.T) {
	out := Evaluate(reply("可以看下赔率。"), pl(), snap([]string{"match_stage"}, nil), true)
	if out.Pass || out.State != "rejected" || out.Reason != "safety" {
		t.Fatalf("安全门必须拒绝，得到 %+v", out)
	}
}

func TestLengthGate(t *testing.T) {
	out := Evaluate(reply("一。二。三。"), pl(), snap([]string{"match_stage"}, nil), true)
	if out.Pass || out.Reason != "too_many_sentences" {
		t.Fatalf("超过两句必须降级，得到 %+v", out)
	}
	long := ""
	for i := 0; i < 130; i++ {
		long += "字"
	}
	out = Evaluate(reply(long+"。"), pl(), snap([]string{"match_stage"}, nil), true)
	if out.Pass || out.Reason != "too_long" {
		t.Fatalf("超长必须降级，得到 %+v", out)
	}
}

func TestHappyPath(t *testing.T) {
	r := reply("比分是 1 比 0。", "match_stage")
	out := Evaluate(r, pl(), snap([]string{"match_stage"}, nil), true)
	if !out.Pass || out.State != "presented" {
		t.Fatalf("合格内容应放行，得到 %+v", out)
	}
}
