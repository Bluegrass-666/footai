package main

import (
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
)

// sessionBound 校验会话凭据：请求头必须存在，且与路径中的会话标识一致。
// 通过时返回会话 ID；未通过时已写好错误响应。
//
// 只校验凭据，不判断显示方式与状态：共享大屏仍可结束、静音与切回个人显示；
// 已结束或已删除的会话交给 store 返回原有的 409/410。
// 不一致返回 404 而不是 403，避免变成"这个会话是否存在"的探测口。
func sessionBound(w http.ResponseWriter, r *http.Request) (string, bool) {
	id := r.PathValue("id")
	got := strings.TrimSpace(r.Header.Get(headerSession))
	if got == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required",
			"需要本场会话标识才能操作")
		return "", false
	}
	if got != id {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found",
			"没有找到这个本场会话")
		return "", false
	}
	return id, true
}
