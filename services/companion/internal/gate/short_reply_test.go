package gate

import (
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
)

// 待确认槽位：散文里下结论也要拦，不只是 fact_claims。
func TestPendingProseIsRejected(t *testing.T) {
	p := plan.Build("t-1", plan.KindFactPending, "fact-v3", 1)
	snap := factsclient.Snapshot{
		PendingSlots: []factsclient.PendingSlot{{Slot: "card_event", Reason: "conflict"}},
	}

	bad := &llm.Reply{
		ReplyText: "是红牌，主队这下麻烦了。", ReplyClass: "fact_pending", ContainsUncertainty: true,
	}
	if out := Evaluate(bad, p, snap, true); out.Pass || out.Reason != "prose_on_pending_slot" {
		t.Fatalf("待确认槽位的结论应被拦截，得到 %+v", out)
	}

	good := &llm.Reply{
		ReplyText: "这张牌我还没看清，先看比分再说。", ReplyClass: "fact_pending", ContainsUncertainty: true,
	}
	if out := Evaluate(good, p, snap, true); !out.Pass {
		t.Fatalf("不含结论的短回应应放行，得到 %+v", out)
	}
}

// 短回应统一 15–22 字；事实问答不适用。
func TestShortReplyLengthGate(t *testing.T) {
	p := plan.Build("t-1", plan.KindChat, "fact-v3", 1)
	snap := factsclient.Snapshot{}

	short := &llm.Reply{ReplyText: "我在。", ReplyClass: "chat"}
	if out := Evaluate(short, p, snap, true); out.Pass || out.Reason != "short_reply_too_short" {
		t.Fatalf("过短应被拒，得到 %+v", out)
	}

	long := &llm.Reply{ReplyText: "这场节奏不快，我们可以慢慢看，不用着急下结论，先看着就好。", ReplyClass: "chat"}
	if out := Evaluate(long, p, snap, true); out.Pass || out.Reason != "short_reply_too_long" {
		t.Fatalf("过长应被拒，得到 %+v", out)
	}
}
