package audiostream

import (
	"testing"
	"time"
)

func TestPutGetAndExpiry(t *testing.T) {
	now := time.Now()
	s := New(4, time.Minute)
	s.now = func() time.Time { return now }

	s.Put(&Item{ID: "sp-1", SessionID: "s-1", Data: []byte{1, 2, 3}})
	if _, err := s.Get("sp-1"); err != nil {
		t.Fatalf("未过期时应能读取: %v", err)
	}

	now = now.Add(61 * time.Second)
	if _, err := s.Get("sp-1"); err != ErrNotFound {
		t.Fatalf("过期后应返回 ErrNotFound，得到 %v", err)
	}
}

func TestInvalidate(t *testing.T) {
	s := New(4, time.Minute)
	s.Put(&Item{ID: "sp-1", SessionID: "s-1"})
	s.Invalidate("sp-1")
	if _, err := s.Get("sp-1"); err != ErrNotFound {
		t.Fatalf("作废后应返回 ErrNotFound，得到 %v", err)
	}
}

func TestCapacityEvictsOldest(t *testing.T) {
	s := New(2, time.Minute)
	s.Put(&Item{ID: "sp-1"})
	s.Put(&Item{ID: "sp-2"})
	s.Put(&Item{ID: "sp-3"})
	if s.Len() != 2 {
		t.Fatalf("容量应为 2，得到 %d", s.Len())
	}
	if _, err := s.Get("sp-1"); err != ErrNotFound {
		t.Fatalf("最早的一条应被淘汰，得到 %v", err)
	}
	if _, err := s.Get("sp-3"); err != nil {
		t.Fatalf("最新一条应保留: %v", err)
	}
}
