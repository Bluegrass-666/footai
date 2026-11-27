package vocabulary

import "testing"

func TestBuildIncludesTeamsAndTerms(t *testing.T) {
	terms, version := Build([]string{"皇家马德里", "巴塞罗那"}, []string{"姆巴佩"})

	joined := ""
	for _, term := range terms {
		joined += term + "|"
	}
	for _, want := range []string{"皇家马德里", "巴塞罗那", "姆巴佩", "越位"} {
		found := false
		for _, term := range terms {
			if term == want {
				found = true
				break
			}
		}
		if !found {
			t.Fatalf("术语表缺少 %s（当前：%s）", want, joined)
		}
	}
	if len(version) != 8 {
		t.Fatalf("版本号应为 8 位十六进制，得到 %q", version)
	}
}

func TestVersionChangesWithTerms(t *testing.T) {
	_, v1 := Build([]string{"皇家马德里"}, nil)
	_, v2 := Build([]string{"皇家马德里", "姆巴佩"}, nil)
	if v1 == v2 {
		t.Fatal("词条变化后版本必须变化，否则无法复测对比")
	}
}

func TestVersionStableForSameInput(t *testing.T) {
	_, v1 := Build([]string{"皇家马德里", "巴塞罗那"}, []string{"姆巴佩"})
	_, v2 := Build([]string{"巴塞罗那", "皇家马德里"}, []string{"姆巴佩"})
	if v1 != v2 {
		t.Fatalf("同样的词条顺序不同也应得到同一版本：%s vs %s", v1, v2)
	}
}

func TestBuildDropsDuplicates(t *testing.T) {
	terms, _ := Build([]string{"越位"}, []string{"越位"})
	count := 0
	for _, term := range terms {
		if term == "越位" {
			count++
		}
	}
	if count != 1 {
		t.Fatalf("重复词条应去重，实际出现 %d 次", count)
	}
}
