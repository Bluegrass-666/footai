package conn

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"os"
	"sync"
	"testing"

	"net/http"
	"net/http/httptest"

	"example.com/football-companion/services/realtime/internal/gateway"
)

type fakeWriter struct {
	mu   sync.Mutex
	msgs []map[string]any
}

func (f *fakeWriter) write(_ context.Context, v any) error {
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		return err
	}
	f.mu.Lock()
	f.msgs = append(f.msgs, m)
	f.mu.Unlock()
	return nil
}

func (f *fakeWriter) shutdown(_ string) {}

func (f *fakeWriter) messages() []map[string]any {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]map[string]any, len(f.msgs))
	copy(out, f.msgs)
	return out
}

type fakeSource struct {
	mu      sync.Mutex
	version int
	control int
	status  string
}

func (s *fakeSource) set(version, control int, status string) {
	s.mu.Lock()
	s.version, s.control, s.status = version, control, status
	s.mu.Unlock()
}

func (s *fakeSource) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/watch-sessions/{id}", func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		fmt.Fprintf(w, `{"state":"active","control_version":%d}`, s.control)
	})
	mux.HandleFunc("GET /v1/watch-sessions/{id}/snapshot", func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		fmt.Fprintf(w, `{"snapshot_version":%d,"fact_status":%q,"score":{"home":1,"away":0},"safety":{"voice":false,"safety_version":0}}`,
			s.version, s.status)
	})
	return mux
}

func newTestHub(t *testing.T) (*Hub, *fakeSource, *sessionWatch) {
	t.Helper()
	src := &fakeSource{version: 5, control: 1, status: "confirmed"}
	server := httptest.NewServer(src.handler())
	t.Cleanup(server.Close)
	logger := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelError}))
	hub := NewHub(gateway.New(server.URL), logger, NewStats())
	sub := &Subscription{ID: "sub_1", SessionID: "s1", Topic: "watch_session.snapshot_changed", ws: &fakeWriter{}}
	hub.Add(sub, Seed{Valid: true, SnapshotVersion: 5, FactStatus: "confirmed", ControlVersion: 1, State: "active"})
	t.Cleanup(func() { hub.Remove(sub) })
	hub.mu.Lock()
	w := hub.sessions["s1"]
	hub.mu.Unlock()
	return hub, src, w
}

func TestWatcherEmitsOnlyAfterAck(t *testing.T) {
	_, src, w := newTestHub(t)
	writer := w.subs["sub_1"].ws.(*fakeWriter)

	w.poll() // 首次读取只作为基线
	src.set(6, 1, "confirmed")
	w.poll()
	if got := len(writer.messages()); got != 0 {
		t.Fatalf("未确认前不应发送增量，得到 %d 条", got)
	}

	w.subs["sub_1"].Ack()
	src.set(7, 1, "confirmed")
	w.poll()
	msgs := writer.messages()
	if len(msgs) != 1 {
		t.Fatalf("确认后应发送一条增量，得到 %d", len(msgs))
	}
	m := msgs[0]
	if m["topic"] != "watch_session.snapshot_changed" || m["sequence"] != float64(1) {
		t.Fatalf("信封字段不对: %+v", m)
	}
	if m["snapshot_version"] != float64(7) {
		t.Fatalf("快照版本应为 7，得到 %v", m["snapshot_version"])
	}
	payload, _ := m["payload"].(map[string]any)
	if payload["score"] == nil {
		t.Fatalf("payload 应带最小可显示结果: %+v", payload)
	}

	src.set(8, 1, "confirmed")
	w.poll()
	msgs = writer.messages()
	if len(msgs) != 2 || msgs[1]["sequence"] != float64(2) {
		t.Fatalf("序号应递增: %+v", msgs)
	}
}

func TestWatcherControlTopicIsIndependent(t *testing.T) {
	src := &fakeSource{version: 5, control: 1, status: "confirmed"}
	server := httptest.NewServer(src.handler())
	t.Cleanup(server.Close)
	logger := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelError}))
	hub := NewHub(gateway.New(server.URL), logger, NewStats())
	sub := &Subscription{ID: "sub_c", SessionID: "s1", Topic: "watch_session.control_changed", ws: &fakeWriter{}}
	hub.Add(sub, Seed{Valid: true, SnapshotVersion: 5, FactStatus: "confirmed", ControlVersion: 1, State: "active"})
	t.Cleanup(func() { hub.Remove(sub) })
	hub.mu.Lock()
	w := hub.sessions["s1"]
	hub.mu.Unlock()
	sub.Ack()

	w.poll()
	src.set(5, 2, "confirmed")
	w.poll()

	msgs := sub.ws.(*fakeWriter).messages()
	if len(msgs) != 1 || msgs[0]["topic"] != "watch_session.control_changed" {
		t.Fatalf("控制主题应只收到一条控制变化: %+v", msgs)
	}
}
