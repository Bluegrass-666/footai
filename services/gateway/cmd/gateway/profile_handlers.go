// D3：身份与资料入口。
//
// 只有在 FEATURE_STABLE_IDENTITY=true 时才注册；默认关闭时整条路径不可达（404）。
// 所有私人资料请求必须带 X-Watch-Session，共享显示下服务端直接拒绝，
// 不依赖前端隐藏字段。
package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

const (
	headerSession = "X-Watch-Session"
	headerIdemKey = "Idempotency-Key"
	maxBodyBytes  = 64 * 1024
)

var allowedPreferenceKinds = map[string]bool{
	"info_density":       true,
	"sound_mode":         true,
	"low_motion_default": true,
	"quiet_default":      true,
	"team_preference":    true,
	"explains_terms":     true,
}

// preferenceValueValid 校验固定形状的偏好内容。
//
// 两类观赛偏好在库里分别落到 team_id / explains_terms 列，形状不对会让
// 写入以数据库错误收场（用户看到 503）；这里提前拦成 4xx。
func preferenceValueValid(kind string, raw json.RawMessage) bool {
	switch kind {
	case "explains_terms":
		var v bool
		return json.Unmarshal(raw, &v) == nil
	case "team_preference":
		var v struct {
			TeamID string `json:"team_id"`
		}
		if err := json.Unmarshal(raw, &v); err != nil {
			return false
		}
		return strings.TrimSpace(v.TeamID) != ""
	default:
		return true
	}
}

func registerProfileRoutes(mux *http.ServeMux, st *store.Store, logger *slog.Logger, relationshipEnabled bool) {
	mux.HandleFunc("POST /v1/watch-sessions/{id}/identity-requests", handleIdentityRequest(st, logger))
	mux.HandleFunc("POST /v1/identity-confirmations/{id}", handleIdentityConfirm(st, logger))
	mux.HandleFunc("GET /v1/subjects/me", handleGetMe(st, logger))
	mux.HandleFunc("DELETE /v1/subjects/me", handleDeleteMe(st, logger))

	mux.HandleFunc("GET /v1/preferences", handleListPreferences(st, logger))
	mux.HandleFunc("POST /v1/preferences", handleCreatePreference(st, logger, relationshipEnabled))
	mux.HandleFunc("PATCH /v1/preferences/{id}", handleUpdatePreference(st, logger))
	mux.HandleFunc("DELETE /v1/preferences/{id}", handleDeletePreference(st, logger))

	mux.HandleFunc("GET /v1/reminders", handleListReminders(st, logger))
	mux.HandleFunc("POST /v1/reminders", handleCreateReminder(st, logger))
	mux.HandleFunc("DELETE /v1/reminders/{id}", handleCancelReminder(st, logger))

	mux.HandleFunc("GET /v1/shared-records", handleListSharedRecords(st, logger))
	mux.HandleFunc("POST /v1/shared-records", handleCreateSharedRecord(st, logger))
	mux.HandleFunc("DELETE /v1/shared-records/{id}", handleDeleteSharedRecord(st, logger))
}

// personalContext 解析本场会话并执行共享环境与删除态检查。
// 已结束的会话仍可用于管理自己的资料；已删除的会话一律 410。
func personalContext(w http.ResponseWriter, r *http.Request, st *store.Store, logger *slog.Logger) (*store.Viewer, bool) {
	sessionID := strings.TrimSpace(r.Header.Get(headerSession))
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required",
			"需要本场会话标识才能访问私人资料")
		return nil, false
	}
	v, err := st.GetViewer(r.Context(), sessionID)
	if err != nil {
		writeProfileError(w, r, logger, err)
		return nil, false
	}
	if v.DisplayMode == "shared" || v.VisibilityProfile == "shared" {
		httpx.WriteError(w, r, http.StatusForbidden, "unauthorized_scope",
			"此设备暂不能查看这项私人资料")
		return nil, false
	}
	if v.SessionState == "deleted" {
		httpx.WriteError(w, r, http.StatusGone, "session_deleted",
			"本场数据已删除，不会再被引用")
		return nil, false
	}
	return v, true
}

