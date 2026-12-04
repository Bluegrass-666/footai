package plan

import "testing"

func TestMapLabel(t *testing.T) {
	cases := []struct {
		label     string
		available bool
		text      string
		want      Kind
	}{
		{"celebration", true, "好配合", KindSupport},
		{"comfort", true, "对面开始追分了", KindSupport},
		{"fact_query", true, "刚才那张牌是不是红牌", KindFactQuery},
		{"other", true, "随便说点", KindSupport},
		// 标签不可用：确定性降级
		{"", false, "好配合", KindSupport},
		{"", false, "对面开始追分了", KindSupport},
		{"", false, "现在比分多少", KindFactQuery},
		{"angry", false, "太强了", KindSupport},
	}
	for _, c := range cases {
		if got := MapLabel(c.label, c.available, c.text); got != c.want {
			t.Fatalf("%q available=%v: 期望 %s，得到 %s", c.text, c.available, c.want, got)
		}
	}
	if ValidLabel("angry") {
		t.Fatal("angry 不是合法标签")
	}
	for _, l := range []string{LabelCelebration, LabelComfort, LabelFactQuery, LabelOther} {
		if !ValidLabel(l) {
			t.Fatalf("%s 应为合法标签", l)
		}
	}
}
