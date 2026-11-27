// Package vocabulary 生成"本场术语表"。
//
// 术语表只做一件事：告诉识别模型本场可能出现的专有名词，让解码更倾向这些写法。
// 它不参与改写——不做文字层替换，也不许往用户没说的话里插入术语。
//
// 版本号由词条内容算出：同一场比赛 + 同一份配置得到同一版本，改了词条版本必变，
// 便于复测时对比"换词表前/后"。
package vocabulary

import (
	"crypto/sha256"
	"encoding/hex"
	"sort"
	"strings"
)

// footballTerms 是所有足球场景都可能出现的通用术语。
var footballTerms = []string{
	"越位", "边裁", "主裁", "举旗", "补时", "角球", "任意球", "点球",
	"红牌", "黄牌", "换人", "后腰", "前锋", "门将", "主教练", "加时赛", "回放",
}

// Build 生成本场术语表与版本号。teams 来自本场对阵，extras 来自配置。
func Build(teams []string, extras []string) ([]string, string) {
	seen := map[string]bool{}
	terms := make([]string, 0, len(footballTerms)+len(teams)+len(extras))

	add := func(items []string) {
		for _, raw := range items {
			term := strings.TrimSpace(raw)
			if term == "" || seen[term] {
				continue
			}
			seen[term] = true
			terms = append(terms, term)
		}
	}
	add(footballTerms)
	add(teams)
	add(extras)

	sort.Strings(terms)
	sum := sha256.Sum256([]byte(strings.Join(terms, "\n")))
	return terms, hex.EncodeToString(sum[:4])
}

// Version 只算版本号，用于校验与记录。
func Version(terms []string) string {
	sorted := append([]string(nil), terms...)
	sort.Strings(sorted)
	sum := sha256.Sum256([]byte(strings.Join(sorted, "\n")))
	return hex.EncodeToString(sum[:4])
}
