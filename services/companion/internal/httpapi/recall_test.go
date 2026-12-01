package httpapi

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/store"
)

func recallServer(t *testing.T, calls *int32, status int, body string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/recall-context" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		atomic.AddInt32(calls, 1)
		w.WriteHeader(status)
		_, _ = io.WriteString(w, body)
	}))
	t.Cleanup(srv.Close)
	return srv
}

// 开关关闭时一次也不请求召回：本地行为必须与 CP2 完全一致。
func TestRecallNotRequestedWhenDisabled(t *testing.T) {
	var calls int32
	srv := recallServer(t, &calls, http.StatusOK, `{"items":[],"recall_version":"0.0"}`)
	s := New(Config{
		Store:         newFakeStore(),
		Sessions:      gatewayclient.New(srv.URL),
		Logger:        slog.New(slog.NewTextHandler(io.Discard, nil)),
		RecallEnabled: false,
	})
	rc := s.recallFor(context.Background(), &store.Turn{TurnID: "ct-1", SessionID: "s-1"}, "fact_lookup", false)
	if got := atomic.LoadInt32(&calls); got != 0 {
		t.Fatalf("关闭时仍请求了召回 %d 次", got)
	}
	if rc.Version != "0.0" || len(rc.Items) != 0 {
		t.Fatalf("关闭时应返回空召回: %+v", rc)
	}
}

// 打开时拉取一次，并且只把类别与版本带进后续流程。
func TestRecallRequestedWhenEnabled(t *testing.T) {
	var calls int32
	srv := recallServer(t, &calls, http.StatusOK,
		`{"items":[{"kind":"info_density","purpose":"信息密度","recalled_because":"你选过","needs_review":true}],"recall_version":"2.0"}`)
	s := New(Config{
		Store:         newFakeStore(),
		Sessions:      gatewayclient.New(srv.URL),
		Logger:        slog.New(slog.NewTextHandler(io.Discard, nil)),
		RecallEnabled: true,
	})
	rc := s.recallFor(context.Background(), &store.Turn{TurnID: "ct-1", SessionID: "s-1"}, "fact_lookup", false)
	if got := atomic.LoadInt32(&calls); got != 1 {
		t.Fatalf("召回请求次数 = %d, want 1", got)
	}
	if rc.Version != "2.0" || len(rc.Items) != 1 || rc.Items[0].Kind != "info_density" {
		t.Fatalf("召回结果不符: %+v", rc)
	}
}

// gateway 拒绝或不可用时按无记忆作答，不向上抛错、不阻塞文字。
func TestRecallFailureFallsBackToEmpty(t *testing.T) {
	var calls int32
	srv := recallServer(t, &calls, http.StatusConflict, `{"code":"DELETE_IN_PROGRESS"}`)
	s := New(Config{
		Store:         newFakeStore(),
		Sessions:      gatewayclient.New(srv.URL),
		Logger:        slog.New(slog.NewTextHandler(io.Discard, nil)),
		RecallEnabled: true,
	})
	rc := s.recallFor(context.Background(), &store.Turn{TurnID: "ct-1", SessionID: "s-1"}, "fact_lookup", false)
	if got := atomic.LoadInt32(&calls); got != 1 {
		t.Fatalf("召回请求次数 = %d, want 1", got)
	}
	if rc.Version != "0.0" || len(rc.Items) != 0 {
		t.Fatalf("失败时应回落为空召回: %+v", rc)
	}
}
