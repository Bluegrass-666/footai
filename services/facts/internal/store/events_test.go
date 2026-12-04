package store

import (
	"encoding/json"
	"testing"

	"example.com/football-companion/services/facts/internal/ledger"
)

func TestDetailFromGoalPayload(t *testing.T) {
	raw, _ := json.Marshal(map[string]any{
		"team": "home", "minute": 48,
		"player": "Kylian Mbappé", "assist": "Michael Olise",
		"event_key": "g1",
	})
	d := detailFromPayload(ledger.SlotGoalEvent, raw)
	if d == nil || d.Player != "Kylian Mbappé" || d.Assist != "Michael Olise" {
		t.Fatalf("进球详情应带球员与助攻: %+v", d)
	}

	noPlayer, _ := json.Marshal(map[string]any{
		"team": "away", "minute": 3, "event_key": "g2",
	})
	if d := detailFromPayload(ledger.SlotGoalEvent, noPlayer); d != nil {
		t.Fatalf("没有球员时不应造详情: %+v", d)
	}
}
