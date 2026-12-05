package main

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"example.com/football-companion/services/gateway/internal/store"
)

type fakeSessions struct {
	sess *store.Session
	err  error
}

func (f fakeSessions) GetSessionReadOnly(ctx context.Context, id string) (*store.Session, error) {
	if f.err != nil {
		return nil, f.err
	}
	return f.sess, nil
}

func newTestProxy(t *testing.T, sessions sessionLookup, facts *httptest.Server) *replayProxy {
	t.Helper()
	p := &replayProxy{
		sessions: sessions,
		factsURL: facts.URL,
		token:    "test-token",
		client:   facts.Client(),
		logger:   slog.New(slog.NewTextHandler(io.Discard, nil)),
	}
	return p
}

func doReplay(t *testing.T, p *replayProxy, pathID, headerID, body string) *httptest.ResponseRecorder {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/watch-sessions/{id}/replay", p.handleStart)

	req := httptest.NewRequest(http.MethodPost, "/v1/watch-sessions/"+pathID+"/replay",
		strings.NewReader(body))
	if headerID != "" {
		req.Header.Set(headerSession, headerID)
	}
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func TestReplayProxyRequiresSessionHeader(t *testing.T) {
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("缺会话头时不应转发到 facts")
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)
	rec := doReplay(t, p, "s-1", "", `{}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("缺会话头应 400，实际 %d", rec.Code)
	}
}

func TestReplayProxyRejectsMismatchedSession(t *testing.T) {
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("会话不一致时不应转发到 facts")
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)
	rec := doReplay(t, p, "s-1", "s-other", `{}`)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("会话不一致应 404，实际 %d", rec.Code)
	}
}

func TestReplayProxyForwardsMatchFromSession(t *testing.T) {
	var got struct {
		MatchID string `json:"match_id"`
	}
	var gotToken string
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotToken = r.Header.Get("X-Admin-Token")
		_ = json.NewDecoder(r.Body).Decode(&got)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"replay_id":"rp-1","match_id":"m-1","started_at":"2026-12-05T00:00:00Z","speed":0.15,"duration_minutes":90}`))
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)
	rec := doReplay(t, p, "s-1", "s-1", `{"speed":5}`)

	if rec.Code != http.StatusOK {
		t.Fatalf("应 200，实际 %d: %s", rec.Code, rec.Body.String())
	}
	if got.MatchID != "m-1" {
		t.Fatalf("场次应来自会话，实际 %q", got.MatchID)
	}
	if gotToken != "test-token" {
		t.Fatalf("应带管理令牌，实际 %q", gotToken)
	}
	if !strings.Contains(rec.Body.String(), "rp-1") {
		t.Fatalf("应原样返回 facts 响应: %s", rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), `"speed":0.15`) ||
		!strings.Contains(rec.Body.String(), `"duration_minutes":90`) {
		t.Fatalf("时钟字段应原样透传: %s", rec.Body.String())
	}
}

func TestReplayProxyPassthroughConflict(t *testing.T) {
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusConflict)
		_, _ = w.Write([]byte(`{"code":"replay_in_progress","replay_id":"rp-1"}`))
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)
	rec := doReplay(t, p, "s-1", "s-1", `{}`)

	if rec.Code != http.StatusConflict {
		t.Fatalf("应透传 409，实际 %d", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), "replay_in_progress") {
		t.Fatalf("应透传冲突体: %s", rec.Body.String())
	}
}

func TestReplayProxyFactsUnavailable(t *testing.T) {
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	url := facts.URL
	facts.Close() // 关掉以模拟依赖不可达

	p := &replayProxy{
		sessions: fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}},
		factsURL: url,
		token:    "test-token",
		client:   &http.Client{},
		logger:   slog.New(slog.NewTextHandler(io.Discard, nil)),
	}
	rec := doReplay(t, p, "s-1", "s-1", `{}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("依赖不可达应 503，实际 %d", rec.Code)
	}
}

func TestReplayProxyStatusPassthrough(t *testing.T) {
	var gotToken string
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			t.Errorf("应使用 GET，实际 %s", r.Method)
		}
		if r.URL.Path != "/v1/admin/replays/m-1" {
			t.Errorf("场次应来自会话: %s", r.URL.Path)
		}
		gotToken = r.Header.Get("X-Admin-Token")
		_, _ = w.Write([]byte(`{"match_id":"m-1","running":true,"elapsed_minutes":12.5,"speed":0.15,"duration_minutes":90}`))
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/watch-sessions/{id}/replay", p.handleStatus)
	req := httptest.NewRequest(http.MethodGet, "/v1/watch-sessions/s-1/replay", nil)
	req.Header.Set(headerSession, "s-1")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("应 200，实际 %d", rec.Code)
	}
	if gotToken != "test-token" {
		t.Fatalf("应带管理令牌，实际 %q", gotToken)
	}
	if !strings.Contains(rec.Body.String(), `"running":true`) ||
		!strings.Contains(rec.Body.String(), `"elapsed_minutes":12.5`) {
		t.Fatalf("状态应原样透传: %s", rec.Body.String())
	}
}

func TestReplayProxyStatusRequiresSession(t *testing.T) {
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("缺会话头时不应转发")
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{sess: &store.Session{ID: "s-1", MatchID: "m-1"}}, facts)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/watch-sessions/{id}/replay", p.handleStatus)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/watch-sessions/s-1/replay", nil))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("缺会话头应 400，实际 %d", rec.Code)
	}
}

func TestStopReplayPostsCancel(t *testing.T) {
	var called bool
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/cancel") {
			called = true
			w.WriteHeader(http.StatusAccepted)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{}, facts)
	p.stopReplay(context.Background(), "m-1")
	if !called {
		t.Fatal("停止回放应调用 cancel")
	}
}

func TestFinishReplayPostsFinish(t *testing.T) {
	var gotPath string
	facts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		w.WriteHeader(http.StatusAccepted)
	}))
	defer facts.Close()

	p := newTestProxy(t, fakeSessions{}, facts)
	p.finishReplay(context.Background(), "m-1")
	if gotPath != "/v1/admin/replays/m-1/finish" {
		t.Fatalf("结束本场应调用 finish，实际 %q", gotPath)
	}
}

func TestStopReplayNoopWithoutProxy(t *testing.T) {
	var p *replayProxy
	p.stopReplay(context.Background(), "m-1") // 不 panic 即可
}
