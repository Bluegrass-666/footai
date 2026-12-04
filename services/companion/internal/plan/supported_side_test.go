package plan

import "testing"

func TestBuildProhibitsPredictionAndDerision(t *testing.T) {
	p := Build("t1", KindFactQuery, "v1", 1)
	want := map[string]bool{"outcome_prediction": false, "opponent_derision": false}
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
}
