package stage

// DLevel 是舞台降级层级（52 §8.4）。
//
// 降级是"当前条件的函数"，不落库：落库会出现"存着 D3、实际已恢复"的分叉。
type DLevel string

// 四级降级。
const (
	D0 DLevel = "D0"
	D1 DLevel = "D1"
	D2 DLevel = "D2"
	D3 DLevel = "D3"
)

// DegradeInputs 是派生降级层级所需的当前条件。
type DegradeInputs struct {
	Visibility   Visibility
	LowMotion    bool
	AssetsUsable bool
	RenderOK     bool
}

// DegradeStage 派生舞台降级层级。
//
// 顺序：渲染不可用或已隐藏 → D3；资产全部不可用 → D2；低动态或部分资产不可用 → D1；否则 D0。
// 只向更保守方向自动前进；恢复由调用方重读用户选择后重新派生。
func DegradeStage(in DegradeInputs) DLevel {
	if !in.RenderOK {
		return D3
	}
	if in.Visibility == Hidden || in.Visibility == Closed {
		return D3
	}
	if !in.AssetsUsable {
		return D2
	}
	if in.LowMotion {
		return D1
	}
	return D0
}

// DegradeCopy 是降级时给用户看的一句中性说明。不描述角色情绪。
func DegradeCopy(level DLevel) string {
	switch level {
	case D1:
		return "本场已使用低动态呈现，文字与控制不受影响。"
	case D2:
		return "角色画面暂不可用，本场使用静态呈现。"
	case D3:
		return "本场不显示角色画面，文字与控制照常可用。"
	default:
		return ""
	}
}
