package store

import "testing"

// 召回版本只增不减：对象版本推进或出现撤回屏障时都必须变化。
func TestRecallVersion(t *testing.T) {
	cases := []struct {
		name     string
		objects  []RecallObject
		barriers int
		want     string
	}{
		{"空集合", nil, 0, "0.0"},
		{"单对象", []RecallObject{{Version: 3}}, 0, "3.0"},
		{"取最大版本", []RecallObject{{Version: 1}, {Version: 7}, {Version: 4}}, 0, "7.0"},
		{"加入屏障", []RecallObject{{Version: 3}}, 2, "3.2"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := RecallVersion(tc.objects, tc.barriers); got != tc.want {
				t.Fatalf("RecallVersion = %q, want %q", got, tc.want)
			}
		})
	}
}
