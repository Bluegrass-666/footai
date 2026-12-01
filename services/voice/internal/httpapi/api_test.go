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
	adoptErr    error
}

func (f *fakeSvc) Create(_ context.Context, sessionID, _, asrMode, formatVersion, contractVersion, vocabularyVersion string, ttl time.Duration) (*store.Turn, error) {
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

func (f *fakeSvc) Seal(_ context.Context, _ string, _ string, lastSequence int) (*store.Turn, error) {
	if f.sealErr != nil {
		return nil, f.sealErr
	}
	// 与 store.Seal 一致：last_sequence 取已收到序号与客户端声明值的较大者。
	if lastSequence > f.turn.LastSequence {
		f.turn.LastSequence = lastSequence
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

func (f *fakeSvc) MatchTeams(_ context.Context, _ string) ([]string, error) {
	return []string{"测试主队", "测试客队"}, nil
}

func (f *fakeSvc) Adopt(_ context.Context, _ string) (*store.Turn, error) {
	if f.adoptErr != nil {
		return f.turn, f.adoptErr
	}
	if f.turn.State == turn.StateCancelled {
		return f.turn, store.ErrTurnCancelled
	}
	if f.turn.State != turn.StateReview {
		return f.turn, store.ErrNotFinal
	}
	now := time.Now()
	f.turn.AdoptedAt = &now
	return f.turn, nil
}

func newAPI(svc Service) *API {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	return New(svc, Config{
		Recognizer: asr.NewStub(asr.ModeFinalFixed),
		Mode:       asr.ModeFinalFixed,
		TurnTTL:    5 * time.Minute,
		Logger:     logger,
	})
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

func TestAdoptRecordsReviewTurn(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateReview}}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/adopt", `{"operation_id":"op_adopt"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d %s", rec.Code, rec.Body.String())
	}
	if f.turn.AdoptedAt == nil {
		t.Fatal("采用后应记录 adopted_at")
	}
}

func TestAdoptRejectsNonFinalTranscript(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateUncertain}}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/adopt", `{"operation_id":"op_adopt"}`)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "TRANSCRIPT_NOT_FINAL" {
		t.Fatalf("期望 409 TRANSCRIPT_NOT_FINAL，得到 %d %s", rec.Code, rec.Body.String())
	}
}

func TestAdoptRejectsCancelledTurn(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateCancelled}}
	rec := do(t, newAPI(f), http.MethodPost, "/v1/voice-turns/vt_1/adopt", `{"operation_id":"op_adopt"}`)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "VOICE_TURN_CANCELLED" {
		t.Fatalf("期望 409 VOICE_TURN_CANCELLED，得到 %d %s", rec.Code, rec.Body.String())
	}
}

// recordingRecognizer 只记录调用次数，用来证明"零帧封口不调用识别"。
type recordingRecognizer struct{ calls int }

func (r *recordingRecognizer) Recognize(context.Context, string, int) asr.Result {
	r.calls++
	return asr.Result{State: turn.StateReview, Text: "不该出现的文字", Stub: true}
}

func newAPIWithRecognizer(svc Service, rec asr.Recognizer) *API {
	return New(svc, Config{
		Recognizer: rec,
		Mode:       asr.ModeFinalFixed,
		TurnTTL:    5 * time.Minute,
		Logger:     slog.New(slog.NewTextHandler(io.Discard, nil)),
	})
}

// 任务卡 TG9：一个分段都没收到就封口，不得产出任何可采用的文字。
func TestSealWithoutFramesHasNoTranscript(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive}}
	rec := &recordingRecognizer{}
	a := newAPIWithRecognizer(f, rec)

	resp := do(t, a, http.MethodPost, "/v1/voice-turns/vt_1/seal",
		`{"operation_id":"op_seal","last_sequence":0}`)
	if resp.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d %s", resp.Code, resp.Body.String())
	}
	var body struct {
		State      string `json:"state"`
		Transcript struct {
			State  string `json:"state"`
			Text   string `json:"text"`
			Reason string `json:"reason"`
			Stub   bool   `json:"stub"`
		} `json:"transcript"`
	}
	if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
		t.Fatalf("响应解析失败: %v", err)
	}
	if body.State != turn.StateUncertain || body.Transcript.State != turn.StateUncertain {
		t.Fatalf("零帧封口应为 uncertain，得到 %s", resp.Body.String())
	}
	if body.Transcript.Text != "" {
		t.Fatalf("零帧封口不得带文字，得到 %q", body.Transcript.Text)
	}
	if body.Transcript.Reason != "no_speech" {
		t.Fatalf("零帧封口的 reason 应为 no_speech，得到 %q", body.Transcript.Reason)
	}
	if rec.calls != 0 {
		t.Fatalf("零帧封口不得调用识别，实际调用 %d 次", rec.calls)
	}

	adopt := do(t, a, http.MethodPost, "/v1/voice-turns/vt_1/adopt", `{"operation_id":"op_adopt"}`)
	if adopt.Code != http.StatusConflict || errCode(t, adopt) != "TRANSCRIPT_NOT_FINAL" {
		t.Fatalf("零帧结果不得采用，得到 %d %s", adopt.Code, adopt.Body.String())
	}
}

// 有分段的回合不受上面这条规则影响。
func TestSealWithFramesStillRecognizes(t *testing.T) {
	f := &fakeSvc{turn: &store.Turn{TurnID: "vt_1", State: turn.StateActive, LastSequence: 3}}
	rec := &recordingRecognizer{}
	a := newAPIWithRecognizer(f, rec)

	resp := do(t, a, http.MethodPost, "/v1/voice-turns/vt_1/seal",
		`{"operation_id":"op_seal","last_sequence":3}`)
	if resp.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d %s", resp.Code, resp.Body.String())
	}
	if rec.calls != 1 {
		t.Fatalf("有分段的回合必须调用识别一次，实际 %d 次", rec.calls)
	}
}
