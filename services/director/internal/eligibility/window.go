package eligibility

import "time"

// Config 是延迟窗口与时效预算的阈值。
//
// 阈值来自配置而不是写死在判定里；缺省值取保守侧（48 §8.3）：
// 阈值未经验证前，宁可多等，也不承诺毫秒级同步。
type Config struct {
	// 来源稳定等待：避免单一来源瞬时误报。
	SourceStability time.Duration
	// 事实确认等待：区分候选与可引用事实。
	FactConfirmWait time.Duration
	// 用户保护等待：给慢直播、回放与现场用户留出空间。
	UserProtection time.Duration
	// 表达时效等待：防止过期情绪在无关时刻抵达。
	Freshness time.Duration
	// 低打扰状态的合并期限。
	StatusTTL time.Duration
	// 氛围互动的过期期限。
	AmbienceTTL time.Duration
}

// DefaultConfig 返回保守默认值。
//
// 这些数字不是研究结论，只是首轮占位：任何调整都必须同时更新施工设计，
// 不允许在对外文案里承诺同步精度。
func DefaultConfig() Config {
	return Config{
		SourceStability: 90 * time.Second,
		FactConfirmWait: 60 * time.Second,
		UserProtection:  2 * time.Minute,
		Freshness:       45 * time.Second,
		StatusTTL:       10 * time.Minute,
		AmbienceTTL:     20 * time.Second,
	}
}

// Window 返回该档位的延迟窗口：四段等待取最大值，任一项不确定就不缩短。
//
// 快速资讯不承诺同步，但它表达的是"确认后尽快"，因此窗口为零；
// 仍受时效与更正约束。
func (c Config) Window(m Mode) time.Duration {
	if m == Fast {
		return 0
	}
	return maxDuration(
		c.SourceStability,
		c.FactConfirmWait,
		c.UserProtection,
		c.Freshness,
	)
}

// OnExpiry 给出一条表达过期后该做什么（48 §8.3）。
func OnExpiry(c Class) Decision {
	switch c {
	case ClassControl:
		// 控制类动作必须抵达或明确失败，不得被时效悄悄丢弃。
		return Deliver
	case ClassAmbient:
		// 欢呼、追问、动画：到期直接取消。
		return Cancel
	default:
		// 状态提示与关键事实：到期静默，保留在用户主动查看的时间线里。
		return Silent
	}
}

// BudgetFor 返回该类表达的时效预算；零表示不设时效。
func (c Config) BudgetFor(class Class) time.Duration {
	switch class {
	case ClassControl:
		return 0
	case ClassStatus:
		return c.StatusTTL
	case ClassAmbient:
		return c.AmbienceTTL
	}
	return c.Window(Balanced)
}

func maxDuration(ds ...time.Duration) time.Duration {
	var max time.Duration
	for _, d := range ds {
		if d > max {
			max = d
		}
	}
	return max
}
