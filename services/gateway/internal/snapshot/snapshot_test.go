package snapshot

import (
	"testing"
	"time"

	"example.com/football-companion/services/gateway/internal/factsclient"
)

func intp(v int) *int { return &v }

func TestBuildConfirmedGivesScore(t *testing.T) {
	sess := &Session{ID: "s-1", MatchID: "m-1", State: "active", SpoilerMode: "strict"}
	facts := &factsclient.Snapshot{MatchID: "m-1", Version: 42, Completeness: "confirmed",
		ScoreHome: intp(1), ScoreAway: intp(0)}

	got := Build(sess, facts, nil, time.Now())
	if got.FactStatus != StatusConfirmed {
		t.Fatalf("事实状态应为 confirmed，得到 %s", got.FactStatus)
	}
	if got.SnapshotVersion != 42 {
		t.Fatalf("版本必须透传，得到 %d", got.SnapshotVersion)
	}
	if got.Score == nil || got.Score.Home == nil || *got.Score.Home != 1 {
		t.Fatalf("已确认时必须给比分: %+v", got.Score)
	}
	if got.DeliveryPolicy != "hold_key_events" {
		t.Fatalf("严格保护应为 hold_key_events，得到 %s", got.DeliveryPolicy)
	}
}

func TestBuildWaitingNeverFakesZeroZero(t *testing.T) {
	sess := &Session{ID: "s-1", MatchID: "m-1", State: "active", SpoilerMode: "balanced"}
	facts := &factsclient.Snapshot{MatchID: "m-1", Version: 3, Completeness: "waiting",
		ScoreHome: intp(0), ScoreAway: intp(0)}

	got := Build(sess, facts, nil, time.Now())
	if got.FactStatus != StatusWaiting {
		t.Fatalf("应为 waiting，得到 %s", got.FactStatus)
	}
	if got.Score != nil {
		t.Fatalf("未知时不得给比分（尤其是 0:0）: %+v", got.Score)
	}
}

func TestBuildFactsUnavailableDegrades(t *testing.T) {
	sess := &Session{ID: "s-1", MatchID: "m-1", State: "active", SpoilerMode: "fast"}
	got := Build(sess, nil, factsclient.ErrUnavailable, time.Now())
	if got.FactStatus != StatusUnavailable {
		t.Fatalf("应降级为 unavailable，得到 %s", got.FactStatus)
	}
	if got.Score != nil {
		t.Fatal("不可用时不得给比分")
	}
	if got.Notice == "" {
		t.Fatal("降级必须给说明")
	}
}

func TestBuildEndedSessionHasNoPolicy(t *testing.T) {
	sess := &Session{ID: "s-1", MatchID: "m-1", State: "ended", SpoilerMode: "strict"}
	facts := &factsclient.Snapshot{Version: 9, Completeness: "confirmed", ScoreHome: intp(2), ScoreAway: intp(1)}

	got := Build(sess, facts, nil, time.Now())
	if got.DeliveryPolicy != "" {
		t.Fatalf("结束后不得有投递策略，得到 %q", got.DeliveryPolicy)
	}
	if got.Score != nil {
		t.Fatal("结束后不返回可送达内容")
	}
}

func TestPolicyByMode(t *testing.T) {
	cases := map[string]string{
		"strict":   "hold_key_events",
		"balanced": "deliver_low_disturbance",
		"fast":     "deliver_confirmed_only",
	}
	for mode, want := range cases {
		if got := policyFor(mode); got != want {
			t.Fatalf("%s 应为 %s，得到 %s", mode, want, got)
		}
	}
}

func TestMapCompleteness(t *testing.T) {
	cases := []struct{ completeness, state, want string }{
		{"confirmed", "confirmed", StatusConfirmed},
		{"conflicted", "conflicted", StatusConflicted},
		{"corrected", "confirmed", StatusCorrected},
		{"retracted", "waiting", StatusWaiting},
		{"", "confirmed", StatusConfirmed},
		{"", "unavailable", StatusUnavailable},
		{"", "", StatusWaiting},
	}
	for _, c := range cases {
		if got := mapCompleteness(c.completeness, c.state); got != c.want {
			t.Fatalf("%q/%q 应为 %s，得到 %s", c.completeness, c.state, c.want, got)
		}
	}
}
