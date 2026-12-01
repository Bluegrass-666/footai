// 会话级 watcher：每秒读一次 gateway，版本变化时向该会话的订阅扇出信封。
//
// 这是事件总线出现前的桥接：延迟下限是轮询间隔，只承诺秒级收敛。
// 断线后订阅在 60 秒内保留最近 64 条信封，用于 resume_ok；超窗即要求快照。
package conn

import (
	"context"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"example.com/football-companion/services/realtime/internal/gateway"
)

const (
	resumeWindow    = 60 * time.Second
	resumeBufferMax = 64
)

type snapshotView struct {
	SnapshotVersion int    `json:"snapshot_version"`
	FactStatus      string `json:"fact_status"`
	Safety          *struct {
		SafetyVersion int64 `json:"safety_version"`
	} `json:"safety"`
}

// messageWriter 是发送侧的窄接口，便于测试用假实现。
type messageWriter interface {
	write(ctx context.Context, v any) error
	shutdown(reason string)
}

type buffered struct {
	seq  int64
	data []byte
}

// Subscription 是一个主题订阅；序号只在订阅内递增。
type Subscription struct {
	ID        string
	SessionID string
	Topic     string

	mu     sync.Mutex
	ws     messageWriter
	acked  bool
	seq    int64
	buffer []buffered
}

func (s *Subscription) attach(ws messageWriter) {
	s.mu.Lock()
	s.ws = ws
	s.mu.Unlock()
}

func (s *Subscription) detach() {
	s.mu.Lock()
	s.ws = nil
	s.mu.Unlock()
}

func (s *Subscription) Ack() {
	s.mu.Lock()
	s.acked = true
	s.mu.Unlock()
}

func (s *Subscription) ackedLocked() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.acked
}

// send 生成一条统一信封，写入缓冲区；有连接时同时发送。
func (s *Subscription) send(ctx context.Context, payload json.RawMessage, snapVersion, ctlVersion int) error {
	now := time.Now().UTC()
	s.mu.Lock()
	s.seq++
	env := map[string]any{
		"message_id":       "msg_" + randomHex(8),
		"topic":            s.Topic,
		"watch_session_id": s.SessionID,
		"subscription_id":  s.ID,
		"sequence":         s.seq,
		"snapshot_version": snapVersion,
		"control_version":  ctlVersion,
		"issued_at":        now.Format(time.RFC3339),
		"expires_at":       now.Add(10 * time.Second).Format(time.RFC3339),
		"payload":          payload,
	}
	data, err := json.Marshal(env)
	if err != nil {
		s.seq--
		s.mu.Unlock()
		return err
	}
	s.buffer = append(s.buffer, buffered{seq: s.seq, data: data})
	if len(s.buffer) > resumeBufferMax {
		s.buffer = s.buffer[len(s.buffer)-resumeBufferMax:]
	}
	ws := s.ws
	s.mu.Unlock()

	if ws != nil {
		return ws.write(ctx, json.RawMessage(data))
	}
	return nil
}

// CurrentSeq 返回最新序号。
func (s *Subscription) CurrentSeq() int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.seq
}

// ReplaySince 返回 last 之后可补发的信封；缺口超出缓冲区时返回 false。
func (s *Subscription) ReplaySince(last int64) ([][]byte, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.buffer) == 0 {
		return nil, last == s.seq
	}
	first := s.buffer[0].seq
	if last < first-1 || last > s.seq {
		return nil, false
	}
	out := make([][]byte, 0, len(s.buffer))
	for _, b := range s.buffer {
		if b.seq > last {
			out = append(out, b.data)
		}
	}
	return out, true
}

func (s *Subscription) notify(ctx context.Context, code, message string) {
	s.mu.Lock()
	ws := s.ws
	s.mu.Unlock()
	if ws != nil {
		_ = ws.write(ctx, map[string]any{"type": "error", "code": code, "message": message})
	}
}

func (s *Subscription) shutdown(reason string) {
	s.mu.Lock()
	ws := s.ws
	s.mu.Unlock()
	if ws != nil {
		ws.shutdown(reason)
	}
}

// Seed 是订阅时已知的基线；有它才不会把订阅后一秒内的变化当成基线吞掉。
type Seed struct {
	Valid           bool
	SnapshotVersion int
	FactStatus      string
	SafetyVersion   int64
	ControlVersion  int
	State           string
}

// Hub 按会话聚合订阅与 watcher。
type Hub struct {
	Gateway *gateway.Client
	Logger  *slog.Logger
	Stats   *Stats

	mu       sync.Mutex
	sessions map[string]*sessionWatch
	byID     map[string]*Subscription
}

// NewHub 创建空 Hub。
func NewHub(gw *gateway.Client, logger *slog.Logger, stats *Stats) *Hub {
	return &Hub{
		Gateway: gw, Logger: logger, Stats: stats,
		sessions: map[string]*sessionWatch{}, byID: map[string]*Subscription{},
	}
}

