package replay

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sync"
	"time"
)

// ErrReplayInProgress 表示同一场次已经有回放在跑。
var ErrReplayInProgress = errors.New("replay in progress")

// ErrReplayLimit 表示同时在跑的回放达到上限。
var ErrReplayLimit = errors.New("replay limit reached")

// ErrReplayResetFailed 表示占位成功但启动前的重置失败；槽位已释放。
var ErrReplayResetFailed = errors.New("replay reset failed")

// Info 是一次回放的对外标识。
type Info struct {
	ReplayID  string
	MatchID   string
	StartedAt time.Time
}

// ApplyFunc 执行一批操作；调用方负责事务与超时。
type ApplyFunc func(ctx context.Context, script *Script, batch []Operation) error

// Runner 在进程内按场次单飞地跑回放。
//
// 合同（openspec: replay-control）：同一场次运行中再次启动返回同一个 replay_id
// （配合 409），不追加第二份操作；全局并发有上限。注册表只在内存里，
// 进程重启后「进行中」状态自然清空。
type Runner struct {
	mu    sync.Mutex
	runs  map[string]*runState
	limit int
	now   func() time.Time
	newID func() string
}

type runState struct {
	info     Info
	done     bool
	err      error
	cancel   context.CancelFunc
	finish   chan struct{}
	finished bool
	doneCh   chan struct{}
}

// NewRunner 创建运行器；limit<=0 时取默认值 2。
func NewRunner(limit int) *Runner {
	if limit <= 0 {
		limit = 2
	}
	return &Runner{
		runs:  map[string]*runState{},
		limit: limit,
		now:   time.Now,
		newID: randomID,
	}
}

// Start 启动一次回放。
//
// 返回 ErrReplayInProgress 时，Info 是正在运行的那一次；返回 ErrReplayLimit 时 Info 为空。
// onFinish 在回放结束时回调（成功传 nil），用于日志。
func (r *Runner) Start(script *Script, ops []Operation, speed float64, apply ApplyFunc, onFinish func(Info, error)) (Info, error) {
	return r.StartWithReset(context.Background(), script, ops, speed, nil, apply, onFinish)
}

// StartWithReset 与 Start 相同，但在占住运行位之后、开始播放之前先执行 beforeStart。
//
// beforeStart 失败时释放槽位并返回包装后的 ErrReplayResetFailed：
// 重置与启动必须绑定，重置失败不能留下「占位但没播」的状态。
func (r *Runner) StartWithReset(ctx context.Context, script *Script, ops []Operation, speed float64, beforeStart func(context.Context) error, apply ApplyFunc, onFinish func(Info, error)) (Info, error) {
	if script == nil || apply == nil {
		return Info{}, fmt.Errorf("回放参数不完整")
	}
	if speed <= 0 {
		speed = script.Speed
	}

	r.mu.Lock()
	if st, ok := r.runs[script.MatchExternalID]; ok && !st.done {
		info := st.info
		r.mu.Unlock()
		return info, ErrReplayInProgress
	}
	active := 0
	for _, st := range r.runs {
		if !st.done {
			active++
		}
	}
	if active >= r.limit {
		r.mu.Unlock()
		return Info{}, ErrReplayLimit
	}

	info := Info{
		ReplayID:  r.newID(),
		MatchID:   script.MatchExternalID,
		StartedAt: r.now(),
	}
	runCtx, cancelRun := context.WithCancel(context.Background())
	state := &runState{info: info, cancel: cancelRun, finish: make(chan struct{}), doneCh: make(chan struct{})}
	r.runs[script.MatchExternalID] = state
	r.mu.Unlock()

	if beforeStart != nil {
		if err := beforeStart(ctx); err != nil {
			r.mu.Lock()
			delete(r.runs, script.MatchExternalID)
			r.mu.Unlock()
			return Info{}, fmt.Errorf("%w: %v", ErrReplayResetFailed, err)
		}
	}

	go r.run(runCtx, state, script, ops, speed, apply, onFinish)
	return info, nil
}

func (r *Runner) run(ctx context.Context, state *runState, script *Script, ops []Operation, speed float64, apply ApplyFunc, onFinish func(Info, error)) {
	err := r.executeWithFinish(ctx, state.finish, script, ops, speed, apply)

	r.mu.Lock()
	state.done = true
	state.err = err
	close(state.doneCh)
	r.mu.Unlock()

	if onFinish != nil {
		onFinish(state.info, err)
	}
}

func (r *Runner) execute(ctx context.Context, script *Script, ops []Operation, speed float64, apply ApplyFunc) error {
	return r.executeWithFinish(ctx, nil, script, ops, speed, apply)
}

func (r *Runner) executeWithFinish(ctx context.Context, finish <-chan struct{}, script *Script, ops []Operation, speed float64, apply ApplyFunc) error {
	started := time.Now()
	for i, batch := range Batches(ops) {
		if wait := batchDelay(started, batch[0].AtMinute, speed); wait > 0 {
			timer := time.NewTimer(wait)
			select {
			case <-ctx.Done():
				timer.Stop()
				return ctx.Err()
			case <-finish:
				// 结束本场：不再等待节奏，立刻把剩下的事件确认完。
				timer.Stop()
			case <-timer.C:
			}
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		err := apply(ctx, script, batch)
		cancel()
		if err != nil {
			return fmt.Errorf("第 %d 批（minute=%d）应用失败: %w", i+1, batch[0].AtMinute, err)
		}
	}
	return nil
}

// batchDelay 返回距离 batch 目标时间还需要等待的时长。
func batchDelay(started time.Time, minute int, speed float64) time.Duration {
	if speed <= 0 {
		speed = DefaultSpeed
	}
	target := time.Duration(float64(minute) / speed * float64(time.Second))
	return target - time.Since(started)
}

// randomID 生成回放标识；只用于区分与日志，不参与幂等键。
func randomID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("rp-%d", time.Now().UnixNano())
	}
	return "rp-" + hex.EncodeToString(b[:])
}

// Status 返回某场次正在运行的回放；不在跑时返回 false。只读，不改任何状态。
func (r *Runner) Status(matchID string) (Info, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	st, ok := r.runs[matchID]
	if !ok || st.done {
		return Info{}, false
	}
	return st.info, true
}

// Cancel 停止某场正在运行的回放；没有在跑时返回 false。
func (r *Runner) Cancel(matchID string) bool {
	r.mu.Lock()
	st, ok := r.runs[matchID]
	r.mu.Unlock()
	if !ok || st.done || st.cancel == nil {
		return false
	}
	st.cancel()
	return true
}

// Finish 让某场正在运行的回放跳过剩余节奏，尽快把事件确认完（结束本场用）。
func (r *Runner) Finish(matchID string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	st, ok := r.runs[matchID]
	if !ok || st.done || st.finished {
		return false
	}
	st.finished = true
	close(st.finish)
	return true
}

// WaitDone 等某场回放真正结束；不在注册表里视为已结束。
//
// 结束本场时用：调用方要等账本落到终场再返回，否则进入页可能先读到旧比分。
func (r *Runner) WaitDone(ctx context.Context, matchID string) bool {
	r.mu.Lock()
	st, ok := r.runs[matchID]
	r.mu.Unlock()
	if !ok {
		return true
	}
	select {
	case <-st.doneCh:
		return true
	case <-ctx.Done():
		return false
	}
}
