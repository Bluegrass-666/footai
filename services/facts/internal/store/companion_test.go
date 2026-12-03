package store

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestBuildCompanionSnapshotKeepsPendingContentless(t *testing.T) {
	sn := Snapshot{MatchID: "m-1", Version: 42, State: "confirmed", LedgerPosition: 117}
	confirmed := []CompanionSlot{{Slot: "goal_event", Position: 98, Summary: "主队进球"}}
	pending := []CompanionPending{{Slot: "goal_event", Reason: "conflict"}}

	got := BuildCompanionSnapshot(sn, true, confirmed, pending, nil, nil, nil)

	if got.SnapshotVersion != "fact-v42" {
		t.Fatalf("版本号应由快照版本派生，得到 %s", got.SnapshotVersion)
	}
	if got.LedgerPosition != sn.LedgerPosition {
		t.Fatalf("账本位置必须同源，得到 %d", got.LedgerPosition)
	}
	if got.Visibility != "eligible-for-this-session" {
		t.Fatalf("可见性不对: %s", got.Visibility)
	}
	if len(got.ConfirmedSlots) != 1 || got.ConfirmedSlots[0].Slot != "goal_event" {
		t.Fatalf("已确认槽位不对: %+v", got.ConfirmedSlots)
	}
	if len(got.PendingSlots) != 1 || got.PendingSlots[0].Reason != "conflict" {
		t.Fatalf("待确认槽位不对: %+v", got.PendingSlots)
	}

	// 待确认槽位不得携带任何候选内容：序列化后只能出现槽位名与原因。
	raw, err := json.Marshal(got.PendingSlots)
	if err != nil {
		t.Fatal(err)
	}
	payload := string(raw)
	for _, banned := range []string{"summary", "score", "minute", "payload", "candidate"} {
		if strings.Contains(payload, banned) {
			t.Fatalf("待确认槽位出现了不该有的字段 %q: %s", banned, payload)
		}
	}
}

func TestBuildCompanionSnapshotIneligible(t *testing.T) {
	sn := Snapshot{MatchID: "m-1", Version: 1, State: "waiting", LedgerPosition: 3}
	got := BuildCompanionSnapshot(sn, false, nil, nil, nil, nil, nil)
	if got.Visibility != "ineligible-for-this-session" {
		t.Fatalf("可见性不对: %s", got.Visibility)
	}
	if got.ConfirmedSlots == nil || got.PendingSlots == nil || got.Corrections == nil {
		t.Fatal("空切片必须序列化成 [] 而不是 null")
	}
	if got.SlotCoverage != SlotCoverage {
		t.Fatalf("槽位覆盖应显式声明，得到 %s", got.SlotCoverage)
	}
}
