package risk

// DLevel 是降级层级（51 号 §11.1）。D0 最完整，D3 最保守。
type DLevel string

const (
	D0 DLevel = "D0"
	D1 DLevel = "D1"
	D2 DLevel = "D2"
	D3 DLevel = "D3"
)

// DeployInputs 是决定降级层级的当前条件。
//
// 降级是"当前条件的函数"，不落库：否则会出现"存着 D3、实际已恢复"的分叉。
type DeployInputs struct {
	// RiskLevel 是本回合算出的风险级别。
	RiskLevel Level
	// DeletionInProgress 表示本会话有未完成的删除请求。
	DeletionInProgress bool
	// IdentityUncertain 表示会话或主体范围无法核验。
	IdentityUncertain bool
	// GuardrailOK 为假表示护栏不可用。
	GuardrailOK bool
	// RecallEnabled 为假表示长期召回在本部署不可用。
	RecallEnabled bool
}

// Degrade 返回当前应处的降级层级。
//
// 只向更保守方向自动发生；恢复必须由调用方重新核验前置条件。
func Degrade(in DeployInputs) DLevel {
	if !in.GuardrailOK {
		return D3
	}
	if in.DeletionInProgress || in.IdentityUncertain {
		return D2
	}
	switch Coerce(in.RiskLevel) {
	case G4:
		return D3
	case G3:
		return D2
	case G2:
		return D1
	case G1:
		return D1
	}
	if !in.RecallEnabled {
		return D1
	}
	return D0
}

// RecoverInputs 是恢复前必须重新核验的四件事。
type RecoverInputs struct {
	SessionVerified  bool
	DeletionComplete bool
	ConsentKnown     bool
	GuardrailOK      bool
}

// CanRecover 判断能否从 D2/D3 恢复到更完整的状态。
//
// 四项缺一不可；恢复顺序永远是控制与事实先于连续性。
func CanRecover(in RecoverInputs) bool {
	return in.SessionVerified && in.DeletionComplete && in.ConsentKnown && in.GuardrailOK
}
