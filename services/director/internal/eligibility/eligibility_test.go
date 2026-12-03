package eligibility

import (
	"testing"
	"time"
)

func baseInput() Input {
	now := time.Date(2026, 11, 26, 20, 0, 0, 0, time.UTC)
	return Input{
		SessionID:      "ws_1",
		MatchID:        "match_1",
		Status:         Confirmed,
		FactVersion:    3,
		OccurredAt:     now.Add(-5 * time.Minute),
		ConfirmedAt:    now.Add(-4 * time.Minute),
		Mode:           Strict,
		ControlVersion: 7,
		State:          StateActive,
		Frontier:       Frontier{At: now.Add(-2 * time.Minute), Source: FromObservation},
		SourceHealthy:  true,
		Class:          ClassKeyFact,
		Now:            now,
	}
}

func TestEvaluate(t *testing.T) {
	cases := []struct {
		name   string
		mutate func(*Input)
		want   Decision
		reason string
	}{
		{"缺事实版本", func(in *Input) { in.FactVersion = 0 }, Hold, "missing_input"},
		{"缺控制版本", func(in *Input) { in.ControlVersion = 0 }, Hold, "missing_input"},
		{"未知档位", func(in *Input) { in.Mode = "turbo" }, Hold, "missing_input"},
		{"已结束", func(in *Input) { in.State = StateEnded }, Cancel, "control_cancel"},
		{"已删除", func(in *Input) { in.State = StateDeleted }, Cancel, "control_cancel"},
		{"已撤回", func(in *Input) { in.Status = Retracted }, Cancel, "fact_retracted"},
		{"等待确认", func(in *Input) { in.Status = Waiting }, Hold, "fact_waiting"},
		{"冲突", func(in *Input) { in.Status = Conflicted }, Hold, "fact_conflicted"},
		{"时间语义缺失", func(in *Input) { in.OccurredAt = time.Time{} }, Hold, "time_unknown"},
		{"来源不可用", func(in *Input) { in.SourceHealthy = false }, Hold, "source_unavailable"},
		{"旧版本未送达", func(in *Input) { in.HasPendingReplacement = true }, Replace, "superseded"},
		{"关键事实过期", func(in *Input) { in.ExpiresAt = in.Now.Add(-time.Second) }, Silent, "expired"},
		{"氛围互动过期", func(in *Input) {
			in.Class = ClassAmbient
			in.ExpiresAt = in.Now.Add(-time.Second)
		}, Cancel, "expired_ambient"},
		{"控制动作不因过期丢弃", func(in *Input) {
			in.Class = ClassControl
			in.ExpiresAt = in.Now.Add(-time.Second)
		}, Deliver, "expired"},
		{"严格保护且前沿未知", func(in *Input) {
			in.Frontier = Frontier{Source: Unknown}
		}, NeedUserConfirmation, "frontier_unknown"},
		{"严格保护且事件晚于前沿", func(in *Input) {
			in.Frontier = Frontier{At: in.Now.Add(-10 * time.Minute), Source: FromObservation}
		}, Hold, "frontier_behind"},
		{"严格保护且前沿覆盖", func(in *Input) {}, Deliver, "fact_confirmed"},
		{"严格保护且静音", func(in *Input) { in.Quiet = true }, Cancel, "muted"},
		{"静音优先于事实状态", func(in *Input) { in.Quiet = true; in.Status = Waiting }, Cancel, "muted"},
		{"平衡陪看且窗口未到", func(in *Input) {
			in.Mode = Balanced
			in.ConfirmedAt = in.Now.Add(-30 * time.Second)
		}, Hold, "window_open"},
		{"平衡陪看且窗口已过", func(in *Input) { in.Mode = Balanced }, Deliver, "window_elapsed"},
		{"平衡陪看缺确认时刻", func(in *Input) {
			in.Mode = Balanced
			in.ConfirmedAt = time.Time{}
		}, Hold, "window_open"},
		{"快速资讯", func(in *Input) { in.Mode = Fast }, Deliver, "fact_confirmed"},
		{"快速资讯且静音", func(in *Input) { in.Mode = Fast; in.Quiet = true }, Cancel, "muted"},
	}

	cfg := DefaultConfig()
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			in := baseInput()
			tc.mutate(&in)

			got := Evaluate(in, cfg)
			if got.Decision != tc.want {
				t.Fatalf("decision = %s, want %s (reason %s)", got.Decision, tc.want, got.Reason)
			}
			if got.Reason != tc.reason {
				t.Fatalf("reason = %s, want %s", got.Reason, tc.reason)
			}

			// 纯函数：同一输入必须得到同一结果。
			again := Evaluate(in, cfg)
			if again.Decision != got.Decision || again.Reason != got.Reason {
				t.Fatalf("not deterministic: %v vs %v", got, again)
			}
		})
	}
}

