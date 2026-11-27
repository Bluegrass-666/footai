package turn

import "testing"

func TestCanTransition(t *testing.T) {
	cases := []struct {
		from, to string
		want     bool
		why      string
	}{
		{StateCreated, StateActive, true, "用户开始后进入可接收"},
		{StateCreated, StateCancelled, true, "准备阶段可以取消"},
		{StateActive, StateSealing, true, "停止或封口"},
		{StateSealing, StateReview, true, "桩返回最终文字"},
		{StateSealing, StateUncertain, true, "识别不确定"},
		{StateSealing, StateCancelled, true, "识别期间用户取消优先"},
		{StateReview, StateCancelled, true, "展示后仍可放弃"},
		{StateCreated, StateSealing, false, "没开始不能封口"},
		{StateCancelled, StateActive, false, "取消后不能复活"},
		{StateReview, StateSealing, false, "不能重新封口"},
		{StateExpired, StateActive, false, "过期不能续传"},
	}
	for _, c := range cases {
		if got := CanTransition(c.from, c.to); got != c.want {
			t.Errorf("%s → %s = %v，期望 %v（%s）", c.from, c.to, got, c.want, c.why)
		}
	}
}

func TestCanAcceptFrames(t *testing.T) {
	for _, s := range []string{StateCreated, StateSealing, StateReview, StateCancelled, StateExpired} {
		if CanAcceptFrames(s) {
			t.Errorf("%s 不应接收音频", s)
		}
	}
	if !CanAcceptFrames(StateActive) {
		t.Fatal("active 应接收音频")
	}
}

func TestIsTerminal(t *testing.T) {
	for _, s := range []string{StateCancelled, StateFailed, StateExpired} {
		if !IsTerminal(s) {
			t.Errorf("%s 应是终态", s)
		}
	}
	for _, s := range []string{StateCreated, StateActive, StateSealing, StateReview, StateUncertain} {
		if IsTerminal(s) {
			t.Errorf("%s 不应是终态", s)
		}
	}
}
