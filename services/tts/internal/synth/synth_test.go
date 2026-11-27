package synth

import (
	"context"
	"errors"
	"testing"
)

func TestParseMode(t *testing.T) {
	cases := map[string]Mode{"": ModeOff, "off": ModeOff, "stub": ModeStub, "local": ModeLocal}
	for raw, want := range cases {
		got, err := ParseMode(raw)
		if err != nil || got != want {
			t.Fatalf("ParseMode(%q) = %q, %v; 期望 %q", raw, got, err, want)
		}
	}
	if _, err := ParseMode("loud"); err == nil {
		t.Fatal("非法模式应返回错误")
	}
}

func TestStubDurationMatchesChars(t *testing.T) {
	// 十四个字：14 × 220ms = 3080ms
	pcm, dur, err := Stub{}.Synthesize(context.Background(), "这场目前一比零主队领先了", 15000)
	if err != nil {
		t.Fatal(err)
	}
	want := 14 * msPerChar
	if abs(dur-want) > want/5 {
		t.Fatalf("时长应在 ±20%% 内，得到 %d，期望约 %d", dur, want)
	}
	wantBytes := SampleRate * dur / 1000 * 2
	if len(pcm) != wantBytes {
		t.Fatalf("PCM 字节数应为 %d，得到 %d", wantBytes, len(pcm))
	}
	for _, b := range pcm {
		if b != 0 {
			t.Fatal("桩输出应为静音")
		}
	}
}

func TestStubHonoursMaxDuration(t *testing.T) {
	_, dur, err := Stub{}.Synthesize(context.Background(), "很长很长很长很长很长很长很长很长很长", 1000)
	if err != nil {
		t.Fatal(err)
	}
	if dur != 1000 {
		t.Fatalf("应被 max_duration_ms 截到 1000，得到 %d", dur)
	}
}

func TestNewLocalIsRejected(t *testing.T) {
	if _, err := New(ModeLocal); !errors.Is(err, ErrLocalNotImplemented) {
		t.Fatalf("local 应返回 ErrLocalNotImplemented，得到 %v", err)
	}
	if s, err := New(ModeOff); err != nil || s != nil {
		t.Fatalf("off 应返回 nil 合成器，得到 %v, %v", s, err)
	}
}

func abs(n int) int {
	if n < 0 {
		return -n
	}
	return n
}
