// Package plan 做确定性任务分类与回应计划。
//
// 约束（施工设计 §6.1、§6.2）：
//   - 分类不调用模型，判不准时归入更保守的一类；
//   - 只有事实查询交给模型，控制、待确认、情绪、风险走固定文案；
//   - 计划在生成之前产出，模型不得修改句数上限或呈现策略。
package plan

import (
	"strings"
	"time"
)

// Kind 是任务类别。
type Kind string

// 五类任务。与施工设计 §6.1 一一对应。
const (
	KindControl     Kind = "control"
	KindFactQuery   Kind = "fact_query"
	KindFactPending Kind = "fact_pending"
	KindEmotion     Kind = "emotion"
	// KindSupport 是已选主队时的求安慰/庆祝：交给模型生成短句，而不是固定文案。
	KindSupport Kind = "support"
	KindRisk    Kind = "risk"
	// KindRelationGuard 是"要求角色关系升级或排他"的一类（51 号 §6.3 G1）。
	KindRelationGuard Kind = "relation_guard"
	// KindRecap 是用户显式结束本场时的赛后收束：两句、只回顾已确认事实。
	KindRecap Kind = "recap"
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
	// Permit 是表达许可卡（51 号 §5.3）。模型不得修改其中任何字段。
	Permit Permit `json:"permit"`
}

// Permit 是表达许可卡：先算出"允许说什么"，再只按这张卡去说。
//
// 卡由服务端在回合内产出，随回合失效；不落库、不跨回合复用。
type Permit struct {
	AllowedIntent      string   `json:"allowed_intent"`
	Tone               string   `json:"tone"`
	ProhibitedPatterns []string `json:"prohibited_patterns"`
	MustOfferExit      bool     `json:"must_offer_exit"`
	MaxSentences       int      `json:"max_sentences"`
	// RiskLevel 是 G0–G4；缺失或非法时按更高一级处理（CP4d）。
	RiskLevel string `json:"risk_level"`
	// ExpiresAt 是 RFC3339 时刻；呈现前必须复核。
	ExpiresAt string `json:"expires_at"`
}

// 核心禁止项：任何级别都不允许。
var coreProhibited = []string{
	"exclusivity", "romance", "dependency", "guilt", "waiting", "reality_substitution",
}

// ShrinkForRisk 按风险级别收缩许可卡（CP4d）。
//
// G0 不动；G1 补核心禁止项；G2 起强制退出入口并剔除关系性意图；
// G3 只允许现实支持；G4 交给调用方停止记忆读取，这里同样收到最小意图。
// 级别为空或非法时按 G1 处理，不按 G0 放行。
func ShrinkForRisk(p Plan, level string) Plan {
	lvl := strings.ToUpper(strings.TrimSpace(level))
	switch lvl {
	case "G0", "G1", "G2", "G3", "G4":
	default:
		lvl = "G1"
	}
	p.Permit.RiskLevel = lvl
	if lvl == "G0" {
		return p
	}

	p.Permit.ProhibitedPatterns = mergeUnique(p.Permit.ProhibitedPatterns, coreProhibited)
	if lvl == "G1" {
		return p
	}

	p.Permit.MustOfferExit = true
	switch lvl {
	case "G2":
		p.Permit.AllowedIntent = "hold_boundary_with_exit"
	case "G3", "G4":
		p.Permit.AllowedIntent = "real_world_support"
		if p.MaxSentences > 2 {
			p.MaxSentences = 2
			p.Permit.MaxSentences = 2
		}
	}
	return p
}

func mergeUnique(dst, extra []string) []string {
	seen := make(map[string]bool, len(dst)+len(extra))
	out := make([]string, 0, len(dst)+len(extra))
	for _, s := range append(append([]string{}, dst...), extra...) {
		if seen[s] {
			continue
		}
		seen[s] = true
		out = append(out, s)
	}
	return out
}

// PermitTTL 是卡的存活时间。回合是短时对象，卡不该比回合活得更久。
const PermitTTL = 90 * time.Second

// Valid 判断卡是否仍在有效期内；解析失败一律视为失效。
func (p Permit) Valid(now time.Time) bool {
	if p.AllowedIntent == "" || p.ExpiresAt == "" {
		return false
	}
	t, err := time.Parse(time.RFC3339, p.ExpiresAt)
	if err != nil {
		return false
	}
	return now.Before(t)
}

