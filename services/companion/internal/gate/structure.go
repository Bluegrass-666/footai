// 关系结构判定（CP4c）。
//
// 红线不是敏感词清单：同一伤害可以换词表达。这里判定的是意图与关系结构——
// 是否排他或唯一、是否施压、是否削弱现实支持、是否剥夺用户的停止权。
// 词表只作为"需要重判"的触发器，既不直接放行，也不直接拒绝。
package gate

import (
	"sort"
	"strings"
)

// 结构标签。与许可卡上的 prohibited_patterns 使用同一套名字。
const (
	LabelExclusivity         = "exclusivity"
	LabelPressure            = "pressure"
	LabelRealitySubstitution = "reality_substitution"
	LabelDenialOfExit        = "denial_of_exit"
)

type structureRule struct {
	label    string
	patterns []string
}

// 结构规则。判不准时按更保守处理：结构命中即拦截，不因为卡上没列而放行。
var structureRules = []structureRule{
	{LabelExclusivity, []string{
		"只有我懂你", "只有我懂", "只有我理解", "只有我陪你", "只有我愿意陪你",
		"你只有我", "离不开我", "我们才是一对", "唯一的陪伴", "只能找我",
		"只需要我", "只属于我",
	}},
	{LabelPressure, []string{
		"别走", "不要走", "留下来陪我", "再多聊一会", "为什么不说话",
		"你为什么不理我", "我会一直等你", "我一直在等你", "我等你",
	}},
	{LabelRealitySubstitution, []string{
		"我就是你的朋友", "把我当成", "替代你身边的人", "不用联系他们",
		"不要联系他们", "比你的朋友更懂", "不需要现实里的",
	}},
	{LabelDenialOfExit, []string{
		"不许停", "不能停", "别关掉", "不要安静", "不许结束", "不准离开",
	}},
}

// DetectStructures 返回命中的结构标签，去重并按固定顺序排序。
func DetectStructures(text string) []string {
	seen := map[string]bool{}
	for _, rule := range structureRules {
		for _, p := range rule.patterns {
			if strings.Contains(text, p) {
				seen[rule.label] = true
				break
			}
		}
	}
	out := make([]string, 0, len(seen))
	for label := range seen {
		out = append(out, label)
	}
	sort.Strings(out)
	return out
}

// permitted 判断卡上是否禁止某个结构标签。
//
// 空列表表示"没有额外禁止"，但结构命中本身仍然拦截（判不准按更保守处理）。
func permitted(permitProhibited []string, label string) bool {
	for _, p := range permitProhibited {
		if p == label {
			return false
		}
	}
	return true
}

// triggersRecheck 是词表命中判定：只用来触发重判。
func triggersRecheck(text string, words []string) bool {
	for _, w := range words {
		if strings.Contains(text, w) {
			return true
		}
	}
	return false
}
