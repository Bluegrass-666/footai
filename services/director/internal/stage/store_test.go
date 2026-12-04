package stage

import (
	"strings"
	"testing"
)

// 切换角色只允许写 app.stage_config：会话状态、控制版本与资料域都不在此处。
func TestSetSQLOnlyWritesStageConfig(t *testing.T) {
	if !strings.Contains(setStageConfigSQL, "app.stage_config") {
		t.Fatal("写入口必须指向 app.stage_config")
	}
	for _, forbidden := range []string{
		"app.watch_sessions",
		"control_version",
		"user_profile",
		"preference",
		"consent",
		"identity",
	} {
		if strings.Contains(setStageConfigSQL, forbidden) {
			t.Fatalf("角色写入不得触碰 %q", forbidden)
		}
	}
}

func TestResolveCharacter(t *testing.T) {
	cases := []struct {
		name   string
		stored string
		vis    Visibility
		want   string
	}{
		{"正常选中", DefaultCharacterID, Static, DefaultCharacterID},
		{"未知 id 回默认", "ghost", Static, DefaultCharacterID},
		{"未制作角色回默认", "heixiaosong", Compact, DefaultCharacterID},
		{"已进仓角色保留", "lixiaozhi", Compact, "lixiaozhi"},
		{"删除后不再读取", DefaultCharacterID, Closed, DefaultCharacterID},
	}
	for _, c := range cases {
		if got := resolveCharacter(c.stored, c.vis); got != c.want {
			t.Fatalf("%s: 期望 %q，得到 %q", c.name, c.want, got)
		}
	}
}
