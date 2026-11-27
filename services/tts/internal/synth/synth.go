// Package synth 负责把定稿文字变成 PCM。
//
// 本版本只实现桩：按字数生成等长静音。真实现属 CP3b，且必须等开声门实测通过。
package synth

import (
	"context"
	"errors"
	"fmt"
	"strings"
)

// Mode 是合成模式。
type Mode string

const (
	// ModeOff 不合成；接口直接拒绝。
	ModeOff Mode = "off"
	// ModeStub 生成等长静音，只用于门禁与联调。
	ModeStub Mode = "stub"
	// ModeLocal 本地模型合成，CP3b 才允许出现。
	ModeLocal Mode = "local"
)

// ErrLocalNotImplemented 表示本构建没有真实现。
var ErrLocalNotImplemented = errors.New("local 合成属 CP3b，本构建不包含")

// ParseMode 解析 TTS_MODE。空值视为 off，非法值返回错误，由调用方以退出码 2 结束。
func ParseMode(raw string) (Mode, error) {
	switch strings.TrimSpace(strings.ToLower(raw)) {
	case "", string(ModeOff):
		return ModeOff, nil
	case string(ModeStub):
		return ModeStub, nil
	case string(ModeLocal):
		return ModeLocal, nil
	default:
		return "", fmt.Errorf("TTS_MODE=%q 非法，允许: off / stub / local", raw)
	}
}

// Synth 是一次合成能力。返回 24kHz、16bit、单声道 PCM 与时长毫秒。
type Synth interface {
	Synthesize(ctx context.Context, text string, maxDurationMs int) (pcm []byte, durationMs int, err error)
}

const (
	// SampleRate 是输出采样率。
	SampleRate = 24000
	// msPerChar 是桩的字均时长，用于让音频长度与文字匹配。
	msPerChar = 220
	// minDurationMs 防止过短音频没有可听片段。
	minDurationMs = 500
)

// Stub 按字数生成静音，时长与文字匹配（±20%）。
type Stub struct{}

// Synthesize 实现 Synth。
func (Stub) Synthesize(_ context.Context, text string, maxDurationMs int) ([]byte, int, error) {
	chars := len([]rune(strings.TrimSpace(text)))
	if chars == 0 {
		return nil, 0, errors.New("空文本不合成")
	}
	duration := chars * msPerChar
	if duration < minDurationMs {
		duration = minDurationMs
	}
	if maxDurationMs > 0 && duration > maxDurationMs {
		duration = maxDurationMs
	}
	samples := SampleRate * duration / 1000
	return make([]byte, samples*2), duration, nil
}

// EstimateDuration 按字均时长估算毫秒数，供请求前的超长判断使用。
func EstimateDuration(text string) int {
	chars := len([]rune(strings.TrimSpace(text)))
	if chars == 0 {
		return 0
	}
	d := chars * msPerChar
	if d < minDurationMs {
		d = minDurationMs
	}
	return d
}

// New 按模式构造合成器。Off 返回 nil，调用方据此拒绝全部请求。
func New(mode Mode) (Synth, error) {
	switch mode {
	case ModeOff:
		return nil, nil
	case ModeStub:
		return Stub{}, nil
	case ModeLocal:
		return nil, ErrLocalNotImplemented
	default:
		return nil, fmt.Errorf("未知合成模式 %q", mode)
	}
}
