package httpapi

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"example.com/football-companion/services/tts/internal/audiostream"
	"example.com/football-companion/services/tts/internal/session"
	"example.com/football-companion/services/tts/internal/synth"
)

type fakeSessions struct {
	sess *session.Session
	err  error
}

func (f fakeSessions) GetSession(_ context.Context, id string) (*session.Session, error) {
	if f.err != nil {
		return nil, f.err
	}
	cp := *f.sess
	cp.SessionID = id
	return &cp, nil
}

func activePersonal() fakeSessions {
	return fakeSessions{sess: &session.Session{
		SessionID: "s-1", State: "active", DisplayMode: "personal", ControlVersion: 7,
	}}
}

func testServer(t *testing.T, fs session.Provider, syn synth.Synth, mut func(*Config)) *Server {
	t.Helper()
	cfg := Config{
		Synth:    syn,
		Mode:     synth.ModeStub,
		Store:    audiostream.New(8, time.Minute),
		Sessions: fs,
		Logger:   slog.New(slog.NewTextHandler(io.Discard, nil)),
		Timeout:  200 * time.Millisecond,
		QueueCap: 4,
		// 默认按单槽起测；双槽容量另有专门用例。
		VoiceSlots: 1,
	}
	if mut != nil {
		mut(&cfg)
	}
	return New(cfg)
}

func do(s *Server, method, path, body string) *httptest.ResponseRecorder {
	mux := http.NewServeMux()
	s.Register(mux)
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func errCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var got struct {
		Code string `json:"code"`
	}
	if err := json.NewDecoder(rec.Body).Decode(&got); err != nil {
		t.Fatalf("响应不是错误结构: %v", err)
	}
	return got.Code
}

const validBody = `{"speech_id":"sp-1","turn_id":"ct-1","session_id":"s-1","control_version":7,"voice_policy":"voice_optional","text":"这场目前一比零","max_duration_ms":15000}`

func TestCreateAccepted(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("期望 202，得到 %d: %s", rec.Code, rec.Body.String())
	}
	var out map[string]any
	_ = json.NewDecoder(rec.Body).Decode(&out)
	if out["speech_id"] != "sp-1" || out["mode"] != "stub" {
		t.Fatalf("响应不对: %v", out)
	}
}

func TestCreateRejectsTextOnly(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	body := strings.Replace(validBody, `"voice_optional"`, `"text_only"`, 1)
	rec := do(s, "POST", "/v1/speech", body)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "speech_not_eligible" {
		t.Fatalf("仅文字的会话应被拒绝，得到 %d", rec.Code)
	}
}

func TestCreateRejectsEndedSession(t *testing.T) {
	fs := activePersonal()
	fs.sess.State = "ended"
	s := testServer(t, fs, synth.Stub{}, nil)
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "speech_not_eligible" {
		t.Fatalf("已结束会话应被拒绝，得到 %d", rec.Code)
	}
}

func TestCreateRejectsStaleControlVersion(t *testing.T) {
	fs := activePersonal()
	fs.sess.ControlVersion = 9
	s := testServer(t, fs, synth.Stub{}, nil)
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusConflict {
		t.Fatalf("控制版本过期应被拒绝，得到 %d", rec.Code)
	}
}

func TestCreateRejectsTooLong(t *testing.T) {
	fs := activePersonal()
	fs.sess.ControlVersion = 7
	s := testServer(t, fs, synth.Stub{}, nil)
	body := strings.Replace(validBody, `"max_duration_ms":15000`, `"max_duration_ms":1000`, 1)
	rec := do(s, "POST", "/v1/speech", body)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "speech_too_long" {
		t.Fatalf("超长回答应被拒绝，得到 %d", rec.Code)
	}
}

