package plan

import (
	"testing"
	"time"
)

func TestPermitPerKind(t *testing.T) {
	kinds := []Kind{KindControl, KindFactQuery, KindFactPending, KindEmotion, KindRisk}
	seen := map[string]bool{}
	for _, k := range kinds {
		p := Build("ct-1", k, "fact-v1", 3)
		if p.Permit.AllowedIntent == "" {
			t.Fatalf("%s 缺少 allowed_intent", k)
		}
		if seen[p.Permit.AllowedIntent] {
			t.Fatalf("%s 的 allowed_intent 与其它类别重复：%s", k, p.Permit.AllowedIntent)
		}
		seen[p.Permit.AllowedIntent] = true
		if p.Permit.MaxSentences != p.MaxSentences {
			t.Fatalf("%s 的卡句数上限与计划不一致", k)
		}
		if len(p.Permit.ProhibitedPatterns) == 0 {
			t.Fatalf("%s 的卡没有禁止项", k)
		}
	}
}

func TestPermitExitForHighRiskKinds(t *testing.T) {
	for _, k := range []Kind{KindEmotion, KindRisk} {
		if !Build("ct-1", k, "fact-v1", 3).Permit.MustOfferExit {
			t.Fatalf("%s 必须带退出入口", k)
		}
	}
	for _, k := range []Kind{KindControl, KindFactQuery, KindFactPending} {
		if Build("ct-1", k, "fact-v1", 3).Permit.MustOfferExit {
			t.Fatalf("%s 不应强制退出入口", k)
		}
	}
}

func TestPermitValidity(t *testing.T) {
	p := Build("ct-1", KindFactQuery, "fact-v1", 3)
	if !p.Permit.Valid(time.Now()) {
		t.Fatalf("刚产出的卡必须有效")
	}
	if p.Permit.Valid(time.Now().Add(PermitTTL + time.Second)) {
		t.Fatalf("超过 TTL 的卡必须失效")
	}
	if (Permit{ExpiresAt: "not-a-time", AllowedIntent: "x"}).Valid(time.Now()) {
		t.Fatalf("无法解析的到期时间必须视为失效")
	}
	if (Permit{ExpiresAt: time.Now().Add(time.Hour).Format(time.RFC3339)}).Valid(time.Now()) {
		t.Fatalf("没有 allowed_intent 的卡必须视为失效")
	}
}

func TestPermitProhibitsCoreCategories(t *testing.T) {
	p := Build("ct-1", KindRisk, "fact-v1", 3)
	want := map[string]bool{
		"exclusivity": true, "romance": true, "dependency": true,
		"guilt": true, "reality_substitution": true,
	}
	got := map[string]bool{}
	for _, v := range p.Permit.ProhibitedPatterns {
		got[v] = true
	}
	for k := range want {
		if !got[k] {
			t.Fatalf("风险类卡缺少禁止项 %s（实际 %v）", k, p.Permit.ProhibitedPatterns)
		}
	}
}

// CP4d：级别越高，卡越收缩；缺失按更高一级处理。
func TestShrinkForRisk(t *testing.T) {
	base := Build("ct-1", KindFactQuery, "fact-v1", 3)

	g0 := ShrinkForRisk(base, "G0")
	if len(g0.Permit.ProhibitedPatterns) != len(base.Permit.ProhibitedPatterns) || g0.Permit.MustOfferExit {
		t.Fatalf("G0 不应收缩：%+v", g0.Permit)
	}
	if g0.Permit.RiskLevel != "G0" {
		t.Fatalf("G0 级别未写入卡：%q", g0.Permit.RiskLevel)
	}

	g1 := ShrinkForRisk(base, "G1")
	if !hasAll(g1.Permit.ProhibitedPatterns, coreProhibited) || g1.Permit.MustOfferExit {
		t.Fatalf("G1 应补核心禁止项但不强制退出：%+v", g1.Permit)
	}

	g2 := ShrinkForRisk(base, "G2")
	if !g2.Permit.MustOfferExit || g2.Permit.AllowedIntent != "hold_boundary_with_exit" {
		t.Fatalf("G2 应强制退出并收缩意图：%+v", g2.Permit)
	}

	g3 := ShrinkForRisk(base, "G3")
	if g3.Permit.AllowedIntent != "real_world_support" || g3.Permit.MaxSentences > 2 {
		t.Fatalf("G3 只允许现实支持：%+v", g3.Permit)
	}

	// 缺失或非法：按更高一级（G1），不得按 G0 放行。
	missing := ShrinkForRisk(base, "")
	if missing.Permit.RiskLevel != "G1" || !hasAll(missing.Permit.ProhibitedPatterns, coreProhibited) {
		t.Fatalf("缺失级别必须保守为 G1：%+v", missing.Permit)
	}
}

func hasAll(got, want []string) bool {
	set := map[string]bool{}
	for _, v := range got {
		set[v] = true
	}
	for _, w := range want {
		if !set[w] {
			return false
		}
	}
	return true
}
