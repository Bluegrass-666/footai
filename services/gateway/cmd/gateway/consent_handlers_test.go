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
