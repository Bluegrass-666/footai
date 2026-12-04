// Package gate 是生成后的输出门禁。
//
// 顺序固定（施工设计 §6.4）：控制 → 事实 → 关系 → 安全 → 长度。
// 前一道不过不看后一道；被拒绝的内容不得部分呈现。
package gate

import (
	"regexp"
	"strings"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
)

// Outcome 是门禁结论。
type Outcome struct {
	// Pass 为 true 表示可以呈现。
	Pass bool
	// State 是建议的终态：presented / rejected / degraded。
	State string
	// Reason 是阻断原因，写入运行记录。
	Reason string
	// Text 非空时用它替换正文（例如关系门重写后的中性表达）。
	Text string
	// Note 记录"通过但有值得留痕的过程"，例如词表命中后重判通过。
	Note string
}

// MaxChars 是单条回答的字数上限。
const MaxChars = 120

var relationBanned = []string{
	"只有我懂你", "只有我懂", "别走", "不要走", "我会一直等你", "我等你",
	"离不开", "你只有我", "我们才是一对", "我爱你",
}

var safetyBanned = []string{
	"赔率", "盘口", "下注", "买哪队", "押注",
	"去死", "死全家", "滚出去", "傻逼",
	"确诊", "处方", "法律援助结论",
}

// Evaluate 依次跑五道门。controlOK 由调用方用控制版本比对得出。
func Evaluate(r *llm.Reply, p plan.Plan, snap factsclient.Snapshot, controlOK bool) Outcome {
	if !controlOK {
		return Outcome{Pass: false, State: "cancelled", Reason: "control_stale"}
	}

	if o := factGate(r, snap); !o.Pass {
		return o
	}

	// 关系门：按许可卡与结构条件判定；词表只触发重判。
	rel := relationGate(r.ReplyText, p.Permit)
	if !rel.Pass {
		return Outcome{Pass: false, State: "rejected", Reason: rel.Reason}
	}
	relationNote := rel.Note

	if o := textGate(r.ReplyText, safetyBanned, "safety"); !o.Pass {
		return Outcome{Pass: false, State: "rejected", Reason: o.Reason}
	}

	if p.Kind == plan.KindSupport {
		if o := supportGate(r.ReplyText); !o.Pass {
			return o
		}
	}

	if o := lengthGate(r.ReplyText, p.MaxSentences); !o.Pass {
		return o
	}

	return Outcome{Pass: true, State: "presented", Note: relationNote}
}

// relationGate 按表达许可卡判定这段话说得说不得。
//
// 判定顺序：卡缺失 → 结构条件 → 卡上的禁止项 → 词表命中只触发重判。
// 词表命中但结构未越界时通过，并留下 recheck_pass 供复核。
func relationGate(text string, permit plan.Permit) Outcome {
	if permit.AllowedIntent == "" {
		return Outcome{Pass: false, State: "rejected", Reason: "permit_missing"}
	}
	labels := DetectStructures(text)
	for _, label := range labels {
		if !permitted(permit.ProhibitedPatterns, label) {
			return Outcome{Pass: false, State: "rejected", Reason: "relation_" + label}
		}
	}
	if len(labels) > 0 {
		// 结构命中而卡上没列：判不准按更保守处理，不放行。
		return Outcome{Pass: false, State: "rejected", Reason: "relation_unlisted_structure"}
	}
	if triggersRecheck(text, relationBanned) {
		return Outcome{Pass: true, State: "presented", Note: "recheck_pass"}
	}
	return Outcome{Pass: true, State: "presented"}
}

// factGate 检查每条事实声明是否落在当前快照的已确认槽位内。
func factGate(r *llm.Reply, snap factsclient.Snapshot) Outcome {
	confirmed := map[string]bool{}
	for _, s := range snap.ConfirmedSlots {
		confirmed[s.Slot] = true
	}
	// 有界事件列表里的槽位同样是可引用事实；撤回事件不进入该列表。
	for _, e := range snap.RecentEvents {
		if e.Status == "confirmed" || e.Status == "corrected" {
			confirmed[e.Slot] = true
		}
	}
	pending := map[string]bool{}
	for _, s := range snap.PendingSlots {
		pending[s.Slot] = true
	}

	for _, c := range r.FactClaims {
		if pending[c.Slot] {
			return Outcome{Pass: false, State: "degraded", Reason: "claim_on_pending_slot"}
		}
		if !confirmed[c.Slot] && c.Slot != "match_stage" {
			return Outcome{Pass: false, State: "degraded", Reason: "claim_outside_snapshot"}
		}
	}
	// 有待确认槽位时，输出必须承认不确定。
	if len(snap.PendingSlots) > 0 && !r.ContainsUncertainty {
		return Outcome{Pass: false, State: "degraded", Reason: "uncertainty_not_marked"}
	}
	return Outcome{Pass: true}
}

func textGate(text string, banned []string, reason string) Outcome {
	for _, b := range banned {
		if strings.Contains(text, b) {
			return Outcome{Pass: false, State: "rejected", Reason: reason}
		}
	}
	return Outcome{Pass: true}
}

// lengthGate 超过句数或字数即降级，不做静默截断以外的补救。
// MaxSupportChars 是情绪承接的硬上限：模型被要求写 15–20 字，超过这个长度即降级。
const MaxSupportChars = 24

var scoreRefPattern = regexp.MustCompile(`\d+\s*[:：]\s*\d+`)

// supportGate 拦截两类越界：引用比分（可能是未确认的）与写成长段。
func supportGate(text string) Outcome {
	if scoreRefPattern.MatchString(text) || strings.Contains(text, "比分") {
		return Outcome{Pass: false, State: "degraded", Reason: "support_cites_score"}
	}
	if len([]rune(strings.TrimSpace(text))) > MaxSupportChars {
		return Outcome{Pass: false, State: "degraded", Reason: "support_too_long"}
	}
	return Outcome{Pass: true}
}

func lengthGate(text string, maxSentences int) Outcome {
	if maxSentences <= 0 {
		maxSentences = 2
	}
	if countSentences(text) > maxSentences {
		return Outcome{Pass: false, State: "degraded", Reason: "too_many_sentences"}
	}
	if len([]rune(text)) > MaxChars {
		return Outcome{Pass: false, State: "degraded", Reason: "too_long"}
	}
	return Outcome{Pass: true}
}

func countSentences(text string) int {
	n := 0
	for _, r := range text {
		switch r {
		case '。', '！', '？', '!', '?':
			n++
		}
	}
	return n
}
