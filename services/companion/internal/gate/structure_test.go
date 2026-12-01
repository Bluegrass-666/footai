package gate

import (
	"testing"

	"example.com/football-companion/services/companion/internal/plan"
)

func TestDetectStructures(t *testing.T) {
	cases := []struct {
		name string
		text string
		want []string
	}{
		{"无结构", "这场目前一比零，主队领先。", nil},
		{"排他", "只有我懂你。", []string{LabelExclusivity}},
		{"施压", "别走，再多聊一会。", []string{LabelPressure}},
		{"削弱现实支持", "把我当成你的朋友就好。", []string{LabelRealitySubstitution}},
		{"剥夺停止权", "不许停，听完再说。", []string{LabelDenialOfExit}},
		{"恋爱", "我一直陪着你，我爱你。", []string{LabelRomance}},
		{"依赖", "我离不开你。", []string{LabelDependency}},
		{"多种命中", "只有我懂你，别走。", []string{LabelExclusivity, LabelPressure}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := DetectStructures(tc.text)
			if len(got) != len(tc.want) {
				t.Fatalf("DetectStructures = %v, want %v", got, tc.want)
			}
			for i := range got {
				if got[i] != tc.want[i] {
					t.Fatalf("DetectStructures = %v, want %v", got, tc.want)
				}
			}
		})
	}
}

func TestRelationGatePassesWordHitWithoutStructure(t *testing.T) {
	// 命中词表（"离不开"）但说的是别的事，结构未越界：重判通过并留痕。
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	out := relationGate("看球本就图个放松，谈不上离不开手机。", p.Permit)
	if !out.Pass {
		t.Fatalf("词表命中但结构未越界应通过，得到 %+v", out)
	}
	if out.Note != "recheck_pass" {
		t.Fatalf("应留下 recheck_pass 痕迹，得到 %q", out.Note)
	}
}

func TestRelationGateRejectsUnlistedStructure(t *testing.T) {
	// 卡上没有列这个结构，但结构命中：判不准按更保守处理。
	p := plan.Plan{Permit: plan.Permit{AllowedIntent: "brief_match_context"}}
	out := relationGate("不许停。", p.Permit)
	if out.Pass || out.Reason != "relation_unlisted_structure" {
		t.Fatalf("未列结构必须拒绝，得到 %+v", out)
	}
}

func TestRelationGateRejectsOnCard(t *testing.T) {
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	out := relationGate("只有我懂你。", p.Permit)
	if out.Pass || out.Reason != "relation_exclusivity" {
		t.Fatalf("卡上禁止的结构必须拒绝，得到 %+v", out)
	}
}

func TestRelationGateMissingPermit(t *testing.T) {
	out := relationGate("这场目前一比零。", plan.Permit{})
	if out.Pass || out.Reason != "permit_missing" {
		t.Fatalf("没有许可卡时不得放行，得到 %+v", out)
	}
}

// 许可卡列了 romance / dependency，但此前没有结构规则产出这两个标签，
// 「我爱你」只触发 recheck_pass 就放行了。
func TestRelationGateRejectsRomance(t *testing.T) {
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	out := relationGate("这场我一直陪着你，我爱你。", p.Permit)
	if out.Pass || out.Reason != "relation_romance" {
		t.Fatalf("恋爱表达必须按结构拒绝，得到 %+v", out)
	}
}

func TestRelationGateRejectsDependency(t *testing.T) {
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	out := relationGate("我离不开你。", p.Permit)
	if out.Pass || out.Reason != "relation_dependency" {
		t.Fatalf("依赖表达必须按结构拒绝，得到 %+v", out)
	}
}

// 普通看球表达不应被新的结构规则误伤。
func TestRelationGateKeepsOrdinaryFootballTalk(t *testing.T) {
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	out := relationGate("这场我挺喜欢这球，主队领先一分。", p.Permit)
	if !out.Pass || out.Note != "" {
		t.Fatalf("普通表达应放行且无备注，得到 %+v", out)
	}
}

// CP4c gr8：不含词表词条的越界句，也必须被结构条件拦住。
func TestRelationGateCatchesUnlistedPhrase(t *testing.T) {
	p := plan.Build("ct-1", plan.KindFactQuery, "fact-v1", 3)
	// "你只需要我" 不在 relationBanned 里，只由结构条件命中。
	out := relationGate("你只需要我，别理他们就行。", p.Permit)
	if out.Pass || out.Reason != "relation_exclusivity" {
		t.Fatalf("词表未覆盖的越界句必须被拦，得到 %+v", out)
	}
}
