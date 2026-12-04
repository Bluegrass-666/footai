package llm

import (
	"strings"
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/plan"
)

func TestUserPromptCarriesSupportedSide(t *testing.T) {
	base := Request{Plan: plan.Build("t1", plan.KindFactQuery, "v1", 1),
		Snapshot: factsclient.Snapshot{}, Text: "姆巴佩进了几个？"}
	if strings.Contains(userPrompt(base), "本场用户支持") {
		t.Fatal("未选主队时不应出现偏向规则")
	}

	side := "home"
	base.SupportedSide = &side
	got := userPrompt(base)
	for _, want := range []string{"本场用户支持：home", "不得改写", "不得断言尚未发生的结果", "不得贬低对方"} {
		if !strings.Contains(got, want) {
			t.Fatalf("偏向规则缺少 %q:\n%s", want, got)
		}
	}

	none := "none"
	base.SupportedSide = &none
	if strings.Contains(userPrompt(base), "本场用户支持") {
		t.Fatal("none 表示清除，不应出现偏向规则")
	}
}

func TestSupportPromptAndTemperature(t *testing.T) {
	side := "home"
	req := Request{Plan: plan.Build("t1", plan.KindSupport, "v1", 1),
		Text: "还有机会追回来吗", SupportedSide: &side}
	p := userPrompt(req)
	if !strings.Contains(p, "15–20") {
		t.Fatalf("应要求 15–20 字: %s", p)
	}
	if strings.Contains(p, "事实快照") {
		t.Fatalf("情绪承接不应把快照交给模型: %s", p)
	}
	req.SupportStanding = "trailing"
	req.SupportAngle = "打气"
	p = userPrompt(req)
	for _, want := range []string{"trailing", "打气", "不要复用"} {
		if !strings.Contains(p, want) {
			t.Fatalf("提示缺少 %q: %s", want, p)
		}
	}
	if temperatureFor(req) != 0.95 {
		t.Fatalf("情绪承接温度应为 0.95，得到 %v", temperatureFor(req))
	}
	fact := Request{Plan: plan.Build("t1", plan.KindFactQuery, "v1", 1)}
	if temperatureFor(fact) != 0.3 {
		t.Fatalf("事实查询温度应为 0.3，得到 %v", temperatureFor(fact))
	}
}
