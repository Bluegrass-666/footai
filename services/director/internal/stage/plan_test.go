package stage

import (
	"testing"
	"time"
)

func testPlan() *Plan {
	act := Lookup("nod_ack", nil)
	return Issue("s-1", act, StateBaseline, 7, "fact-v1", time.Now())
}

func TestIssuePlanComplete(t *testing.T) {
	p := testPlan()
	if !p.Complete() {
		t.Fatalf("签发的计划必须字段齐全：%+v", p)
	}
	if p.PresentationID == "" || p.Fallback == "" || p.ExpiresAt == "" {
		t.Fatalf("关键字段缺失：%+v", p)
	}
	exp, err := time.Parse(time.RFC3339, p.ExpiresAt)
	if err != nil || !exp.After(time.Now()) {
		t.Fatalf("到期时刻必须晚于现在：%q", p.ExpiresAt)
	}
}

func okEligibility() Eligibility {
	return Eligibility{
		SessionActive:         true,
		CurrentControlVersion: 7,
		Visibility:            Compact,
		FactVersion:           "fact-v1",
		AssetsReady:           true,
		ActionInCatalog:       true,
	}
}

func TestCheckEligibilityPasses(t *testing.T) {
	if ok, why := CheckEligibility(testPlan(), time.Now(), okEligibility()); !ok {
		t.Fatalf("正常条件应通过，得到 %q", why)
	}
}

// 八项里任一项不满足都必须拦下，并给出各自的原因。
func TestCheckEligibilityEachFailure(t *testing.T) {
	base := okEligibility()
	cases := []struct {
		name string
		mut  func(*Eligibility, *Plan)
		want string
	}{
		{"会话失效", func(e *Eligibility, _ *Plan) { e.SessionActive = false }, "session_inactive"},
		{"控制版本变化", func(e *Eligibility, _ *Plan) { e.CurrentControlVersion = 8 }, "control_version_changed"},
		{"隐藏", func(e *Eligibility, _ *Plan) { e.Visibility = Hidden }, "visibility_hidden"},
		{"低动态", func(e *Eligibility, _ *Plan) { e.LowMotion = true }, "low_motion"},
		{"事实版本变化", func(e *Eligibility, _ *Plan) { e.FactVersion = "fact-v2" }, "fact_version_changed"},
		{"用户输入中", func(e *Eligibility, _ *Plan) { e.UserBusy = true }, "user_busy"},
		{"资产未就绪", func(e *Eligibility, _ *Plan) { e.AssetsReady = false }, "asset_unavailable"},
		{"目录外动作", func(e *Eligibility, _ *Plan) { e.ActionInCatalog = false }, "action_not_in_catalog"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			e := base
			p := testPlan()
			tc.mut(&e, p)
			ok, why := CheckEligibility(p, time.Now(), e)
			if ok || why != tc.want {
				t.Fatalf("应拒绝且原因为 %q，得到 ok=%v why=%q", tc.want, ok, why)
			}
		})
	}
}

func TestCheckEligibilityExpired(t *testing.T) {
	p := testPlan()
	p.ExpiresAt = time.Now().Add(-time.Second).UTC().Format(time.RFC3339)
	if ok, why := CheckEligibility(p, time.Now(), okEligibility()); ok || why != "expired" {
		t.Fatalf("过期计划必须拒绝，得到 ok=%v why=%q", ok, why)
	}
}

func TestCheckEligibilityIncomplete(t *testing.T) {
	p := testPlan()
	p.ControlVersion = 0
	if ok, why := CheckEligibility(p, time.Now(), okEligibility()); ok || why != "plan_incomplete" {
		t.Fatalf("字段缺失必须视为无效，得到 ok=%v why=%q", ok, why)
	}
}

func TestRuntimeIssueReplacesAndCancelIsPermanent(t *testing.T) {
	r := NewRuntime()
	first := testPlan()
	r.Issue(first)
	if r.Current("s-1") == nil {
		t.Fatal("签发后应能读到当前计划")
	}

	second := testPlan()
	r.Issue(second)
	if cur := r.Current("s-1"); cur == nil || cur.PresentationID != second.PresentationID {
		t.Fatalf("新计划应覆盖旧计划，得到 %+v", cur)
	}

	if !r.Cancel("s-1", second.PresentationID) {
		t.Fatal("取消应成功")
	}
	if r.Current("s-1") != nil {
		t.Fatal("取消后不应再返回计划")
	}
	// 取消永久生效：再次签发同 ID 也不可能复活（ID 每次不同，这里断言取消集合）。
	if !r.Cancelled(second.PresentationID) {
		t.Fatal("取消应永久记录")
	}
}
