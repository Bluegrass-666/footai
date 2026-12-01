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
	if len(rec.got) != 3 {
		t.Fatalf("非法迁移不应发布事件，得到 %d 条", len(rec.got))
	}
}

// armed / playing / stopped / ended 四次迁移各发布一条 playback.changed，带状态与原因。
func TestPlaybackChangedCarriesStateAndReason(t *testing.T) {
	rec := &recorder{}
	s := New(rec)

	for _, in := range []Transition{
		{TurnID: "ct-stop", State: StateArmed, ControlVersion: 2},
		{TurnID: "ct-stop", State: StatePlaying, ControlVersion: 2},
		{TurnID: "ct-stop", State: StateStopped, Reason: "user_stop", ControlVersion: 2},
	} {
		if _, err := s.Apply("s-stop", in); err != nil {
			t.Fatal(err)
		}
	}
	for _, in := range []Transition{
		{TurnID: "ct-end", State: StateArmed, ControlVersion: 2},
		{TurnID: "ct-end", State: StatePlaying, ControlVersion: 2},
		{TurnID: "ct-end", State: StateEnded, ControlVersion: 2},
	} {
		if _, err := s.Apply("s-end", in); err != nil {
			t.Fatal(err)
		}
	}

	want := []struct {
		session string
		state   State
		reason  string
	}{
		{"s-stop", StateArmed, ""},
		{"s-stop", StatePlaying, ""},
		{"s-stop", StateStopped, "user_stop"},
		{"s-end", StateArmed, ""},
		{"s-end", StatePlaying, ""},
		{"s-end", StateEnded, ""},
	}
	if len(rec.got) != len(want) {
		t.Fatalf("发布条数不对：%d", len(rec.got))
	}
	for i, w := range want {
		got := rec.got[i]
		if got.SessionID != w.session || got.State != w.state || got.Reason != w.reason {
			t.Fatalf("#%d 期望 %s/%s/%q，得到 %s/%s/%q", i,
				w.session, w.state, w.reason, got.SessionID, got.State, got.Reason)
		}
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
	rec := &recorder{}
	s := New(rec)
	_, _ = s.Apply("s-1", Transition{TurnID: "ct-1", State: StateArmed, ControlVersion: 5})
	if _, err := s.Apply("s-1", Transition{TurnID: "ct-1", State: StateBlocked, ControlVersion: 4}); err != ErrStale {
		t.Fatalf("过期版本应被拒绝，得到 %v", err)
	}
	if len(rec.got) != 1 {
		t.Fatalf("过期版本不应发布事件，得到 %d 条", len(rec.got))
	}
	if got := s.Get("s-1"); got.State != StateArmed {
		t.Fatalf("过期版本不应改变状态，得到 %s", got.State)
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
