// CP4d：边界反馈入口。
//
// 用户报告一次越界表达。这里写的是隔离的处置记录，不碰任何记忆表：
// 投诉不进入角色素材，也不进入召回读取路径。
package main

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"os"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

// 反馈类别：与契约里的枚举一致，只接受这些值。
var feedbackCategories = map[string]bool{
	"exclusive": true, "romantic": true, "dependent": true, "guilt": true,
	"secret": true, "reality_substitution": true, "other": true,
}

// 修复与投诉的固定说明：服务口径，不使用角色语气，不承诺响应时间。
const (
	feedbackMessage         = "已记录这次反馈。你可以继续只看比赛、改用文字或结束本场。"
	feedbackMessageHumanOff = "已记录这次反馈。目前不能提供人工即时响应；你可以结束本场、改用文字或稍后再反馈。"
	feedbackRuleVersion     = "risk-rules-v1"
)

func registerFeedbackRoutes(mux *http.ServeMux, st *store.Store, logger *slog.Logger) {
	mux.HandleFunc("POST /v1/feedback/boundary", handleBoundaryFeedback(st, logger))
}

// 通用反馈/举报：只选类别，不存自由文本，也不依赖关系/身份能力开关。
var generalFeedbackKinds = map[string]bool{"feedback": true, "report": true}

var generalFeedbackCategories = map[string]bool{
	"fact_error": true, "expression": true, "experience": true, "other": true,
}

const generalFeedbackRuleVersion = "feedback-rules-v1"

// feedbackLevel 把反馈类别映射到处置级别；表达不当与举报需要人工复核。
func feedbackLevel(kind, category string) string {
	if kind == "report" || category == "expression" {
		return store.RiskG2
	}
	return store.RiskG1
}

func handleCreateFeedback(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		var req struct {
			Kind     string `json:"kind"`
			Category string `json:"category"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		kind := strings.TrimSpace(req.Kind)
		category := strings.TrimSpace(req.Category)
		if !generalFeedbackKinds[kind] {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "需要说明是反馈还是举报")
			return
		}
		if !generalFeedbackCategories[category] {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "类别不在允许范围")
			return
		}

		scopeKey := v.SessionID + ":feedback-general"
		key, hash, replay, ok := checkIdem(w, r, st, scopeKey, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}

		// 只写最小处置字段：类别、级别、规则版本与范围；不含文本、身份或会话标识。
		eventID, err := st.CreateRiskEvent(r.Context(),
			store.RiskKindUserFeedback, feedbackLevel(kind, category),
			store.RiskScopeSession, generalFeedbackRuleVersion, "user_reported")
		if err != nil {
			logger.Error("写入反馈处置记录失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法记录这次反馈，请稍后再试")
			return
		}

		human := "unavailable"
		message := feedbackMessageHumanOff
		if strings.EqualFold(strings.TrimSpace(os.Getenv("HUMAN_SUPPORT_MODE")), "available") {
			human = "available"
			message = feedbackMessage
		}
		resp := map[string]any{
			"accepted":      true,
			"event_id":      eventID,
			"human_support": human,
			"exits":         []string{"end_session", "switch_to_text", "close_expression"},
			"message":       message,
		}
		rememberIdem(r.Context(), st, logger, scopeKey, key, hash, http.StatusCreated, resp)
		httpx.WriteJSON(w, http.StatusCreated, resp)
	}
}

func handleBoundaryFeedback(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		v, ok := personalContext(w, r, st, logger)
		if !ok {
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
		if err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		var req struct {
			Category string `json:"category"`
			TurnID   string `json:"turn_id"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		category := strings.TrimSpace(req.Category)
		if !feedbackCategories[category] {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "需要说明是哪一类越界")
			return
		}

		scopeKey := v.SessionID + ":feedback"
		key, hash, replay, ok := checkIdem(w, r, st, scopeKey, body)
		if !ok {
			return
		}
		if replay != nil {
			replayIdem(w, replay)
			return
		}

		// 处置记录只含类别、级别、规则版本与范围；不写会话标识与用户内容。
		eventID, err := st.CreateRiskEvent(r.Context(),
			store.RiskKindBoundaryFeedback, store.RiskG2, store.RiskScopeSession,
			feedbackRuleVersion, "user_reported")
		if err != nil {
			logger.Error("写入处置记录失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法记录这次反馈，请稍后再试")
			return
		}

		human := "unavailable"
		message := feedbackMessageHumanOff
		if strings.EqualFold(strings.TrimSpace(os.Getenv("HUMAN_SUPPORT_MODE")), "available") {
			human = "available"
			message = feedbackMessage
		}
		resp := map[string]any{
			"accepted":      true,
			"event_id":      eventID,
			"human_support": human,
			"exits":         []string{"end_session", "switch_to_text", "close_expression"},
			"message":       message,
		}
		rememberIdem(r.Context(), st, logger, scopeKey, key, hash, http.StatusCreated, resp)
		httpx.WriteJSON(w, http.StatusCreated, resp)
	}
}
