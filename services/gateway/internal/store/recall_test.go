package store

import "testing"

// 召回版本必须对任意对象的变化与许可状态变化敏感，不能只看最大值。
func TestRecallVersion(t *testing.T) {
	cases := []struct {
		name     string
		objects  []RecallObject
		barriers int
		consent  string
		want     string
	}{
		{"空集合", nil, 0, "", "0.0.0.-"},
		{"单对象", []RecallObject{{Version: 3}}, 0, "", "3.3.0.-"},
		{"最大与总和", []RecallObject{{Version: 1}, {Version: 7}, {Version: 4}}, 0, "", "7.12.0.-"},
		{"加入屏障", []RecallObject{{Version: 3}}, 2, "", "3.3.2.-"},
		{"低版本对象被暂停后版本推进", []RecallObject{{Version: 3}, {Version: 3}}, 0, "", "3.6.0.-"},
		{"许可状态参与", []RecallObject{{Version: 3}}, 0, "sound_mode", "3.3.0.sound_mode"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := RecallVersion(tc.objects, tc.barriers, tc.consent); got != tc.want {
				t.Fatalf("RecallVersion = %q, want %q", got, tc.want)
			}
		})
	}
}

// 暂停非最大版本对象时，新旧版本必须不同。
func TestRecallVersionChangesOnLowVersionPause(t *testing.T) {
	before := RecallVersion([]RecallObject{{Version: 5}, {Version: 2}}, 0, "sound_mode")
	after := RecallVersion([]RecallObject{{Version: 5}, {Version: 3}}, 0, "sound_mode")
	if before == after {
		t.Fatalf("暂停低版本对象后版本不应保持不变：%q", after)
	}
	revoked := RecallVersion([]RecallObject{{Version: 5}, {Version: 3}}, 0, "")
	if after == revoked {
		t.Fatalf("撤回许可后版本不应保持不变：%q", revoked)
	}
}