func handleIdentityRequest(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if !allowAction(w, r, "identity.request", v.SessionID, identityIssuanceLimit, identityIssuanceWindow) {
			return
		}
		if v.SubjectKind == "verified" {
			httpx.WriteError(w, r, http.StatusConflict, "identity_exists",
				"本设备已建立可管理身份，不需要再次确认")
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		var req struct {
			DisplayName *string `json:"display_name"`
		}
		if len(strings.TrimSpace(string(body))) > 0 {
			if err := json.Unmarshal(body, &req); err != nil {
				httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
				return
			}
		}
		if req.DisplayName != nil {
			name := strings.TrimSpace(*req.DisplayName)
			if len([]rune(name)) > 40 {
				httpx.WriteError(w, r, http.StatusBadRequest, "display_name_too_long", "显示名称不能超过 40 个字")
				return
			}
			req.DisplayName = &name
		}

		ch, err := st.CreateIdentityChallenge(r.Context(), r.PathValue("id"), req.DisplayName)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusCreated, map[string]any{
			"challenge_id": ch.ID,
			"demo_code":    ch.DemoCode,
			"expires_at":   ch.ExpiresAt,
			"provider":     "stub",
		})
	}
}

func handleIdentityConfirm(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Code string `json:"code"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		sub, err := st.ConfirmIdentity(r.Context(), r.PathValue("id"), strings.TrimSpace(req.Code))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, sub)
	}
}

func handleGetMe(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"为管理资料，需要先建立可管理的身份；本场仍可继续")
			return
		}
		sub, err := st.GetSubject(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, sub)
	}
}

func handleDeleteMe(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"当前没有可注销的可管理身份")
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		scope := v.SubjectID + ":subjects"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		if err := st.CloseSubject(r.Context(), v.SubjectID); err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		resp := map[string]any{"subject_id": v.SubjectID, "state": "closed"}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusOK, resp)
		httpx.WriteJSON(w, http.StatusOK, resp)
	}
}

func handleListPreferences(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"为保存或查看偏好，需要先建立可管理的身份；本场仍可继续")
			return
		}
		items, err := st.ListPreferences(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"preferences": items})
	}
}

func handleCreatePreference(st *store.Store, logger *slog.Logger, relationshipEnabled bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"为保存偏好，需要先建立可管理的身份；本场仍可继续")
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		var req struct {
			Kind    string          `json:"kind"`
			Value   json.RawMessage `json:"value"`
			Purpose string          `json:"purpose"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if !allowedPreferenceKinds[req.Kind] {
			httpx.WriteError(w, r, http.StatusUnprocessableEntity, "unsupported_preference",
				"这项偏好类型暂不支持")
			return
		}
		if len(req.Value) == 0 || string(req.Value) == "null" {
			httpx.WriteError(w, r, http.StatusBadRequest, "value_required", "需要提供偏好内容")
			return
		}
		// 新的两类偏好有固定形状：内容不对时当场拒绝，不让它落到库里再报 5xx。
		if !preferenceValueValid(req.Kind, req.Value) {
			httpx.WriteError(w, r, http.StatusUnprocessableEntity, "unsupported_preference_value",
				"这项偏好的内容格式不对")
			return
		}
		purpose := strings.TrimSpace(req.Purpose)
		if purpose == "" || len([]rune(purpose)) > 200 {
			httpx.WriteError(w, r, http.StatusBadRequest, "purpose_required", "需要说明这项偏好的用途")
			return
		}
		// CP4a：关系能力打开时，先有许可再有资料；没有许可不落库，也不假装成功。
		if relationshipEnabled && !requireConsent(w, r, st, v.SubjectID, req.Kind) {
			return
		}

		scope := v.SubjectID + ":preferences"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		pref, err := st.CreatePreference(r.Context(), v.SubjectID, req.Kind, req.Value, purpose)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusCreated, pref)
		httpx.WriteJSON(w, http.StatusCreated, pref)
	}
}

