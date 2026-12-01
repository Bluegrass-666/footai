// Package playback 维护"本场此刻有没有声音、为什么没有"。
//
// 约束（CP3 施工设计 §7）：
//   - stopped 与 ended 必须区分：前者有用户动作，后者是自然播完；
//   - stopped / ended 不可回到 playing；
//   - 状态只驻内存：director 重启即回到 idle，属于失败关闭，宁可不播也不乱播。
package playback

import (
	"errors"
	"log/slog"
	"sync"
	"time"
)

// State 是播放状态。
type State string

// 六种状态。
const (
	StateIdle    State = "idle"
	StateArmed   State = "armed"
	StatePlaying State = "playing"
	StateStopped State = "stopped"
	StateEnded   State = "ended"
	StateBlocked State = "blocked"
)

// EventName 是登记事件名。
const EventName = "playback.changed"

// 迁移错误。
var (
	// ErrIllegal 表示不允许的状态迁移。
	ErrIllegal = errors.New("illegal playback transition")
	// ErrStale 表示控制版本落后。
	ErrStale = errors.New("stale control version")
	// ErrBadRequest 表示输入不完整。
	ErrBadRequest = errors.New("bad playback transition request")
)

var allowed = map[State][]State{
	StateIdle:    {StateArmed, StateBlocked},
	StateArmed:   {StatePlaying, StateStopped, StateBlocked, StateIdle},
	StatePlaying: {StateStopped, StateEnded, StateBlocked},
	StateStopped: {StateIdle, StateArmed},
	StateEnded:   {StateIdle},
	StateBlocked: {StateIdle, StateArmed},
}

// Snapshot 是某个会话的播放状态。
type Snapshot struct {
	SessionID      string    `json:"session_id"`
	TurnID         string    `json:"turn_id"`
	State          State     `json:"state"`
	Reason         string    `json:"reason"`
	ControlVersion int       `json:"control_version"`
	UpdatedAt      time.Time `json:"updated_at"`
}

// Transition 是一次迁移请求。
type Transition struct {
	TurnID         string
	State          State
	Reason         string
	ControlVersion int
}

// Publisher 接收状态变化。默认实现写结构化日志，供门禁与排障断言。
type Publisher interface {
	Publish(s Snapshot)
}

// LogPublisher 把播放状态写进日志。
type LogPublisher struct{ Logger *slog.Logger }

// Publish 实现 Publisher。
func (p LogPublisher) Publish(s Snapshot) {
	if p.Logger == nil {
		return
	}
	p.Logger.Info("播放状态变化", "event", EventName, "session", s.SessionID,
		"turn", s.TurnID, "state", string(s.State), "reason", s.Reason,
		"control_version", s.ControlVersion)
}

// Store 是内存状态表。
type Store struct {
	mu    sync.Mutex
	items map[string]Snapshot
	pub   Publisher
	now   func() time.Time
}

// New 创建状态表。
func New(pub Publisher) *Store {
	if pub == nil {
		pub = LogPublisher{}
	}
	return &Store{items: map[string]Snapshot{}, pub: pub, now: time.Now}
}

// Get 返回会话的当前状态；没有记录时为 idle。
func (s *Store) Get(sessionID string) Snapshot {
	s.mu.Lock()
	defer s.mu.Unlock()
	if snap, ok := s.items[sessionID]; ok {
		return snap
	}
	return Snapshot{SessionID: sessionID, State: StateIdle, UpdatedAt: s.now()}
}

// Apply 执行一次迁移；非法迁移与过期版本都会被拒绝，且不改变现状。
func (s *Store) Apply(sessionID string, in Transition) (Snapshot, error) {
	if sessionID == "" || in.TurnID == "" || in.State == "" || in.ControlVersion <= 0 {
		return Snapshot{}, ErrBadRequest
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	cur, ok := s.items[sessionID]
	if !ok {
		cur = Snapshot{SessionID: sessionID, State: StateIdle, ControlVersion: 0}
	}
	if in.ControlVersion < cur.ControlVersion {
		return cur, ErrStale
	}
	if !permitted(cur.State, in.State) {
		return cur, ErrIllegal
	}

	next := Snapshot{
		SessionID:      sessionID,
		TurnID:         in.TurnID,
		State:          in.State,
		Reason:         in.Reason,
		ControlVersion: in.ControlVersion,
		UpdatedAt:      s.now(),
	}
	if in.State == StateIdle {
		delete(s.items, sessionID)
	} else {
		s.items[sessionID] = next
	}
	s.pub.Publish(next)
	return next, nil
}

func permitted(from, to State) bool {
	for _, candidate := range allowed[from] {
		if candidate == to {
			return true
		}
	}
	return false
}
