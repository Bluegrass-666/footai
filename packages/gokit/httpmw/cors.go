// Package httpmw 提供与业务无关的 HTTP 中间件。
package httpmw

import (
	"net/http"
	"strings"
)

// CORS 只放行显式配置的来源，用于本机开发时用户端跨端口访问。
// 未配置或来源不匹配时不返回任何 CORS 头——浏览器会拒绝跨域请求，这是预期行为。
func CORS(allowedOrigins []string) func(http.Handler) http.Handler {
	allowed := make(map[string]bool, len(allowedOrigins))
	for _, origin := range allowedOrigins {
		o := strings.TrimSpace(origin)
		if o != "" {
			allowed[o] = true
		}
	}

	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			origin := r.Header.Get("Origin")
			if origin != "" && allowed[origin] {
				h := w.Header()
				h.Set("Access-Control-Allow-Origin", origin)
				h.Set("Vary", "Origin")
				h.Set("Access-Control-Allow-Methods", "GET, POST, PATCH, OPTIONS")
				// X-Watch-Session 是会话绑定头（控制、资料、问答端点都要求）；漏了它，
				// 浏览器会在预检阶段拦掉所有带该头的跨端口请求。加头时同步改这里与测试。
				h.Set("Access-Control-Allow-Headers", "Content-Type, X-Request-Id, Idempotency-Key, X-Watch-Session")
				h.Set("Access-Control-Max-Age", "600")
			}
			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
