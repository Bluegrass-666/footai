package main

import "testing"

func TestShouldPrewarm(t *testing.T) {
	cases := []struct {
		name string
		st   *replayStatus
		want bool
	}{
		{"不在跑", &replayStatus{Running: false, ElapsedMinutes: 89, DurationMinutes: 90}, false},
		{"还早", &replayStatus{Running: true, ElapsedMinutes: 80, DurationMinutes: 90}, false},
		{"窗口内", &replayStatus{Running: true, ElapsedMinutes: 85.2, DurationMinutes: 90}, true},
		{"已结束", &replayStatus{Running: true, ElapsedMinutes: 90, DurationMinutes: 90}, true},
		{"时长缺失", &replayStatus{Running: true, ElapsedMinutes: 85}, false},
	}
	for _, c := range cases {
		if got := shouldPrewarm(c.st); got != c.want {
			t.Fatalf("%s: 期望 %v，实际 %v", c.name, c.want, got)
		}
	}
}
