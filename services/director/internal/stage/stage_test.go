package stage

import "testing"

func TestSelectable(t *testing.T) {
	for _, v := range []Visibility{Hidden, Static, Compact} {
		if !Selectable(v) {
			t.Fatalf("%s 应可选", v)
		}
	}
	if Selectable(Closed) {
		t.Fatalf("closed 只能派生，不能由用户选择")
	}
	if Selectable("full") {
		t.Fatalf("未知取值不应可选")
	}
}

func TestDerive(t *testing.T) {
	cases := []struct {
		name     string
		stored   Visibility
		state    string
		display  string
		profile  string
		want     Visibility
		wantFrom string
	}{
		{"用户选择生效", Compact, "active", "personal", "private", Compact, FromSelf},
		{"首次进入默认静态", "", "active", "personal", "private", Static, FromSelf},
		{"共享显示压到隐藏", Compact, "active", "shared", "private", Hidden, FromSharedDisplay},
		{"共享可见性同样隐藏", Compact, "active", "personal", "shared", Hidden, FromSharedDisplay},
		{"结束后关闭", Compact, "ended", "personal", "private", Closed, FromEnded},
		{"到期后关闭", Compact, "expired", "personal", "private", Closed, FromEnded},
		{"删除优先于共享", Compact, "deleted", "shared", "private", Closed, FromDeleted},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, from := Derive(tc.stored, tc.state, tc.display, tc.profile)
			if got != tc.want || from != tc.wantFrom {
				t.Fatalf("Derive = %s/%s, want %s/%s", got, from, tc.want, tc.wantFrom)
			}
		})
	}
}

// 派生只会更保守：任何会话条件下都不会比用户选择更"露"。
func TestDeriveNeverMoreVisible(t *testing.T) {
	rank := map[Visibility]int{Closed: 0, Hidden: 1, Static: 2, Compact: 3}
	for _, stored := range []Visibility{Hidden, Static, Compact} {
		for _, state := range []string{"active", "ended", "deleted"} {
			for _, display := range []string{"personal", "shared"} {
				got, _ := Derive(stored, state, display, "private")
				if rank[got] > rank[stored] {
					t.Fatalf("派生结果 %s 比用户选择 %s 更可见（state=%s display=%s）", got, stored, state, display)
				}
			}
		}
	}
}
