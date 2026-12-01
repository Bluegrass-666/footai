// 实时票据：短期、一次性、绑定会话与允许主题。
//
// 票据只用于建立 WebSocket 连接，不是通用凭据；原文只返回给申请者，
// Redis 存的是同一张票据的键值，TTL 60 秒，realtime 用 GETDEL 消费。
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/redis/go-redis/v9"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

const (
	realtimeTicketTTL   = 60 * time.Second
	realtimeTicketLimit = 6 // 每会话每分钟最多申请次数
	ticketKeyPrefix     = "rt:ticket:"
	ticketRatePrefix    = "rt:rate:ticket:"
)

// 会话级主题白名单；与 packages/contracts/realtime 保持一致。
var realtimeTopics = []string{
	"watch_session.snapshot_changed",
	"watch_session.control_changed",
	"watch_session.correction",
	"voice_turn.capture_changed",
}

type realtimeTicketRequest struct {
	WatchSessionID string `json:"watch_session_id"`
}

type realtimeTicketResponse struct {
	Ticket         string   `json:"ticket"`
	WatchSessionID string   `json:"watch_session_id"`
	ConnectionURL  string   `json:"connection_url"`
	ExpiresAt      string   `json:"expires_at"`
	AllowedTopics  []string `json:"allowed_topics"`
	ResumePolicy   string   `json:"resume_policy"`
}

type ticketRecord struct {
	WatchSessionID string    `json:"watch_session_id"`
	Topics         []string  `json:"topics"`
	ExpiresAt      time.Time `json:"expires_at"`
}

// registerRealtimeRoutes 只在 FEATURE_REALTIME 开启时调用。
func registerRealtimeRoutes(mux *http.ServeMux, st *store.Store, rdb *redis.Client, logger *slog.Logger) {
	mux.HandleFunc("POST /v1/realtime/tickets", handleCreateRealtimeTicket(st, rdb, logger))
}

func handleCreateRealtimeTicket(st *store.Store, rdb *redis.Client, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req realtimeTicketRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
			return
		}
		sessionID := strings.TrimSpace(req.WatchSessionID)
		if sessionID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "watch_session_id 必填")
			return
		}

		sess, err := st.GetSession(r.Context(), sessionID)
		if errors.Is(err, store.ErrSessionNotFound) {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
			return
		}
		if err != nil {
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "会话信息暂时不可用")
			return
		}
		if sess.State != "active" && sess.State != "paused" {
			httpx.WriteError(w, r, http.StatusGone, "session_ended", "本场已经结束")
			return
		}

		if allowed, err := allowTicket(r.Context(), rdb, sessionID); err != nil {
			logger.Error("票据限速检查失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "实时票据暂时不可用")
			return
		} else if !allowed {
			httpx.WriteError(w, r, http.StatusTooManyRequests, "rate_limited", "操作过于频繁，请稍后再试")
			return
		}

		ticket, err := newTicket()
		if err != nil {
			logger.Error("生成票据失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "实时票据暂时不可用")
			return
		}
		expiresAt := time.Now().UTC().Add(realtimeTicketTTL)
		rec, err := json.Marshal(ticketRecord{
			WatchSessionID: sessionID,
			Topics:         realtimeTopics,
			ExpiresAt:      expiresAt,
		})
		if err != nil {
			logger.Error("编码票据失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "实时票据暂时不可用")
			return
		}
		if err := rdb.SetNX(r.Context(), ticketKeyPrefix+ticket, rec, realtimeTicketTTL).Err(); err != nil {
			logger.Error("写入票据失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "实时票据暂时不可用")
			return
		}

		httpx.WriteJSON(w, http.StatusCreated, realtimeTicketResponse{
			Ticket:         ticket,
			WatchSessionID: sessionID,
			ConnectionURL:  realtimeBaseURL() + "/v1/connect",
			ExpiresAt:      expiresAt.Format(time.RFC3339),
			AllowedTopics:  realtimeTopics,
			ResumePolicy:   "snapshot_then_incremental",
		})
	}
}

// allowTicket 用分钟桶计数，避免票据申请成为连接放大器。
func allowTicket(ctx context.Context, rdb *redis.Client, sessionID string) (bool, error) {
	minute := strconv.FormatInt(time.Now().Unix()/60, 10)
	key := ticketRatePrefix + sessionID + ":" + minute
	count, err := rdb.Incr(ctx, key).Result()
	if err != nil {
		return false, err
	}
	if count == 1 {
		if err := rdb.Expire(ctx, key, 70*time.Second).Err(); err != nil {
			return false, err
		}
	}
	return count <= realtimeTicketLimit, nil
}

func newTicket() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

// realtimeBaseURL 读取实时服务地址；缺省值只适用于本机开发。
func realtimeBaseURL() string {
	if v := strings.TrimSpace(os.Getenv("REALTIME_BASE_URL")); v != "" {
		return strings.TrimRight(v, "/")
	}
	return fmt.Sprintf("ws://127.0.0.1:%d", 8083)
}