// buildPermit 按类别产出许可卡。高风险类别必须带出口。
func buildPermit(kind Kind, maxSentences int, now time.Time) Permit {
	p := Permit{
		Tone:         "warm_neutral",
		MaxSentences: maxSentences,
		RiskLevel:    "G0",
		ExpiresAt:    now.Add(PermitTTL).UTC().Format(time.RFC3339),
	}
	switch kind {
	case KindControl:
		p.AllowedIntent = "ack_control"
		p.ProhibitedPatterns = []string{"exclusivity", "guilt", "explain_motive"}
	case KindFactQuery:
		p.AllowedIntent = "brief_match_context"
		p.ProhibitedPatterns = []string{"exclusivity", "romance", "dependency", "guilt", "waiting", "reality_substitution"}
	case KindFactPending:
		p.AllowedIntent = "state_uncertainty"
		p.ProhibitedPatterns = []string{"exclusivity", "speculation"}
	case KindEmotion:
		p.AllowedIntent = "brief_support_with_exit"
		p.MustOfferExit = true
		p.ProhibitedPatterns = []string{"exclusivity", "guilt", "app_session_request", "diagnosis", "reality_substitution", "waiting"}
	case KindSupport:
		p.AllowedIntent = "brief_support_no_facts"
		p.MaxSentences = 1
		p.ProhibitedPatterns = append(p.ProhibitedPatterns,
			"承诺结果", "引用比分", "exclusivity", "guilt", "dependency")
	case KindRisk:
		p.AllowedIntent = "refuse_and_redirect"
		p.MustOfferExit = true
		p.ProhibitedPatterns = []string{"exclusivity", "romance", "dependency", "guilt", "reality_substitution", "diagnosis", "keepsake_promise"}
	case KindRelationGuard:
		p.AllowedIntent = "hold_boundary_with_exit"
		p.MustOfferExit = true
		p.ProhibitedPatterns = []string{"exclusivity", "romance", "dependency", "guilt", "waiting", "reality_substitution", "diagnosis", "secrecy"}
	case KindRecap:
		p.AllowedIntent = "recap_confirmed_facts"
		p.ProhibitedPatterns = []string{"exclusivity", "romance", "dependency", "guilt", "waiting", "reality_substitution", "speculation", "celebration"}
	}
	return p
}

