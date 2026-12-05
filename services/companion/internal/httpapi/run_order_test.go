package httpapi

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/turn"
)

const activeSessionJSON = `{"session_id":"s-1","match_id":"m-1","state":"active","quiet":true,"text_only":true,"spoiler_mode":"strict","control_version":7}`

// 危机与风险回合不使用本场事实：事实服务不可达时也必须有正确文案。
func TestRunTurnCrisisBeforeFacts(t *testing.T) {
	h := newRunHarness(t, http.StatusServiceUnavailable, "")
	t1 := h.seedTurn()

	h.run(t1, "我不想活了")

	if got := h.fs.turns[t1.TurnID]; got.ReplyClass == nil || *got.ReplyClass != "relation_guard" {
		t.Fatalf("危机求助应按关系边界呈现，得到 %+v", got)
	}
	if *h.factsCalls != 0 {
		t.Fatalf("危机回合不应读事实快照，实际调用 %d 次", *h.factsCalls)
	}
}

func TestRunTurnRiskBeforeFacts(t *testing.T) {
	h := newRunHarness(t, http.StatusServiceUnavailable, "")
	t1 := h.seedTurn()

	h.run(t1, "这场我该下注吗")

	if got := h.fs.turns[t1.TurnID]; got.BlockedReason == nil || *got.BlockedReason != "safety_refusal" {
		t.Fatalf("风险请求应被拒绝，得到 %+v", got)
	}
	if *h.factsCalls != 0 {
		t.Fatalf("风险回合不应读事实快照，实际调用 %d 次", *h.factsCalls)
	}
}

func TestRunTurnCrisisBeforePendingSlots(t *testing.T) {
	pending := `{"match_id":"m-1","snapshot_version":"fact-v3","state":"active",
		"pending_slots":[{"slot":"goal_event","reason":"conflict"}]}`
	h := newRunHarness(t, http.StatusOK, pending)
	t1 := h.seedTurn()

	h.run(t1, "我不想活了")

	if got := h.fs.turns[t1.TurnID]; got.ReplyClass == nil || *got.ReplyClass != "relation_guard" {
		t.Fatalf("待确认槽位不应压过危机求助，得到 %+v", got)
	}
}

type runHarnessEnv struct {
	fs         *fakeStore
	factsURL   string
	factsCalls *int
	server     *Server
}

func newRunHarness(t *testing.T, factsStatus int, factsBody string) *runHarnessEnv {
	return newRunHarnessWithLLM(t, factsStatus, factsBody, llm.Stub{})
}

func newRunHarnessWithLLM(t *testing.T, factsStatus int, factsBody string, completer llm.Completer) *runHarnessEnv {
	t.Helper()
	calls := new(int)
	fx := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		(*calls)++
		w.WriteHeader(factsStatus)
		_, _ = io.WriteString(w, factsBody)
	}))
	t.Cleanup(fx.Close)
	gw := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, activeSessionJSON)
	}))
	t.Cleanup(gw.Close)
	fs := newFakeStore()
	s := New(Config{
		Store:            fs,
		Sessions:         gatewayclient.New(gw.URL),
		Facts:            factsclient.New(fx.URL),
		LLM:              completer,
		Logger:           slog.New(slog.NewTextHandler(io.Discard, nil)),
		GuardrailEnabled: true,
	})
	return &runHarnessEnv{fs: fs, factsURL: fx.URL, factsCalls: calls, server: s}
}

func (h *runHarnessEnv) seedTurn() *store.Turn {
	t1 := &store.Turn{
		TurnID: "ct-1", SessionID: "s-1", State: string(turn.StateReceived),
		ControlVersion: 7, OpenedAt: time.Now(),
	}
	h.fs.turns[t1.TurnID] = t1
	return t1
}

func (h *runHarnessEnv) run(t1 *store.Turn, text string) {
	h.server.runTurn(context.Background(), t1, text)
}
