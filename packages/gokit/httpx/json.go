// Package httpx 提供与业务无关的 JSON 响应工具。
package httpx

import (
	"encoding/json"
	"net/http"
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
func WriteError(w http.ResponseWriter, r *http.Request, status int, code, message string) {
	reqID := ""
	if r != nil {
		reqID = r.Header.Get("X-Request-Id")
	}
	WriteJSON(w, status, ErrorBody{Code: code, Message: message, RequestID: reqID})
}
