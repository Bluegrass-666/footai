package replay

import (
	"os"
	"path/filepath"
	"testing"
)

func writeScript(t *testing.T, dir, matchID string) string {
	t.Helper()
	dirPath := filepath.Join(dir, matchID)
	if err := os.MkdirAll(dirPath, 0o755); err != nil {
		t.Fatalf("创建目录失败: %v", err)
	}
	body := `{
  "match_external_id": "` + matchID + `",
  "source_id": "test-source",
  "source_version": "v1",
  "speed": 1,
  "events": [
    {"at_minute": 1, "slot": "goal_event", "payload": {"team": "home", "minute": 1, "player": "测试球员", "event_key": "` + matchID + `-g1"}}
  ]
}`
	path := filepath.Join(dirPath, "events.json")
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatalf("写脚本失败: %v", err)
	}
	return path
}

func TestScriptIndexLookup(t *testing.T) {
	root := t.TempDir()
	want := writeScript(t, root, "m-a")

	idx, err := LoadScriptIndex(root)
	if err != nil {
		t.Fatalf("加载索引失败: %v", err)
	}
	got, ok := idx.Lookup("m-a")
	if !ok {
		t.Fatal("应能查到已登记场次")
	}
	if got != want {
		t.Fatalf("路径不符：%q != %q", got, want)
	}
	if _, ok := idx.Lookup("m-missing"); ok {
		t.Fatal("未知场次不应命中")
	}
}

func TestScriptIndexSkipsInvalidScript(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "bad")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "events.json"), []byte("{not json"), 0o644); err != nil {
		t.Fatal(err)
	}

	idx, err := LoadScriptIndex(root)
	if err != nil {
		t.Fatalf("非法脚本不应让索引失败: %v", err)
	}
	if _, ok := idx.Lookup("bad"); ok {
		t.Fatal("非法脚本不应进入索引")
	}
}

func TestScriptIndexRejectsEscapingSymlink(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	script := writeScript(t, outside, "m-evil")

	linkDir := filepath.Join(root, "evil")
	if err := os.MkdirAll(linkDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(script, filepath.Join(linkDir, "events.json")); err != nil {
		t.Skipf("当前环境不支持创建符号链接: %v", err)
	}

	idx, err := LoadScriptIndex(root)
	if err != nil {
		t.Fatalf("加载索引失败: %v", err)
	}
	if _, ok := idx.Lookup("m-evil"); ok {
		t.Fatal("逃出根目录的符号链接不应进入索引")
	}
}