func TestCreateIsIdempotent(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	first := do(s, "POST", "/v1/speech", validBody)
	second := do(s, "POST", "/v1/speech", validBody)
	if first.Code != http.StatusAccepted || second.Code != http.StatusAccepted {
		t.Fatalf("两次都应 202，得到 %d / %d", first.Code, second.Code)
	}
	var a, b map[string]any
	_ = json.NewDecoder(first.Body).Decode(&a)
	_ = json.NewDecoder(second.Body).Decode(&b)
	if a["speech_id"] != b["speech_id"] {
		t.Fatalf("同一回合应返回同一语音包: %v vs %v", a["speech_id"], b["speech_id"])
	}
}

type blockingSynth struct {
	started chan struct{}
	release chan struct{}
}

func (b *blockingSynth) Synthesize(context.Context, string, int) ([]byte, int, error) {
	b.started <- struct{}{}
	<-b.release
	return make([]byte, 480), 10, nil
}

func TestCreateQueueFullFailsFast(t *testing.T) {
	bs := &blockingSynth{started: make(chan struct{}, 1), release: make(chan struct{})}
	s := testServer(t, activePersonal(), bs, func(c *Config) { c.QueueCap = 1; c.Timeout = 2 * time.Second })

	go func() { _ = do(s, "POST", "/v1/speech", validBody) }()
	<-bs.started

	second := do(s, "POST", "/v1/speech", validBody)
	if second.Code != http.StatusBadGateway || errCode(t, second) != "speech_failed" {
		t.Fatalf("队列满应快速失败，得到 %d", second.Code)
	}
	close(bs.release)
}

type slowSynth struct{}

func (slowSynth) Synthesize(ctx context.Context, _ string, _ int) ([]byte, int, error) {
	select {
	case <-time.After(200 * time.Millisecond):
		return make([]byte, 480), 10, nil
	case <-ctx.Done():
		return nil, 0, ctx.Err()
	}
}

func TestCreateTimesOut(t *testing.T) {
	s := testServer(t, activePersonal(), slowSynth{}, func(c *Config) { c.Timeout = 20 * time.Millisecond })
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusGatewayTimeout || errCode(t, rec) != "speech_timeout" {
		t.Fatalf("应超时，得到 %d", rec.Code)
	}
	if s.FailureCount("s-1") != 1 {
		t.Fatalf("应记录一次失败，得到 %d", s.FailureCount("s-1"))
	}
}

func TestAudioForbiddenOnSharedDisplay(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	_ = do(s, "POST", "/v1/speech", validBody)

	shared := fakeSessions{sess: &session.Session{SessionID: "s-1", State: "active", DisplayMode: "shared", ControlVersion: 7}}
	s.cfg.Sessions = shared
	rec := do(s, "GET", "/v1/speech/sp-1/audio?session_id=s-1", "")
	if rec.Code != http.StatusForbidden || errCode(t, rec) != "unauthorized_scope" {
		t.Fatalf("共享显示应 403，得到 %d", rec.Code)
	}
}

func TestAudioGoneAfterEnd(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	_ = do(s, "POST", "/v1/speech", validBody)

	ended := activePersonal()
	ended.sess.State = "ended"
	s.cfg.Sessions = ended
	rec := do(s, "GET", "/v1/speech/sp-1/audio?session_id=s-1", "")
	if rec.Code != http.StatusGone || errCode(t, rec) != "speech_expired" {
		t.Fatalf("结束后应 410，得到 %d", rec.Code)
	}
}

func TestAudioSessionMismatch(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	_ = do(s, "POST", "/v1/speech", validBody)
	rec := do(s, "GET", "/v1/speech/sp-1/audio?session_id=other", "")
	if rec.Code != http.StatusNotFound {
		t.Fatalf("会话不匹配应 404，得到 %d", rec.Code)
	}
}

func TestAudioServed(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	_ = do(s, "POST", "/v1/speech", validBody)
	rec := do(s, "GET", "/v1/speech/sp-1/audio?session_id=s-1", "")
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Type") != "audio/wav" {
		t.Fatalf("应返回音频，得到 %d %s", rec.Code, rec.Header().Get("Content-Type"))
	}
	if rec.Body.Len() == 0 {
		t.Fatal("音频为空")
	}
}

