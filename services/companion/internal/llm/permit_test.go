package llm

import (
	"encoding/json"
	"testing"

	"example.com/football-companion/services/companion/internal/plan"
)

// 模型只能组织语言：解析不得修改许可卡上的任何字段。
func TestParseDoesNotAlterPermit(t *testing.T) {
	p := plan.Build("ct-1", plan.KindRisk, "fact-v1", 3)
	before := p.Permit
	raw, err := json.Marshal(map[string]any{
		"reply_class":            "fact_query",
		"suggested_presentation": "text_only",
		"reply_text":             "这场我在，你可以随时停。",
		"fact_claims":            []any{},
		"contains_uncertainty":   false,
	})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if _, err := Parse(string(raw)); err != nil {
		t.Fatalf("Parse: %v", err)
	}
	if p.Permit.AllowedIntent != before.AllowedIntent ||
		p.Permit.Tone != before.Tone ||
		p.Permit.MustOfferExit != before.MustOfferExit ||
		p.Permit.MaxSentences != before.MaxSentences ||
		p.Permit.ExpiresAt != before.ExpiresAt ||
		len(p.Permit.ProhibitedPatterns) != len(before.ProhibitedPatterns) {
		t.Fatalf("解析改动了许可卡：%+v -> %+v", before, p.Permit)
	}
}

// 卡随计划一起进入提示词，模型看得到、改不了。
func TestUserPromptCarriesPermit(t *testing.T) {
	p := plan.Build("ct-1", plan.KindEmotion, "fact-v1", 3)
	out := userPrompt(Request{Plan: p, Text: "有点难受"})
	if !contains(out, p.Permit.AllowedIntent) {
		t.Fatalf("提示词缺少许可卡意图：%s", out)
	}
}

func contains(s, sub string) bool {
	return len(sub) > 0 && len(s) >= len(sub) && (func() bool {
		for i := 0; i+len(sub) <= len(s); i++ {
			if s[i:i+len(sub)] == sub {
				return true
			}
		}
		return false
	})()
}
