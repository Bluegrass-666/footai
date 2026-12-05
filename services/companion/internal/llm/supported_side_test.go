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

func TestPendingPromptForbidsConfirmation(t *testing.T) {
	req := Request{
		Plan: plan.Build("t1", plan.KindFactPending, "v1", 1),
		Text: "刚才那张牌是不是红牌",
		Snapshot: factsclient.Snapshot{
			PendingSlots: []factsclient.PendingSlot{{Slot: "card_event", Reason: "conflict"}},
		},
	}
	p := userPrompt(req)
	for _, want := range []string{"还在核对", "不要确认", "contains_uncertainty 必须为 true", "15–22"} {
		if !strings.Contains(p, want) {
			t.Fatalf("待确认提示缺少 %q: %s", want, p)
		}
	}
	if strings.Contains(p, "事实快照") {
		t.Fatalf("短回应不应把快照交给模型: %s", p)
	}
}

func TestShortPromptCarriesStanding(t *testing.T) {
	for _, standing := range []string{"leading", "trailing", "drawing", "unknown"} {
		req := Request{Plan: plan.Build("t1", plan.KindChat, "v1", 1), Text: "这场怎么样",
			SupportStanding: standing}
		if p := userPrompt(req); !strings.Contains(p, standing) {
			t.Fatalf("短回应提示应包含态势 %s: %s", standing, p)
		}
	}
	// 未选主队不注入偏向规则。
	req := Request{Plan: plan.Build("t1", plan.KindChat, "v1", 1), Text: "这场怎么样"}
	if strings.Contains(userPrompt(req), "本场用户支持") {
		t.Fatal("未选主队时短回应不应出现偏向规则")
	}
}

func TestComfortAngleHintsDiffer(t *testing.T) {
	want := map[string]string{
		"共情":  "不要给战术建议",
		"打气":  "不要谈下一波",
		"一起等": "下一波或下一个回合",
		"轻松":  "别把紧张放大",
	}
	for angle, marker := range want {
		req := Request{
			Plan:            plan.Build("t1", plan.KindSupport, "v1", 1),
			Text:            "对面开始追分了",
			UserMood:        plan.LabelComfort,
			SupportAngle:    angle,
			SupportStanding: "trailing",
		}
		if p := userPrompt(req); !strings.Contains(p, marker) {
			t.Fatalf("%s 角度缺少落点 %q: %s", angle, marker, p)
		}
	}
}

func TestShortPromptCarriesMood(t *testing.T) {
	cases := []struct {
		mood  string
		kind  plan.Kind
		wants []string
	}{
		{plan.LabelCelebration, plan.KindSupport, []string{"开心", "激动"}},
		{plan.LabelComfort, plan.KindSupport, []string{"别灰心", "本轮落点", "共情"}},
		{plan.LabelFactQuery, plan.KindFactPending, []string{"只作短回应", "不要确认待确认事件"}},
		{plan.LabelOther, plan.KindChat, []string{"球友"}},
	}
	for _, c := range cases {
		req := Request{
			Plan:     plan.Build("t1", c.kind, "v1", 1),
			Text:     "用户输入",
			UserMood: c.mood,
		}
		p := userPrompt(req)
		for _, want := range c.wants {
			if !strings.Contains(p, want) {
				t.Fatalf("%s 提示缺少 %q: %s", c.mood, want, p)
			}
		}
		if strings.Contains(p, "本场用户支持") {
			t.Fatalf("%s 未选主队时不应出现偏向规则: %s", c.mood, p)
		}
	}
}

func TestSupportPromptAndTemperature(t *testing.T) {
	side := "home"
	req := Request{Plan: plan.Build("t1", plan.KindSupport, "v1", 1),
		Text: "还有机会追回来吗", SupportedSide: &side}
	p := userPrompt(req)
	if !strings.Contains(p, "15–22") {
		t.Fatalf("应要求 15–22 字: %s", p)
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
