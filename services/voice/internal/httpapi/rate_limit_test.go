package httpapi

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"example.com/football-companion/packages/gokit/ratelimit"
)

func TestAllowTurnCreateLimits(t *testing.T) {
	a := &API{limiter: ratelimit.New()}
	const session = "s-voice-limit"
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !a.allowTurnCreate(w, r, session) {
			return
		}
		w.WriteHeader(http.StatusOK)
	})

	for i := 0; i < voiceTurnLimit; i++ {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/voice-turns", nil))
		if rec.Code != http.StatusOK {
			t.Fatalf("第 %d 次应允许，实际 %d", i+1, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/voice-turns", nil))
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("第 %d 次应被拒，实际 %d", voiceTurnLimit+1, rec.Code)
	}
	if rec.Header().Get("Retry-After") == "" {
		t.Fatal("超限响应应带 Retry-After")
	}
	if !strings.Contains(rec.Body.String(), "too_many_requests") {
		t.Fatalf("错误码应为 too_many_requests，实际 %s", rec.Body.String())
	}
}
