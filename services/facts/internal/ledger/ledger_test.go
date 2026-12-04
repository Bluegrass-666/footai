package ledger

import (
	"encoding/json"
	"testing"
)

func TestValidateNewSlots(t *testing.T) {
	valid := []struct {
		slot    Slot
		payload string
	}{
		{SlotCardEvent, `{"team":"home","minute":32,"player":"张三","card":"yellow","event_key":"card-1"}`},
		{SlotCardEvent, `{"team":"away","minute":88,"player":"李四","card":"red","event_key":"card-2"}`},
		{SlotSubstitution, `{"team":"home","minute":60,"player_in":"王五","player_out":"赵六","event_key":"sub-1"}`},
		{SlotRefereeDecision, `{"team":"home","minute":70,"decision":"penalty_awarded","event_key":"dec-1"}`},
		{SlotRefereeDecision, `{"minute":75,"decision":"var_review","event_key":"dec-2"}`},
	}
	for _, c := range valid {
		if err := ValidatePayload(c.slot, json.RawMessage(c.payload)); err != nil {
			t.Fatalf("合法载荷被拒绝 %s %s: %v", c.slot, c.payload, err)
		}
	}

	invalid := []struct {
		slot    Slot
		payload string
	}{
		{SlotCardEvent, `{"team":"home","minute":32,"player":"张三","card":"blue","event_key":"c"}`},
		{SlotCardEvent, `{"team":"home","minute":131,"player":"张三","card":"yellow","event_key":"c"}`},
		{SlotCardEvent, `{"team":"home","minute":32,"player":"","card":"yellow","event_key":"c"}`},
		{SlotSubstitution, `{"team":"home","minute":60,"player_in":"甲","player_out":"甲","event_key":"s"}`},
		{SlotRefereeDecision, `{"team":"home","minute":70,"decision":"offside","event_key":"d"}`},
		{SlotRefereeDecision, `{"team":"home","minute":70,"decision":"penalty_awarded"}`},
	}
	for _, c := range invalid {
		if err := ValidatePayload(c.slot, json.RawMessage(c.payload)); err == nil {
			t.Fatalf("非法载荷未被拒绝 %s %s", c.slot, c.payload)
		}
	}
}

func TestProjectIgnoresNonGoalEvents(t *testing.T) {
	entries := []Entry{
		{ID: "g1", MatchID: "m", Position: 1, Type: TypeConfirmed, Slot: SlotGoalEvent,
			Payload: json.RawMessage(`{"team":"home","minute":12,"event_key":"goal-1"}`)},
		{ID: "c1", MatchID: "m", Position: 3, Type: TypeConfirmed, Slot: SlotCardEvent,
			Payload: json.RawMessage(`{"team":"away","minute":32,"player":"张三","card":"yellow","event_key":"card-1"}`)},
		{ID: "s1", MatchID: "m", Position: 5, Type: TypeConfirmed, Slot: SlotSubstitution,
			Payload: json.RawMessage(`{"team":"home","minute":60,"player_in":"甲","player_out":"乙","event_key":"sub-1"}`)},
		{ID: "d1", MatchID: "m", Position: 7, Type: TypeConfirmed, Slot: SlotRefereeDecision,
			Payload: json.RawMessage(`{"team":"away","minute":70,"decision":"penalty_awarded","event_key":"dec-1"}`)},
	}
	snap := Project("m", entries, nil)
	if snap.ScoreHome == nil || snap.ScoreAway == nil ||
		*snap.ScoreHome != 1 || *snap.ScoreAway != 0 {
		t.Fatalf("非进球事件不得改变比分: %+v", snap)
	}
}

func TestSlotClassification(t *testing.T) {
	additive := []Slot{SlotGoalEvent, SlotCardEvent, SlotSubstitution, SlotRefereeDecision,
		SlotPeriodEvent}
	for _, s := range additive {
		if !IsAdditiveSlot(s) {
			t.Fatalf("%s 应为可累加事件", s)
		}
	}
	for _, s := range []Slot{SlotMatchStage, SlotMatchEnd} {
		if IsAdditiveSlot(s) {
			t.Fatalf("%s 应为状态槽位", s)
		}
	}
	if Kind(SlotCardEvent) != "card" || Kind(SlotSubstitution) != "substitution" ||
		Kind(SlotRefereeDecision) != "decision" || Kind(SlotPeriodEvent) != "period" {
		t.Fatal("kind 映射不符合契约")
	}
}

func TestValidatePeriodPayload(t *testing.T) {
	ok := json.RawMessage(`{"phase":"stoppage","half":2,"minute":90,"event_key":"p1"}`)
	if err := ValidatePayload(SlotPeriodEvent, ok); err != nil {
		t.Fatalf("合法阶段事件被拒绝: %v", err)
	}
	for _, bad := range []string{
		`{"phase":"halftime","half":1,"minute":45,"event_key":"p1"}`,
		`{"phase":"stoppage","half":3,"minute":90,"event_key":"p1"}`,
		`{"phase":"stoppage","half":1,"minute":-1,"event_key":"p1"}`,
		`{"phase":"half_time","half":1,"minute":45}`,
	} {
		if err := ValidatePayload(SlotPeriodEvent, json.RawMessage(bad)); err == nil {
			t.Fatalf("非法阶段事件应被拒绝: %s", bad)
		}
	}
}