// Add 登记订阅；该会话的第一个订阅会启动 watcher，并用 Seed 初始化基线。
func (h *Hub) Add(sub *Subscription, seed Seed) {
	h.mu.Lock()
	defer h.mu.Unlock()
	w, ok := h.sessions[sub.SessionID]
	if !ok {
		w = &sessionWatch{
			hub:       h,
			sessionID: sub.SessionID,
			subs:      map[string]*Subscription{},
			stop:      make(chan struct{}),
		}
		if seed.Valid {
			w.seeded = true
			w.lastSnap = seed.SnapshotVersion
			w.lastStatus = seed.FactStatus
			w.lastSafetyVer = seed.SafetyVersion
			w.lastControl = seed.ControlVersion
			w.lastState = seed.State
		}
		h.sessions[sub.SessionID] = w
		go w.run()
	}
	w.subs[sub.ID] = sub
	h.byID[sub.ID] = sub
}

// Detach 在连接断开时保留订阅 60 秒，期间继续缓冲变化。
func (h *Hub) Detach(sub *Subscription) {
	sub.detach()
	time.AfterFunc(resumeWindow, func() { h.Remove(sub) })
}

// Remove 彻底移除订阅；最后一个订阅离开时停止 watcher。
func (h *Hub) Remove(sub *Subscription) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.byID, sub.ID)
	w, ok := h.sessions[sub.SessionID]
	if !ok {
		return
	}
	delete(w.subs, sub.ID)
	if len(w.subs) == 0 {
		close(w.stop)
		delete(h.sessions, sub.SessionID)
	}
}

// Resume 按订阅标识找回仍保留的订阅。
func (h *Hub) Resume(id string) (*Subscription, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	sub, ok := h.byID[id]
	return sub, ok
}

// CloseSession 在会话结束或删除时关闭该会话的所有连接。
func (h *Hub) CloseSession(sessionID, reason string) {
	h.mu.Lock()
	w, ok := h.sessions[sessionID]
	if !ok {
		h.mu.Unlock()
		return
	}
	subs := make([]*Subscription, 0, len(w.subs))
	for _, sub := range w.subs {
		subs = append(subs, sub)
		delete(h.byID, sub.ID)
	}
	delete(h.sessions, sessionID)
	h.mu.Unlock()
	if h.Stats != nil {
		h.Stats.SessionsClosed.Add(int64(len(subs)))
	}

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	for _, sub := range subs {
		sub.notify(ctx, "SESSION_ENDED", "本场已结束。")
		sub.shutdown(reason)
	}
}

type sessionWatch struct {
	hub       *Hub
	sessionID string
	subs      map[string]*Subscription
	stop      chan struct{}

	seeded        bool
	lastSnap      int
	lastControl   int
	lastStatus    string
	lastState     string
	lastSafetyVer int64
}

func (w *sessionWatch) run() {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-w.stop:
			return
		case <-ticker.C:
			w.poll()
		}
	}
}

func (w *sessionWatch) poll() {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()

	sess, err := w.hub.Gateway.Session(ctx, w.sessionID)
	if err != nil {
		return
	}
	if sess.State != "active" && sess.State != "paused" {
		w.hub.CloseSession(w.sessionID, "SESSION_ENDED")
		return
	}
	raw, err := w.hub.Gateway.Snapshot(ctx, w.sessionID)
	if err != nil {
		return
	}
	var view snapshotView
	if err := json.Unmarshal(raw, &view); err != nil {
		return
	}
	var safetyVer int64
	if view.Safety != nil {
		safetyVer = view.Safety.SafetyVersion
	}

	w.hub.mu.Lock()
	subs := make([]*Subscription, 0, len(w.subs))
	for _, sub := range w.subs {
		subs = append(subs, sub)
	}
	seeded := w.seeded
	prevSnap, prevControl := w.lastSnap, w.lastControl
	prevStatus, prevState, prevSafety := w.lastStatus, w.lastState, w.lastSafetyVer
	w.seeded = true
	w.lastSnap, w.lastControl = view.SnapshotVersion, sess.ControlVersion
	w.lastStatus, w.lastState, w.lastSafetyVer = view.FactStatus, sess.State, safetyVer
	w.hub.mu.Unlock()

	if !seeded {
		return
	}
	if view.SnapshotVersion < prevSnap && w.hub.Stats != nil {
		w.hub.Stats.VersionRegress.Add(1)
	}

	snapChanged := view.SnapshotVersion != prevSnap || view.FactStatus != prevStatus || safetyVer != prevSafety
	controlChanged := sess.ControlVersion != prevControl || sess.State != prevState
	if !snapChanged && !controlChanged {
		return
	}

	for _, sub := range subs {
		if !sub.ackedLocked() {
			continue
		}
		switch {
		case sub.Topic == "watch_session.snapshot_changed" && snapChanged:
			if err := sub.send(ctx, json.RawMessage(raw), view.SnapshotVersion, sess.ControlVersion); err != nil {
				w.hub.Logger.Warn("发送快照变化失败", "err", err.Error())
			}
		case sub.Topic == "watch_session.correction" && snapChanged &&
			(view.FactStatus == "corrected" || view.FactStatus == "retracted"):
			if err := sub.send(ctx, json.RawMessage(raw), view.SnapshotVersion, sess.ControlVersion); err != nil {
				w.hub.Logger.Warn("发送更正失败", "err", err.Error())
			}
		case sub.Topic == "watch_session.control_changed" && controlChanged:
			payload, _ := json.Marshal(map[string]any{
				"state":           sess.State,
				"control_version": sess.ControlVersion,
			})
			if err := sub.send(ctx, payload, view.SnapshotVersion, sess.ControlVersion); err != nil {
				w.hub.Logger.Warn("发送控制变化失败", "err", err.Error())
			}
		}
	}
}
