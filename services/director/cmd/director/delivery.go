// 本文件把投递动作接到 HTTP：入队、读取、取消、送达核对。
//
// 入队端点只在本机开发环境注册（与判定端点同一门禁），因为它会写库；
// 读取与会话级快照是只读的，不需要管理令牌。
package main

import (
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/director/internal/delivery"
	"example.com/football-companion/services/director/internal/eligibility"
	"example.com/football-companion/services/director/internal/source"
	"example.com/football-companion/services/director/internal/store"
)

type enqueueRequest struct {
	evaluateRequest
	Intent string `json:"intent"`
	Level  string `json:"level"`
}

type cancelRequest struct {
	Reason string `json:"reason"`
}

type deliverRequest struct {
	ControlVersion int `json:"control_version"`
	FactVersion    int `json:"fact_version"`
}

// handleEnqueue 判一次并落库：判定记录必然写入，只有 deliver 才产生动作。
func handleEnqueue(st *delivery.Store, src *source.Client, cfg eligibility.Config, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req enqueueRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
			return
		}
		// 路径里的会话标识优先：请求体不能把一次写入指到别的会话上。
		req.SessionID = firstNonEmpty(r.PathValue("id"), strings.TrimSpace(req.SessionID))
		intent := delivery.Intent(strings.TrimSpace(req.Intent))
		switch intent {
		case delivery.IntentImmediateControl, delivery.IntentLowDisturbance,
			delivery.IntentKeyFact, delivery.IntentAmbience:
		default:
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_intent", "intent 取值不合法")
			return
		}
		if req.SessionID == "" || req.OccurredAt.IsZero() {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "session_id 与 occurred_at 必填")
			return
		}

		// 与判定端点使用同一套输入装配（见 eligibility.go 的同名步骤）。
		watch := r.Header.Get("X-Watch-Session")
		sess, err := src.Session(r.Context(), req.SessionID, watch)
		if err != nil {
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "会话信息暂时不可用，请稍后再试")
			return
		}
		sn, err := src.Snapshot(r.Context(), sess.MatchID)
		if err != nil {
			logger.Error("读取快照失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		if safety, err := src.Safety(r.Context(), sess.MatchID); err == nil && (safety.Action || safety.Voice) {
			httpx.WriteError(w, r, http.StatusConflict, "safety_paused", "自动呈现已暂停，不再入队")
			return
		}
		frontierAt, hasFrontier, err := src.LatestObservationAt(r.Context(), req.SessionID, watch)
		if err != nil {
			logger.Warn("读取观察失败，按前沿未知处理", "err", err.Error())
			hasFrontier = false
		}

		now := time.Now().UTC()
		class := parseClass(req.Class)
		confirmedAt := now
		if req.ConfirmedAt != nil {
			confirmedAt = *req.ConfirmedAt
		}
		var inputExpires time.Time
		budget := time.Duration(req.ExpiresInSeconds) * time.Second
		if budget <= 0 {
			budget = cfg.BudgetFor(class)
		}
		if budget > 0 {
			inputExpires = now.Add(budget)
		}
		recordExpires := inputExpires
		if recordExpires.IsZero() {
			recordExpires = now
		}

		in := eligibility.Input{
			SessionID:             req.SessionID,
			MatchID:               sess.MatchID,
			Status:                mapStatus(sn.Completeness),
			FactVersion:           sn.Version,
			OccurredAt:            req.OccurredAt,
			ConfirmedAt:           confirmedAt,
			Mode:                  eligibility.Mode(sess.SpoilerMode),
			ControlVersion:        sess.ControlVersion,
			State:                 eligibility.State(sess.State),
			Quiet:                 sess.Quiet,
			Frontier:              frontier(frontierAt, hasFrontier),
			SourceHealthy:         true,
			HasPendingReplacement: req.HasPendingReplacement,
			Class:                 class,
			ExpiresAt:             inputExpires,
			Now:                   now,
		}
		result := eligibility.Evaluate(in, cfg)

		rec := store.Record{
			SessionID:      in.SessionID,
			MatchID:        in.MatchID,
			FactVersion:    in.FactVersion,
			ControlVersion: in.ControlVersion,
			SpoilerMode:    string(in.Mode),
			FrontierAt:     frontierPtr(frontierAt, hasFrontier),
			FrontierSource: string(in.Frontier.Source),
			Decision:       string(result.Decision),
			ReasonCode:     result.Reason,
			ExpiresAt:      recordExpires,
		}
		action, recordID, err := st.Record(r.Context(), rec, delivery.EnqueueInput{
			Intent: intent, Level: strings.TrimSpace(req.Level),
		})
		if errors.Is(err, delivery.ErrSessionMissing) {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
			return
		}
		if err != nil {
			logger.Error("写入判定或动作失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "decision_not_recorded", "判定未能记录，结果作废")
			return
		}
		if action == nil {
			httpx.WriteJSON(w, http.StatusConflict, map[string]any{
				"code": "not_deliverable", "message": "判定结果不是 deliver，未建立投递动作",
				"decision": string(result.Decision), "reason": result.Reason, "record_id": recordID,
			})
			return
		}
		httpx.WriteJSON(w, http.StatusCreated, action)
	}
}

