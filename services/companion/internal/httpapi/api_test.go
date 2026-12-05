package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/ttsclient"
	"example.com/football-companion/services/companion/internal/turn"
)

// fakeStore 只实现 handler 需要的分支，用来验证错误映射与幂等。
type fakeStore struct {
	turns    map[string]*store.Turn
	byNonce  map[string]*store.Turn
	nextID   string
	createFn func(in store.CreateInput) (*store.Turn, bool, error)
}

func newFakeStore() *fakeStore {
	return &fakeStore{turns: map[string]*store.Turn{}, byNonce: map[string]*store.Turn{}, nextID: "ct_test"}
}

func (f *fakeStore) Create(_ context.Context, in store.CreateInput) (*store.Turn, bool, error) {
	if f.createFn != nil {
		return f.createFn(in)
	}
	key := in.SessionID + "|" + in.ClientNonce
	if existing, ok := f.byNonce[key]; ok {
		return existing, false, nil
	}
	policy := in.PresentationPolicy
	if policy == "" {
		policy = "text_only"
	}
	t := &store.Turn{
		TurnID: f.nextID, SessionID: in.SessionID, Origin: in.Origin,
		State: string(turn.StateReceived), InputDisposition: "accepted",
		PresentationPolicy: policy, ControlVersion: in.ControlVersion,
		OpenedAt: time.Now(),
	}
	f.turns[t.TurnID] = t
	f.byNonce[key] = t
	return t, true, nil
}

func (f *fakeStore) Get(_ context.Context, id string) (*store.Turn, error) {
	if t, ok := f.turns[id]; ok {
		return t, nil
	}
	return nil, store.ErrTurnNotFound
}

func (f *fakeStore) Cancel(_ context.Context, id string) (*store.Turn, error) {
	t, ok := f.turns[id]
	if !ok {
		return nil, store.ErrTurnNotFound
	}
	if !turn.IsTerminal(turn.State(t.State)) {
		t.State = string(turn.StateCancelled)
	}
	return t, nil
}

func (f *fakeStore) Transition(_ context.Context, _ string, _, to turn.State) error {
	return nil
}

func (f *fakeStore) SetSnapshotVersion(_ context.Context, _ string, _ string) error { return nil }

func (f *fakeStore) MarkPresented(_ context.Context, id, class string, chars int, _ string) error {
	t, ok := f.turns[id]
	if !ok {
		return store.ErrTurnNotFound
	}
	t.State = string(turn.StatePresented)
	t.ReplyClass = &class
	t.ReplyChars = &chars
	return nil
}

func (f *fakeStore) MarkBlocked(_ context.Context, id string, to turn.State, reason string) error {
	t, ok := f.turns[id]
	if !ok {
		return store.ErrTurnNotFound
	}
	t.State = string(to)
	t.BlockedReason = &reason
	return nil
}

func testServer(t *testing.T, fs Store, sessionJSON string, sessionStatus int) *Server {
	t.Helper()
	gw := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.URL.Path, "/v1/watch-sessions/") {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(sessionStatus)
		_, _ = io.WriteString(w, sessionJSON)
	}))
	t.Cleanup(gw.Close)

	return New(Config{
		Store:    fs,
		Sessions: gatewayclient.New(gw.URL),
		Logger:   slog.New(slog.NewTextHandler(io.Discard, nil)),
	})
}

