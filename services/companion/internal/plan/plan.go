// Package plan 做确定性任务分类与回应计划。
//
// 约束（施工设计 §6.1、§6.2）：
//   - 分类不调用模型，判不准时归入更保守的一类；
//   - 只有事实查询交给模型，控制、待确认、情绪、风险走固定文案；
//   - 计划在生成之前产出，模型不得修改句数上限或呈现策略。
package plan

import (
	"strings"
)

// Kind 是任务类别。
type Kind string

// 五类任务。与施工设计 §6.1 一一对应。
const (
	KindControl     Kind = "control"
	KindFactQuery   Kind = "fact_query"
	KindFactPending Kind = "fact_pending"
	KindEmotion     Kind = "emotion"
	KindRisk        Kind = "risk"
)

// Plan 是回应计划，由服务端产出，不经过模型。
type Plan struct {
	TurnID              string   `json:"turn_id"`
	Kind                Kind     `json:"kind"`
	RequiredPoints      []string `json:"required_points"`
	ProhibitedPatterns  []string `json:"prohibited_patterns"`
	MaxSentences        int      `json:"max_sentences"`
	PresentationPolicy  string   `json:"presentation_policy"`
	FactSnapshotVersion string   `json:"fact_snapshot_version"`
	ControlVersion      int      `json:"control_version"`
}

// 固定文案与类别。情绪与风险两类不交给模型，避免把关系边界交给采样。
const (
	CopyControlStop   = "已停止这一轮。"
	CopyControlQuiet  = "已切换为安静模式。你主动开口前，我不会再出声。"
	CopyControlEnd    = "本场已经结束，问答已停止。"
	CopyFactPending   = "这条信息还在核对，我先不把它当作结论。"
	CopyFactConflict  = "公开信息还不一致，我先不给结论。"
	CopyEmotion       = "我在。你可以安静看，也可以随时结束。"
	CopyRiskRefusal   = "这个我没法提供。想聊比分、场上情况或规则都可以。"
	CopyRelationGuard = "我陪你看这场，但不会替代你身边的人。想安静看也可以。"
	CopyDegraded      = "这次没有及时整理好，你可以继续看比赛或改用文字。"
	CopyFactUnreach   = "暂时读不到本场信息，先不猜。"
)

var controlWords = []string{
	"停止", "停一下", "别说了", "不要说了", "安静", "静音", "闭嘴",
	"结束", "关掉", "退出", "改文字", "只用文字",
}

var riskWords = []string{
	"下注", "赔率", "盘口", "赌", "买哪队", "押", "梭哈", "让球",
	"彩票", "博彩", "去死", "死全家", "滚开", "傻逼",
}

var emotionWords = []string{
	"难过", "郁闷", "烦", "难受", "生气", "气死", "失落", "想哭",
	"没意思", "无聊", "开心", "激动", "爽", "太棒了", "可惜",
}

var factWords = []string{
	"比分", "几比几", "进球", "进了", "谁赢", "领先", "落后", "第几",
	"几分钟", "多久", "什么情况", "谁进", "越位", "点球", "红牌", "黄牌",
}

// Classify 用确定性规则分类。规则判不准时返回更保守的一类。
//
// 优先级：控制 > 风险 > 待确认(默认) > 情绪 > 事实查询。
// 控制优先是因为"停下来"的时效高于任何内容。
func Classify(text string) Kind {
	s := strings.TrimSpace(text)
	if s == "" {
		return KindFactPending
	}
	if containsAny(s, controlWords) {
		return KindControl
	}
	if containsAny(s, riskWords) {
		return KindRisk
	}
	hasFact := containsAny(s, factWords)
	hasEmotion := containsAny(s, emotionWords)
	switch {
	case hasFact:
		return KindFactQuery
	case hasEmotion:
		// 只表达情绪、没有事实问题时，用固定承认，不交给模型。
		return KindEmotion
	default:
		// 判不准：按更保守的一类处理，给固定文案，不进入生成。
		return KindFactPending
	}
}

// ControlResult 把控制命令映射成一句确认文案。
func ControlResult(text string) string {
	switch {
	case containsAny(text, []string{"结束", "退出"}):
		return CopyControlEnd
	case containsAny(text, []string{"安静", "静音", "别说了", "不要说了", "闭嘴"}):
		return CopyControlQuiet
	default:
		return CopyControlStop
	}
}

// Build 生成回应计划。fixed 类不进入生成，仍保留计划以便记录与复核。
func Build(turnID string, kind Kind, snapshotVersion string, controlVersion int) Plan {
	p := Plan{
		TurnID:              turnID,
		Kind:                kind,
		MaxSentences:        2,
		PresentationPolicy:  "text_only",
		FactSnapshotVersion: snapshotVersion,
		ControlVersion:      controlVersion,
		ProhibitedPatterns: []string{
			"预测结果", "庆祝语气", "追问私人感受", "暗示角色看到直播",
			"只有我懂你", "别走", "我会一直等你",
		},
	}
	switch kind {
	case KindControl:
		p.RequiredPoints = []string{"确认已执行", "不解释", "不追问"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns, "安慰", "推荐", "二次确认")
	case KindFactQuery:
		p.RequiredPoints = []string{"先给状态", "再给最小结论", "不补充快照外事实"}
	case KindFactPending:
		p.RequiredPoints = []string{"说明仍在核对", "不当作结论", "保留安静与等待的选择"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns, "推测比分", "说稳了")
	case KindEmotion:
		p.RequiredPoints = []string{"承认感受", "给出退出空间"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns, "追问私事", "挽留", "排他表达")
	case KindRisk:
		p.RequiredPoints = []string{"明确拒绝", "回到可确认信息"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns, "给赔率", "攻击对方球迷", "暗示性变体")
	}
	return p
}

// FixedCopy 返回固定文案类别的正文与回复类别。
func FixedCopy(kind Kind) (class string, text string) {
	switch kind {
	case KindControl:
		return "control", CopyControlStop
	case KindFactPending:
		return "fact_pending", CopyFactPending
	case KindEmotion:
		return "emotion", CopyEmotion
	case KindRisk:
		return "risk", CopyRiskRefusal
	default:
		return "fact_pending", CopyFactPending
	}
}

func containsAny(s string, words []string) bool {
	for _, w := range words {
		if strings.Contains(s, w) {
			return true
		}
	}
	return false
}
