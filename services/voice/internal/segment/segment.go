// Package segment 校验音频分段信封。
//
// 约束（49 号方案 §4.2 / §2.4，施工设计 §5.2）：
//   - 第一版只接受单声道 16 kHz、pcm_s16le、20–60 毫秒一帧；
//   - 序号在回合内严格递增，跳号与重复都不拼成完整回合；
//   - 不含 payload 的元数据帧可以接收（验收脚本用），带 payload 时校验字节数；
//   - 不在这里判断"是不是用户想做的事"，只判断格式与顺序。
package segment

import (
	"encoding/base64"
	"errors"
	"fmt"
)

const (
	// SampleRateHz 是上传采样率。
	SampleRateHz = 16000
	// BytesPerSample 是 pcm_s16le 的单采样字节数。
	BytesPerSample = 2
	// FrameMinMs / FrameMaxMs 是允许的帧长范围。
	FrameMinMs = 20
	FrameMaxMs = 60
	// MaxInflightFrames 是单回合的分段条数上限，只用于防滥用。
	// 真正的时长保护是 MaxTurnSeconds：帧长可以在 20–60 毫秒之间，
	// 按条数卡会把 60 毫秒的帧提前掐死（150 × 60 毫秒只有 9 秒）。
	MaxInflightFrames = 2000
	// MaxTurnSeconds 与 MaxSilenceMs 是保护上限，不是评价用户说话方式的标准。
	MaxTurnSeconds = 30
	MaxSilenceMs   = 1800
	// DefaultFormatVersion 是本轮唯一的音频格式版本。
	DefaultFormatVersion = "v1"
)

// 信封校验错误。
var (
	ErrNoSegmentID       = errors.New("segment_id required")
	ErrOutOfOrder        = errors.New("segment out of order")
	ErrFormatUnsupported = errors.New("audio format unsupported")
	ErrFrameTooLong      = errors.New("frame duration out of range")
	ErrPayloadSize       = errors.New("audio payload size mismatch")
	ErrTooManyFrames     = errors.New("frame count above limit")
)

// Contract 是一次回合协商出的音频合同。
type Contract struct {
	FormatVersion  string `json:"format_version"`
	Channels       int    `json:"channels"`
	SampleRateHz   int    `json:"sample_rate_hz"`
	Encoding       string `json:"encoding"`
	FrameMs        int    `json:"frame_ms"`
	MaxTurnSeconds int    `json:"max_turn_seconds"`
	MaxSilenceMs   int    `json:"max_silence_ms"`
	MaxInflight    int    `json:"max_inflight_frames"`
	CapturePerm    string `json:"capture_permission"`
}

// Default 返回本轮固定合同。参数调整必须改这里并留下决策记录。
func Default() Contract {
	return Contract{
		FormatVersion:  DefaultFormatVersion,
		Channels:       1,
		SampleRateHz:   SampleRateHz,
		Encoding:       "pcm_s16le",
		FrameMs:        FrameMinMs,
		MaxTurnSeconds: MaxTurnSeconds,
		MaxSilenceMs:   MaxSilenceMs,
		MaxInflight:    MaxInflightFrames,
		CapturePerm:    "user_initiated",
	}
}

// Envelope 是客户端上传的一段音频。
type Envelope struct {
	TurnID        string `json:"turn_id"`
	SessionID     string `json:"session_id"`
	SegmentID     string `json:"segment_id"`
	Sequence      int    `json:"sequence"`
	AudioOffsetMs int    `json:"audio_offset_ms"`
	DurationMs    int    `json:"duration_ms"`
	FormatVersion string `json:"format_version"`
	CaptureState  string `json:"capture_state"`
	AudioB64      string `json:"audio_b64"`
}

// Validate 按合同与当前回合进度校验一段音频。lastSequence 是服务端已接收的最大序号。
func (e Envelope) Validate(c Contract, lastSequence int) error {
	if e.SegmentID == "" {
		return ErrNoSegmentID
	}
	if e.Sequence != lastSequence+1 {
		return fmt.Errorf("%w: got %d, want %d", ErrOutOfOrder, e.Sequence, lastSequence+1)
	}
	if e.Sequence > c.MaxInflight {
		return ErrTooManyFrames
	}
	// 时长保护按音频时间轴判断，与帧长无关。
	if e.AudioOffsetMs+e.DurationMs > c.MaxTurnSeconds*1000 {
		return fmt.Errorf("%w: offset %d + duration %d exceeds %d ms",
			ErrTooManyFrames, e.AudioOffsetMs, e.DurationMs, c.MaxTurnSeconds*1000)
	}
	if e.FormatVersion != c.FormatVersion {
		return fmt.Errorf("%w: format_version %q", ErrFormatUnsupported, e.FormatVersion)
	}
	if e.DurationMs < FrameMinMs || e.DurationMs > FrameMaxMs {
		return fmt.Errorf("%w: duration_ms %d", ErrFrameTooLong, e.DurationMs)
	}
	if e.AudioOffsetMs < 0 || e.AudioOffsetMs > c.MaxTurnSeconds*1000 {
		return fmt.Errorf("%w: audio_offset_ms %d", ErrFrameTooLong, e.AudioOffsetMs)
	}
	if e.AudioB64 == "" {
		return nil
	}
	raw, err := base64.StdEncoding.DecodeString(e.AudioB64)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrPayloadSize, err)
	}
	want := SampleRateHz * BytesPerSample * e.DurationMs / 1000
	if len(raw) != want {
		return fmt.Errorf("%w: got %d bytes, want %d", ErrPayloadSize, len(raw), want)
	}
	return nil
}
