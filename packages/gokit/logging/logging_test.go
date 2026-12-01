package logging

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestMiddlewareGeneratesAndPropagatesRequestID(t *testing.T) {
	var inHandler string
	h := Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		inHandler = RequestID(r.Context())
		if got := r.Header.Get("X-Request-Id"); got != inHandler || got == "" {
			t.Fatalf("请求头与 context 不一致: header=%q ctx=%q", got, inHandler)
		}
	}), New("test", "error"))

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/x", nil))

	if inHandler == "" {
		t.Fatal("应生成 request_id")
	}
	if got := rec.Header().Get("X-Request-Id"); got != inHandler {
		t.Fatalf("响应头 request_id=%q，期望 %q", got, inHandler)
	}
}

func TestMiddlewareReusesInboundRequestID(t *testing.T) {
	const inbound = "req-abc-123"
	var inHandler string
	h := Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		inHandler = RequestID(r.Context())
	}), New("test", "error"))

	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	req.Header.Set("X-Request-Id", inbound)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)

	if inHandler != inbound {
		t.Fatalf("context=%q，期望沿用 %q", inHandler, inbound)
	}
	if got := rec.Header().Get("X-Request-Id"); got != inbound {
		t.Fatalf("响应头=%q，期望沿用 %q", got, inbound)
	}
}
