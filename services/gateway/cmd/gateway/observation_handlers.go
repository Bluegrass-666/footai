// D4：用户观察入口。观察只服务本场，不进入公共事实与任何公开接口。
package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

func handleCreateObservation(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if r.PathValue("id") != v.SessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			return
		}
		if !allowAction(w, r, "observation.create", v.SessionID, observationLimit, observationWindow) {
			return
		}
		var req struct {
			Content string `json:"content"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		content := strings.TrimSpace(req.Content)
		if content == "" || len([]rune(content)) > 500 {
			httpx.WriteError(w, r, http.StatusBadRequest, "content_invalid", "观察内容需要 1–500 字")
			return
		}
		obs, err := st.CreateObservation(r.Context(), v.SessionID, content)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusCreated, obs)
	}
}

func handleListObservations(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if r.PathValue("id") != v.SessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			return
		}
		items, err := st.ListObservations(r.Context(), v.SessionID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"observations": items})
	}
}
