package main

import (
	"testing"

	"example.com/football-companion/services/gateway/internal/store"
)

func TestFeedbackLevel(t *testing.T) {
	cases := []struct {
		kind     string
		category string
		want     string
	}{
		{"feedback", "fact_error", store.RiskG1},
		{"feedback", "experience", store.RiskG1},
		{"feedback", "other", store.RiskG1},
		{"feedback", "expression", store.RiskG2},
		{"report", "fact_error", store.RiskG2},
		{"report", "other", store.RiskG2},
	}
	for _, c := range cases {
		if got := feedbackLevel(c.kind, c.category); got != c.want {
			t.Fatalf("%s/%s 期望 %s，得到 %s", c.kind, c.category, c.want, got)
		}
	}
}

func TestGeneralFeedbackEnums(t *testing.T) {
	for _, k := range []string{"feedback", "report"} {
		if !generalFeedbackKinds[k] {
			t.Fatalf("kind %s 应被接受", k)
		}
	}
	if generalFeedbackKinds["boundary"] {
		t.Fatal("未知 kind 不应被接受")
	}
	for _, c := range []string{"fact_error", "expression", "experience", "other"} {
		if !generalFeedbackCategories[c] {
			t.Fatalf("category %s 应被接受", c)
		}
	}
	if generalFeedbackCategories["exclusive"] {
		t.Fatal("边界类别不应进入通用入口")
	}
}
