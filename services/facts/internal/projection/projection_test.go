package projection

import "testing"

func TestWireState(t *testing.T) {
	cases := []struct {
		in   EventStatus
		want string
	}{
		{Confirmed, "confirmed"},
		{Pending, "unknown"},
		{SourceConflict, "unknown"},
		{Unavailable, "unknown"},
		{Corrected, "corrected_or_retracted"},
		{Retracted, "corrected_or_retracted"},
		{EventStatus("unexpected"), "unknown"},
	}
	for _, c := range cases {
		if got := WireState(c.in); got != c.want {
			t.Fatalf("WireState(%q) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestProjectConfirmsOnlyGoals(t *testing.T) {
	snap := Project([]Event{
		{ID: "e1", Kind: "goal", Status: Confirmed, Version: 1, HomeDelta: 1},
		{ID: "e2", Kind: "goal", Status: Confirmed, Version: 2, AwayDelta: 1},
		{ID: "e3", Kind: "card", Status: Confirmed, Version: 3},
	})
	if snap.State != "confirmed" {
		t.Fatalf("state = %q, want confirmed", snap.State)
	}
	if snap.ScoreHome == nil || *snap.ScoreHome != 1 || snap.ScoreAway == nil || *snap.ScoreAway != 1 {
		t.Fatalf("score = %v:%v, want 1:1", snap.ScoreHome, snap.ScoreAway)
	}
}

func TestProjectPendingBlocksScore(t *testing.T) {
	snap := Project([]Event{
		{ID: "e1", Kind: "goal", Status: Confirmed, Version: 1, HomeDelta: 1},
		{ID: "e2", Kind: "goal", Status: Pending, Version: 2, HomeDelta: 1},
	})
	if snap.State != "unknown" {
		t.Fatalf("state = %q, want unknown", snap.State)
	}
	if snap.ScoreHome != nil || snap.ScoreAway != nil {
		t.Fatalf("unknown snapshot must not expose score")
	}
}

func TestProjectConflictAndUnavailableBlock(t *testing.T) {
	for _, st := range []EventStatus{SourceConflict, Unavailable} {
		snap := Project([]Event{{ID: "e1", Kind: "goal", Status: st, Version: 1, HomeDelta: 1}})
		if snap.State != "unknown" {
			t.Fatalf("%s: state = %q, want unknown", st, snap.State)
		}
	}
}

func TestProjectRetractionRemovesGoal(t *testing.T) {
	snap := Project([]Event{
		{ID: "e1", Kind: "goal", Status: Confirmed, Version: 1, HomeDelta: 1},
		{ID: "e1", Kind: "goal", Status: Retracted, Version: 2},
	})
	if snap.State != "unknown" {
		t.Fatalf("state = %q, want unknown (no conclusions after retraction)", snap.State)
	}
	if snap.ScoreHome != nil {
		t.Fatalf("retracted goal must not be counted")
	}
}

func TestProjectCorrectionUsesLatestVersion(t *testing.T) {
	snap := Project([]Event{
		{ID: "e1", Kind: "goal", Status: Confirmed, Version: 1, HomeDelta: 1},
		{ID: "e1", Kind: "goal", Status: Corrected, Version: 2, AwayDelta: 1},
	})
	if snap.State != "confirmed" {
		t.Fatalf("state = %q, want confirmed", snap.State)
	}
	if snap.ScoreHome == nil || *snap.ScoreHome != 0 || snap.ScoreAway == nil || *snap.ScoreAway != 1 {
		t.Fatalf("corrected score = %v:%v, want 0:1", snap.ScoreHome, snap.ScoreAway)
	}
	if snap.Version != 2 {
		t.Fatalf("version = %d, want 2", snap.Version)
	}
}

func TestProjectEmptyIsUnknown(t *testing.T) {
	snap := Project(nil)
	if snap.State != "unknown" || snap.ScoreHome != nil {
		t.Fatalf("empty projection = %+v, want unknown/no score", snap)
	}
}
