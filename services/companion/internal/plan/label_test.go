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
		{"other", true, "随便说点", KindChat},
		// 标签不可用：确定性降级
		{"", false, "好配合", KindSupport},
		{"", false, "对面开始追分了", KindSupport},
		{"", false, "好开心", KindSupport},
		{"", false, "现在比分多少", KindFactQuery},
		{"", false, "随便说点", KindChat},
		{"angry", false, "太强了", KindSupport},
		// 非法标签即使被传成可用，也回到确定性线索。
		{"angry", true, "太强了", KindSupport},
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

func TestDetectMood(t *testing.T) {
	cases := map[string]string{
		"好配合":          LabelCelebration,
		"这脚太漂亮了，我太激动了": LabelCelebration,
		"对面开始追分了":      LabelComfort,
		"好紧张，怕输":       LabelComfort,
		"谁被换下了":        LabelFactQuery,
		"今天穿哪件球衣好看":    LabelOther,
		"":             LabelOther,
	}
	for text, want := range cases {
		if got := DetectMood(text); got != want {
			t.Fatalf("%q: 期望 %s，得到 %s", text, want, got)
		}
	}
}
