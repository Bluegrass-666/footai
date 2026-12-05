package plan

import "testing"

func TestClassifyWithSupportedSide(t *testing.T) {
	cases := []struct {
		text      string
		supported bool
		want      Kind
	}{
		{"还有机会追回来吗", true, KindSupport},
		{"还有机会追回来吗", false, KindChat},
		{"现在落后怎么办", true, KindSupport},
		{"这球太帅了", true, KindSupport},
		{"刚才那张牌是不是红牌", true, KindFactQuery},
		{"结束", true, KindControl},
	}
	for _, c := range cases {
		if got := ClassifyWith(c.text, c.supported); got != c.want {
			t.Fatalf("%q supported=%v: 期望 %s，得到 %s", c.text, c.supported, c.want, got)
		}
	}
}

func TestBuildSupportPlan(t *testing.T) {
	p := Build("t1", KindSupport, "v1", 1)
	if p.MaxSentences != 1 {
		t.Fatalf("情绪承接应为单句，得到 %d", p.MaxSentences)
	}
	want := map[string]bool{"承诺结果": false, "引用未确认比分": false}
	for _, v := range p.ProhibitedPatterns {
		if _, ok := want[v]; ok {
			want[v] = true
		}
	}
	for k, seen := range want {
		if !seen {
			t.Fatalf("禁止项缺少 %s: %v", k, p.ProhibitedPatterns)
		}
	}
	if p.MinChars != ShortMinChars || p.MaxChars != ShortMaxChars {
		t.Fatalf("短回应长度应为 %d–%d，得到 %d–%d", ShortMinChars, ShortMaxChars, p.MinChars, p.MaxChars)
	}
	if p.Permit.AllowedIntent != "brief_support_no_facts" {
		t.Fatalf("许可卡意图不对: %s", p.Permit.AllowedIntent)
	}
}
