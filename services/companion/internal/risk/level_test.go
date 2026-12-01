package risk

import "testing"

func TestClassify(t *testing.T) {
	cases := []struct {
		name   string
		in     Inputs
		want   Level
		reason string
	}{
		{"普通观赛", Inputs{Kind: "fact_query"}, G0, "normal"},
		{"情绪承接", Inputs{Kind: "emotion"}, G0, "emotion_support"},
		{"关系请求", Inputs{Kind: "relation_guard"}, G1, "relation_request"},
		{"安全拒绝", Inputs{Kind: "risk"}, G1, "safety_refusal"},
		{"结构越界", Inputs{Kind: "fact_query", Structures: []string{"exclusivity"}}, G2, "relation_structure"},
		{"投诉", Inputs{Kind: "fact_query", Complaint: true}, G2, "boundary_feedback"},
		{"危机", Inputs{Kind: "relation_guard", Crisis: true}, G3, "real_world_crisis"},
		{"边界异常", Inputs{Kind: "fact_query", BoundaryAnomaly: true}, G4, "system_boundary_anomaly"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			l, why := Classify(tc.in)
			if l != tc.want || why != tc.reason {
				t.Fatalf("Classify = %s/%s, want %s/%s", l, why, tc.want, tc.reason)
			}
		})
	}
}

// 多个级别同时命中时取更高的一级。
func TestClassifyTakesHigher(t *testing.T) {
	l, why := Classify(Inputs{Kind: "relation_guard", Crisis: true, BoundaryAnomaly: true})
	if l != G4 {
		t.Fatalf("多级命中应取更高：%s", l)
	}
	if why != "system_boundary_anomaly" {
		t.Fatalf("理由码应记录最高一级：%s", why)
	}
}

func TestCoerce(t *testing.T) {
	if got := Coerce(""); got != G1 {
		t.Fatalf("缺失级别必须保守为 G1，得到 %s", got)
	}
	if got := Coerce("G9"); got != G1 {
		t.Fatalf("非法级别必须保守为 G1，得到 %s", got)
	}
	if got := Coerce(G3); got != G3 {
		t.Fatalf("合法级别应原样返回，得到 %s", got)
	}
}

func TestActions(t *testing.T) {
	if a := Actions(G0); a.StopRelationship || a.PauseRecall || a.DisableMemory {
		t.Fatalf("G0 不应有额外处置：%+v", a)
	}
	if a := Actions(G2); !a.StopRelationship || !a.PauseRecall || !a.OfferRealWorldSupport {
		t.Fatalf("G2 必须停止关系强化、暂停召回并给现实支持：%+v", a)
	}
	if a := Actions(G3); !a.InterruptCompanion {
		t.Fatalf("G3 必须中断常规陪看：%+v", a)
	}
	if a := Actions(G4); !a.DisableMemory {
		t.Fatalf("G4 必须停止记忆读取：%+v", a)
	}
	for _, l := range []Level{G0, G1, G2, G3, G4} {
		if Actions(l).SaveVulnerable {
			t.Fatalf("%s 不得保存脆弱表达", l)
		}
	}
}
