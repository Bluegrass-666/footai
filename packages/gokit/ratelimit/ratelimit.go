// Package ratelimit 提供进程内的固定窗口计数。
//
// 边界：计数只在内存里，进程重启清零；多实例时每个实例各算一份。
// 它不是审计记录，也不保存用户内容；只用来挡住短时间内的枚举与刷接口。
package ratelimit

import (
	"sync"
	"time"
)

const pruneThreshold = 1024

type window struct {
	count int
	until time.Time
}

// Limiter 按 (动作, 键) 计数。
type Limiter struct {
	mu      sync.Mutex
	now     func() time.Time
	windows map[string]window
}

// New 创建限流器。
func New() *Limiter {
	return &Limiter{now: time.Now, windows: make(map[string]window)}
}

// Allow 判断一次动作是否允许。
// 返回 false 时，第二个返回值是距窗口结束的剩余时长（用于 Retry-After）。
func (l *Limiter) Allow(action, key string, limit int, span time.Duration) (bool, time.Duration) {
	if limit <= 0 || span <= 0 {
		return true, 0
	}
	k := action + "\x00" + key
	now := l.now()

	l.mu.Lock()
	defer l.mu.Unlock()

	w, ok := l.windows[k]
	if !ok || !now.Before(w.until) {
		l.windows[k] = window{count: 1, until: now.Add(span)}
		l.pruneLocked(now)
		return true, 0
	}
	if w.count >= limit {
		return false, w.until.Sub(now)
	}
	w.count++
	l.windows[k] = w
	return true, 0
}

// pruneLocked 在表变大时顺手清理过期窗口；不做后台任务。
func (l *Limiter) pruneLocked(now time.Time) {
	if len(l.windows) < pruneThreshold {
		return
	}
	for k, w := range l.windows {
		if !now.Before(w.until) {
			delete(l.windows, k)
		}
	}
}
