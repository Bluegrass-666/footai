package gate

import (
	"strings"
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
)

func TestSupportGate(t *testing.T) {
	p := plan.Build("t1", plan.KindSupport, "v1", 1)
	snap := factsclient.Snapshot{SnapshotVersion: "v1"}

	okReply := llm.Reply{ReplyText: "我在，还有时间，我们一起等机会。"}
	if out := Evaluate(&okReply, p, snap, true); !out.Pass {
		t.Fatalf("正常安慰应通过: %+v", out)
	}

	longReply := llm.Reply{ReplyText: strings.Repeat("好", 30)}
	if out := Evaluate(&longReply, p, snap, true); out.Pass || out.State != "degraded" {
		t.Fatalf("超长应降级: %+v", out)
	}

	scoreReply := llm.Reply{ReplyText: "现在是2:1，还有时间。"}
	if out := Evaluate(&scoreReply, p, snap, true); out.Pass || out.State != "degraded" {
		t.Fatalf("引用比分应降级: %+v", out)
	}
}
