package operator

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func validRosterJSON() string {
	return fmt.Sprintf(`{
	  "operators": [
	    {
	      "operator_id": "op-demo-01",
	      "roles": ["match_lead", "fact_editor"],
	      "match_scope": ["demo-match-001"],
	      "valid_until": "2030-12-31T23:59:59Z",
	      "token_sha256": %q
	    },
	    {
	      "operator_id": "op-demo-02",
	      "roles": ["publish_reviewer"],
	      "match_scope": ["demo-match-001"],
	      "valid_until": "2030-12-31T23:59:59Z",
	      "token_sha256": %q
	    }
	  ]
	}`, HashToken("demo-token-1"), HashToken("demo-token-2"))
}

func TestLoadFileEmptyMeansDisabled(t *testing.T) {
	r, err := LoadFile("")
	if err != nil {
		t.Fatalf("空路径应表示未配置，得到错误: %v", err)
	}
	if r.Enabled() {
		t.Fatal("空路径不应启用运营模式")
	}
	if _, ok := r.Authenticate("anything"); ok {
		t.Fatal("未配置名册时不应认证任何 token")
	}
}

func TestParseValid(t *testing.T) {
	r, err := Parse([]byte(validRosterJSON()))
	if err != nil {
		t.Fatalf("合法名册解析失败: %v", err)
	}
	if !r.Enabled() {
		t.Fatal("合法名册应启用运营模式")
	}

	op, ok := r.Authenticate("demo-token-1")
	if !ok {
		t.Fatal("正确 token 应通过认证")
	}
	if op.ID() != "op-demo-01" {
		t.Fatalf("认证到错误操作者: %s", op.ID())
	}
	if !op.HasRole(RoleMatchLead) || !op.HasRole(RoleFactEditor) {
		t.Fatal("角色应包含 match_lead 与 fact_editor")
	}
	if op.HasRole(RolePublishReviewer) {
		t.Fatal("不应具备未授予的 publish_reviewer 角色")
	}
	if !op.InScope("demo-match-001") {
		t.Fatal("授权场次应在范围内")
	}
	if op.InScope("demo-match-999") {
		t.Fatal("未授权场次不应在范围内")
	}
}

func TestAuthenticateRejects(t *testing.T) {
	r, err := Parse([]byte(validRosterJSON()))
	if err != nil {
		t.Fatalf("合法名册解析失败: %v", err)
	}
	for _, token := range []string{"", "wrong-token", "demo-token-1 "} {
		if _, ok := r.Authenticate(token); ok {
			t.Fatalf("token %q 不应通过认证", token)
		}
	}
}

func TestActiveWindow(t *testing.T) {
	r, err := Parse([]byte(validRosterJSON()))
	if err != nil {
		t.Fatalf("合法名册解析失败: %v", err)
	}
	op, ok := r.Authenticate("demo-token-1")
	if !ok {
		t.Fatal("token 应通过认证")
	}
	if !op.Active(time.Date(2026, 11, 30, 0, 0, 0, 0, time.UTC)) {
		t.Fatal("有效期内应视为有效")
	}
	if op.Active(time.Date(2031, 1, 1, 0, 0, 0, 0, time.UTC)) {
		t.Fatal("超过 valid_until 后不应有效")
	}
}

func TestParseInvalid(t *testing.T) {
	hash := HashToken("demo-token-1")
	cases := []struct {
		name string
		body string
	}{
		{"坏 JSON", `{`},
		{"空名册", `{"operators": []}`},
		{"缺 operator_id", fmt.Sprintf(`{"operators":[{"roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, hash)},
		{"未知角色", fmt.Sprintf(`{"operators":[{"operator_id":"a","roles":["admin"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, hash)},
		{"没有角色", fmt.Sprintf(`{"operators":[{"operator_id":"a","roles":[],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, hash)},
		{"没有场次范围", fmt.Sprintf(`{"operators":[{"operator_id":"a","roles":["fact_editor"],"match_scope":[],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, hash)},
		{"时间格式错", fmt.Sprintf(`{"operators":[{"operator_id":"a","roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01","token_sha256":%q}]}`, hash)},
		{"哈希长度错", `{"operators":[{"operator_id":"a","roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":"abcd"}]}`},
		{"哈希非十六进制", fmt.Sprintf(`{"operators":[{"operator_id":"a","roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, strings.Repeat("z", 64))},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := Parse([]byte(tc.body)); err == nil {
				t.Fatal("应拒绝非法名册")
			}
		})
	}
}

func TestParseRejectsDuplicates(t *testing.T) {
	hash := HashToken("demo-token-1")
	dupID := fmt.Sprintf(`{"operators":[
	  {"operator_id":"a","roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q},
	  {"operator_id":"a","roles":["publish_reviewer"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}
	]}`, hash, HashToken("other"))
	if _, err := Parse([]byte(dupID)); err == nil {
		t.Fatal("重复 operator_id 应被拒绝")
	}

	dupToken := fmt.Sprintf(`{"operators":[
	  {"operator_id":"a","roles":["fact_editor"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q},
	  {"operator_id":"b","roles":["publish_reviewer"],"match_scope":["m"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}
	]}`, hash, hash)
	if _, err := Parse([]byte(dupToken)); err == nil {
		t.Fatal("重复 token 哈希应被拒绝")
	}
}

func TestGlobalScope(t *testing.T) {
	roster := fmt.Sprintf(`{"operators":[{"operator_id":"op-safety","roles":["safety_observer"],"match_scope":["*"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, HashToken("safety-token"))
	r, err := Parse([]byte(roster))
	if err != nil {
		t.Fatalf("全局名册解析失败: %v", err)
	}
	op, ok := r.Authenticate("safety-token")
	if !ok {
		t.Fatal("token 应通过认证")
	}
	if !op.HasRole(RoleSafetyObserver) {
		t.Fatal("应具备 safety_observer")
	}
	if !op.Global() {
		t.Fatal("* 应视为全局授权")
	}
	if !op.InScope("any-match") {
		t.Fatal("全局授权应在任意场次内")
	}
}

func TestSafetyRoleWithoutGlobal(t *testing.T) {
	roster := fmt.Sprintf(`{"operators":[{"operator_id":"op-safety","roles":["safety_observer"],"match_scope":["m-1"],"valid_until":"2030-01-01T00:00:00Z","token_sha256":%q}]}`, HashToken("safety-token"))
	r, err := Parse([]byte(roster))
	if err != nil {
		t.Fatalf("名册解析失败: %v", err)
	}
	op, _ := r.Authenticate("safety-token")
	if op.Global() {
		t.Fatal("单场授权不应视为全局")
	}
	if op.InScope("m-2") {
		t.Fatal("单场授权不应覆盖其他场次")
	}
}
