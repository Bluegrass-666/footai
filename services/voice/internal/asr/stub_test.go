package asr

import (
	"context"
	"errors"
	"testing"

	"example.com/football-companion/services/voice/internal/turn"
)

func TestParseMode(t *testing.T) {
	cases := map[string]Mode{
		"":            ModeFinalFixed,
		"final_fixed": ModeFinalFixed,
		"uncertain":   ModeUncertain,
		"off":         ModeOff,
	}
	for raw, want := range cases {
		got, err := ParseMode(raw)
		if err != nil {
			t.Fatalf("ParseMode(%q) 返回错误: %v", raw, err)
		}
		if got != want {
			t.Errorf("ParseMode(%q) = %q，期望 %q", raw, got, want)
		}
	}
	if _, err := ParseMode("smart"); !errors.Is(err, ErrUnknownMode) {
		t.Fatal("未知模式应被拒绝")
	}
}

func TestStubResults(t *testing.T) {
	ctx := context.Background()

	final := NewStub(ModeFinalFixed).Recognize(ctx, "vt_1", 3)
	if final.State != turn.StateReview || final.Text != StubText || !final.Stub {
		t.Errorf("final_fixed 结果不符: %+v", final)
	}

	uncertain := NewStub(ModeUncertain).Recognize(ctx, "vt_1", 3)
	if uncertain.State != turn.StateUncertain || uncertain.Text != "" || uncertain.Reason != "low_confidence" {
		t.Errorf("uncertain 结果不符: %+v", uncertain)
	}

	off := NewStub(ModeOff).Recognize(ctx, "vt_1", 3)
	if off.State != turn.StateFailed || off.Reason != "TRANSCRIPT_UNAVAILABLE" {
		t.Errorf("off 结果不符: %+v", off)
	}
}
