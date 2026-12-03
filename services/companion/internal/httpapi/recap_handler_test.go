package httpapi

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/llm"
)

type fakeCompleter struct {
	text string
	err  error
}

func (f fakeCompleter) Complete(context.Context, llm.Request) (string, error) {
	return f.text, f.err
}

const recapReply = `{"reply_text":"本场结束了。比分 2:1，王五换下赵六。","reply_class":"recap","fact_claims":[{"slot":"substitution"}],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`

func recapServer(t *testing.T, snapshotJSON, sessionJSON string, completer llm.Completer) *Server {
	t.Helper()
	gw := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, sessionJSON)
	}))
	t.Cleanup(gw.Close)
	var factsURL string
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.URL.Path, "/companion-snapshot") {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, snapshotJSON)
	}))
	t.Cleanup(facts.Close)
	factsURL = facts.URL

	return New(Config{
		Store:    newFakeStore(),
		Sessions: gatewayclient.New(gw.URL),
		Facts:    factsclient.New(factsURL),
		LLM:      completer,
		Mode:     llm.ModeStub,
		Logger:   slog.New(slog.NewTextHandler(io.Discard, nil)),
	})
}

func snapshotWith(events, pending string) string {
	return `{"match_id":"m-1","snapshot_version":"fact-v5","visibility":"eligible-for-this-session","state":"confirmed","ledger_position":9,"score":{"home":2,"away":1},"confirmed_slots":[],"pending_slots":[` + pending + `],"corrections":[],"recent_events":[` + events + `],"slot_coverage":"match_stage,goal_event,match_end,card_event,substitution,referee_decision","rendering_rule":"Never convert pending into a conclusion."}`
}

func TestRecapReturnsModelText(t *testing.T) {
	snap := snapshotWith(
		`{"event_key":"substitution:sub-1","slot":"substitution","kind":"substitution","status":"confirmed","minute":20,"team":"home","detail":{"player_in":"王五","player_out":"赵六"},"position":4}`,
		"")
	s := recapServer(t, snap, activeSession, fakeCompleter{text: recapReply})
	rec := do(s, "POST", "/v1/session-recaps", `{"session_id":"s-1"}`, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d: %s", rec.Code, rec.Body.String())
	}
	body := rec.Body.String()
	if !strings.Contains(body, "王五换下赵六") || !strings.Contains(body, `"degraded":false`) {
		t.Fatalf("应返回模型收束: %s", body)
	}
}

func TestRecapDegradesWhenTooLong(t *testing.T) {
	snap := snapshotWith("", "")
	reply := `{"reply_text":"第一句。第二句。第三句。","reply_class":"recap","fact_claims":[],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`
	s := recapServer(t, snap, activeSession, fakeCompleter{text: reply})
	rec := do(s, "POST", "/v1/session-recaps", `{"session_id":"s-1"}`, nil)
	body := rec.Body.String()
	if !strings.Contains(body, "没有可确认的事件") || !strings.Contains(body, `"degraded":true`) {
		t.Fatalf("超长应答必须降级为固定收束: %s", body)
	}
}

func TestRecapDegradesOnPendingClaim(t *testing.T) {
	snap := snapshotWith("", `{"slot":"card_event","reason":"conflict"}`)
	reply := `{"reply_text":"钱七吃到红牌。","reply_class":"recap","fact_claims":[{"slot":"card_event"}],"contains_uncertainty":false,"suggested_presentation":"text_only","follow_up":"none","safety_flags":[]}`
	s := recapServer(t, snap, activeSession, fakeCompleter{text: reply})
	rec := do(s, "POST", "/v1/session-recaps", `{"session_id":"s-1"}`, nil)
	body := rec.Body.String()
	if !strings.Contains(body, `"degraded":true`) {
		t.Fatalf("待确认事件不得进入收束: %s", body)
	}
}

func TestRecapRejectsEndedSession(t *testing.T) {
	snap := snapshotWith("", "")
	ended := `{"session_id":"s-1","match_id":"m-1","state":"ended","quiet":true,"text_only":true,"control_version":8}`
	s := recapServer(t, snap, ended, fakeCompleter{text: recapReply})
	rec := do(s, "POST", "/v1/session-recaps", `{"session_id":"s-1"}`, nil)
	if rec.Code != http.StatusConflict {
		t.Fatalf("已结束会话应 409，得到 %d", rec.Code)
	}
}
