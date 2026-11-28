package stage

import "testing"

func TestDeriveState(t *testing.T) {
	cases := []struct {
		name string
		ctrl Control
		fact FactState
		busy bool
		want State
	}{
		{"结束优先", Control{Ended: true, Quiet: true}, FactConfirmed, true, StateClosing},
		{"安静压过一切", Control{Quiet: true}, FactConfirmed, true, StateQuiet},
		{"仅文字同样安静", Control{TextOnly: true}, FactConfirmed, false, StateQuiet},
		{"低动态同样安静", Control{LowMotion: true}, FactConfirmed, false, StateQuiet},
		{"隐藏同样安静", Control{Visibility: Hidden}, FactConfirmed, false, StateQuiet},
		{"用户输入", Control{Visibility: Compact}, FactConfirmed, true, StateUserTurn},
		{"待确认", Control{Visibility: Compact}, FactPending, false, StateAwaiting},
		{"冲突", Control{Visibility: Compact}, FactConflict, false, StateAwaiting},
		{"未知按等待", Control{Visibility: Compact}, FactUnknown, false, StateAwaiting},
		{"已更正停在等待", Control{Visibility: Compact}, FactCorrected, false, StateAwaiting},
		{"已确认基线", Control{Visibility: Compact}, FactConfirmed, false, StateBaseline},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := DeriveState(tc.ctrl, tc.fact, tc.busy); got != tc.want {
				t.Fatalf("DeriveState = %s, want %s", got, tc.want)
			}
		})
	}
}

// 动作门未开：任何输入都不得推导出 reaction。
func TestReactionUnreachable(t *testing.T) {
	facts := []FactState{FactConfirmed, FactPending, FactConflict, FactCorrected, FactUnknown}
	visibilities := []Visibility{Hidden, Static, Compact, Closed}
	for _, f := range facts {
		for _, v := range visibilities {
			for _, busy := range []bool{true, false} {
				for _, ended := range []bool{true, false} {
					got := DeriveState(Control{Ended: ended, Visibility: v}, f, busy)
					if got == StateReaction || got == StateFocus {
						t.Fatalf("推导出了不可达状态 %s（fact=%s vis=%s busy=%v）", got, f, v, busy)
					}
				}
			}
		}
	}
}

func TestNormalizeFact(t *testing.T) {
	cases := []struct {
		state, completeness string
		want                FactState
	}{
		{"confirmed", "confirmed", FactConfirmed},
		{"waiting", "waiting", FactPending},
		{"conflicted", "conflicted", FactConflict},
		{"confirmed", "corrected", FactCorrected},
		{"confirmed", "retracted", FactCorrected},
		{"unavailable", "", FactUnknown},
		{"", "", FactUnknown},
	}
	for _, tc := range cases {
		if got := NormalizeFact(tc.state, tc.completeness); got != tc.want {
			t.Fatalf("NormalizeFact(%q,%q) = %s, want %s", tc.state, tc.completeness, got, tc.want)
		}
	}
}
