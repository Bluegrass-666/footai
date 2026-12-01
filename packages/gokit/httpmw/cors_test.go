package httpmw

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// 回归：会话绑定头必须被预检放行，否则浏览器里所有控制/资料请求都会被拦掉。
func TestCORSPreflightAllowsSessionHeader(t *testing.T) {
	next := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Fatal("预检请求不应进入业务处理器")
	})
	h := CORS([]string{"http://127.0.0.1:5173"})(next)

	req := httptest.NewRequest(http.MethodOptions, "/v1/watch-sessions/x/end", nil)
	req.Header.Set("Origin", "http://127.0.0.1:5173")
	req.Header.Set("Access-Control-Request-Method", "POST")
	req.Header.Set("Access-Control-Request-Headers", "x-watch-session,content-type")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)

	if rec.Code != http.StatusNoContent {
		t.Fatalf("预检应返回 204，得到 %d", rec.Code)
	}
	allow := strings.ToLower(rec.Header().Get("Access-Control-Allow-Headers"))
	for _, want := range []string{"x-watch-session", "content-type", "x-request-id", "idempotency-key"} {
		if !strings.Contains(allow, want) {
			t.Fatalf("Access-Control-Allow-Headers 缺少 %q：%q", want, allow)
		}
	}
}

// 未配置的来源不得拿到任何 CORS 头。
func TestCORSRejectsUnknownOrigin(t *testing.T) {
	h := CORS([]string{"http://127.0.0.1:5173"})(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.Header.Set("Origin", "http://evil.invalid")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)

	if got := rec.Header().Get("Access-Control-Allow-Origin"); got != "" {
		t.Fatalf("未知来源不应获得 CORS 头，得到 %q", got)
	}
}
