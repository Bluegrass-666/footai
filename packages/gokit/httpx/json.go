// Package httpx 提供与业务无关的 JSON 响应工具。
package httpx

import (
	"context"
	"encoding/json"
	"net/http"

	"example.com/football-companion/packages/gokit/logging"
)

// WriteJSON 写出 JSON 响应。
func WriteJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// ErrorBody 是统一错误结构，与 packages/contracts/openapi 保持一致。
type ErrorBody struct {
	Code      string `json:"code"`
	Message   string `json:"message"`
	RequestID string `json:"request_id"`
}

// WriteError 写出统一错误结构，不含堆栈与内部地址。
// request_id 优先取请求头，其次取 context；两者都缺失时为空。
func WriteError(w http.ResponseWriter, r *http.Request, status int, code, message string) {
	reqID := ""
	if r != nil {
		reqID = r.Header.Get("X-Request-Id")
		if reqID == "" {
			reqID = logging.RequestID(r.Context())
		}
	}
	WriteJSON(w, status, ErrorBody{Code: code, Message: message, RequestID: reqID})
}

// PropagateRequestID 把 context 中的请求标识写入出站请求头。
// 只用于站内服务调用；外部模型或 ASR 供应商不调用它。
func PropagateRequestID(ctx context.Context, req *http.Request) {
	if req == nil {
		return
	}
	if id := logging.RequestID(ctx); id != "" {
		req.Header.Set("X-Request-Id", id)
	}
}
