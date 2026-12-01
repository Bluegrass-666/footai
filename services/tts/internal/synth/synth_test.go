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
	if len(pcm) != wantBytes+44 {
		t.Fatalf("WAV 字节数应为 %d，得到 %d", wantBytes+44, len(pcm))
	}
	if string(pcm[0:4]) != "RIFF" || string(pcm[8:12]) != "WAVE" {
		t.Fatal("桩输出应是合法 WAV")
	}
	for _, b := range pcm[44:] {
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

func TestLocalNeedsEngineURL(t *testing.T) {
	if _, err := New(ModeLocal); !errors.Is(err, ErrEngineURLRequired) {
		t.Fatalf("local 缺少引擎地址应报错，得到 %v", err)
	}
	if _, err := NewLocal(""); !errors.Is(err, ErrEngineURLRequired) {
		t.Fatalf("空地址应报错，得到 %v", err)
	}
	if _, err := NewLocal("http://127.0.0.1:8088"); err != nil {
		t.Fatalf("有地址应构造成功，得到 %v", err)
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
