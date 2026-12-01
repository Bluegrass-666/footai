package main

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/operator"
	"example.com/football-companion/services/facts/internal/store"
)

// adminOnly 是本机管理端点的唯一门：token 为空或不匹配一律 404。
// 非 local 环境不会注册这些路由（见 main），因此对外不存在。
func adminOnly(token string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		got := r.Header.Get("X-Admin-Token")
		if token == "" || subtle.ConstantTimeCompare([]byte(got), []byte(token)) != 1 {
			httpx.WriteError(w, r, http.StatusNotFound, "not_found", "资源不存在")
			return
		}
		next(w, r)
	}
}

func handleGetConflict(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := st.GetCluster(r.Context(), r.PathValue("id"))
		if err != nil {
			if errors.Is(err, store.ErrClusterNotFound) {
				httpx.WriteError(w, r, http.StatusNotFound, "cluster_not_found", "没有找到这个冲突簇")
				return
			}
			logger.Error("读取冲突簇失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "冲突信息暂时不可用，请稍后再试")
			return
		}
		if op := operator.FromRequest(r); op != nil && !op.InScope(c.MatchID) {
			httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "这个场次不在你的授权范围内")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, c)
	}
}

func handleDecideConflict(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
		if key == "" {
			httpx.WriteError(w, r, http.StatusBadRequest,
				"idempotency_key_required", "裁决必须带 Idempotency-Key")
			return
		}

		cluster, err := st.GetCluster(r.Context(), r.PathValue("id"))
		if err != nil {
			if errors.Is(err, store.ErrClusterNotFound) {
				httpx.WriteError(w, r, http.StatusNotFound, "cluster_not_found", "没有找到这个冲突簇")
				return
			}
			logger.Error("读取冲突簇失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "冲突信息暂时不可用，请稍后再试")
			return
		}
		if op := operator.FromRequest(r); op != nil && !op.InScope(cluster.MatchID) {
			httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "这个场次不在你的授权范围内")
			return
		}

		var req store.DecisionRequest
		body := http.MaxBytesReader(w, r.Body, 1<<16)
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
			return
		}
		req.Reason = strings.TrimSpace(req.Reason)
		if len([]rune(req.Reason)) > 200 {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "reason 超过 200 字")
			return
		}

		res, err := st.DecideConflict(r.Context(), r.PathValue("id"), req, key, "admin")
		if err != nil {
			switch {
			case errors.Is(err, store.ErrClusterNotFound):
				httpx.WriteError(w, r, http.StatusNotFound, "cluster_not_found", "没有找到这个冲突簇")
			case errors.Is(err, store.ErrClusterResolved):
				httpx.WriteError(w, r, http.StatusConflict,
					"cluster_resolved", "该冲突已有裁决结果")
			case errors.Is(err, store.ErrInvalidDecision), errors.Is(err, store.ErrNotMember):
				httpx.WriteError(w, r, http.StatusBadRequest, "invalid_decision", err.Error())
			default:
				logger.Error("裁决失败", "err", err.Error())
				httpx.WriteError(w, r, http.StatusServiceUnavailable,
					"dependency_unavailable", "裁决暂时无法完成，请稍后再试")
			}
			return
		}
		httpx.WriteJSON(w, http.StatusOK, res)
	}
}
