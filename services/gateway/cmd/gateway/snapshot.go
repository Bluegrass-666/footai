// 会话级快照端点：组合会话属性与 facts 公开投影。
package main

import (
	"errors"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/factsclient"
	"example.com/football-companion/services/gateway/internal/snapshot"
	"example.com/football-companion/services/gateway/internal/store"
)

func handleSessionSnapshot(st *store.Store, fc *factsclient.Client, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sessionID := r.PathValue("id")
		sess, err := st.GetSession(r.Context(), sessionID)
		if err != nil {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
			return
		}

		// 事实侧失败不阻断会话信息：降级为 unavailable，不返回上一次的比分。
		var facts *factsclient.Snapshot
		var factsErr error
		if sess.State == "active" || sess.State == "paused" {
			facts, factsErr = fc.Get(r.Context(), sess.MatchID)
			if factsErr != nil && !errors.Is(factsErr, factsclient.ErrMatchNotFound) {
				logger.Warn("读取事实快照失败，降级", "err", factsErr.Error())
			}
		}

		resp := snapshot.Build(&snapshot.Session{
			ID: sess.ID, MatchID: sess.MatchID, State: sess.State, SpoilerMode: sess.SpoilerMode,
		}, facts, factsErr, time.Now())

		status := http.StatusOK
		if sess.State == "ended" || sess.State == "deleted" {
			status = http.StatusGone
		}
		httpx.WriteJSON(w, status, resp)
	}
}

// factsBaseURL 读取 facts 地址；缺省值只适用于本机开发。
func factsBaseURL() string {
	if v := strings.TrimSpace(os.Getenv("FACTS_BASE_URL")); v != "" {
		return v
	}
	return "http://127.0.0.1:8081"
}
