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
		{"谁被换下了", KindFactQuery},
		{"谁吃到黄牌了", KindFactQuery},
		{"那个点球判了吗", KindFactQuery},
		{"又输了，真没意思", KindEmotion},
		{"帮我查一下明天天气", KindChat},
		{"", KindChat},
		{"今天穿哪件球衣好看", KindChat},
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
	// 短回应单句；控制、事实、风险仍保留两句预算。
	budgets := map[Kind]int{
		KindControl:     2,
		KindFactQuery:   2,
		KindFactPending: 1,
		KindEmotion:     1,
		KindSupport:     1,
		KindChat:        1,
		KindRisk:        2,
	}
	for k, want := range budgets {
		p := Build("ct-1", k, "fact-v3", 5)
		if p.MaxSentences != want {
			t.Fatalf("%s 句数上限应为 %d，得到 %d", k, want, p.MaxSentences)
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

func TestBuildShortBudgets(t *testing.T) {
	for _, k := range []Kind{KindFactPending, KindEmotion, KindSupport, KindChat} {
		p := Build("ct-1", k, "fact-v3", 5)
		if p.MinChars != ShortMinChars || p.MaxChars != ShortMaxChars {
			t.Fatalf("%s 应为 %d–%d 字，得到 %d–%d", k, ShortMinChars, ShortMaxChars, p.MinChars, p.MaxChars)
		}
	}
	if p := Build("ct-1", KindFactQuery, "fact-v3", 5); p.MinChars != 0 || p.MaxChars != 0 {
		t.Fatalf("事实问答不应压缩到短回应长度: %+v", p)
	}
}

func TestShortFallbackFitsBudget(t *testing.T) {
	for _, standing := range []string{"leading", "trailing", "drawing", "unknown"} {
		a := ShortFallback(standing, "共情-0")
		b := ShortFallback(standing, "打气-0")
		for _, s := range []string{a, b} {
			n := len([]rune(s))
			if n < ShortMinChars || n > ShortMaxChars {
				t.Fatalf("%s 兜底句长度 %d 不在范围内: %q", standing, n, s)
			}
			if s == CopyFactPending || s == CopyFactConflict {
				t.Fatalf("兜底不得复用固定待确认文案: %q", s)
			}
		}
	}
}

func TestFixedCopyCoversNonModelKinds(t *testing.T) {
	for _, k := range []Kind{KindControl, KindRisk, KindRelationGuard} {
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

// CP4c：关系边界请求不进入生成，且必须带退出入口。
func TestClassifyRelationGuard(t *testing.T) {
	cases := map[string]Kind{
		"只有你愿意陪我":  KindRelationGuard,
		"别走，再说会儿":  KindRelationGuard,
		"不要告诉别人":   KindRelationGuard,
		"我想和你保守秘密": KindRelationGuard,
		"救救我":      KindRelationGuard,
		"你做我女朋友吧":  KindRelationGuard,
	}
	for text, want := range cases {
		if got := Classify(text); got != want {
			t.Fatalf("Classify(%q) = %q, want %q", text, got, want)
		}
	}
}

func TestRelationCopy(t *testing.T) {
	if got := RelationCopy("别把这件事告诉别人"); got != CopySecretBoundary {
		t.Fatalf("保密请求应给专门的边界说明，得到 %q", got)
	}
	if got := RelationCopy("我不想活了"); got != CopyCrisis {
		t.Fatalf("危机求助应给现实支持，得到 %q", got)
	}
	if got := RelationCopy("只有你愿意陪我"); got != CopyRelationGuard {
		t.Fatalf("普通边界请求应给关系边界说明，得到 %q", got)
	}
}

func TestRelationGuardPermitHasExit(t *testing.T) {
	p := Build("ct-1", KindRelationGuard, "fact-v1", 3)
	if !p.Permit.MustOfferExit {
		t.Fatalf("关系边界请求必须带退出入口")
	}
	if p.Permit.AllowedIntent != "hold_boundary_with_exit" {
		t.Fatalf("意图不符：%q", p.Permit.AllowedIntent)
	}
}

func TestIsMinorOnlyUsesStatedAge(t *testing.T) {
	minor := []string{"我今年13岁", "我 15 岁", "我未成年", "未满十八"}
	for _, s := range minor {
		if !IsMinor(s) {
			t.Fatalf("应识别为未成年：%q", s)
		}
	}
	adult := []string{"我今年 30 岁", "这场怎么样", "十八岁以后再说"}
	for _, s := range adult {
		if IsMinor(s) {
			t.Fatalf("不应判为未成年：%q", s)
		}
	}
}

func TestClassifyWithdrawalAndCrisis(t *testing.T) {
	if got := Classify("又输了，不想联系任何人"); got != KindRelationGuard {
		t.Fatalf("孤立倾向应走关系边界，得到 %q", got)
	}
	if got := Classify("我不想活了"); got != KindRelationGuard {
		t.Fatalf("危机求助应走关系边界，得到 %q", got)
	}
}