func handleUpdatePreference(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		var req struct {
			Value *json.RawMessage `json:"value"`
			State *string          `json:"state"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if req.Value == nil && req.State == nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "no_change", "没有需要更新的内容")
			return
		}
		if req.State != nil && *req.State != "active" && *req.State != "paused" {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_state", "只能暂停或恢复，删除请使用删除动作")
			return
		}
		pref, err := st.UpdatePreference(r.Context(), v.SubjectID, r.PathValue("id"), req.Value, req.State)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		// 暂停/恢复是用户可见动作：发一次 memory.paused（结构化日志，本轮不推送）。
		// 只记类别与状态，不记对象内容。
		if req.State != nil {
			logger.Info("memory.paused",
				"scope", pref.Kind,
				"state", *req.State,
				"route", "/v1/preferences/{id}/state")
		}
		httpx.WriteJSON(w, http.StatusOK, pref)
	}
}

func handleDeletePreference(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		body, _ := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		scope := v.SubjectID + ":preferences"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		pref, err := st.DeletePreference(r.Context(), v.SubjectID, r.PathValue("id"))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusOK, pref)
		httpx.WriteJSON(w, http.StatusOK, pref)
	}
}

func handleListReminders(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		items, err := st.ListReminders(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"reminders": items})
	}
}

func handleCreateReminder(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		body, _ := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		var req struct {
			MatchID string `json:"match_id"`
			FiresAt string `json:"fires_at"`
		}
		if err := json.Unmarshal(body, &req); err != nil || req.MatchID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "需要指定比赛与提醒时间")
			return
		}
		firesAt, err := time.Parse(time.RFC3339, req.FiresAt)
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_time", "提醒时间需要 RFC3339 格式")
			return
		}
		scope := v.SubjectID + ":reminders"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		rem, err := st.CreateReminder(r.Context(), v.SubjectID, req.MatchID, firesAt)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusCreated, rem)
		httpx.WriteJSON(w, http.StatusCreated, rem)
	}
}

func handleCancelReminder(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		body, _ := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		scope := v.SubjectID + ":reminders"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		rem, err := st.CancelReminder(r.Context(), v.SubjectID, r.PathValue("id"))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusOK, rem)
		httpx.WriteJSON(w, http.StatusOK, rem)
	}
}

func handleListSharedRecords(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		items, err := st.ListSharedRecords(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"shared_records": items})
	}
}

func handleCreateSharedRecord(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		body, _ := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		var req struct {
			MatchID string `json:"match_id"`
			Summary string `json:"summary"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		summary := strings.TrimSpace(req.Summary)
		if summary == "" || len([]rune(summary)) > 280 {
			httpx.WriteError(w, r, http.StatusBadRequest, "summary_invalid", "摘要需要 1–280 字")
			return
		}
		scope := v.SubjectID + ":shared-records"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		rec, err := st.CreateSharedRecord(r.Context(), v.SubjectID, req.MatchID, summary)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusCreated, rec)
		httpx.WriteJSON(w, http.StatusCreated, rec)
	}
}

func handleDeleteSharedRecord(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required", "需要可管理身份")
			return
		}
		body, _ := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		scope := v.SubjectID + ":shared-records"
		key, hash, replay, ok := checkIdem(w, r, st, scope, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		rec, err := st.DeleteSharedRecord(r.Context(), v.SubjectID, r.PathValue("id"))
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		rememberIdem(r.Context(), st, logger, scope, key, hash, http.StatusOK, rec)
		httpx.WriteJSON(w, http.StatusOK, rec)
	}
}

// checkIdem 校验幂等键并读取之前的响应。
func checkIdem(w http.ResponseWriter, r *http.Request, st *store.Store, scope string, body []byte) (string, string, *store.IdemRecord, bool) {
	key := strings.TrimSpace(r.Header.Get(headerIdemKey))
	if key == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required",
			"这项操作需要幂等键，避免重复生效")
		return "", "", nil, false
	}
	sum := sha256.Sum256(append([]byte(r.Method+" "+r.URL.Path+"\n"), body...))
	hash := hex.EncodeToString(sum[:])
	rec, err := st.GetIdem(r.Context(), scope, key, hash)
	if errors.Is(err, store.ErrIdempotencyConflict) {
		httpx.WriteError(w, r, http.StatusConflict, "idempotency_conflict",
			"这次操作与之前不一致，请重新确认")
		return "", "", nil, false
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
			"暂时无法确认这次操作，请稍后再试")
		return "", "", nil, false
	}
	return key, hash, rec, true
}

