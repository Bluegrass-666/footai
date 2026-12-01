// Package audiostream 是合成音频的内存仓库。
//
// 约束（CP3 施工设计 §4.2、§8）：
//   - 只驻内存，不落盘、不进对象存储、不进日志；
//   - 每条音频带过期时刻，默认 120 秒；
//   - 容量有上限，满了淘汰最早的一条，不排队。
package audiostream

import (
	"errors"
	"sync"
	"time"
)

// ErrNotFound 表示没有该语音包或已过期。
var ErrNotFound = errors.New("语音包不存在或已过期")

// Item 是一段合成音频。
type Item struct {
	ID             string
	TurnID         string
	SessionID      string
	ControlVersion int
	Mode           string
	SegmentIndex   int
	SegmentCount   int
	Data           []byte
	DurationMs     int
	ExpiresAt      time.Time
}

// Store 是内存仓库。
type Store struct {
	mu       sync.Mutex
	items    map[string]*Item
	order    []string
	capacity int
	ttl      time.Duration
	now      func() time.Time
}

// New 创建仓库。capacity <= 0 时取 64，ttl <= 0 时取 120 秒。
func New(capacity int, ttl time.Duration) *Store {
	if capacity <= 0 {
		capacity = 64
	}
	if ttl <= 0 {
		ttl = 120 * time.Second
	}
	return &Store{
		items:    map[string]*Item{},
		capacity: capacity,
		ttl:      ttl,
		now:      time.Now,
	}
}

// Put 写入一段音频并返回其过期时刻。超出容量时淘汰最早的一条。
func (s *Store) Put(it *Item) time.Time {
	s.mu.Lock()
	defer s.mu.Unlock()
	expires := s.now().Add(s.ttl)
	it.ExpiresAt = expires
	if _, exists := s.items[it.ID]; !exists {
		s.order = append(s.order, it.ID)
	}
	s.items[it.ID] = it
	for len(s.items) > s.capacity && len(s.order) > 0 {
		oldest := s.order[0]
		s.order = s.order[1:]
		delete(s.items, oldest)
	}
	return expires
}

// Get 读取音频；过期或不存在返回 ErrNotFound。
func (s *Store) Get(id string) (*Item, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	it, ok := s.items[id]
	if !ok || s.now().After(it.ExpiresAt) {
		delete(s.items, id)
		return nil, ErrNotFound
	}
	return it, nil
}

// Invalidate 立即作废一段音频。
func (s *Store) Invalidate(id string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.items, id)
}

// Len 返回当前条目数，供就绪检查使用。
func (s *Store) Len() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.items)
}
