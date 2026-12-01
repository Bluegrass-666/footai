package ratelimit

import (
	"testing"
	"time"
)

func TestAllowUntilLimit(t *testing.T) {
	l := New()
	now := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	l.now = func() time.Time { return now }

	for i := 0; i < 5; i++ {
		if ok, _ := l.Allow("obs", "s1", 5, time.Minute); !ok {
			t.Fatalf("第 %d 次应允许", i+1)
		}
	}
	ok, retry := l.Allow("obs", "s1", 5, time.Minute)
	if ok {
		t.Fatal("第 6 次应被拒")
	}
	if retry <= 0 || retry > time.Minute {
		t.Fatalf("Retry-After 应在窗口内，实际 %v", retry)
	}
}

func TestWindowExpires(t *testing.T) {
	l := New()
	now := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	l.now = func() time.Time { return now }

	if ok, _ := l.Allow("obs", "s1", 1, time.Minute); !ok {
		t.Fatal("首次应允许")
	}
	if ok, _ := l.Allow("obs", "s1", 1, time.Minute); ok {
		t.Fatal("同窗口第二次应被拒")
	}
	now = now.Add(time.Minute)
	if ok, _ := l.Allow("obs", "s1", 1, time.Minute); !ok {
		t.Fatal("窗口过后应重新允许")
	}
}

func TestKeysAndActionsAreIndependent(t *testing.T) {
	l := New()
	now := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	l.now = func() time.Time { return now }

	if ok, _ := l.Allow("obs", "s1", 1, time.Minute); !ok {
		t.Fatal("s1 首次应允许")
	}
	if ok, _ := l.Allow("obs", "s2", 1, time.Minute); !ok {
		t.Fatal("另一个键不应受影响")
	}
	if ok, _ := l.Allow("identity", "s1", 1, time.Minute); !ok {
		t.Fatal("另一个动作不应受影响")
	}
	if ok, _ := l.Allow("obs", "s1", 1, time.Minute); ok {
		t.Fatal("s1 的同动作第二次应被拒")
	}
}

func TestNonPositiveLimitIsUnlimited(t *testing.T) {
	l := New()
	if ok, _ := l.Allow("obs", "s1", 0, time.Minute); !ok {
		t.Fatal("上限为 0 时不应限制")
	}
}