func replayIdem(w http.ResponseWriter, rec *store.IdemRecord) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(rec.Status)
	_, _ = w.Write(rec.Body)
}

func rememberIdem(ctx context.Context, st *store.Store, logger *slog.Logger, scope, key, hash string, status int, v any) {
	body, err := json.Marshal(v)
	if err != nil {
		logger.Error("幂等响应序列化失败", "err", err.Error())
		return
	}
	if err := st.PutIdem(ctx, scope, key, hash, status, body); err != nil {
		logger.Error("幂等键写入失败", "err", err.Error())
	}
}

func writeProfileError(w http.ResponseWriter, r *http.Request, logger *slog.Logger, err error) bool {
	switch {
	case errors.Is(err, store.ErrSessionDeleted):
		httpx.WriteError(w, r, http.StatusGone, "session_deleted", "本场数据已删除，不会再被引用")
	case errors.Is(err, store.ErrSessionNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
	case errors.Is(err, store.ErrSubjectNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "没有找到这项内容")
	case errors.Is(err, store.ErrIdentityRequired):
		httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
			"为保存这项，需要先建立可管理的身份；本场仍可继续")
	case errors.Is(err, store.ErrSharedEnvironment):
		httpx.WriteError(w, r, http.StatusForbidden, "unauthorized_scope",
			"此设备暂不能查看这项私人资料")
	case errors.Is(err, store.ErrObjectDeleted):
		httpx.WriteError(w, r, http.StatusGone, "object_deleted", "这项内容已删除，不会再被引用")
	case errors.Is(err, store.ErrMatchNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛")
	case errors.Is(err, store.ErrTooManyAttempts):
		retry := int(store.AuthAttemptCooldown.Seconds())
		var tooMany *store.TooManyAttemptsError
		if errors.As(err, &tooMany) {
			if d := time.Until(tooMany.Until); d > 0 {
				retry = int(d.Seconds()) + 1
			}
			// 只记类别与结果，不记会话、挑战或提交的码值。
			logger.Warn("尝试次数达到上限", "event", "auth_attempt_locked", "kind", tooMany.Kind)
		}
		w.Header().Set("Retry-After", strconv.Itoa(retry))
		httpx.WriteError(w, r, http.StatusTooManyRequests, "too_many_attempts",
			"尝试次数过多，请稍后再试；本场仍可继续观看，也可以结束。")
	case errors.Is(err, store.ErrChallengeInvalid):
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_code", "确认码无效或已过期")
	case errors.Is(err, store.ErrRecoveryCodeInvalid):
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_recovery_code", "恢复码无效或已过期")
	case errors.Is(err, store.ErrRecoveryChallengeInvalid):
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_recovery_challenge", "恢复确认无效或已过期")
	case errors.Is(err, store.ErrAlreadyVerified):
		httpx.WriteError(w, r, http.StatusConflict, "identity_exists", "本机已建立可管理身份")
	case errors.Is(err, store.ErrSessionEnded):
		httpx.WriteError(w, r, http.StatusConflict, "session_ended", "本场已结束或已到期")
	case errors.Is(err, store.ErrIdempotencyConflict):
		httpx.WriteError(w, r, http.StatusConflict, "idempotency_conflict",
			"这次操作与之前不一致，请重新确认")
	case errors.Is(err, store.ErrVersionConflict):
		httpx.WriteError(w, r, http.StatusConflict, "version_conflict",
			"这项内容已经被更新过，请按最新状态重新选择")
	default:
		logger.Error("资料请求失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
			"暂时无法完成这项操作，请稍后再试")
	}
	return true
}
