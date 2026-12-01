package relationship

import (
	"encoding/json"
	"reflect"
	"testing"
	"time"
)

func ptr(t time.Time) *time.Time { return &t }

func TestDerive(t *testing.T) {
	now := time.Date(2026, 11, 28, 20, 0, 0, 0, time.UTC)
	future := ptr(now.Add(24 * time.Hour))

	cases := []struct {
		name       string
		cards      []Card
		wantState  string
		wantCaps   []string
		wantReview []string
	}{
		{
			name:       "无许可",
			cards:      nil,
			wantState:  StateInitial,
			wantCaps:   []string{},
			wantReview: []string{},
		},
		{
			name: "仅表达许可",
			cards: []Card{
				{Type: TypeExpression, Scope: "info_density", Active: true, ExpiresAt: future},
			},
			wantState:  StateCalibrated,
			wantCaps:   []string{"info_density"},
			wantReview: []string{},
		},
		{
			name: "表达加观赛",
			cards: []Card{
				{Type: TypeExpression, Scope: "info_density", Active: true, ExpiresAt: future},
				{Type: TypeMatch, Scope: "team_preference", Active: true, ExpiresAt: future},
			},
			wantState:  StateSharedWatching,
			wantCaps:   []string{"info_density", "team_preference"},
			wantReview: []string{},
		},
		{
			name: "观赛卡已撤回退回已校准",
			cards: []Card{
				{Type: TypeExpression, Scope: "info_density", Active: true, ExpiresAt: future},
				{Type: TypeMatch, Scope: "team_preference", Active: false, ExpiresAt: future},
			},
			wantState:  StateCalibrated,
			wantCaps:   []string{"info_density"},
			wantReview: []string{},
		},
		{
			name: "未选择到期的卡标记需复核",
			cards: []Card{
				{Type: TypeExpression, Scope: "sound_mode", Active: true},
			},
			wantState:  StateCalibrated,
			wantCaps:   []string{"sound_mode"},
			wantReview: []string{"sound_mode"},
		},
		{
			name: "未知类型不进入能力集",
			cards: []Card{
				{Type: "legacy", Scope: "whatever", Active: true},
			},
			wantState:  StateInitial,
			wantCaps:   []string{},
			wantReview: []string{},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := Derive(tc.cards, now)
			if got.State != tc.wantState {
				t.Fatalf("state = %q, want %q", got.State, tc.wantState)
			}
			if !reflect.DeepEqual(got.Capabilities, tc.wantCaps) {
				t.Fatalf("capabilities = %v, want %v", got.Capabilities, tc.wantCaps)
			}
			if !reflect.DeepEqual(got.NeedsReview, tc.wantReview) {
				t.Fatalf("needs_review = %v, want %v", got.NeedsReview, tc.wantReview)
			}
		})
	}
}

// 状态集合只有三个值：任何输入都不得产出第四个状态或分数字段。
func TestDeriveProducesOnlyThreeStates(t *testing.T) {
	now := time.Now()
	inputs := [][]Card{
		nil,
		{{Type: TypeExpression, Scope: "a", Active: true}},
		{{Type: TypeMatch, Scope: "b", Active: true}},
		{{Type: TypeMatch, Scope: "b", Active: false}},
	}
	allowed := map[string]bool{StateInitial: true, StateCalibrated: true, StateSharedWatching: true}
	for _, cards := range inputs {
		if s := Derive(cards, now).State; !allowed[s] {
			t.Fatalf("unexpected state %q", s)
		}
	}
}

// 响应字段必须是白名单：没有 id、没有历史、没有任何分数字段。
func TestResultJSONKeysAreWhitelisted(t *testing.T) {
	raw, err := json.Marshal(Derive(nil, time.Now()))
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	want := map[string]bool{
		"state": true, "active_capabilities": true, "needs_review": true, "evaluated_at": true,
	}
	if len(decoded) != len(want) {
		t.Fatalf("字段数 %d，期望 %d：%v", len(decoded), len(want), decoded)
	}
	for k := range decoded {
		if !want[k] {
			t.Fatalf("响应里出现了白名单外的字段 %q", k)
		}
	}
	for _, banned := range []string{"level", "score", "intimacy", "relationship_state_id", "history"} {
		if _, ok := decoded[banned]; ok {
			t.Fatalf("响应里出现了禁止字段 %q", banned)
		}
	}
}
