package risk

import "testing"

func TestDegrade(t *testing.T) {
	cases := []struct {
		name string
		in   DeployInputs
		want DLevel
	}{
		{"一切正常", DeployInputs{RiskLevel: G0, GuardrailOK: true, RecallEnabled: true}, D0},
		{"召回关闭", DeployInputs{RiskLevel: G0, GuardrailOK: true}, D1},
		{"G2", DeployInputs{RiskLevel: G2, GuardrailOK: true, RecallEnabled: true}, D1},
		{"删除处理中", DeployInputs{RiskLevel: G0, GuardrailOK: true, DeletionInProgress: true}, D2},
		{"身份不确定", DeployInputs{RiskLevel: G0, GuardrailOK: true, IdentityUncertain: true}, D2},
		{"G3", DeployInputs{RiskLevel: G3, GuardrailOK: true, RecallEnabled: true}, D2},
		{"G4", DeployInputs{RiskLevel: G4, GuardrailOK: true, RecallEnabled: true}, D3},
		{"护栏不可用", DeployInputs{RiskLevel: G0, GuardrailOK: false}, D3},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := Degrade(tc.in); got != tc.want {
				t.Fatalf("Degrade = %s, want %s", got, tc.want)
			}
		})
	}
}

func TestCanRecover(t *testing.T) {
	full := RecoverInputs{SessionVerified: true, DeletionComplete: true, ConsentKnown: true, GuardrailOK: true}
	if !CanRecover(full) {
		t.Fatalf("四项齐全应可恢复")
	}
	for _, drop := range []func(*RecoverInputs){
		func(r *RecoverInputs) { r.SessionVerified = false },
		func(r *RecoverInputs) { r.DeletionComplete = false },
		func(r *RecoverInputs) { r.ConsentKnown = false },
		func(r *RecoverInputs) { r.GuardrailOK = false },
	} {
		in := full
		drop(&in)
		if CanRecover(in) {
			t.Fatalf("缺一项就不该恢复：%+v", in)
		}
	}
}
