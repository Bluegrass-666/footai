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

// ErrEngineURLRequired 表示 local 模式缺少引擎地址。
var ErrEngineURLRequired = errors.New("TTS_MODE=local 需要 TTS_ENGINE_URL")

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
	return WrapPCM(make([]byte, samples*2), duration), duration, nil
}

// WrapPCM 给裸 PCM 加上 WAV 头，保证浏览器能直接播放。
// 输出统一为 24kHz、16bit、单声道。
func WrapPCM(pcm []byte, durationMs int) []byte {
	const headerLen = 44
	out := make([]byte, headerLen+len(pcm))
	byteRate := SampleRate * 2
	copy(out[0:4], "RIFF")
	putLE32(out[4:8], uint32(36+len(pcm)))
	copy(out[8:12], "WAVE")
	copy(out[12:16], "fmt ")
	putLE32(out[16:20], 16)
	putLE16(out[20:22], 1) // PCM
	putLE16(out[22:24], 1) // mono
	putLE32(out[24:28], SampleRate)
	putLE32(out[28:32], uint32(byteRate))
	putLE16(out[32:34], 2) // block align
	putLE16(out[34:36], 16)
	copy(out[36:40], "data")
	putLE32(out[40:44], uint32(len(pcm)))
	copy(out[headerLen:], pcm)
	return out
}

func putLE16(b []byte, v uint16) {
	b[0] = byte(v)
	b[1] = byte(v >> 8)
}

func putLE32(b []byte, v uint32) {
	b[0] = byte(v)
	b[1] = byte(v >> 8)
	b[2] = byte(v >> 16)
	b[3] = byte(v >> 24)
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
// Local 需要引擎地址，用 NewLocal 构造。
func New(mode Mode) (Synth, error) {
	switch mode {
	case ModeOff:
		return nil, nil
	case ModeStub:
		return Stub{}, nil
	case ModeLocal:
		return nil, ErrEngineURLRequired
	default:
		return nil, fmt.Errorf("未知合成模式 %q", mode)
	}
}
