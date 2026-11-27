package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"example.com/football-companion/services/voice/internal/asr"
	"example.com/football-companion/services/voice/internal/segment"
	"example.com/football-companion/services/voice/internal/store"
	"example.com/football-companion/services/voice/internal/turn"
)

// fakeSvc 只实现 httpapi 需要的行为，用来验证错误映射与取消优先级。
type fakeSvc struct {
	turn        *store.Turn
	createErr   error
	addErr      error
	sealErr     error
	completeErr error
	completeTo  string
}

func (f *fakeSvc) Create(_ context.Context, sessionID, _, asrMode, formatVersion, contractVersion string, ttl time.Duration) (*store.Turn, error) {
	if f.createErr != nil {
		return nil, f.createErr
	}
	f.turn = &store.Turn{
		TurnID: "vt_test", SessionID: sessionID, State: turn.StateCreated,
		CaptureState: "requesting", CreatedAt: time.Now(), ExpiresAt: time.Now().Add(ttl),
	}
	return f.turn, nil
}

func (f *fakeSvc) Start(_ context.Context, _ string, _ string) (*store.Turn, error) {
	f.turn.State = turn.StateActive
	f.turn.CaptureState = "capturing"
	return f.turn, nil
}

func (f *fakeSvc) AddSegment(_ context.Context, _ string, _ segment.Envelope) (*store.Turn, error) {
	if f.addErr != nil {
		return nil, f.addErr
	}
	f.turn.LastSequence++
	return f.turn, nil
}

func (f *fakeSvc) Seal(_ context.Context, _ string, _ string, _ int) (*store.Turn, error) {
	if f.sealErr != nil {
		return nil, f.sealErr
	}
	if f.turn.State == turn.StateActive {
		f.turn.State = turn.StateSealing
	}
	return f.turn, nil
}

func (f *fakeSvc) Complete(_ context.Context, _ string, state, captureState string) (*store.Turn, error) {
	if f.completeErr != nil {
		return nil, f.completeErr
	}
	f.turn.State = state
	f.turn.CaptureState = captureState
	return f.turn, nil
}

func (f *fakeSvc) Cancel(_ context.Context, _ string, _ string) (*store.Turn, error) {
	f.turn.State = turn.StateCancelled
	f.turn.CaptureState = "failed"
	now := time.Now()
	f.turn.CancelledAt = &now
	return f.turn, nil
}

func (f *fakeSvc) Get(_ context.Context, _ string) (*store.Turn, error) { return f.turn, nil }

func newAPI(svc Service) *API {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	return New(svc, asr.NewStub(asr.ModeFinalFixed), asr.ModeFinalFixed, 5*time.Minute, logger)
}

func do(t *testing.T, a *API, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	mux := http.NewServeMux()
	a.Register(mux)
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func errCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var body struct {
		Code string `json:"code"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("响应不是 JSON: %s", rec.Body.String())
	}
	return body.Code
}

func TestCreateRequiresOperationID(t *testing.T) {
	rec := do(t, newAPI(&fakeSvc{}), http.MethodPost, "/v1/voice-turns", `{"session_id":"ws_1"}`)
	if rec.Code != http.StatusBadRequest || errCode(t, rec) != "operation_required" {
		t.Fatalf("期望 400 operation_required，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestCreateRejectsTranscriptRetention(t *testing.T) {
	rec := do(t, newAPI(&fakeSvc{}), http.MethodPost, "/v1/voice-turns",
		`{"session_id":"ws_1","operation_id":"op_1","retain_transcript":true}`)
	if rec.Code != http.StatusBadRequest || errCode(t, rec) != "retention_not_supported" {
		t.Fatalf("期望 400 retention_not_supported，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestCreateOnEndedSession(t *testing.T) {
	f := &fakeSvc{createErr: store.ErrSessionNotActive}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns",
		`{"session_id":"ws_1","operation_id":"op_1"}`)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "session_not_active" {
		t.Fatalf("期望 409 session_not_active，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestFramesAfterCancelRejected(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateCancelled}}
	f.addErr = store.ErrTurnCancelled
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/frames",
		`{"segment_id":"seg_0001","sequence":1,"duration_ms":20,"format_version":"v1"}`)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "VOICE_TURN_CANCELLED" {
		t.Fatalf("期望 409 VOICE_TURN_CANCELLED，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestSealReturnsStubTranscript(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive}}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/seal",
		`{"operation_id":"op_seal","last_sequence":4}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d %s", rec.Code, rec.Body.String())
	}
	var body struct {
		State      string `json:"state"`
		Transcript struct {
			State string `json:"state"`
			Text  string `json:"text"`
			Stub  bool   `json:"stub"`
		} `json:"transcript"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("响应解析失败: %v", err)
	}
	if body.State != turn.StateReview || body.Transcript.Text != asr.StubText || !body.Transcript.Stub {
		t.Fatalf("封口结果不符: %s", rec.Body.String())
	}
}

func TestSealWhileCancelledWins(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive}, completeErr: store.ErrTurnCancelled}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/seal",
		`{"operation_id":"op_seal","last_sequence":4}`)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "VOICE_TURN_CANCELLED" {
		t.Fatalf("识别期间取消应以取消为准，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestCancelIsIdempotent(t *testing.T) {
	a := newAPI(&fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive}})
	for i := 0; i < 2; i++ {
		rec := do(t, a, http.MethodPost, "/v1/voice-turns/vt_1/cancel", `{"operation_id":"op_cancel"}`)
		if rec.Code != http.StatusOK {
			t.Fatalf("第 %d 次取消得到 %d %s", i+1, rec.Code, rec.Body.String())
		}
	}
}

func TestSealPropagatesTransientFailure(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive}, completeErr: errors.New("db down")}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/seal",
		`{"operation_id":"op_seal","last_sequence":1}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("期望 503，得到 %d %s", rec.Code, rec.Body.String())
	}
}