func TestCreateOffModeRejectsEverything(t *testing.T) {
	s := testServer(t, activePersonal(), nil, nil)
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "speech_not_eligible" {
		t.Fatalf("关闭模式应拒绝，得到 %d", rec.Code)
	}
}

type timeoutSynth struct{}

func (timeoutSynth) Synthesize(context.Context, string, int) ([]byte, int, error) {
	return nil, 0, synth.ErrEngineTimeout
}

func TestCreateMapsEngineTimeoutTo504(t *testing.T) {
	s := testServer(t, activePersonal(), timeoutSynth{}, nil)
	rec := do(s, "POST", "/v1/speech", validBody)
	if rec.Code != http.StatusGatewayTimeout || errCode(t, rec) != "speech_timeout" {
		t.Fatalf("引擎超时应映射为 504，得到 %d", rec.Code)
	}
}

func TestSegmentIdempotencyIsPerSegment(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	seg0 := `{"speech_id":"sp-a0","turn_id":"ct-seg","session_id":"s-1","control_version":7,"voice_policy":"voice_optional","text":"这场一比零，","max_duration_ms":15000,"segment_index":0,"segment_count":2}`
	seg1 := `{"speech_id":"sp-a1","turn_id":"ct-seg","session_id":"s-1","control_version":7,"voice_policy":"voice_optional","text":"主队领先。","max_duration_ms":15000,"segment_index":1,"segment_count":2}`

	a := do(s, "POST", "/v1/speech", seg0)
	b := do(s, "POST", "/v1/speech", seg0)
	c := do(s, "POST", "/v1/speech", seg1)
	if a.Code != 202 || c.Code != 202 {
		t.Fatalf("两段都应 202，得到 %d / %d", a.Code, c.Code)
	}
	var ra, rb, rc map[string]any
	_ = json.NewDecoder(a.Body).Decode(&ra)
	_ = json.NewDecoder(b.Body).Decode(&rb)
	_ = json.NewDecoder(c.Body).Decode(&rc)
	if ra["speech_id"] != rb["speech_id"] {
		t.Fatalf("同段重复应同一语音包: %v vs %v", ra["speech_id"], rb["speech_id"])
	}
	if ra["speech_id"] == rc["speech_id"] {
		t.Fatal("不同段不应共用一个语音包")
	}
	if ra["segment_index"] != float64(0) || rc["segment_index"] != float64(1) || rc["segment_count"] != float64(2) {
		t.Fatalf("响应应带段字段: %v / %v", ra, rc)
	}
}

// 单槽部署：一个会话出声，其他会话在租约期内只拿到 voice_in_use。
func TestVoiceLeaseAllowsOnlyOneSessionWhenSlotsIsOne(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, nil)
	base := time.Date(2026, 11, 28, 12, 0, 0, 0, time.UTC)
	s.now = func() time.Time { return base }

	if rec := do(s, "POST", "/v1/speech", validBody); rec.Code != http.StatusAccepted {
		t.Fatalf("会话 A 应可合成，得到 %d: %s", rec.Code, rec.Body.String())
	}

	bBody := strings.NewReplacer("s-1", "s-2", "ct-1", "ct-2", "sp-1", "sp-2").Replace(validBody)
	rec := do(s, "POST", "/v1/speech", bBody)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "voice_in_use" {
		t.Fatalf("会话 B 应被拒绝（槽位已满），得到 %d: %s", rec.Code, rec.Body.String())
	}
	if _, err := s.cfg.Store.Get("sp-2"); err == nil {
		t.Fatal("被拒绝的请求不应建立语音包")
	}
	if s.fails["s-2"] != 0 {
		t.Fatal("准入拒绝不应计入失败")
	}

	// 同一会话的第二段放行并刷新租约。
	segBody := strings.TrimSuffix(validBody, "}") + `,"segment_index":1,"segment_count":2}`
	if rec := do(s, "POST", "/v1/speech", segBody); rec.Code != http.StatusAccepted {
		t.Fatalf("同一会话的多段应放行，得到 %d: %s", rec.Code, rec.Body.String())
	}

	// 15 秒无请求后租约过期，B 可接管。
	base = base.Add(voiceLeaseTTL + time.Second)
	if rec := do(s, "POST", "/v1/speech", bBody); rec.Code != http.StatusAccepted {
		t.Fatalf("租约过期后 B 应可合成，得到 %d: %s", rec.Code, rec.Body.String())
	}
}

