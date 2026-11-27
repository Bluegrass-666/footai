package playback

import (
	"testing"
)

type recorder struct{ got []Snapshot }

func (r *recorder) Publish(s Snapshot) { r.got = append(r.got, s) }

func TestHappyPathAndStopVsEnd(t *testing.T) {
	rec := &recorder{}
	s := New(rec)

	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 3}); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StatePlaying, ControlVersion: 3}); err != nil {
		t.Fatal(err)
	}
	stop, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateStopped, Reason: "user_stop", ControlVersion: 3})
	if err != nil {
		t.Fatal(err)
	}
	if stop.State != StateStopped {
		t.Fatalf("期望 stopped，得到 %s", stop.State)
	}
	if len(rec.got) != 3 {
		t.Fatalf("每次迁移都应发布事件，得到 %d", len(rec.got))
	}

	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateEnded, ControlVersion: 3}); err == nil {
		t.Fatal("stopped → ended 应被拒绝")
	}
}

func TestStoppedCannotResumePlaying(t *testing.T) {
	s := New(nil)
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 1})
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StatePlaying, ControlVersion: 1})
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StateStopped, ControlVersion: 1})

	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StatePlaying, ControlVersion: 1}); err != ErrIllegal {
		t.Fatalf("stopped → playing 应被拒绝，得到 %v", err)
	}
	if got := s.Get("s-1"); got.State != StateStopped {
		t.Fatalf("非法迁移不应改变状态，得到 %s", got.State)
	}
}

func TestStaleVersionRejected(t *testing.T) {
	s := New(nil)
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 5})
	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateBlocked, ControlVersion: 4}); err != ErrStale {
		t.Fatalf("过期版本应被拒绝，得到 %v", err)
	}
}

func TestBadRequest(t *testing.T) {
	s := New(nil)
	if _, err := s.Apply("", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 1}); err != ErrBadRequest {
		t.Fatalf("缺少会话应报错，得到 %v", err)
	}
	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed}); err != ErrBadRequest {
		t.Fatalf("缺少控制版本应报错，得到 %v", err)
	}
}

func TestNaturalEndDiffersFromStop(t *testing.T) {
	s := New(nil)
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 1})
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StatePlaying, ControlVersion: 1})
	end, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateEnded, ControlVersion: 1})
	if err != nil {
		t.Fatal(err)
	}
	if end.State != StateEnded {
		t.Fatalf("自然播完应为 ended，得到 %s", end.State)
	}
}
