package main

import "testing"

// 许可类型与范围必须同类：表达许可里不能放观赛范围，反之亦然。
func TestScopeAllowed(t *testing.T) {
	cases := []struct {
		consentType string
		scope       string
		want        bool
	}{
		{"expression_preference", "info_density", true},
		{"expression_preference", "sound_mode", true},
		{"expression_preference", "low_motion_default", true},
		{"expression_preference", "quiet_default", true},
		{"expression_preference", "team_preference", false},
		{"match_preference", "team_preference", true},
		{"match_preference", "explains_terms", true},
		{"match_preference", "info_density", false},
		{"", "info_density", false},
		{"unknown", "info_density", false},
	}
	for _, tc := range cases {
		if got := scopeAllowed(tc.consentType, tc.scope); got != tc.want {
			t.Fatalf("scopeAllowed(%q, %q) = %v, want %v", tc.consentType, tc.scope, got, tc.want)
		}
	}
}

// 受支持的偏好类型必须覆盖两类许可的全部范围，否则"先许可再保存"走不通。
func TestAllowedPreferenceKindsCoverConsentScopes(t *testing.T) {
	for scope := range expressionScopes {
		if !allowedPreferenceKinds[scope] {
			t.Fatalf("表达许可范围 %q 不在允许的偏好类型里", scope)
		}
	}
	for scope := range matchScopes {
		if !allowedPreferenceKinds[scope] {
			t.Fatalf("观赛许可范围 %q 不在允许的偏好类型里", scope)
		}
	}
}

// 固定形状的偏好内容必须在写入前被拒绝，而不是落到库里变成 5xx。
func TestPreferenceValueValid(t *testing.T) {
	cases := []struct {
		kind string
		raw  string
		want bool
	}{
		{"explains_terms", `true`, true},
		{"explains_terms", `false`, true},
		{"explains_terms", `"yes"`, false},
		{"explains_terms", `{"on":true}`, false},
		{"team_preference", `{"team_id":"demo-team-a"}`, true},
		{"team_preference", `{"team_id":"  "}`, false},
		{"team_preference", `{"team_id":123}`, false},
		{"team_preference", `"demo-team-a"`, false},
		{"info_density", `{"level":"low"}`, true},
		{"quiet_default", `true`, true},
	}
	for _, tc := range cases {
		if got := preferenceValueValid(tc.kind, []byte(tc.raw)); got != tc.want {
			t.Fatalf("preferenceValueValid(%q, %s) = %v, want %v", tc.kind, tc.raw, got, tc.want)
		}
	}
}
