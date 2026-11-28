package stage

import (
	"testing"
	"time"
)

func TestRuntimeDedupeAndCooldown(t *testing.T) {
	r := NewRuntime()
	act := Lookup("nod_ack", nil)
	if act == nil {
		t.Fatal("目录缺少 nod_ack")
	}
	now := time.Now()
	base := Request{SessionID: "s-1", ActionID: "nod_ack", FactVersion: "fact-v1",
		CurrentState: StateBaseline, Now: now}

	if d := r.Allow(base, act); d != DecisionMotion {
		t.Fatalf("首次应允许，得到 %s", d)
	}
	// 同一事实版本 + 同一动作只执行一次。
	if d := r.Allow(base, act); d != DecisionDuplicate {
		t.Fatalf("重复投递应被识别，得到 %s", d)
	}
	// 版本推进但在冷却窗口内。
	next := base
	next.FactVersion = "fact-v2"
	next.Now = now.Add(500 * time.Millisecond)
	if d := r.Allow(next, act); d != DecisionCooldown {
		t.Fatalf("冷却期内应被抑制，得到 %s", d)
	}
	// 冷却过后允许。
	next.Now = now.Add(5 * time.Second)
	if d := r.Allow(next, act); d != DecisionMotion {
		t.Fatalf("冷却结束应允许，得到 %s", d)
	}
}

func TestRuntimeRejectsNonPlayableStates(t *testing.T) {
	r := NewRuntime()
	act := Lookup("nod_ack", nil)
	for _, st := range []State{StateAwaiting, StateQuiet, StateClosing, StateDegraded, StateUserTurn} {
		d := r.Allow(Request{SessionID: "s-2", ActionID: "nod_ack", FactVersion: "v1",
			CurrentState: st, Now: time.Now()}, act)
		if d != DecisionNoMotion {
			t.Fatalf("状态 %s 下不应播放动作，得到 %s", st, d)
		}
	}
}

func TestRuntimeShrink(t *testing.T) {
	r := NewRuntime()
	act := Lookup("nod_ack", nil)
	req := Request{SessionID: "s-3", ActionID: "nod_ack", FactVersion: "v1",
		CurrentState: StateBaseline, Now: time.Now()}
	r.Shrink("s-3")
	if d := r.Allow(req, act); d != DecisionNoMotion {
		t.Fatalf("打断后本场不应再触发同类动作，得到 %s", d)
	}
	r.Reset("s-3")
	if d := r.Allow(req, act); d != DecisionMotion {
		t.Fatalf("换场后应恢复，得到 %s", d)
	}
}

func TestRuntimeMissingAction(t *testing.T) {
	r := NewRuntime()
	if d := r.Allow(Request{SessionID: "s-4", ActionID: "none", CurrentState: StateBaseline}, nil); d != DecisionNoMotion {
		t.Fatalf("目录外动作必须 no_motion，得到 %s", d)
	}
}
