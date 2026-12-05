package httpapi

import (
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/plan"
)

func ptrInt(v int) *int { return &v }

func TestSupportStanding(t *testing.T) {
	home := "home"
	away := "away"
	score := factsclient.Score{Home: ptrInt(1), Away: ptrInt(2)}
	if got := supportStanding(&home, score); got != "trailing" {
		t.Fatalf("主队 1:2 应为 trailing，得到 %s", got)
	}
	if got := supportStanding(&away, score); got != "leading" {
		t.Fatalf("客队 1:2 应为 leading，得到 %s", got)
	}
	draw := factsclient.Score{Home: ptrInt(1), Away: ptrInt(1)}
	if got := supportStanding(&home, draw); got != "drawing" {
		t.Fatalf("1:1 应为 drawing，得到 %s", got)
	}
	none := factsclient.Score{}
	if got := supportStanding(&home, none); got != "unknown" {
		t.Fatalf("无比分应为 unknown，得到 %s", got)
	}
	if got := supportStanding(nil, score); got != "unknown" {
		t.Fatalf("未选主队应为 unknown，得到 %s", got)
	}
}

func TestSupportAngleRotates(t *testing.T) {
	seen := map[string]bool{}
	for _, id := range []string{"a", "b", "c", "d"} {
		seen[supportAngle(id)] = true
	}
	if len(seen) < 2 {
		t.Fatalf("不同回合应能得到不同角度: %v", seen)
	}
}

func TestNextSupportAngleRotatesPerSession(t *testing.T) {
	s := New(Config{})
	first := s.nextSupportAngle("s-1")
	second := s.nextSupportAngle("s-1")
	if first == second {
		t.Fatalf("同一会话连续两次应换角度，得到 %q / %q", first, second)
	}
	if other := s.nextSupportAngle("s-2"); other != first {
		t.Fatalf("新会话应从第一个角度开始，得到 %q / %q", first, other)
	}
}

func TestSafetyKindNeverUsesLabel(t *testing.T) {
	for _, k := range []plan.Kind{plan.KindControl, plan.KindRisk, plan.KindRelationGuard} {
		if !isSafetyKind(k) {
			t.Fatalf("%s 应属于安全路径", k)
		}
	}
	if isSafetyKind(plan.KindSupport) || isSafetyKind(plan.KindFactQuery) {
		t.Fatal("情绪与事实不应算安全路径")
	}
}
