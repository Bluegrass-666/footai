package segment

import (
	"encoding/base64"
	"errors"
	"testing"
)

func validEnvelope() Envelope {
	// 20 毫秒、16 kHz、单声道、pcm_s16le = 640 字节
	raw := make([]byte, 640)
	return Envelope{
		TurnID:        "vt_test",
		SegmentID:     "seg_0001",
		Sequence:      1,
		AudioOffsetMs: 0,
		DurationMs:    20,
		FormatVersion: DefaultFormatVersion,
		CaptureState:  "speech_active",
		AudioB64:      base64.StdEncoding.EncodeToString(raw),
	}
}

func TestValidateAcceptsWellFormedSegment(t *testing.T) {
	if err := validEnvelope().Validate(Default(), 0); err != nil {
		t.Fatalf("合法分段被拒绝: %v", err)
	}
}

func TestValidateRejectsMissingSegmentID(t *testing.T) {
	e := validEnvelope()
	e.SegmentID = ""
	if !errors.Is(e.Validate(Default(), 0), ErrNoSegmentID) {
		t.Fatal("缺 segment_id 应被拒绝")
	}
}

func TestValidateRejectsOutOfOrder(t *testing.T) {
	e := validEnvelope()
	e.Sequence = 3
	if !errors.Is(e.Validate(Default(), 1), ErrOutOfOrder) {
		t.Fatal("跳号应被拒绝")
	}
}

func TestValidateRejectsUnknownFormatVersion(t *testing.T) {
	e := validEnvelope()
	e.FormatVersion = "v2"
	if !errors.Is(e.Validate(Default(), 0), ErrFormatUnsupported) {
		t.Fatal("未知格式版本应被拒绝")
	}
}

func TestValidateRejectsWrongPayloadSize(t *testing.T) {
	e := validEnvelope()
	e.AudioB64 = base64.StdEncoding.EncodeToString(make([]byte, 100))
	if !errors.Is(e.Validate(Default(), 0), ErrPayloadSize) {
		t.Fatal("字节数不符应被拒绝")
	}
}

func TestValidateRejectsFrameAboveLimit(t *testing.T) {
	e := validEnvelope()
	e.Sequence = MaxInflightFrames + 1
	if !errors.Is(e.Validate(Default(), MaxInflightFrames), ErrTooManyFrames) {
		t.Fatal("超过帧数上限应被拒绝")
	}
}

func TestValidateRejectsAudioPastTurnLimit(t *testing.T) {
	// 帧长可以到 60 毫秒，所以保护要按时间轴算，不能按条数算
	e := validEnvelope()
	e.Sequence = 1
	e.DurationMs = 60
	e.AudioOffsetMs = MaxTurnSeconds*1000 - 30
	if !errors.Is(e.Validate(Default(), 0), ErrTooManyFrames) {
		t.Fatal("超过回合时长上限应被拒绝")
	}
}

func TestValidateAllowsLongFrameWithinTurnLimit(t *testing.T) {
	// 150 条 60 毫秒的帧只覆盖 9 秒，不该被条数上限误伤
	e := validEnvelope()
	e.Sequence = 151
	e.Sequence = 151
	e.DurationMs = 60
	e.AudioOffsetMs = 150 * 60
	e.AudioB64 = base64.StdEncoding.EncodeToString(make([]byte, 16000*2*60/1000))
	if err := e.Validate(Default(), 150); err != nil {
		t.Fatalf("9 秒处的 60 毫秒帧应被接受: %v", err)
	}
}

func TestValidateAllowsMetadataOnlyFrame(t *testing.T) {
	e := validEnvelope()
	e.AudioB64 = ""
	if err := e.Validate(Default(), 0); err != nil {
		t.Fatalf("元数据帧应可接收（验收脚本用）: %v", err)
	}
}