// 双槽租约：两个会话可同时出声，第三个被拒；同会话续租不占新槽。
func TestVoiceLeaseAllowsTwoSessions(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, func(c *Config) { c.VoiceSlots = 2 })
	base := time.Date(2026, 12, 5, 12, 0, 0, 0, time.UTC)
	s.now = func() time.Time { return base }

	bodyA := validBody
	bodyB := strings.NewReplacer("s-1", "s-2", "ct-1", "ct-2", "sp-1", "sp-2").Replace(validBody)
	bodyC := strings.NewReplacer("s-1", "s-3", "ct-1", "ct-3", "sp-1", "sp-3").Replace(validBody)

	if rec := do(s, "POST", "/v1/speech", bodyA); rec.Code != http.StatusAccepted {
		t.Fatalf("A 应可合成: %d", rec.Code)
	}
	if rec := do(s, "POST", "/v1/speech", bodyB); rec.Code != http.StatusAccepted {
		t.Fatalf("B 应可合成（第二槽）: %d", rec.Code)
	}
	rec := do(s, "POST", "/v1/speech", bodyC)
	if rec.Code != http.StatusConflict || errCode(t, rec) != "voice_in_use" {
		t.Fatalf("第三个会话应被拒，得到 %d", rec.Code)
	}
	// A 的第二段仍放行（续租不占新槽）。
	segBody := strings.TrimSuffix(bodyA, "}") + `,"segment_index":1,"segment_count":2}`
	if rec := do(s, "POST", "/v1/speech", segBody); rec.Code != http.StatusAccepted {
		t.Fatalf("同会话多段应放行: %d", rec.Code)
	}
}

// 欢迎语、模板文案会被不同会话复用：缓存命中时必须换成本次请求的语音包，
// 否则读取音频按 session 校验会 404。
func TestCachedTextIsClonedForAnotherSession(t *testing.T) {
	s := testServer(t, activePersonal(), synth.Stub{}, func(c *Config) { c.VoiceSlots = 2 })

	if rec := do(s, "POST", "/v1/speech", validBody); rec.Code != http.StatusAccepted {
		t.Fatalf("会话 A 应可合成，得到 %d: %s", rec.Code, rec.Body.String())
	}

	bodyB := strings.NewReplacer("s-1", "s-2", "ct-1", "ct-2", "sp-1", "sp-2").Replace(validBody)
	rec := do(s, "POST", "/v1/speech", bodyB)
	if rec.Code != http.StatusAccepted {
		t.Fatalf("会话 B 应可合成，得到 %d: %s", rec.Code, rec.Body.String())
	}
	var out struct {
		SpeechID string `json:"speech_id"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("响应不是 JSON: %v", err)
	}
	if out.SpeechID != "sp-2" {
		t.Fatalf("缓存命中应换成本次请求的语音包，得到 %q", out.SpeechID)
	}

	audio := do(s, "GET", "/v1/speech/sp-2/audio?session_id=s-2", "")
	if audio.Code != http.StatusOK {
		t.Fatalf("会话 B 应能读到音频，得到 %d: %s", audio.Code, audio.Body.String())
	}
}
