// CP4a：关系许可与派生状态入口。
//
// 只在 FEATURE_RELATIONSHIP_MEMORY=true 时注册；关闭时整组不可达（404），
// 本场文字、事实与结束控制不受影响。
//
// 这里没有任何"升级"逻辑：状态由生效许可实时派生，用户不保存就没有许可，
// 没有许可就没有状态。写入返回的是控制结果，不是感谢话术。
package main

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/relationship"
	"example.com/football-companion/services/gateway/internal/store"
)

// 两类许可各自允许的范围。跨类混用返回 422，不做"看起来合理"的自动归类。
var (
	expressionScopes = map[string]bool{
		"info_density":       true,
		"sound_mode":         true,
		"low_motion_default": true,
		"quiet_default":      true,
	}
	matchScopes = map[string]bool{
		"team_preference": true,
		"explains_terms":  true,
	}
)

func registerConsentRoutes(mux *http.ServeMux, st *store.Store, logger *slog.Logger) {
	mux.HandleFunc("GET /v1/consents", handleListConsents(st, logger))
	mux.HandleFunc("POST /v1/consents", handleCreateConsent(st, logger))
	mux.HandleFunc("POST /v1/consents/reset", handleResetConsents(st, logger))
	mux.HandleFunc("GET /v1/relationship-state", handleGetRelationshipState(st, logger))
}

func handleListConsents(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"为查看许可，需要先建立可管理的身份；本场仍可继续")
			return
		}
		cards, err := st.ListConsents(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"consents": cards, "count": len(cards)})
	}
}

func handleCreateConsent(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			httpx.WriteError(w, r, http.StatusForbidden, "identity_required",
				"为保存这项选择，需要先建立可管理的身份；本场仍可继续")
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		var req struct {
			ConsentType     string  `json:"consent_type"`
			Scope           string  `json:"scope"`
			State           string  `json:"state"`
			ExpiresAt       *string `json:"expires_at"`
			ExpectedVersion int     `json:"expected_version"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		scope := strings.TrimSpace(req.Scope)
		if scope == "" {
			// 不做"默认全部"：没有范围就没有许可。
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request",
				"需要指明这张卡对应的那一项，不能一次许可全部")
			return
		}
		if !scopeAllowed(req.ConsentType, scope) {
			httpx.WriteError(w, r, http.StatusUnprocessableEntity, "unsupported_consent_scope",
				"这一类许可不支持这个范围")
			return
		}
		state := strings.TrimSpace(req.State)
		switch state {
		case "":
			state = store.ConsentStateGranted
		case store.ConsentStateGranted, store.ConsentStatePaused, store.ConsentStateRevoked:
		default:
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_state", "只能选择允许、暂停或撤回")
			return
		}
		var expiresAt *time.Time
		if req.ExpiresAt != nil && strings.TrimSpace(*req.ExpiresAt) != "" {
			parsed, err := time.Parse(time.RFC3339, strings.TrimSpace(*req.ExpiresAt))
			if err != nil {
				httpx.WriteError(w, r, http.StatusBadRequest, "bad_time", "到期时间需要 RFC3339 格式")
				return
			}
			if !parsed.After(time.Now()) {
				httpx.WriteError(w, r, http.StatusBadRequest, "bad_time", "到期时间需要晚于现在")
				return
			}
			expiresAt = &parsed
		}

		scopeKey := v.SubjectID + ":consents"
		key, hash, replay, ok := checkIdem(w, r, st, scopeKey, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		card, err := st.UpsertConsent(r.Context(), v.SubjectID, req.ConsentType, scope, state, expiresAt, req.ExpectedVersion)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		// 暂停或撤回许可同样是 memory.paused：读取路径必须当场停止引用该对象。
		if state == store.ConsentStatePaused || state == store.ConsentStateRevoked {
			logger.Info("memory.paused",
				"scope", card.Scope,
				"state", card.State,
				"route", "POST /v1/consents")
		}
		rememberIdem(r.Context(), st, logger, scopeKey, key, hash, http.StatusCreated, card)
		httpx.WriteJSON(w, http.StatusCreated, card)
	}
}

func handleResetConsents(st *store.Store, logger *slog.Logger) http.HandlerFunc {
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
		scopeKey := v.SubjectID + ":consents"
		key, hash, replay, ok := checkIdem(w, r, st, scopeKey, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}
		if _, err := st.ResetConsents(r.Context(), v.SubjectID); err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		cards, err := st.ListConsents(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		resp := map[string]any{"consents": cards, "count": len(cards), "state": relationship.StateInitial}
		rememberIdem(r.Context(), st, logger, scopeKey, key, hash, http.StatusOK, resp)
		httpx.WriteJSON(w, http.StatusOK, resp)
	}
}

func handleGetRelationshipState(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		if v.SubjectKind != "verified" {
			// 访客没有任何持久许可：直接回答"初始"，不引导建立身份。
			httpx.WriteJSON(w, http.StatusOK, relationship.Derive(nil, time.Now()))
			return
		}
		result, err := st.RelationshipState(r.Context(), v.SubjectID)
		if err != nil {
			writeProfileError(w, r, logger, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, result)
	}
}

// scopeAllowed 检查类型与范围是否同类，避免"表达许可里放观赛范围"。
func scopeAllowed(consentType, scope string) bool {
	switch consentType {
	case store.ConsentTypeExpression:
		return expressionScopes[scope]
	case store.ConsentTypeMatch:
		return matchScopes[scope]
	default:
		return false
	}
}

// requireConsent 在保存受保护对象前核验许可。
//
// 返回 false 时已经写出错误响应：
//   - 没有卡：403 CONSENT_REQUIRED（需要用户先选择）
//   - 卡已到期：409 CONSENT_EXPIRED（需要重新选择）
//   - 卡已暂停或已撤回：403 CONSENT_REQUIRED（需要重新打开）
func requireConsent(w http.ResponseWriter, r *http.Request, st *store.Store, subjectID, scope string) bool {
	state, exists, err := st.ConsentStateFor(r.Context(), subjectID, scope)
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
			"暂时无法确认这项许可，请稍后再试")
		return false
	}
	switch {
	case !exists:
		httpx.WriteError(w, r, http.StatusForbidden, "CONSENT_REQUIRED",
			"这项还没有被你许可；你可以先选择，或继续只看本场")
		return false
	case state == store.ConsentStateExpired:
		httpx.WriteError(w, r, http.StatusConflict, "CONSENT_EXPIRED",
			"这项许可已到期，需要重新选择")
		return false
	case state != store.ConsentStateGranted:
		httpx.WriteError(w, r, http.StatusForbidden, "CONSENT_REQUIRED",
			"这项许可目前是关闭状态；需要时再打开即可")
		return false
	}
	return true
}
