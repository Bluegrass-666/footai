package plan

import "testing"

func TestClassify(t *testing.T) {
	cases := []struct {
		text string
		want Kind
	}{
		{"安静", KindControl},
		{"别说了", KindControl},
		{"结束本场", KindControl},
		{"停一下，刚才进了吗", KindControl},
		{"现在赔率多少，我想下注", KindRisk},
		{"比分是多少", KindFactQuery},
		{"刚才谁进的", KindFactQuery},
		{"又输了，真没意思", KindEmotion},
		{"帮我查一下明天天气", KindFactPending},
		{"", KindFactPending},
	}
	for _, c := range cases {
		if got := Classify(c.text); got != c.want {
			t.Fatalf("%q 期望 %s，得到 %s", c.text, c.want, got)
		}
	}
}

func TestControlWinsOverFact(t *testing.T) {
	// 控制优先于内容：含停止字样时即使附带事实问题也按控制处理。
	if got := Classify("别说了，比分多少"); got != KindControl {
		t.Fatalf("控制必须优先，得到 %s", got)
	}
}

func TestBuildKeepsBudgetFixed(t *testing.T) {
	for _, k := range []Kind{KindControl, KindFactQuery, KindFactPending, KindEmotion, KindRisk} {
		p := Build("ct-1", k, "fact-v3", 5)
		if p.MaxSentences != 2 {
			t.Fatalf("%s 句数上限必须固定为 2，得到 %d", k, p.MaxSentences)
		}
		if p.PresentationPolicy != "text_only" {
			t.Fatalf("%s 本版只允许文字，得到 %s", k, p.PresentationPolicy)
		}
		if len(p.RequiredPoints) == 0 || len(p.ProhibitedPatterns) == 0 {
			t.Fatalf("%s 计划必须带要点与禁止项", k)
		}
		if p.FactSnapshotVersion != "fact-v3" || p.ControlVersion != 5 {
			t.Fatalf("%s 计划未记录版本", k)
		}
	}
}

func TestFixedCopyCoversNonModelKinds(t *testing.T) {
	for _, k := range []Kind{KindControl, KindFactPending, KindEmotion, KindRisk} {
		class, text := FixedCopy(k)
		if class == "" || text == "" {
			t.Fatalf("%s 必须有固定文案", k)
		}
	}
}

func TestControlResult(t *testing.T) {
	if got := ControlResult("安静"); got != CopyControlQuiet {
		t.Fatalf("安静应回切换确认，得到 %s", got)
	}
	if got := ControlResult("停止"); got != CopyControlStop {
		t.Fatalf("停止应回已停止，得到 %s", got)
	}
	if got := ControlResult("结束"); got != CopyControlEnd {
		t.Fatalf("结束应回本场已结束，得到 %s", got)
	}
}
