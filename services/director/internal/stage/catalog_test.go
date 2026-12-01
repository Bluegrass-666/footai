package stage

import (
	"os"
	"strings"
	"testing"
)

func TestValidateCatalog(t *testing.T) {
	if err := Validate(Catalog); err != nil {
		t.Fatalf("内置目录不合法: %v", err)
	}
	bad := []Action{{ID: "x", Intensity: "L2", Asset: "a", Fallback: "b"}}
	if err := Validate(bad); err == nil {
		t.Fatalf("L2 应被拒绝")
	}
	dup := []Action{
		{ID: "x", Intensity: IntensityL0, Asset: "a", Fallback: "b"},
		{ID: "x", Intensity: IntensityL0, Asset: "a", Fallback: "b"},
	}
	if err := Validate(dup); err == nil {
		t.Fatalf("重复标识应被拒绝")
	}
}

func TestLookup(t *testing.T) {
	if Lookup("nod_ack", nil) == nil {
		t.Fatalf("目录里的动作应可查到")
	}
	if Lookup("nonexistent", nil) != nil {
		t.Fatalf("目录外动作必须返回 nil")
	}
	// 资产不可用时该动作不可用。
	if Lookup("nod_ack", map[string]bool{"placeholder_static": true}) != nil {
		t.Fatalf("引用的资产不可用时动作必须不可用")
	}
}

// 目录文档与代码必须一致：改一份而不同步另一份时这里会失败。
func TestCatalogMatchesContractDoc(t *testing.T) {
	raw, err := os.ReadFile("../../../../packages/contracts/stage/actions.md")
	if err != nil {
		t.Fatalf("读取动作目录文档失败: %v", err)
	}
	rows := map[string][]string{}
	for _, line := range strings.Split(string(raw), "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(strings.Trim(line, "|"), "|")
		for i := range cells {
			cells[i] = strings.Trim(strings.TrimSpace(cells[i]), "`")
		}
		if len(cells) < 8 || cells[0] == "动作标识" || strings.HasPrefix(cells[0], "---") {
			continue
		}
		rows[cells[0]] = cells
	}

	if len(rows) != len(Catalog) {
		t.Fatalf("文档有 %d 条动作，代码有 %d 条", len(rows), len(Catalog))
	}
	for _, a := range Catalog {
		cells, ok := rows[a.ID]
		if !ok {
			t.Fatalf("文档缺少动作 %s", a.ID)
		}
		if cells[1] != string(a.Intensity) {
			t.Fatalf("动作 %s 强度不一致：文档 %s / 代码 %s", a.ID, cells[1], a.Intensity)
		}
		if cells[6] != a.Asset {
			t.Fatalf("动作 %s 资产不一致：文档 %s / 代码 %s", a.ID, cells[6], a.Asset)
		}
		if cells[7] != a.Fallback {
			t.Fatalf("动作 %s 回退不一致：文档 %s / 代码 %s", a.ID, cells[7], a.Fallback)
		}
	}
}
