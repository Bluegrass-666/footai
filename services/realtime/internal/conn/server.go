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
	Logger         *slog.Logger
	OriginPatterns []string
}

// Register 挂载握手路由；只在 FEATURE_REALTIME 开启时调用。
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/connect", s.handleConnect)
}

type clientMessage struct {
	Type           string `json:"type"`
	RequestID      string `json:"request_id"`
	WatchSessionID string `json:"watch_session_id"`
	Topic          string `json:"topic"`
	SubscriptionID string `json:"subscription_id"`
}

type wsConn struct {
	conn *websocket.Conn
	mu   sync.Mutex
	subs map[string]*Subscription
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

func (s *Server) handleConnect(w http.ResponseWriter, r *http.Request) {
	// 首选握手头；浏览器无法附加自定义头时退到查询参数（票据 60 秒、单次使用）。
	ticket := strings.TrimSpace(r.Header.Get("X-Realtime-Ticket"))
	if ticket == "" {
		ticket = strings.TrimSpace(r.URL.Query().Get("ticket"))
	}
	if ticket == "" {
		httpx.WriteError(w, r, http.StatusUnauthorized, "TICKET_EXPIRED", "实时连接需要重新建立。")
		return
	}
	rec, err := s.Tickets.Consume(r.Context(), ticket)
	if errors.Is(err, ErrTicketInvalid) {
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

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	defer conn.CloseNow()

	ws := &wsConn{conn: conn, subs: map[string]*Subscription{}}
	defer func() {
		for _, sub := range ws.takeSubs() {
			s.Hub.Remove(sub)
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

	s.watchSession(ctx, cancel, ws, rec.WatchSessionID)

	for {
		_, data, err := conn.Read(ctx)
		if err != nil {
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
		ws.errorCode(ctx, "TOPIC_NOT_ALLOWED", "当前会话无法使用这项实时内容。")
		return
	}
	if !contains(rec.Topics, req.Topic) {
		ws.errorCode(ctx, "TOPIC_NOT_ALLOWED", "当前会话无法使用这项实时内容。")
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

// watchSession 每 30 秒复核一次；会话结束或删除即关闭连接。
func (s *Server) watchSession(ctx context.Context, cancel context.CancelFunc,
	ws *wsConn, sessionID string) {
	go func() {
		ticker := time.NewTicker(30 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				sess, err := s.Gateway.Session(ctx, sessionID)
				if err != nil {
					continue
				}
				if sess.State != "active" && sess.State != "paused" {
					ws.errorCode(ctx, "SESSION_ENDED", "本场已结束。")
					_ = ws.conn.Close(websocket.StatusPolicyViolation, "SESSION_ENDED")
					cancel()
					return
				}
			}
		}
	}()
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