// handleList 返回本会话的动作。列表字段由 Action 结构固定，不含候选与来源。
func handleList(st *delivery.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sessionID := r.PathValue("id")
		actions, err := st.List(r.Context(), sessionID, 50)
		if err != nil {
			logger.Error("读取投递动作失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法读取投递记录")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{
			"session_id": sessionID, "actions": actions, "count": len(actions),
		})
	}
}

// handleCancel 取消单条动作；幂等。
func handleCancel(st *delivery.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req cancelRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少取消原因")
			return
		}
		switch req.Reason {
		case "user_mute", "session_end", "user_delete", "mode_tightened", "runtime_error":
		default:
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_reason", "取消原因不合法")
			return
		}
		sessionID := r.PathValue("id")
		actionID := r.PathValue("action_id")
		a, err := st.Cancel(r.Context(), sessionID, actionID, req.Reason)
		if errors.Is(err, delivery.ErrActionNotFound) {
			httpx.WriteError(w, r, http.StatusNotFound, "action_not_found", "投递动作不存在")
			return
		}
		if err != nil {
			logger.Error("取消投递动作失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法取消")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, a)
	}
}

// handleDeliver 送达前核对版本：不一致即收敛，不"带病送达"。
func handleDeliver(st *delivery.Store, src *source.Client, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req deliverRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少版本字段")
			return
		}
		sessionID := r.PathValue("id")
		actionID := r.PathValue("action_id")

		// 以服务端读到的当前版本为准，客户端传来的值只用于记录差异。
		watch := r.Header.Get("X-Watch-Session")
		sess, err := src.Session(r.Context(), sessionID, watch)
		if err != nil {
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "会话信息暂时不可用")
			return
		}
		sn, err := src.Snapshot(r.Context(), sess.MatchID)
		if err != nil {
			logger.Error("读取快照失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "比赛状态暂时不可用")
			return
		}
		// 安全暂停优先：已排队动作取消，不补发。
		if safety, err := src.Safety(r.Context(), sess.MatchID); err == nil && (safety.Action || safety.Voice) {
			if _, cerr := st.Cancel(r.Context(), sessionID, actionID, "safety_paused"); cerr != nil {
				logger.Warn("暂停时取消动作失败", "err", cerr.Error())
			}
			httpx.WriteError(w, r, http.StatusConflict, "safety_paused", "自动呈现已暂停")
			return
		}

		a, err := st.Deliver(r.Context(), sessionID, actionID, sess.ControlVersion, sn.Version)
		if errors.Is(err, delivery.ErrActionNotFound) {
			httpx.WriteError(w, r, http.StatusNotFound, "action_not_found", "投递动作不存在")
			return
		}
		if err != nil {
			logger.Error("送达核对失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法确认送达资格")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, a)
	}
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if v != "" {
			return v
		}
	}
	return ""
}
