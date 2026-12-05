package httpapi

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"example.com/football-companion/services/tts/internal/audiostream"
)

type countingSynth struct{ calls int32 }

func (c *countingSynth) Synthesize(ctx context.Context, text string, maxMs int) ([]byte, int, error) {
	atomic.AddInt32(&c.calls, 1)
	return []byte("pcm"), 1200, nil
}

func TestWarmSynthesizesOnceAndHitsCache(t *testing.T) {
	eng := &countingSynth{}
	s := New(Config{Synth: eng, Store: audiostream.New(16, time.Minute)})
	mux := http.NewServeMux()
	s.Register(mux)

	body := `{"text":"终场哨响，主队取胜。","lang":"zh"}`
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/speech/warm", strings.NewReader(body)))
	if rec.Code != http.StatusAccepted {
		t.Fatalf("预热应 202，实际 %d: %s", rec.Code, rec.Body.String())
	}
	if atomic.LoadInt32(&eng.calls) != 1 {
		t.Fatalf("首次预热应合成一次，实际 %d", eng.calls)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/speech/warm", strings.NewReader(body)))
	if rec.Code != http.StatusAccepted {
		t.Fatalf("二次预热应 202，实际 %d", rec.Code)
	}
	if atomic.LoadInt32(&eng.calls) != 1 {
		t.Fatalf("二次预热应命中缓存，实际合成 %d 次", eng.calls)
	}
}
