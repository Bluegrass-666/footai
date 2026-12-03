package store

import (
	"encoding/json"
	"strings"
	"testing"

	"example.com/football-companion/services/facts/internal/ledger"
)

func confirmedGoal(id string, pos int64, key string) ledger.Entry {
	return ledger.Entry{
		ID:       id,
		MatchID:  "demo-001",
		Position: pos,
		Type:     ledger.TypeConfirmed,
		Slot:     ledger.SlotGoalEvent,
		Payload:  json.RawMessage(`{"team":"home","minute":12,"event_key":"` + key + `"}`),
	}
}

func TestCollapseEventsFoldsCorrection(t *testing.T) {
	base := confirmedGoal("e1", 3, "goal-1")
	related := "e1"
	corr := ledger.Entry{
		ID:             "e2",
		MatchID:        "demo-001",
		Position:       7,
		Type:           ledger.TypeCorrected,
		Slot:           ledger.SlotGoalEvent,
		Payload:        json.RawMessage(`{"team":"away","minute":12,"event_key":"goal-1"}`),
		RelatedEntryID: &related,
	}

	events := collapseEvents([]ledger.Entry{base, corr})
	if len(events) != 1 {
		t.Fatalf("更正应折叠到同一事件，得到 %d 条", len(events))
	}
	if events[0].Status != "corrected" {
		t.Fatalf("状态应为 corrected，得到 %s", events[0].Status)
	}
	if events[0].Position != 7 {
		t.Fatalf("位置应取更正条目，得到 %d", events[0].Position)
	}
	if events[0].Team == nil || *events[0].Team != "away" {
		t.Fatalf("应取更正后的载荷，得到 %+v", events[0].Team)
	}
}

func TestCollapseEventsMarksRetracted(t *testing.T) {
	base := confirmedGoal("e1", 3, "goal-1")
	related := "e1"
	ret := ledger.Entry{
		ID:             "e2",
		MatchID:        "demo-001",
		Position:       9,
		Type:           ledger.TypeRetracted,
		Slot:           ledger.SlotGoalEvent,
		Payload:        json.RawMessage(`{}`),
		RelatedEntryID: &related,
	}

	events := collapseEvents([]ledger.Entry{base, ret})
	if len(events) != 1 {
		t.Fatalf("撤回应折叠到同一事件，得到 %d 条", len(events))
	}
	if events[0].Status != "retracted" {
		t.Fatalf("状态应为 retracted，得到 %s", events[0].Status)
	}
}

func TestTimelineEventFields(t *testing.T) {
	ev := timelineEventFrom(confirmedGoal("e1", 3, "goal-1"), "confirmed")
	if ev.Kind != "goal" || ev.EventKey != "goal:goal-1" {
		t.Fatalf("事件字段不对: %+v", ev)
	}
	if ev.Minute == nil || *ev.Minute != 12 {
		t.Fatalf("分钟不对: %+v", ev.Minute)
	}
}

func TestTimelineEventDetailForNewSlots(t *testing.T) {
	card := ledger.Entry{
		ID: "c1", MatchID: "demo-001", Position: 2,
		Type: ledger.TypeConfirmed, Slot: ledger.SlotCardEvent,
		Payload: json.RawMessage(`{"team":"home","minute":32,"player":"张三","card":"yellow","event_key":"card-1"}`),
	}
	ev := timelineEventFrom(card, "confirmed")
	if ev.Kind != "card" || ev.EventKey != "card:card-1" {
		t.Fatalf("牌事件字段不对: %+v", ev)
	}
	if ev.Detail == nil || ev.Detail.Card != "yellow" || ev.Detail.Player != "张三" {
		t.Fatalf("牌事件详情不对: %+v", ev.Detail)
	}
	if ev.Minute == nil || *ev.Minute != 32 {
		t.Fatalf("牌事件分钟不对: %+v", ev.Minute)
	}
}

func TestTimelinePendingSerializationHasNoInternalFields(t *testing.T) {
	raw, err := json.Marshal([]TimelinePending{{Slot: "goal_event", Reason: "conflict", Position: 4}})
	if err != nil {
		t.Fatal(err)
	}
	payload := string(raw)
	for _, banned := range []string{"payload", "source", "candidate", "operation"} {
		if strings.Contains(payload, banned) {
			t.Fatalf("待确认槽位出现内部字段 %q: %s", banned, payload)
		}
	}
}

func TestScoreAfterMatchesProjection(t *testing.T) {
	home := confirmedGoal("e1", 1, "goal-1")
	away := ledger.Entry{
		ID:       "e3",
		MatchID:  "demo-001",
		Position: 3,
		Type:     ledger.TypeConfirmed,
		Slot:     ledger.SlotGoalEvent,
		Payload:  json.RawMessage(`{"team":"away","minute":60,"event_key":"goal-2"}`),
	}
	entries := []ledger.Entry{home, away}

	first := ledger.Project("demo-001", entriesUpTo(entries, 1), nil)
	if first.ScoreHome == nil || first.ScoreAway == nil || *first.ScoreHome != 1 || *first.ScoreAway != 0 {
		t.Fatalf("第一个进球后应为 1:0，得到 %+v", first)
	}
	second := ledger.Project("demo-001", entriesUpTo(entries, 3), nil)
	if *second.ScoreHome != 1 || *second.ScoreAway != 1 {
		t.Fatalf("第二个进球后应为 1:1，得到 %+v", second)
	}

	// 撤回第二个进球后，前缀重放应回到 1:0。
	related := "e3"
	ret := ledger.Entry{
		ID: "e4", MatchID: "demo-001", Position: 5,
		Type: ledger.TypeRetracted, Slot: ledger.SlotGoalEvent,
		Payload: json.RawMessage(`{}`), RelatedEntryID: &related,
	}
	afterRetract := ledger.Project("demo-001", entriesUpTo(append(entries, ret), 5), nil)
	if *afterRetract.ScoreHome != 1 || *afterRetract.ScoreAway != 0 {
		t.Fatalf("撤回后应回到 1:0，得到 %+v", afterRetract)
	}
}

func TestEntriesUpTo(t *testing.T) {
	entries := []ledger.Entry{
		{Position: 1}, {Position: 3}, {Position: 5},
	}
	if got := entriesUpTo(entries, 3); len(got) != 2 {
		t.Fatalf("前缀条数不对: %d", len(got))
	}
	if got := entriesUpTo(entries, 0); len(got) != 0 {
		t.Fatalf("位置 0 应无前缀: %d", len(got))
	}
}
