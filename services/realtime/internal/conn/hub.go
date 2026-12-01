// 会话级 watcher：每秒读一次 gateway，版本变化时向该会话的订阅扇出信封。
//
// 这是事件总线出现前的桥接：延迟下限是轮询间隔，只承诺秒级收敛。
package conn

import (
	"context"
	"encoding/json"
	"log/slog"
	"sync"
	"time"

	"example.com/football-companion/services/realtime/internal/gateway"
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
}

// Subscription 是一个主题订阅；序号只在订阅内递增。
type Subscription struct {
	ID        string
	SessionID string
	Topic     string
	ws        messageWriter

	mu    sync.Mutex
	acked bool
	seq   int64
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

func (s *Subscription) nextSeq() int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.seq++
	return s.seq
}

// send 生成一条统一信封。payload 是已经编码好的 JSON。
func (s *Subscription) send(ctx context.Context, payload json.RawMessage, snapVersion, ctlVersion int) error {
	now := time.Now().UTC()
	return s.ws.write(ctx, map[string]any{
		"message_id":       "msg_" + randomHex(8),
		"topic":            s.Topic,
		"watch_session_id": s.SessionID,
		"subscription_id":  s.ID,
		"sequence":         s.nextSeq(),
		"snapshot_version": snapVersion,
		"control_version":  ctlVersion,
		"issued_at":        now.Format(time.RFC3339),
		"expires_at":       now.Add(10 * time.Second).Format(time.RFC3339),
		"payload":          payload,
	})
}

// Hub 按会话聚合订阅与 watcher。
type Hub struct {
	Gateway *gateway.Client
	Logger  *slog.Logger

	mu       sync.Mutex
	sessions map[string]*sessionWatch
}

// NewHub 创建空 Hub。
func NewHub(gw *gateway.Client, logger *slog.Logger) *Hub {
	return &Hub{Gateway: gw, Logger: logger, sessions: map[string]*sessionWatch{}}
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
}

// Remove 移除订阅；最后一个订阅离开时停止 watcher。
func (h *Hub) Remove(sub *Subscription) {
	h.mu.Lock()
	defer h.mu.Unlock()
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

type sessionWatch struct {
	hub       *Hub
	sessionID string
	subs      map[string]*Subscription
	stop      chan struct{}
	started   bool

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
