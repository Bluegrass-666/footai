package stage

import (
	"sync"
	"time"
)

// Runtime 是本场的动作去重与冷却。
//
// 只驻内存：这是"这一刻该不该再演一次"的运行期判断。director 重启后重来一次
// 是可接受的，而且更保守——重启不会补播任何错过的动作。
type Runtime struct {
	mu        sync.Mutex
	last      map[string]string    // sessionID -> factVersion|actionID
	cooldown  map[string]time.Time // sessionID|actionID -> 到期时刻
	shrunk    map[string]bool      // sessionID -> 本场是否已收缩
	lastAct   map[string]string    // sessionID -> 最近一次执行的动作标识
	current   map[string]*Plan     // sessionID -> 当前有效计划
	cancelled map[string]bool      // presentationID -> 已取消
}

// NewRuntime 创建运行期状态。
func NewRuntime() *Runtime {
	return &Runtime{
		last:      map[string]string{},
		cooldown:  map[string]time.Time{},
		shrunk:    map[string]bool{},
		lastAct:   map[string]string{},
		current:   map[string]*Plan{},
		cancelled: map[string]bool{},
	}
}

// Decision 是一次动作请求的结论。
type Decision string

const (
	// DecisionMotion 表示可以执行。
	DecisionMotion Decision = "motion"
	// DecisionNoMotion 表示不执行（目录外、状态不允许、已收缩）。
	DecisionNoMotion Decision = "no_motion"
	// DecisionDuplicate 表示同一事实版本已演过。
	DecisionDuplicate Decision = "duplicate"
	// DecisionCooldown 表示同类动作仍在冷却。
	DecisionCooldown Decision = "cooldown"
)

// Request 是一次动作请求。
type Request struct {
	SessionID    string
	ActionID     string
	FactVersion  string
	CurrentState State
	Now          time.Time
}

// Allow 判断这次动作能不能执行，并在允许时记账。
func (r *Runtime) Allow(req Request, action *Action) Decision {
	r.mu.Lock()
	defer r.mu.Unlock()

	if action == nil {
		return DecisionNoMotion
	}
	// 只有基线与关注状态下才允许连续动作；等待、安静、收束一律不演。
	if req.CurrentState != StateBaseline && req.CurrentState != StateFocus {
		return DecisionNoMotion
	}
	if r.shrunk[req.SessionID] {
		return DecisionNoMotion
	}
	// 去重优先于冷却：同一事实版本 + 同一动作永远只执行一次。
	lastKey := req.FactVersion + "|" + req.ActionID
	if r.last[req.SessionID] == lastKey {
		return DecisionDuplicate
	}
	key := req.SessionID + "|" + req.ActionID
	if until, ok := r.cooldown[key]; ok && req.Now.Before(until) {
		return DecisionCooldown
	}
	r.last[req.SessionID] = lastKey
	r.lastAct[req.SessionID] = action.ID
	r.cooldown[key] = req.Now.Add(time.Duration(action.Cooldown) * time.Millisecond)
	return DecisionMotion
}

// Shrink 记录用户打断：本场不再触发同类动作。
func (r *Runtime) Shrink(sessionID string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.shrunk[sessionID] = true
}

// Issue 签发一份计划并作废同一会话的旧计划。
func (r *Runtime) Issue(p *Plan) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.current[p.SessionID] = p
}

// Current 返回本场的当前计划；已取消的返回 nil。
func (r *Runtime) Current(sessionID string) *Plan {
	r.mu.Lock()
	defer r.mu.Unlock()
	p := r.current[sessionID]
	if p == nil || r.cancelled[p.PresentationID] {
		return nil
	}
	return p
}

// Cancel 取消一份计划；取消永久生效，不可复活。
func (r *Runtime) Cancel(sessionID, presentationID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	p := r.current[sessionID]
	if p == nil || p.PresentationID != presentationID {
		return false
	}
	r.cancelled[presentationID] = true
	return true
}

// Cancelled 判断某计划是否已被取消。
func (r *Runtime) Cancelled(presentationID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.cancelled[presentationID]
}

// LastAction 返回本场最近一次执行的动作标识；没有则为空。
func (r *Runtime) LastAction(sessionID string) string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.lastAct[sessionID]
}

// Shrunk 判断本场是否已收缩。
func (r *Runtime) Shrunk(sessionID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.shrunk[sessionID]
}

// Reset 清掉某场的运行期状态（会话结束时调用）。
func (r *Runtime) Reset(sessionID string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	delete(r.last, sessionID)
	delete(r.shrunk, sessionID)
	delete(r.lastAct, sessionID)
	delete(r.current, sessionID)
	for k := range r.cooldown {
		if len(k) > len(sessionID) && k[:len(sessionID)+1] == sessionID+"|" {
			delete(r.cooldown, k)
		}
	}
}