func TestRetractedBeatsFrontier(t *testing.T) {
	in := baseInput()
	in.Status = Retracted
	in.Frontier = Frontier{Source: Unknown}

	if got := Evaluate(in, DefaultConfig()); got.Decision != Cancel {
		t.Fatalf("retracted decision = %s, want %s", got.Decision, Cancel)
	}
}

func TestStrictNeverDeliversWhenFrontierUnknown(t *testing.T) {
	cfg := DefaultConfig()
	for _, mode := range []Mode{Strict, Balanced, Fast} {
		in := baseInput()
		in.Mode = mode
		in.Frontier = Frontier{Source: Unknown}
		if got := Evaluate(in, cfg); mode == Strict && got.Decision == Deliver {
			t.Fatalf("strict delivered with unknown frontier: %v", got)
		}
	}
}

func TestWindow(t *testing.T) {
	cfg := Config{
		SourceStability: 90 * time.Second,
		FactConfirmWait: 60 * time.Second,
		UserProtection:  2 * time.Minute,
		Freshness:       45 * time.Second,
	}
	if got := cfg.Window(Balanced); got != 2*time.Minute {
		t.Fatalf("balanced window = %s, want 2m (max of four)", got)
	}
	if got := cfg.Window(Fast); got != 0 {
		t.Fatalf("fast window = %s, want 0", got)
	}
}

func TestBudgetAndExpiry(t *testing.T) {
	cfg := DefaultConfig()
	if got := cfg.BudgetFor(ClassStatus); got != cfg.StatusTTL {
		t.Fatalf("status budget = %s, want %s", got, cfg.StatusTTL)
	}
	if got := cfg.BudgetFor(ClassAmbient); got != cfg.AmbienceTTL {
		t.Fatalf("ambient budget = %s, want %s", got, cfg.AmbienceTTL)
	}
	if got := cfg.BudgetFor(ClassControl); got != 0 {
		t.Fatalf("control budget = %s, want 0 (never expires)", got)
	}
	if got := OnExpiry(ClassStatus); got != Silent {
		t.Fatalf("status expiry = %s, want %s", got, Silent)
	}
	if got := OnExpiry(ClassAmbient); got != Cancel {
		t.Fatalf("ambient expiry = %s, want %s", got, Cancel)
	}
}

func TestMissingInputsAreReported(t *testing.T) {
	in := baseInput()
	in.FactVersion = 0
	in.ControlVersion = 0

	got := Evaluate(in, DefaultConfig())
	if len(got.Missing) != 2 {
		t.Fatalf("missing = %v, want 2 entries", got.Missing)
	}
}

func TestProactiveRequiresConsent(t *testing.T) {
	in := baseInput()
	in.Proactive = true
	in.ProactiveAllowed = false
	res := Evaluate(in, DefaultConfig())
	if res.Decision != Hold || res.Reason != "proactive_not_allowed" {
		t.Fatalf("未授权主动必须 hold，得到 %+v", res)
	}

	in.ProactiveAllowed = true
	res = Evaluate(in, DefaultConfig())
	if res.Decision != Deliver {
		t.Fatalf("已授权且进度已知应送达，得到 %+v", res)
	}
}
