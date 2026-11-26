// 本文件把判定引擎接到真实输入上：读会话与快照、组装输入、写不可变记录。
//
// 只在本机开发环境注册（与 facts 的管理端点同一门禁）。
package main

import (
	"crypto/subtle"
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/director/internal/eligibility"
	"example.com/football-companion/services/director/internal/source"
	"example.com/football-companion/services/director/internal/store"
)

// adminOnly 是本机管理端点的唯一门：token 为空或不匹配一律 404。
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

type evaluateRequest struct {
	SessionID             string     `json:"session_id"`
	OccurredAt            time.Time  `json:"occurred_at"`
	ConfirmedAt           *time.Time `json:"confirmed_at"`
	Class                 string     `json:"class"`
	HasPendingReplacement bool       `json:"has_pending_replacement"`
	ExpiresInSeconds      int        `json:"expires_in_seconds"`
}

type evaluateResponse struct {
	Decision  string    `json:"decision"`
	Reason    string    `json:"reason"`
	Missing   []string  `json:"missing,omitempty"`
	RecordID  int64     `json:"record_id"`
	ExpiresAt time.Time `json:"expires_at"`
}

// handleEvaluate 对一个表达意图做一次判定，并落不可变记录。
//
// 输入全部来自现有接口（施工设计 E1-D7）；记录写入失败时判定结果作废，
// 不返回"看起来成功"的判定（任务 3.2）。
func handleEvaluate(st *store.Store, src *source.Client, cfg eligibility.Config, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req evaluateRequest
		body := http.MaxBytesReader(w, r.Body, 8<<10)
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
			return
		}
		req.SessionID = strings.TrimSpace(req.SessionID)
		if req.SessionID == "" || req.OccurredAt.IsZero() {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request",
				"session_id 与 occurred_at 必填")
			return
		}

		watch := r.Header.Get("X-Watch-Session")
		sess, err := src.Session(r.Context(), req.SessionID, watch)
		if err != nil {
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "会话信息暂时不可用，请稍后再试")
			return
		}
		sn, err := src.Snapshot(r.Context(), sess.MatchID)
		if err != nil {
			logger.Error("读取快照失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}

		// 观察取不到时按"未知"处理：保守方向，不影响安全性。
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
		// decision_record.expires_at 非空；控制类没有时效时以判定时刻占位。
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
		id, err := st.InsertDecision(r.Context(), rec)
		if err != nil {
			logger.Error("写入判定记录失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"decision_not_recorded", "判定未能记录，结果作废")
			return
		}

		httpx.WriteJSON(w, http.StatusOK, evaluateResponse{
			Decision:  string(result.Decision),
			Reason:    result.Reason,
			Missing:   result.Missing,
			RecordID:  id,
			ExpiresAt: recordExpires,
		})
	}
}

// mapStatus 把公开完整性映射为判定输入；无法识别一律按等待处理。
func mapStatus(completeness string) eligibility.Status {
	switch completeness {
	case "confirmed":
		return eligibility.Confirmed
	case "conflicted":
		return eligibility.Conflicted
	case "retracted":
		return eligibility.Retracted
	}
	return eligibility.Waiting
}

func parseClass(raw string) eligibility.Class {
	switch strings.TrimSpace(raw) {
	case string(eligibility.ClassControl):
		return eligibility.ClassControl
	case string(eligibility.ClassStatus):
		return eligibility.ClassStatus
	case string(eligibility.ClassAmbient):
		return eligibility.ClassAmbient
	}
	return eligibility.ClassKeyFact
}

func frontier(at time.Time, ok bool) eligibility.Frontier {
	if !ok {
		return eligibility.Frontier{Source: eligibility.Unknown}
	}
	return eligibility.Frontier{At: at, Source: eligibility.FromObservation}
}

func frontierPtr(at time.Time, ok bool) *time.Time {
	if !ok {
		return nil
	}
	return &at
}
