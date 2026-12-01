// 连接网关：票据握手、主题授权、快照基线与确认。
package conn

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/realtime/internal/gateway"
)

// Server 处理 /v1/connect。
type Server struct {
	Tickets        *TicketStore
	Gateway        *gateway.Client
	Hub            *Hub
	Stats          *Stats
	Logger         *slog.Logger
	OriginPatterns []string
}

// Register 挂载握手与健康摘要；只在 FEATURE_REALTIME 开启时调用。
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/connect", s.handleConnect)
	mux.HandleFunc("GET /v1/realtime/health", s.handleHealth)
}

// handleHealth 只返回元数据；不含会话、主题名单或消息内容。
func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	stats := s.Stats.Snapshot()
	stats["service"] = "realtime"
	stats["level"] = "ok"
	httpx.WriteJSON(w, http.StatusOK, stats)
}

type clientMessage struct {
	Type           string `json:"type"`
	RequestID      string `json:"request_id"`
	WatchSessionID string `json:"watch_session_id"`
	Topic          string `json:"topic"`
	SubscriptionID string `json:"subscription_id"`
	LastSequence   int64  `json:"last_sequence"`
}

type wsConn struct {
	conn *websocket.Conn
	mu   sync.Mutex
	subs map[string]*Subscription

	windowStart time.Time
	windowCount int
}

// allowMessage 限制单连接每秒的客户端消息数，避免订阅风暴。
func (c *wsConn) allowMessage() bool {
	now := time.Now()
	if now.Sub(c.windowStart) > time.Second {
		c.windowStart = now
		c.windowCount = 0
	}
	c.windowCount++
	return c.windowCount <= 20
}

func (c *wsConn) write(ctx context.Context, v any) error {
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.conn.Write(ctx, websocket.MessageText, data)
}

// addSub 与 removeAll 只在读循环里调用，不需要额外锁。
func (c *wsConn) addSub(sub *Subscription) {
	c.subs[sub.ID] = sub
}

func (c *wsConn) findSub(id string) *Subscription { return c.subs[id] }

func (c *wsConn) takeSubs() []*Subscription {
	out := make([]*Subscription, 0, len(c.subs))
	for _, s := range c.subs {
		out = append(out, s)
	}
	c.subs = map[string]*Subscription{}
	return out
}

func (c *wsConn) errorCode(ctx context.Context, code, message string) {
	_ = c.write(ctx, map[string]any{"type": "error", "code": code, "message": message})
}

func (c *wsConn) shutdown(reason string) {
	_ = c.conn.Close(websocket.StatusPolicyViolation, reason)
}

func (s *Server) handleConnect(w http.ResponseWriter, r *http.Request) {
	// 首选握手头；浏览器无法附加自定义头时退到查询参数（票据 60 秒、单次使用）。
	ticket := strings.TrimSpace(r.Header.Get("X-Realtime-Ticket"))
	if ticket == "" {
		ticket = strings.TrimSpace(r.URL.Query().Get("ticket"))
	}
	if ticket == "" {
		s.Stats.Rejected.Add(1)
		httpx.WriteError(w, r, http.StatusUnauthorized, "TICKET_EXPIRED", "实时连接需要重新建立。")
		return
	}
	rec, err := s.Tickets.Consume(r.Context(), ticket)
	if errors.Is(err, ErrTicketInvalid) {
		s.Stats.Rejected.Add(1)
		httpx.WriteError(w, r, http.StatusUnauthorized, "TICKET_EXPIRED", "实时连接需要重新建立。")
		return
	}
	if err != nil {
		s.Logger.Error("消费票据失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "PROTOCOL_INVALID", "实时更新暂不可用。")
		return
	}

	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{OriginPatterns: s.OriginPatterns})
	if err != nil {
		return
	}
	conn.SetReadLimit(4096)
	s.Stats.Connections.Add(1)
	s.Stats.Active.Add(1)
	defer s.Stats.Active.Add(-1)

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	defer conn.CloseNow()

	ws := &wsConn{conn: conn, subs: map[string]*Subscription{}}
	defer func() {
		// 断线不立刻销毁：保留 60 秒供 resume，超窗后由 Hub 清理。
		for _, sub := range ws.takeSubs() {
			s.Hub.Detach(sub)
		}
	}()

	connectionID := "rc_" + randomHex(8)
	if err := ws.write(ctx, map[string]any{
		"type":             "connection_ready",
		"connection_id":    connectionID,
		"watch_session_id": rec.WatchSessionID,
		"allowed_topics":   rec.Topics,
		"server_time":      time.Now().UTC().Format(time.RFC3339),
	}); err != nil {
		return
	}

	for {
		_, data, err := conn.Read(ctx)
		if err != nil {
			return
		}
		if !ws.allowMessage() {
			s.Stats.RateLimited.Add(1)
			ws.errorCode(ctx, "RATE_LIMITED", "操作过于频繁，请稍后再试。")
			ws.shutdown("RATE_LIMITED")
			return
		}
		var req clientMessage
		if err := json.Unmarshal(data, &req); err != nil {
			ws.errorCode(ctx, "PROTOCOL_INVALID", "实时更新暂不可用。")
			return
		}
		switch req.Type {
		case "subscribe":
			s.handleSubscribe(ctx, ws, rec, req)
		case "snapshot_ack":
			if sub := ws.findSub(req.SubscriptionID); sub != nil {
				sub.Ack()
			}
		case "resume":
			s.handleResume(ctx, ws, rec, req)
		case "ack":
			// 服务端不重发，确认只用于校验；未知订阅不升级为错误。
		default:
			ws.errorCode(ctx, "PROTOCOL_INVALID", "实时更新暂不可用。")
			return
		}
	}
}

