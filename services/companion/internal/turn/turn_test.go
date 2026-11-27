package turn

import "testing"

func TestCanTransition(t *testing.T) {
	legal := []struct{ from, to State }{
		{StateReceived, StateDeciding},
		{StateDeciding, StatePlanning},
		{StateDeciding, StateAwaitingFact},
		{StatePlanning, StateGenerating},
		{StatePlanning, StateRejected},
		{StateGenerating, StateTextReady},
		{StateGenerating, StateDegraded},
		{StateTextReady, StatePresented},
		{StateAwaitingFact, StatePresented},
	}
	for _, c := range legal {
		if !CanTransition(c.from, c.to) {
			t.Fatalf("期望合法：%s -> %s", c.from, c.to)
		}
	}

	illegal := []struct{ from, to State }{
		{StateReceived, StatePlanning},
		{StatePresented, StateGenerating},
		{StateTextReady, StateGenerating},
		{StateCancelled, StateDeciding},
		{StateReceived, StateReceived},
	}
	for _, c := range illegal {
		if CanTransition(c.from, c.to) {
			t.Fatalf("期望非法：%s -> %s", c.from, c.to)
		}
	}
}

func TestCancelledIsReachableFromEveryNonTerminal(t *testing.T) {
	all := []State{
		StateReceived, StateDeciding, StateAwaitingFact, StatePlanning,
		StateGenerating, StateTextReady, StatePresented, StateRejected,
		StateDegraded, StateCancelled,
	}
	for _, s := range all {
		if IsTerminal(s) {
			continue
		}
		if !CanTransition(s, StateCancelled) {
			t.Fatalf("%s 必须能进入 cancelled", s)
		}
		if !CanCancel(s) {
			t.Fatalf("%s 必须可取消", s)
		}
	}
}

func TestTerminalStatesAreInert(t *testing.T) {
	terminal := []State{StatePresented, StateRejected, StateDegraded, StateCancelled}
	for _, s := range terminal {
		if !IsTerminal(s) {
			t.Fatalf("%s 应为终态", s)
		}
		for _, to := range []State{StateDeciding, StateGenerating, StateTextReady, StatePresented} {
			if CanTransition(s, to) {
				t.Fatalf("终态 %s 不得迁移到 %s", s, to)
			}
		}
		if CanCancel(s) {
			t.Fatalf("终态 %s 不应再可取消", s)
		}
	}
}

func TestValidateReportsTerminal(t *testing.T) {
	if err := Validate(StateGenerating, StateTextReady); err != nil {
		t.Fatalf("生成完成应合法: %v", err)
	}
	if err := Validate(StateCancelled, StateDeciding); err == nil {
		t.Fatal("取消后不得再迁移")
	}
}

func TestNeedsPresentationCheck(t *testing.T) {
	if !NeedsPresentationCheck(StatePresented) {
		t.Fatal("呈现前必须核对")
	}
	if NeedsPresentationCheck(StateDeciding) {
		t.Fatal("裁决阶段不需要呈现核对")
	}
}