func do(s *Server, method, path string, body string, headers map[string]string) *httptest.ResponseRecorder {
	mux := http.NewServeMux()
	s.Register(mux)
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func decodeError(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var got struct {
		Code string `json:"code"`
	}
	if err := json.NewDecoder(rec.Body).Decode(&got); err != nil {
		t.Fatalf("响应不是错误结构: %v", err)
	}
	return got.Code
}

const activeSession = `{"session_id":"s-1","match_id":"m-1","state":"active","quiet":true,"text_only":true,"spoiler_mode":"strict","control_version":7}`

func TestOpenRequiresIdempotencyKey(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`, nil)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("期望 400，得到 %d", rec.Code)
	}
	if code := decodeError(t, rec); code != "idempotency_key_required" {
		t.Fatalf("错误码不对: %s", code)
	}
}

func TestOpenRejectsNonceMismatch(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns",
		`{"session_id":"s-1","origin":"user_text","text":"进了吗","client_nonce":"other"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	if rec.Code != http.StatusConflict {
		t.Fatalf("期望 409，得到 %d", rec.Code)
	}
	if code := decodeError(t, rec); code != "idempotency_conflict" {
		t.Fatalf("错误码不对: %s", code)
	}
}

func TestOpenRejectsEndedSession(t *testing.T) {
	ended := `{"session_id":"s-1","state":"ended","control_version":9}`
	s := testServer(t, newFakeStore(), ended, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	if rec.Code != http.StatusConflict {
		t.Fatalf("期望 409，得到 %d", rec.Code)
	}
	if code := decodeError(t, rec); code != "COMPANION_SESSION_NOT_ACTIVE" {
		t.Fatalf("错误码不对: %s", code)
	}
}

func TestOpenUnknownSession(t *testing.T) {
	s := testServer(t, newFakeStore(), "", http.StatusNotFound)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"gone","origin":"user_text","text":"进了吗"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	if rec.Code != http.StatusNotFound {
		t.Fatalf("期望 404，得到 %d", rec.Code)
	}
}

func TestOpenIsIdempotent(t *testing.T) {
	fs := newFakeStore()
	s := testServer(t, fs, activeSession, http.StatusOK)
	body := `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`

	first := do(s, "POST", "/v1/companion-turns", body, map[string]string{"Idempotency-Key": "k-1"})
	if first.Code != http.StatusCreated {
		t.Fatalf("首次期望 201，得到 %d", first.Code)
	}
	second := do(s, "POST", "/v1/companion-turns", body, map[string]string{"Idempotency-Key": "k-1"})
	if second.Code != http.StatusOK {
		t.Fatalf("重复期望 200，得到 %d", second.Code)
	}

	var a, b store.Turn
	_ = json.NewDecoder(first.Body).Decode(&a)
	_ = json.NewDecoder(second.Body).Decode(&b)
	if a.TurnID != b.TurnID {
		t.Fatalf("重复提交必须返回同一回合: %s vs %s", a.TurnID, b.TurnID)
	}
	if len(fs.turns) != 1 {
		t.Fatalf("只应有一行，实际 %d", len(fs.turns))
	}
}

func TestCancelIsIdempotent(t *testing.T) {
	fs := newFakeStore()
	s := testServer(t, fs, activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	var created store.Turn
	_ = json.NewDecoder(rec.Body).Decode(&created)

	for i := 0; i < 2; i++ {
		out := do(s, "POST", "/v1/companion-turns/"+created.TurnID+"/cancel",
			`{"reason":"user_stop"}`, nil)
		if out.Code != http.StatusOK {
			t.Fatalf("第 %d 次取消期望 200，得到 %d", i+1, out.Code)
		}
		var got store.Turn
		_ = json.NewDecoder(out.Body).Decode(&got)
		if got.State != string(turn.StateCancelled) {
			t.Fatalf("取消后状态应为 cancelled，得到 %s", got.State)
		}
	}
}

func TestCancelUnknownTurn(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns/ct-missing/cancel", `{"reason":"user_stop"}`, nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("期望 404，得到 %d", rec.Code)
	}
}

func TestCancelRejectsUnknownReason(t *testing.T) {
	fs := newFakeStore()
	s := testServer(t, fs, activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	var created store.Turn
	_ = json.NewDecoder(rec.Body).Decode(&created)

	bad := do(s, "POST", "/v1/companion-turns/"+created.TurnID+"/cancel", `{"reason":"bored"}`, nil)
	if bad.Code != http.StatusBadRequest {
		t.Fatalf("期望 400，得到 %d", bad.Code)
	}
}

func TestGetUnknownTurn(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	rec := do(s, "GET", "/v1/companion-turns/ct-missing", "", nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("期望 404，得到 %d", rec.Code)
	}
}

func TestOpenUsesControlVersionFromGateway(t *testing.T) {
	fs := newFakeStore()
	s := testServer(t, fs, activeSession, http.StatusOK)
	rec := do(s, "POST", "/v1/companion-turns", `{"session_id":"s-1","origin":"user_text","text":"进了吗"}`,
		map[string]string{"Idempotency-Key": "k-1"})

	var created store.Turn
	if err := json.NewDecoder(rec.Body).Decode(&created); err != nil {
		t.Fatal(err)
	}
	if created.ControlVersion != 7 {
		t.Fatalf("控制版本应取 gateway 的 7，得到 %d", created.ControlVersion)
	}
}

// 保证未使用变量被引用，避免误删接口方法。
var _ = errors.Is

func TestBrokerKeepsLastEvent(t *testing.T) {
	b := newBroker()
	b.publish("ct-1", EventReplyPlanned, map[string]any{"turn_id": "ct-1"})
	b.publish("ct-1", EventReplyReady, map[string]any{"turn_id": "ct-1", "text": "这条信息还在核对。"})

	ev, ok := b.lastEvent("ct-1")
	if !ok {
		t.Fatal("订阅前的最后一条事件应被保留")
	}
	if ev.name != EventReplyReady {
		t.Fatalf("应保留最后一条 reply.ready，得到 %s", ev.name)
	}
	if _, ok := b.lastEvent("ct-missing"); ok {
		t.Fatal("没有发布过的回合不应有保留事件")
	}
}

// 固定文案类回合在订阅建立前就已呈现；迟到订阅必须拿到正文，而不是被说成已取消。
func TestEventsReplaysRetainedReplyForPresentedTurn(t *testing.T) {
	fs := newFakeStore()
	fs.turns["ct-late"] = &store.Turn{
		TurnID: "ct-late", SessionID: "s-1", State: string(turn.StatePresented),
		PresentationPolicy: "text_only", OpenedAt: time.Now(),
	}
	s := testServer(t, fs, activeSession, http.StatusOK)
	s.broker.publish("ct-late", EventReplyReady, map[string]any{
		"turn_id": "ct-late", "state": "presented", "class": "fact_pending",
		"text": "这条信息还在核对，我先不把它当作结论。",
	})

	rec := do(s, "GET", "/v1/companion-turns/ct-late/events", "", nil)
	body := rec.Body.String()
	if !strings.Contains(body, "event: "+EventReplyReady) {
		t.Fatalf("迟到订阅应补发 reply.ready，得到: %s", body)
	}
	if strings.Contains(body, EventReplyCancelled) {
		t.Fatalf("已呈现的回合不得被说成已取消: %s", body)
	}
	if !strings.Contains(body, "这条信息还在核对") {
		t.Fatalf("补发事件应带正文: %s", body)
	}
}

// 语音回合：合成可能先于订阅发生。迟到订阅必须既拿到正文，又拿到音频事件。
func TestEventsReplaysReplyBeforeAudio(t *testing.T) {
	fs := newFakeStore()
	fs.turns["ct-voice"] = &store.Turn{
		TurnID: "ct-voice", SessionID: "s-1", State: string(turn.StatePresented),
		PresentationPolicy: "voice_optional", OpenedAt: time.Now(),
	}
	s := testServer(t, fs, activeSession, http.StatusOK)
	s.broker.publish("ct-voice", EventReplyReady, map[string]any{
		"turn_id": "ct-voice", "state": "presented", "class": "fact_query", "text": "比分 1 比 0。",
	})
	s.broker.publish("ct-voice", EventAudioReady, map[string]any{
		"turn_id": "ct-voice", "segment_index": 0, "segment_count": 1,
	})

	rec := do(s, "GET", "/v1/companion-turns/ct-voice/events", "", nil)
	body := rec.Body.String()
	replyAt := strings.Index(body, "event: "+EventReplyReady)
	audioAt := strings.Index(body, "event: "+EventAudioReady)
	if replyAt < 0 || audioAt < 0 {
		t.Fatalf("应同时补发 reply.ready 与 audio.ready，得到: %s", body)
	}
	if replyAt > audioAt {
		t.Fatalf("必须按发布顺序补发，正文在音频之前；得到: %s", body)
	}
	if !strings.Contains(body, "比分 1 比 0。") {
		t.Fatalf("补发事件应带正文: %s", body)
	}
}

func TestBrokerRetainsEventsInOrder(t *testing.T) {
	b := newBroker()
	b.publish("ct-1", EventReplyPlanned, map[string]any{"turn_id": "ct-1"})
	b.publish("ct-1", EventReplyReady, map[string]any{"turn_id": "ct-1", "text": "在。"})
	b.publish("ct-1", EventAudioReady, map[string]any{"turn_id": "ct-1", "segment_index": 0, "segment_count": 1})

	events := b.retainedEvents("ct-1")
	if len(events) != 3 {
		t.Fatalf("应按发布顺序保留全部事件，得到 %d 条", len(events))
	}
	if events[0].seq >= events[1].seq || events[1].seq >= events[2].seq {
		t.Fatalf("序号应递增，得到 %+v", events)
	}
	if events[1].name != EventReplyReady {
		t.Fatalf("第二条应是 reply.ready，得到 %s", events[1].name)
	}
}

func TestBrokerTrimsRetainedEvents(t *testing.T) {
	b := newBroker()
	for i := 0; i < maxRetained+3; i++ {
		b.publish("ct-1", EventReplyPlanned, map[string]any{"i": i})
	}
	if got := len(b.retainedEvents("ct-1")); got != maxRetained {
		t.Fatalf("保留条数应封顶在 %d，得到 %d", maxRetained, got)
	}
}

func TestEventsTerminalWithoutRetentionUsesRealState(t *testing.T) {
	fs := newFakeStore()
	fs.turns["ct-gone"] = &store.Turn{
		TurnID: "ct-gone", SessionID: "s-1", State: string(turn.StateCancelled),
		PresentationPolicy: "text_only", OpenedAt: time.Now(),
	}
	s := testServer(t, fs, activeSession, http.StatusOK)

	rec := do(s, "GET", "/v1/companion-turns/ct-gone/events", "", nil)
	body := rec.Body.String()
	if !strings.Contains(body, "event: "+EventReplyCancelled) {
		t.Fatalf("取消终态应发 reply.cancelled，得到: %s", body)
	}
	if strings.Contains(body, EventReplyReady) {
		t.Fatalf("已取消的回合不得发 reply.ready: %s", body)
	}
}

type fakeTTS struct {
	res   *ttsclient.Result
	err   error
	calls int
}

func (f *fakeTTS) Synthesize(context.Context, ttsclient.Request) (*ttsclient.Result, error) {
	f.calls++
	return f.res, f.err
}

func collect(t *testing.T, ch <-chan event, n int) []event {
	t.Helper()
	out := make([]event, 0, n)
	deadline := time.After(2 * time.Second)
	for len(out) < n {
		select {
		case ev := <-ch:
			out = append(out, ev)
		case <-deadline:
			t.Fatalf("等事件超时，已收到 %d 个: %+v", len(out), out)
		}
	}
	return out
}

func TestPresentPublishesAudioReadyAfterReply(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	tts := &fakeTTS{res: &ttsclient.Result{SpeechID: "sp-1", Mode: "stub", DurationMs: 3080}}
	s.cfg.TTS = tts

	turnRow := &store.Turn{
		TurnID: "ct-v", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
	}
	fs := s.cfg.Store.(*fakeStore)
	fs.turns["ct-v"] = turnRow

	ch, cancel := s.broker.subscribe("ct-v")
	defer cancel()

	s.present(context.Background(), turnRow, "fact_answer", "这场一比零")

	events := collect(t, ch, 2)
	if events[0].name != EventReplyReady || events[1].name != EventAudioReady {
		t.Fatalf("应先文字后声音，得到 %s / %s", events[0].name, events[1].name)
	}
	if tts.calls != 1 {
		t.Fatalf("应请求一次合成，得到 %d", tts.calls)
	}
}

func TestTextOnlyTurnSkipsSynthesis(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	tts := &fakeTTS{res: &ttsclient.Result{SpeechID: "sp-1", Mode: "stub"}}
	s.cfg.TTS = tts

	turnRow := &store.Turn{
		TurnID: "ct-t", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "text_only", ControlVersion: 7, OpenedAt: time.Now(),
	}
	s.cfg.Store.(*fakeStore).turns["ct-t"] = turnRow

	s.present(context.Background(), turnRow, "fact_answer", "这场一比零")
	if tts.calls != 0 {
		t.Fatalf("仅文字回合不应请求合成，得到 %d 次", tts.calls)
	}
}

func TestSynthesisFailuresEnterCooldownAndRecover(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	tts := &fakeTTS{err: errors.New("boom")}
	s.cfg.TTS = tts

	fs := s.cfg.Store.(*fakeStore)
	present := func(id string) {
		row := &store.Turn{
			TurnID: id, SessionID: "s-1", State: string(turn.StateReceived),
			PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
		}
		fs.turns[id] = row
		s.present(context.Background(), row, "fact_answer", "这场一比零")
	}

	for i := 0; i < maxSpeechFailures; i++ {
		present("ct-c" + strconv.Itoa(i))
	}
	if _, ok := s.cooldown["s-1"]; !ok {
		t.Fatal("连续失败后应进入冷却")
	}

	before := tts.calls
	present("ct-cooling")
	if tts.calls != before {
		t.Fatalf("冷却期间不应请求合成，得到 %d -> %d", before, tts.calls)
	}

	s.now = func() time.Time { return time.Now().Add(speechCooldown + time.Second) }
	present("ct-recover")
	if tts.calls != before+1 {
		t.Fatalf("冷却结束后应恢复尝试，得到 %d -> %d", before, tts.calls)
	}
}

func TestOpenUsesVoicePolicyOnlyWhenSessionAllows(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	s.cfg.TTS = &fakeTTS{}
	rec := do(s, "POST", "/v1/companion-turns",
		`{"session_id":"s-1","origin":"user_text","text":"问问","client_nonce":"k-1"}`,
		map[string]string{"Idempotency-Key": "k-1"})
	var created store.Turn
	if err := json.NewDecoder(rec.Body).Decode(&created); err != nil {
		t.Fatal(err)
	}
	if created.PresentationPolicy != "text_only" {
		t.Fatalf("仅文字会话应产出 text_only，得到 %s", created.PresentationPolicy)
	}

	voiceSession := `{"session_id":"s-1","match_id":"m-1","state":"active","quiet":true,"text_only":false,"spoiler_mode":"strict","control_version":7,"display_mode":"personal"}`
	s2 := testServer(t, newFakeStore(), voiceSession, http.StatusOK)
	s2.cfg.TTS = &fakeTTS{}
	rec2 := do(s2, "POST", "/v1/companion-turns",
		`{"session_id":"s-1","origin":"user_text","text":"问问","client_nonce":"k-2"}`,
		map[string]string{"Idempotency-Key": "k-2"})
	var created2 store.Turn
	if err := json.NewDecoder(rec2.Body).Decode(&created2); err != nil {
		t.Fatal(err)
	}
	if created2.PresentationPolicy != "voice_optional" {
		t.Fatalf("允许声音的会话应产出 voice_optional，得到 %s", created2.PresentationPolicy)
	}
}

func TestEventsReplaysRetainedAudioReady(t *testing.T) {
	fs := newFakeStore()
	fs.turns["ct-a"] = &store.Turn{
		TurnID: "ct-a", SessionID: "s-1", State: string(turn.StatePresented),
		PresentationPolicy: "voice_optional", OpenedAt: time.Now(),
	}
	s := testServer(t, fs, activeSession, http.StatusOK)
	s.broker.publish("ct-a", EventAudioReady, map[string]any{
		"turn_id": "ct-a", "speech_id": "sp-late", "duration_ms": 3080, "mode": "stub",
	})

	rec := do(s, "GET", "/v1/companion-turns/ct-a/events", "", nil)
	body := rec.Body.String()
	if !strings.Contains(body, "event: "+EventAudioReady) {
		t.Fatalf("迟到订阅应补发 audio.ready，得到: %s", body)
	}
	if !strings.Contains(body, "sp-late") {
		t.Fatalf("补发事件应带语音包标识: %s", body)
	}
}

func presentSegments(t *testing.T, tts *fakeTTS, text string) []event {
	t.Helper()
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	s.cfg.TTS = tts
	row := &store.Turn{
		TurnID: "ct-seg", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
	}
	s.cfg.Store.(*fakeStore).turns["ct-seg"] = row
	ch, cancel := s.broker.subscribe("ct-seg")
	defer cancel()
	go s.present(context.Background(), row, "fact_answer", text)
	return collect(t, ch, 3)
}

func TestPresentSplitsReplyIntoSegments(t *testing.T) {
	tts := &fakeTTS{res: &ttsclient.Result{SpeechID: "sp-x", Mode: "stub", DurationMs: 1000}}
	events := presentSegments(t, tts, "这场目前一比零，主队领先。")
	if tts.calls != 2 {
		t.Fatalf("应请求两次合成，得到 %d", tts.calls)
	}
	if events[1].name != EventAudioReady || events[2].name != EventAudioReady {
		t.Fatalf("应收到两段 audio.ready，得到 %+v", events)
	}
}

type failSecondTTS struct{ calls int }

func (f *failSecondTTS) Synthesize(context.Context, ttsclient.Request) (*ttsclient.Result, error) {
	f.calls++
	if f.calls == 2 {
		return nil, ttsclient.ErrTimeout
	}
	return &ttsclient.Result{SpeechID: "sp-ok", Mode: "stub", DurationMs: 1000}, nil
}

func TestLaterSegmentFailureKeepsFirst(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	s.cfg.TTS = &failSecondTTS{}
	row := &store.Turn{
		TurnID: "ct-f", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
	}
	s.cfg.Store.(*fakeStore).turns["ct-f"] = row
	ch, cancel := s.broker.subscribe("ct-f")
	defer cancel()
	s.present(context.Background(), row, "fact_answer", "这场目前一比零，主队领先。")

	events := collect(t, ch, 2)
	if events[1].name != EventAudioReady {
		t.Fatalf("首段应发出 audio.ready，得到 %+v", events)
	}
	select {
	case extra := <-ch:
		t.Fatalf("后段失败不应再发事件，得到 %s", extra.name)
	case <-time.After(100 * time.Millisecond):
	}
}

// 回合在订阅前就已呈现：流仍要等 audio.ready，不能只写一条 reply.ready 就收尾。
func TestLateSubscribeWaitsForAudioAfterReply(t *testing.T) {
	fs := newFakeStore()
	fs.turns["ct-late2"] = &store.Turn{
		TurnID: "ct-late2", SessionID: "s-1", State: string(turn.StatePresented),
		PresentationPolicy: "voice_optional", OpenedAt: time.Now(),
	}
	s := testServer(t, fs, activeSession, http.StatusOK)
	s.cfg.TTS = &fakeTTS{}

	done := make(chan *httptest.ResponseRecorder, 1)
	go func() {
		done <- do(s, "GET", "/v1/companion-turns/ct-late2/events", "", nil)
	}()

	time.Sleep(30 * time.Millisecond)
	s.broker.publish("ct-late2", EventReplyReady, map[string]any{"turn_id": "ct-late2", "text": "这场一比零"})
	time.Sleep(30 * time.Millisecond)
	s.broker.publish("ct-late2", EventAudioReady, map[string]any{
		"turn_id": "ct-late2", "speech_id": "sp-1", "segment_index": 0, "segment_count": 1,
	})

	select {
	case rec := <-done:
		body := rec.Body.String()
		if !strings.Contains(body, EventReplyReady) || !strings.Contains(body, EventAudioReady) {
			t.Fatalf("应同时收到文字与声音事件，得到: %s", body)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("流没有在声音事件后收尾")
	}
}

// 生成失败只影响文字类别，声音仍会合成；只有合成自身不可用才提前收尾。
func TestSpeechUnavailable(t *testing.T) {
	cases := []struct {
		name string
		data any
		want bool
	}{
		{"生成失败仍等声音", map[string]any{"reason": "generation_failed"}, false},
		{"合成失败", map[string]any{"reason": "speech_failed"}, true},
		{"合成冷却", map[string]any{"reason": "speech_cooldown"}, true},
		{"声音被占用", map[string]any{"reason": "voice_in_use"}, true},
		{"无结构按不可用处理", "boom", true},
	}
	for _, c := range cases {
		if got := speechUnavailable(c.data); got != c.want {
			t.Fatalf("%s: got %v want %v", c.name, got, c.want)
		}
	}
}

// 语音槽位已满的拒绝不是合成失败：不计失败、不进冷却，文字保留并发说明事件。
func TestVoiceInUseKeepsTextWithoutFailure(t *testing.T) {
	s := testServer(t, newFakeStore(), activeSession, http.StatusOK)
	s.cfg.TTS = &fakeTTS{err: ttsclient.ErrVoiceInUse}

	row := &store.Turn{
		TurnID: "ct-busy", SessionID: "s-1", State: string(turn.StateReceived),
		PresentationPolicy: "voice_optional", ControlVersion: 7, OpenedAt: time.Now(),
	}
	s.cfg.Store.(*fakeStore).turns["ct-busy"] = row
	ch, cancel := s.broker.subscribe("ct-busy")
	defer cancel()

	s.present(context.Background(), row, "fact_answer", "这场一比零")

	events := collect(t, ch, 2)
	if events[0].name != EventReplyReady || events[1].name != EventSessionDegraded {
		t.Fatalf("应收到文字与占用说明，得到 %+v", events)
	}
	data, _ := events[1].data.(map[string]any)
	if data["reason"] != "voice_in_use" {
		t.Fatalf("原因应为 voice_in_use，得到 %v", data)
	}
	if s.fails["s-1"] != 0 {
		t.Fatal("准入拒绝不应计入失败")
	}
	if _, ok := s.cooldown["s-1"]; ok {
		t.Fatal("准入拒绝不应进入冷却")
	}
}