func (s *Server) handleSubscribe(ctx context.Context, ws *wsConn,
	rec *TicketRecord, req clientMessage) {
	if req.WatchSessionID != "" && req.WatchSessionID != rec.WatchSessionID {
		s.Stats.TopicsDenied.Add(1)
		ws.errorCode(ctx, "TOPIC_NOT_ALLOWED", "当前会话无法使用这项实时内容。")
		return
	}
	if !contains(rec.Topics, req.Topic) {
		s.Stats.TopicsDenied.Add(1)
		ws.errorCode(ctx, "TOPIC_NOT_ALLOWED", "当前会话无法使用这项实时内容。")
		return
	}
	if len(ws.subs) >= 4 {
		s.Stats.RateLimited.Add(1)
		ws.errorCode(ctx, "RATE_LIMITED", "操作过于频繁，请稍后再试。")
		return
	}

	snapshot, err := s.Gateway.Snapshot(ctx, rec.WatchSessionID)
	if err != nil {
		s.Logger.Warn("读取快照基线失败", "err", err.Error())
		_ = ws.conn.Close(websocket.StatusInternalError, "snapshot_unavailable")
		return
	}
	sub := &Subscription{
		ID:        "sub_" + randomHex(8),
		SessionID: rec.WatchSessionID,
		Topic:     req.Topic,
		ws:        ws,
	}
	ws.addSub(sub)
	s.Stats.TopicsAllowed.Add(1)

	// 用订阅时的快照与会话作为基线，避免启动 watcher 前的变化被吞掉。
	var view snapshotView
	seed := Seed{}
	if err := json.Unmarshal(snapshot, &view); err == nil {
		seed = Seed{
			Valid:           true,
			SnapshotVersion: view.SnapshotVersion,
			FactStatus:      view.FactStatus,
		}
		if view.Safety != nil {
			seed.SafetyVersion = view.Safety.SafetyVersion
		}
		if sess, err := s.Gateway.Session(ctx, rec.WatchSessionID); err == nil {
			seed.ControlVersion = sess.ControlVersion
			seed.State = sess.State
		} else {
			seed.Valid = false
		}
	}
	s.Hub.Add(sub, seed)

	if err := ws.write(ctx, map[string]any{
		"type":            "snapshot",
		"subscription_id": sub.ID,
		"sequence":        0,
		"snapshot":        snapshot,
	}); err != nil {
		s.Hub.Remove(sub)
	}
}

// handleResume 在新连接上恢复仍保留的订阅。
func (s *Server) handleResume(ctx context.Context, ws *wsConn, rec *TicketRecord, req clientMessage) {
	sub, ok := s.Hub.Resume(req.SubscriptionID)
	if !ok {
		s.Stats.ResumeGap.Add(1)
		if sess, err := s.Gateway.Session(ctx, rec.WatchSessionID); err == nil &&
			sess.State != "active" && sess.State != "paused" {
			ws.errorCode(ctx, "SESSION_ENDED", "本场已结束。")
			return
		}
		ws.errorCode(ctx, "RESUME_SNAPSHOT_REQUIRED", "正在同步当前状态。")
		return
	}
	if sub.SessionID != rec.WatchSessionID || !contains(rec.Topics, sub.Topic) {
		s.Stats.TopicsDenied.Add(1)
		ws.errorCode(ctx, "TOPIC_NOT_ALLOWED", "当前会话无法使用这项实时内容。")
		return
	}
	frames, ok := sub.ReplaySince(req.LastSequence)
	if !ok {
		s.Stats.ResumeGap.Add(1)
		ws.errorCode(ctx, "RESUME_SNAPSHOT_REQUIRED", "正在同步当前状态。")
		return
	}
	s.Stats.ResumeOK.Add(1)
	sub.attach(ws)
	ws.addSub(sub)
	for _, frame := range frames {
		if err := ws.write(ctx, json.RawMessage(frame)); err != nil {
			return
		}
	}
	_ = ws.write(ctx, map[string]any{
		"type":            "resume_ok",
		"subscription_id": sub.ID,
		"sequence":        sub.CurrentSeq(),
	})
}

func contains(values []string, want string) bool {
	for _, v := range values {
		if v == want {
			return true
		}
	}
	return false
}

func randomHex(n int) string {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return "0000"
	}
	return hex.EncodeToString(buf)
}