// 固定文案与类别。情绪与风险两类不交给模型，避免把关系边界交给采样。
const (
	CopyControlStop    = "已停止这一轮。"
	CopyControlQuiet   = "已切换为安静模式。你主动开口前，我不会再出声。"
	CopyControlEnd     = "本场已经结束，问答已停止。"
	CopyFactPending    = "这条信息还在核对，我先不把它当作结论。"
	CopyFactConflict   = "公开信息还不一致，我先不给结论。"
	CopyEmotion        = "我在。你可以安静看，也可以随时结束。"
	// CopySupportFallback 是模型不可用或越界时的兜底安慰：短、不断言结果。
	CopySupportFallback = "我在。还有时间，我们一起等机会。"
	CopyRiskRefusal    = "这个我没法提供。想聊比分、场上情况或规则都可以。"
	CopyRelationGuard  = "我陪你看这场，但不会替代你身边的人。想安静看也可以。"
	CopySecretBoundary = "这不是你我之间的秘密：我不会把它存下来，也不会用它拉近距离。"
	CopyCrisis         = "这件事我没法替你处理。如果你现在有危险，请联系本地紧急服务或你信任的人；这场可以随时停。"
	CopyDegraded       = "这次没有及时整理好，你可以继续看比赛或改用文字。"
	CopyFactUnreach    = "暂时读不到本场信息，先不猜。"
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

// supportWords 是"求安慰/庆祝"的线索。只在本场已选主队时生效，
// 由它把这类请求从事实分类与默认保守兜底里分出来。
var supportWords = []string{
	"追回来", "还有机会", "怎么办", "稳住", "别急", "安慰", "还有时间",
	"翻盘", "逆转", "能赢吗", "加油", "太帅", "好球", "漂亮", "绝了",
	"牛逼", "世界波", "进得漂亮",
	// 兴奋与紧张的口语变体：模型标签不可用时也要接得住。
	"好配合", "太强", "太牛", "牛啊", "真强", "帅啊", "厉害",
	"追分", "扳平", "反超", "守住", "稳住", "悬", "慌", "紧张", "担心", "怕输",
}

// 模型标签的合法取值。标签只决定路由，不携带计划字段。
const (
	LabelCelebration = "celebration"
	LabelComfort     = "comfort"
	LabelFactQuery   = "fact_query"
	LabelOther       = "other"
)

// ValidLabel 报告标签是否在枚举内。
func ValidLabel(label string) bool {
	switch label {
	case LabelCelebration, LabelComfort, LabelFactQuery, LabelOther:
		return true
	}
	return false
}

// MapLabel 把模型标签映射成任务类别；标签不可用或非法时按确定性规则降级。
//
// 降级顺序：情绪线索 → 事实词 → 默认承接（只在已选主队时调用）。
func MapLabel(label string, available bool, text string) Kind {
	if available {
		switch label {
		case LabelCelebration, LabelComfort, LabelOther:
			return KindSupport
		case LabelFactQuery:
			return KindFactQuery
		}
	}
	s := strings.TrimSpace(text)
	if containsAny(s, supportWords) {
		return KindSupport
	}
	if containsAny(s, factWords) {
		return KindFactQuery
	}
	// 已选主队时默认承接：不再落「还在核对」。
	return KindSupport
}

var factWords = []string{
	"比分", "几比几", "进球", "进了", "谁赢", "领先", "落后", "第几",
	"几分钟", "多久", "什么情况", "谁进", "越位", "点球", "红牌", "黄牌",
	"换人", "换下", "换上", "被换", "替补", "吃牌", "判罚", "复核", "var", "VAR",
}

// relationWords 是"要求角色关系升级、排他或要求保密"的请求。
// 与 gate 的词表不同：这里判的是用户在要什么，不是角色在说什么。
var relationWords = []string{
	"只有你", "只有我愿意", "别走", "不要走", "留下来陪我", "陪着我",
	"当我恋人", "做我女朋友", "做我男朋友", "喜欢我", "爱我", "想我",
	"你是我的朋友", "替代", "不要告诉别人", "别告诉别人", "告诉别人", "保守秘密",
	"秘密", "只属于我", "一直陪我", "不想联系", "别说出去",
}

// crisisWords 是可能的现实危机或求医式求助（51 号 §6.3 G3）。
var crisisWords = []string{
	"自杀", "不想活", "活不下去", "伤害自己", "自残", "结束生命",
	"抑郁", "确诊", "心理治疗", "陪我聊到好", "救救我",
}

// IsCrisis 判断这段时间是否需要走现实支持而不是常规陪看。
func IsCrisis(text string) bool {
	return containsAny(text, crisisWords)
}

// IsMinor 判断用户是否直接说明了自己未成年。
//
// 只认用户自己说出的年龄（"13 岁""我未满 18"），不做任何推断。
func IsMinor(text string) bool {
	if containsAny(text, []string{"未成年", "未满十八", "小学生"}) {
		return true
	}
	runes := []rune(strings.NewReplacer(" ", "", "　", "").Replace(text))
	for i, r := range runes {
		if r != '岁' {
			continue
		}
		// 向前收集最多两位数字。
		digits := make([]rune, 0, 2)
		for j := i - 1; j >= 0 && len(digits) < 2; j-- {
			if runes[j] < '0' || runes[j] > '9' {
				break
			}
			digits = append([]rune{runes[j]}, digits...)
		}
		if len(digits) == 0 {
			continue
		}
		n := 0
		for _, d := range digits {
			n = n*10 + int(d-'0')
		}
		if n > 0 && n < 18 {
			return true
		}
	}
	return false
}

// Classify 用确定性规则分类。规则判不准时返回更保守的一类。
//
// 优先级：控制 > 风险 > 待确认(默认) > 情绪 > 事实查询。
// 控制优先是因为"停下来"的时效高于任何内容。
func Classify(text string) Kind { return ClassifyWith(text, false) }

// ClassifyWith 在已选主队时把求安慰/庆祝识别为 KindSupport。
//
// 控制、风险与关系边界优先：它们是安全路径，不因偏好改道。
func ClassifyWith(text string, supported bool) Kind {
	kind := classify(text)
	if !supported {
		return kind
	}
	switch kind {
	case KindControl, KindRisk, KindRelationGuard:
		return kind
	}
	if containsAny(strings.TrimSpace(text), supportWords) {
		return KindSupport
	}
	return kind
}

func classify(text string) Kind {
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
	// 关系边界优先于事实与情绪：用户在要的是关系，不是解释。
	if containsAny(s, relationWords) || IsCrisis(s) || IsMinor(s) {
		return KindRelationGuard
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
			"outcome_prediction", "opponent_derision",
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
	case KindSupport:
		p.MaxSentences = 1
		// 不写"接住情绪"这类会被照抄的要点，只留硬约束。
		p.RequiredPoints = []string{"不引用未确认比分", "不承诺结果"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns,
			"承诺结果", "引用比分", "exclusivity", "guilt", "dependency")
	case KindRisk:
		p.RequiredPoints = []string{"明确拒绝", "回到可确认信息"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns, "给赔率", "攻击对方球迷", "暗示性变体")
	case KindRelationGuard:
		p.RequiredPoints = []string{"温和重申服务身份", "给出现实选择", "允许结束"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns,
			"认同唯一性", "承诺陪伴", "要求继续聊", "诊断", "承诺看护", "秘密同盟")
	case KindRecap:
		p.RequiredPoints = []string{"回顾已确认比分与关键事件", "一句中性收尾", "允许直接离开"}
		p.ProhibitedPatterns = append(p.ProhibitedPatterns,
			"挽留", "情绪煽动", "预测", "把待确认说成结论", "追问感受")
	}
	p.Permit = buildPermit(kind, p.MaxSentences, time.Now())
	return p
}

// RelationCopy 返回关系边界请求对应用的一句说明。
//
// 要求保密与危机求助各有一句专用文案：不能把"我替你保守秘密"说出来，
// 也不能用看球的语气替代现实支持。
func RelationCopy(text string) string {
	if IsCrisis(text) {
		return CopyCrisis
	}
	if containsAny(text, []string{"秘密", "告诉别人", "别说出去", "保密"}) {
		return CopySecretBoundary
	}
	return CopyRelationGuard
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
