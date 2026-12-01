package httpx

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"example.com/football-companion/packages/gokit/logging"
)

func TestWriteErrorUsesContextRequestID(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	req = req.WithContext(logging.WithRequestID(req.Context(), "req-ctx-1"))
	rec := httptest.NewRecorder()

	WriteError(rec, req, http.StatusBadRequest, "bad_request", "请求格式不正确")

	var body ErrorBody
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("解析错误体失败: %v", err)
	}
	if body.RequestID != "req-ctx-1" {
		t.Fatalf("request_id=%q，期望 req-ctx-1", body.RequestID)
	}
}

func TestPropagateRequestID(t *testing.T) {
	ctx := logging.WithRequestID(t.Context(), "req-1")
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	PropagateRequestID(ctx, req)
	if got := req.Header.Get("X-Request-Id"); got != "req-1" {
		t.Fatalf("header=%q，期望 req-1", got)
	}

	req2 := httptest.NewRequest(http.MethodGet, "/x", nil)
	PropagateRequestID(t.Context(), req2)
	if got := req2.Header.Get("X-Request-Id"); got != "" {
		t.Fatalf("无上下文时不应写入，实际 %q", got)
	}
}
