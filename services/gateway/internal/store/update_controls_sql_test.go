package store

import (
	"strings"
	"testing"
)

// 控制写入只允许改 watch_sessions 的控制列，且 supported_side 必须支持三态。
func TestUpdateControlsSQLScope(t *testing.T) {
	if !strings.Contains(updateControlsSQL, "update app.watch_sessions") {
		t.Fatal("写入口必须指向 app.watch_sessions")
	}
	for _, forbidden := range []string{"delete ", "insert into", "matches", "user_profile", "preferences"} {
		if strings.Contains(updateControlsSQL, forbidden) {
			t.Fatalf("控制写入不得触碰 %q", forbidden)
		}
	}
	if !strings.Contains(updateControlsSQL, "supported_side") {
		t.Fatal("控制写入必须包含 supported_side")
	}
	if !strings.Contains(updateControlsSQL, "'none'") ||
		!strings.Contains(updateControlsSQL, "then null") {
		t.Fatal("supported_side 必须支持 none 清除")
	}
	if !strings.Contains(updateControlsSQL, "control_version = control_version + 1") {
		t.Fatal("控制写入必须推进版本")
	}
}
