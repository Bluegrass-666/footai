package factsclient

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

const okBody = `{
	"match_id":"m-1","snapshot_version":"fact-v42","visibility":"eligible-for-this-session",
	"state":"confirmed","ledger_position":117,
	"score":{"home":1,"away":0},
	"confirmed_slots":[{"slot":"goal_event","position":98,"summary":"主队进球","minute":63}],
	"pending_slots":[{"slot":"goal_event","reason":"conflict"}],
	"corrections":[],
	"slot_coverage":"match_stage,goal_event,match_end",
	"rendering_rule":"never conclude"}`

func TestGetCompanionSnapshotOK(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/matches/m-1/companion-snapshot" {
			t.Fatalf("路径不对: %s", r.URL.Path)
		}
		if got := r.URL.Query().Get("session_id"); got != "s-1" {
			t.Fatalf("缺少 session_id，得到 %q", got)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(okBody))
	}))
	defer srv.Close()

	sn, err := New(srv.URL).GetCompanionSnapshot(context.Background(), "m-1", "s-1")
	if err != nil {
		t.Fatalf("期望成功: %v", err)
	}
	if sn.SnapshotVersion != "fact-v42" || sn.LedgerPosition != 117 {
		t.Fatalf("字段不对: %+v", sn)
	}
	if len(sn.PendingSlots) != 1 || sn.PendingSlots[0].Reason != "conflict" {
		t.Fatalf("待确认槽位不对: %+v", sn.PendingSlots)
	}
}

func TestGetCompanionSnapshotMatchNotFound(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	}))
	defer srv.Close()

	_, err := New(srv.URL).GetCompanionSnapshot(context.Background(), "m-x", "s-1")
	if !errors.Is(err, ErrMatchNotFound) {
		t.Fatalf("期望 ErrMatchNotFound，得到 %v", err)
	}
}

func TestGetCompanionSnapshotUnreachable(t *testing.T) {
	_, err := New("http://127.0.0.1:1").GetCompanionSnapshot(context.Background(), "m-1", "s-1")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("期望 ErrUnavailable，得到 %v", err)
	}
}

func TestGetCompanionSnapshotRejectsBadShape(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"match_id":"m-1"}`))
	}))
	defer srv.Close()

	_, err := New(srv.URL).GetCompanionSnapshot(context.Background(), "m-1", "s-1")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("缺 snapshot_version 必须视为不可用，得到 %v", err)
	}
}

func TestGetCompanionSnapshotTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		time.Sleep(1500 * time.Millisecond)
		_, _ = w.Write([]byte(`{}`))
	}))
	defer srv.Close()

	start := time.Now()
	_, err := New(srv.URL).GetCompanionSnapshot(context.Background(), "m-1", "s-1")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("期望 ErrUnavailable，得到 %v", err)
	}
	if elapsed := time.Since(start); elapsed > 1200*time.Millisecond {
		t.Fatalf("超时未生效，耗时 %v", elapsed)
	}
}
