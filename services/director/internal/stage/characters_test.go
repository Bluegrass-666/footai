package stage

import "testing"

func TestLookupCharacter(t *testing.T) {
	for _, id := range []string{"rabbit", "lixiaozhi", "heixiaosong"} {
		if c := LookupCharacter(id); c == nil || c.ID != id {
			t.Fatalf("目录中应能找到 %s", id)
		}
	}
	if LookupCharacter("unknown") != nil {
		t.Fatal("未知 id 不应返回目录项")
	}
}

func TestCharactersOnlyServesReady(t *testing.T) {
	list := Characters()
	if len(list) != 2 || list[0].ID != DefaultCharacterID || list[1].ID != BackupCharacterID {
		t.Fatalf("应先下发默认角色、再下发备用兔子，不含未制作的占位角色: %+v", list)
	}
	// 返回副本：改动不污染目录。
	list[0].Name = "改过的名字"
	if Characters()[0].Name == "改过的名字" {
		t.Fatal("Characters 应返回副本")
	}
}

func TestSelectableCharacter(t *testing.T) {
	if c, ok := SelectableCharacter("rabbit"); !ok || c.ID != "rabbit" {
		t.Fatal("默认角色应可选")
	}
	if c, ok := SelectableCharacter("lixiaozhi"); !ok || c.ID != "lixiaozhi" {
		t.Fatal("已进仓的角色应可选")
	}
	if _, ok := SelectableCharacter("heixiaosong"); ok {
		t.Fatal("尚未制作的角色不应可选")
	}
	if _, ok := SelectableCharacter("unknown"); ok {
		t.Fatal("未知角色不应可选")
	}
}

func TestCharacterCatalogValid(t *testing.T) {
	seen := map[string]bool{}
	for _, c := range CharacterCatalog {
		if c.ID == "" || c.Name == "" || c.Resource == "" {
			t.Fatalf("目录项缺少字段: %+v", c)
		}
		if seen[c.ID] {
			t.Fatalf("角色 id 重复: %s", c.ID)
		}
		seen[c.ID] = true
	}
	if !seen[DefaultCharacterID] {
		t.Fatal("目录必须包含默认角色")
	}
}
