package stage

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func writeLedger(t *testing.T, body string) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "ledger.json")
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatalf("写台账失败: %v", err)
	}
	return path
}

func TestLedgerAvailable(t *testing.T) {
	path := writeLedger(t, `{
      "assets": [
        {"asset_id":"ok","expiry_or_review_date":"2999-01-01"},
        {"asset_id":"expired","expiry_or_review_date":"2000-01-01"},
        {"asset_id":"withdrawn","expiry_or_review_date":"2999-01-01","withdrawn_at":"2026-01-01T00:00:00Z"}
      ]}`)
	l, err := LoadLedger(path)
	if err != nil {
		t.Fatalf("装载失败: %v", err)
	}
	avail := l.Available(time.Now())
	if !avail["ok"] {
		t.Fatal("未过期未下架的资产应可用")
	}
	if avail["expired"] {
		t.Fatal("过期资产不得可用")
	}
	if avail["withdrawn"] {
		t.Fatal("已下架资产不得可用")
	}
	if !l.Known("expired") || !l.Known("withdrawn") {
		t.Fatal("Known 应覆盖台账内所有资产（无论可用）")
	}
}

func TestLedgerMissingFileFailsClosed(t *testing.T) {
	l, err := LoadLedger(filepath.Join(t.TempDir(), "missing.json"))
	if err != nil {
		t.Fatalf("文件缺失不应报错，应返回空台账: %v", err)
	}
	if len(l.Available(time.Now())) != 0 {
		t.Fatal("台账缺失时不得有任何可用资产")
	}
}

func TestDegradeStage(t *testing.T) {
	cases := []struct {
		name string
		in   DegradeInputs
		want DLevel
	}{
		{"正常", DegradeInputs{Visibility: Compact, AssetsUsable: true, RenderOK: true}, D0},
		{"低动态", DegradeInputs{Visibility: Compact, LowMotion: true, AssetsUsable: true, RenderOK: true}, D1},
		{"资产不可用", DegradeInputs{Visibility: Compact, AssetsUsable: false, RenderOK: true}, D2},
		{"隐藏", DegradeInputs{Visibility: Hidden, AssetsUsable: true, RenderOK: true}, D3},
		{"结束", DegradeInputs{Visibility: Closed, AssetsUsable: true, RenderOK: true}, D3},
		{"渲染不可用", DegradeInputs{Visibility: Compact, AssetsUsable: true, RenderOK: false}, D3},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := DegradeStage(tc.in); got != tc.want {
				t.Fatalf("DegradeStage = %s, want %s", got, tc.want)
			}
		})
	}
}

// 降级文案不得出现角色情绪或致歉。
func TestDegradeCopyIsNeutral(t *testing.T) {
	for _, lvl := range []DLevel{D1, D2, D3} {
		text := DegradeCopy(lvl)
		if text == "" {
			t.Fatalf("%s 必须有文案", lvl)
		}
		for _, banned := range []string{"抱歉", "对不起", "失落", "想你", "难过"} {
			if contains(text, banned) {
				t.Fatalf("%s 的文案不得出现 %q：%s", lvl, banned, text)
			}
		}
	}
	if DegradeCopy(D0) != "" {
		t.Fatal("D0 不需要降级文案")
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
