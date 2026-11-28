package stage

import "fmt"

// Intensity 是动作强度。首轮只允许 L0/L1。
type Intensity string

// 强度取值。L2/L3 要等动作门。
const (
	IntensityL0 Intensity = "L0"
	IntensityL1 Intensity = "L1"
)

// Action 是目录中的一项。
type Action struct {
	ID          string    `json:"action_id"`
	Intensity   Intensity `json:"intensity"`
	Trigger     string    `json:"trigger"`
	MaxDuration int       `json:"max_duration_ms"`
	Cooldown    int       `json:"cooldown_ms"`
	Forbidden   string    `json:"forbidden_context"`
	Asset       string    `json:"asset_id"`
	Fallback    string    `json:"fallback"`
}

// Catalog 是动作目录。内容与 `packages/contracts/stage/actions.md` 必须一致。
var Catalog = []Action{
	{ID: "static_idle", Intensity: IntensityL0, Trigger: "baseline", MaxDuration: 0, Cooldown: 0,
		Forbidden: "无", Asset: "placeholder_static", Fallback: "placeholder_static"},
	{ID: "static_await", Intensity: IntensityL0, Trigger: "awaiting", MaxDuration: 0, Cooldown: 0,
		Forbidden: "不得配合任何结论性文案", Asset: "placeholder_static", Fallback: "placeholder_static"},
	{ID: "static_quiet", Intensity: IntensityL0, Trigger: "quiet", MaxDuration: 0, Cooldown: 0,
		Forbidden: "不得有任何动作或音效", Asset: "placeholder_static", Fallback: "placeholder_static"},
	{ID: "static_closing", Intensity: IntensityL0, Trigger: "closing", MaxDuration: 0, Cooldown: 0,
		Forbidden: "不得告别、不得倒计时", Asset: "placeholder_static", Fallback: "placeholder_static"},
	{ID: "nod_ack", Intensity: IntensityL1, Trigger: "answered_and_confirmed", MaxDuration: 800, Cooldown: 4000,
		Forbidden: "待确认、冲突、更正期间；安静/低动态/隐藏", Asset: "placeholder_compact", Fallback: "static_idle"},
	{ID: "glance_info", Intensity: IntensityL1, Trigger: "newly_confirmed", MaxDuration: 600, Cooldown: 6000,
		Forbidden: "同上；用户正在输入时", Asset: "placeholder_compact", Fallback: "static_idle"},
}

// Lookup 返回目录项；不存在或强度超出首轮允许范围时返回 nil。
func Lookup(actionID string, allowedAssets map[string]bool) *Action {
	for i := range Catalog {
		a := &Catalog[i]
		if a.ID != actionID {
			continue
		}
		if a.Intensity != IntensityL0 && a.Intensity != IntensityL1 {
			return nil
		}
		if allowedAssets != nil && !allowedAssets[a.Asset] {
			return nil
		}
		return a
	}
	return nil
}

// Validate 检查目录自身是否合法：标识唯一、强度在范围内、时长与冷却非负、资产与回退非空。
func Validate(entries []Action) error {
	seen := map[string]bool{}
	for _, a := range entries {
		if a.ID == "" {
			return fmt.Errorf("目录项缺少 action_id")
		}
		if seen[a.ID] {
			return fmt.Errorf("动作标识重复: %s", a.ID)
		}
		seen[a.ID] = true
		if a.Intensity != IntensityL0 && a.Intensity != IntensityL1 {
			return fmt.Errorf("动作 %s 的强度 %q 超出首轮范围（只允许 L0/L1）", a.ID, a.Intensity)
		}
		if a.MaxDuration < 0 || a.Cooldown < 0 {
			return fmt.Errorf("动作 %s 的时长或冷却为负", a.ID)
		}
		if a.Asset == "" || a.Fallback == "" {
			return fmt.Errorf("动作 %s 缺少资产或回退", a.ID)
		}
	}
	return nil
}
