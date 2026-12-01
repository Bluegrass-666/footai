// D6：新设备恢复（stub）。
//
// 新设备先作为访客进入；生成恢复码只能在已验证主体的个人设备上完成。
// 恢复开始与确认都不返回显示名或其他私人资料，确认成功后才挂接主体。
package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

func registerRecoveryRoutes(mux *http.ServeMux, st *store.Store, logger *slog.Logger) {
	mux.HandleFunc("POST /v1/subjects/me/recovery/codes", handleIssueRecoveryCode(st, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/recovery/start", handleStartRecovery(st, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/recovery/confirm", handleConfirmRecovery(st, logger))
}

func handleIssueRecoveryCode(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"恢复码只能由已建立身份的用户生成")
			return
		}
		code, err := st.IssueRecoveryCode(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusCreated, code)
	}
}

func handleStartRecovery(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if r.PathValue("id") != v.SessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			return
		}
		if !allowAction(w, r, "recovery.start", v.SessionID, recoveryIssuanceLimit, recoveryIssuanceWindow) {
			return
		}
		var req struct {
			SubjectID string `json:"subject_id"`
			Code      string `json:"code"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if strings.TrimSpace(req.SubjectID) == "" || strings.TrimSpace(req.Code) == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "recovery_input_required",
				"需要身份标识与恢复码")
			return
		}
		ch, err := st.StartRecovery(r.Context(), v.SessionID, req.SubjectID, strings.TrimSpace(req.Code))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		// 只返回挑战本身：确认前不预览显示名或任何资料
		httpx.WriteJSON(w, http.StatusAccepted, ch)
	}
}

func handleConfirmRecovery(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if r.PathValue("id") != v.SessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			return
		}
		var req struct {
			ChallengeID string `json:"challenge_id"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		sub, err := st.ConfirmRecovery(r.Context(), v.SessionID, strings.TrimSpace(req.ChallengeID))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, sub)
	}
}
