package commentary

import (
	"context"
	"strings"
	"testing"
	"time"
)

func ptr(v int) *int { return &v }

func goalFacts(side string) Facts {
	return Facts{
		Slot: "goal_event", Team: side, Player: "梅西", Minute: 12,
		ScoreHome: ptr(1), ScoreAway: ptr(0), SupportedSide: "home", EventKey: "g1",
	}
}

func TestFallbackJoyVsComfort(t *testing.T) {
	own := Fallback(goalFacts("home"), Angle("g1"))
	opp := Fallback(goalFacts("away"), Angle("g1"))
	if own == opp {
		t.Fatal("主队与客队进球必须有不同措辞")
	}
	if !strings.Contains(own, "太提气") && !strings.Contains(own, "享受") && !strings.Contains(own, "真漂亮") {
		t.Fatalf("主队进球应带喜悦: %q", own)
	}
	if !strings.Contains(opp, "别灰心") && !strings.Contains(opp, "稳住") && !strings.Contains(opp, "别放弃") {
		t.Fatalf("客队进球应带安慰: %q", opp)
	}
}

func TestFallbackVariesByEventKey(t *testing.T) {
	fa := goalFacts("home")
	fa.EventKey = "a"
	fb := goalFacts("home")
	fb.EventKey = "b"
	a := Fallback(fa, "")
	b := Fallback(fb, "")
	if a == b {
		t.Fatalf("不同事件键应换一种说法: %q", a)
	}
}

func TestFallbackNeutralWhenNoSide(t *testing.T) {
	f := goalFacts("home")
	f.SupportedSide = ""
	text := Fallback(f, "")
	if strings.Contains(text, "别灰心") {
		t.Fatalf("未选主队时不应安慰对方进球: %q", text)
	}
}

func TestModelGeneratorTimeout(t *testing.T) {
	gen := ModelGenerator{Call: func(ctx context.Context, system, user string, temp float64) (string, error) {
		time.Sleep(50 * time.Millisecond)
		<-ctx.Done()
		return "", ctx.Err()
	}}
	start := time.Now()
	_, err := gen.Generate(context.Background(), goalFacts("home"), "")
	if err == nil {
		t.Fatal("超时时应返回错误，交由调用方降级")
	}
	if time.Since(start) > 2*time.Second {
		t.Fatal("生成必须受超时约束")
	}
}

func TestModelGeneratorReturnsText(t *testing.T) {
	gen := ModelGenerator{Call: func(ctx context.Context, system, user string, temp float64) (string, error) {
		return "  “这球进得干脆，气氛起来了。”  ", nil
	}}
	text, err := gen.Generate(context.Background(), goalFacts("home"), "")
	if err != nil {
		t.Fatalf("应成功: %v", err)
	}
	if strings.ContainsAny(text, "“”\"") {
		t.Fatalf("应去掉引号: %q", text)
	}
}

// 终场结语由模型生成，但必须保留「终场哨响」前缀（客户端靠它识别终场）。
func TestSystemPromptRequiresFinalWhistlePrefix(t *testing.T) {
	if !strings.Contains(SystemPrompt, "终场哨响") {
		t.Fatal("提示词必须要求终场以「终场哨响」开头")
	}
	if !strings.Contains(SystemPrompt, "50–60") {
		t.Fatal("提示词应约定终场 50–60 字")
	}
}

func TestFallbackReplayStart(t *testing.T) {
	key := "replay:open:rp-1"
	text := Fallback(Facts{Slot: "replay_start", EventKey: key}, OpeningAngle(key))
	if text == "" {
		t.Fatal("开场白不能为空")
	}
	if n := len([]rune(text)); n < 8 || n > 24 {
		t.Fatalf("开场白应 8–24 字，实际 %d: %q", n, text)
	}
}
