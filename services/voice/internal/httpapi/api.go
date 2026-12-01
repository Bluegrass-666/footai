// Package httpapi 是 voice 服务的 HTTP 表面。
//
// 约束（施工设计 §6、§8）：
//   - 只有 active 回合接收音频；取消后一律拒绝；
//   - 封口先落状态再识别，识别期间被取消以取消为准；
//   - 响应不含原始音频、不含供应商信息、不含其它会话的任何内容。
package httpapi

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"sync"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/ratelimit"
	"example.com/football-companion/services/voice/internal/asr"
	"example.com/football-companion/services/voice/internal/segment"
	"example.com/football-companion/services/voice/internal/store"
	"example.com/football-companion/services/voice/internal/turn"
	"example.com/football-companion/services/voice/internal/vocabulary"
)

// ContractVersion 是本服务实现的契约版本。
const ContractVersion = "1.5.0"

// Service 是 httpapi 需要的持久层能力。
type Service interface {
	Create(ctx context.Context, sessionID, operationID, asrMode, formatVersion, contractVersion, vocabularyVersion string, ttl time.Duration) (*store.Turn, error)
	MatchTeams(ctx context.Context, sessionID string) ([]string, error)
	Start(ctx context.Context, turnID, operationID string) (*store.Turn, error)
	AddSegment(ctx context.Context, turnID string, env segment.Envelope) (*store.Turn, error)
	Seal(ctx context.Context, turnID, operationID string, lastSequence int) (*store.Turn, error)
	Complete(ctx context.Context, turnID, state, captureState string) (*store.Turn, error)
	Cancel(ctx context.Context, turnID, operationID string) (*store.Turn, error)
	Get(ctx context.Context, turnID string) (*store.Turn, error)
	Adopt(ctx context.Context, turnID string) (*store.Turn, error)
}

// Config 是 API 的依赖与开关。
type Config struct {
	// Recognizer 是桩识别，引擎不可用时也用它降级。
	Recognizer asr.Recognizer
	// Engine 为 nil 表示本轮只跑桩。
	Engine *asr.Engine
	// Mode 是 VOICE_ASR_MODE 的取值。
	Mode asr.Mode
	// Hotwords 是本场热词，封口终稿时传给引擎大模型。
	Hotwords []string
	// TurnTTL 是回合协商结果的寿命。
	TurnTTL time.Duration
	Logger  *slog.Logger
}

// API 持有依赖。
type API struct {
	svc      Service
	cfg      Config
	logger   *slog.Logger
	engine   *asr.Engine
	hotwords []string
	ttl      time.Duration
	limiter  *ratelimit.Limiter

	mu        sync.Mutex
	engineIDs map[string]string        // turnID -> 引擎会话
	partials  map[string]string        // turnID -> 最近一次临时文字
	versions  map[string]int           // turnID -> 临时文字版本
	subs      map[string][]chan string // turnID -> 订阅者
	audioBuf  map[string][]byte        // turnID -> 还没凑够 600 毫秒的音频
}

// engineChunkBytes 是与引擎约定的分块大小：600 毫秒 × 16 kHz × 2 字节。
const engineChunkBytes = 9600 * 2

// New 创建 API。
func New(svc Service, cfg Config) *API {
	logger := cfg.Logger
	if logger == nil {
		logger = slog.Default()
	}
	return &API{
		svc:       svc,
		cfg:       cfg,
		logger:    logger,
		engine:    cfg.Engine,
		hotwords:  cfg.Hotwords,
		ttl:       cfg.TurnTTL,
		limiter:   ratelimit.New(),
		engineIDs: map[string]string{},
		partials:  map[string]string{},
		versions:  map[string]int{},
		subs:      map[string][]chan string{},
		audioBuf:  map[string][]byte{},
	}
}

// Register 挂上路由。`/adopt` 见 2.6 任务。
func (a *API) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/voice-turns", a.handleCreate)
	mux.HandleFunc("POST /v1/voice-turns/{id}/start", a.handleStart)
	mux.HandleFunc("POST /v1/voice-turns/{id}/frames", a.handleFrames)
	mux.HandleFunc("POST /v1/voice-turns/{id}/seal", a.handleSeal)
	mux.HandleFunc("POST /v1/voice-turns/{id}/cancel", a.handleCancel)
	mux.HandleFunc("GET /v1/voice-turns/{id}", a.handleGet)
	mux.HandleFunc("POST /v1/voice-turns/{id}/adopt", a.handleAdopt)
	mux.HandleFunc("GET /v1/voice-turns/{id}/events", a.handleEvents)
}

// ---- 引擎会话与临时文字推送 ----

// openEngineSession 为回合开一个引擎会话；失败只记日志，不影响回合。
func (a *API) openEngineSession(ctx context.Context, turnID string) {
	if a.engine == nil {
		return
	}
	sid, err := a.engine.Open(ctx)
	if err != nil {
		a.logger.Warn("引擎会话打开失败，本轮降级为桩", "err", err.Error())
		return
	}
	a.mu.Lock()
	a.engineIDs[turnID] = sid
	a.mu.Unlock()
}

// appendAudio 把 20 毫秒的小帧攒成 600 毫秒的引擎块；攒够才发一次。
func (a *API) appendAudio(ctx context.Context, turnID, sessionID string, raw []byte) (string, error) {
	a.mu.Lock()
	a.audioBuf[turnID] = append(a.audioBuf[turnID], raw...)
	var outgoing []byte
	if len(a.audioBuf[turnID]) >= engineChunkBytes {
		outgoing = append([]byte(nil), a.audioBuf[turnID][:engineChunkBytes]...)
		a.audioBuf[turnID] = append([]byte(nil), a.audioBuf[turnID][engineChunkBytes:]...)
	}
	a.mu.Unlock()

	if len(outgoing) == 0 {
		return "", nil
	}
	_, text, err := a.engine.Chunk(ctx, sessionID, outgoing, false)
	return text, err
}

// flushAudio 把剩余的零头音频送进引擎，封口前调用。
func (a *API) flushAudio(ctx context.Context, turnID, sessionID string) {
	a.mu.Lock()
	rest := a.audioBuf[turnID]
	delete(a.audioBuf, turnID)
	a.mu.Unlock()
	if len(rest) == 0 {
		return
	}
	if _, _, err := a.engine.Chunk(ctx, sessionID, rest, true); err != nil {
		a.logger.Warn("引擎收尾分块失败", "err", err.Error())
	}
}

// closeEngineSession 销毁引擎会话并清掉临时状态。
func (a *API) closeEngineSession(ctx context.Context, turnID string) {
	a.mu.Lock()
	sid, ok := a.engineIDs[turnID]
	delete(a.engineIDs, turnID)
	delete(a.partials, turnID)
	delete(a.versions, turnID)
	delete(a.audioBuf, turnID)
	subs := a.subs[turnID]
	delete(a.subs, turnID)
	a.mu.Unlock()
	if ok && a.engine != nil {
		a.engine.Close(ctx, sid)
	}
	for _, ch := range subs {
		close(ch)
	}
}

// publish 往订阅者推一条 SSE 帧。订阅者跟不上就丢弃，允许合并。
func (a *API) publish(turnID, event, payload string) {
	a.mu.Lock()
	subs := append([]chan string(nil), a.subs[turnID]...)
	a.mu.Unlock()

	frame := fmt.Sprintf("event: %s\ndata: %s\n\n", event, payload)
	for _, ch := range subs {
		select {
		case ch <- frame:
		default:
		}
	}
}

// publishPartial 把临时文字推给订阅者。临时文字只用于显示，不能驱动任何动作。
func (a *API) publishPartial(turnID, text string) {
	a.mu.Lock()
	a.partials[turnID] = text
	a.versions[turnID]++
	version := a.versions[turnID]
	a.mu.Unlock()

	payload := fmt.Sprintf(`{"turn_id":%q,"transcript_version":%d,"state":"partial","text":%q}`,
		turnID, version, text)
	a.publish(turnID, "voice.transcript_partial", payload)
}

// handleEvents 用 SSE 推送临时文字。没有引擎时只保持连接、不发内容。
func (a *API) handleEvents(w http.ResponseWriter, r *http.Request) {
	turnID := r.PathValue("id")
	flusher, ok := w.(http.Flusher)
	if !ok {
		httpx.WriteError(w, r, http.StatusInternalServerError, "stream_unsupported", "当前连接不支持推送")
		return
	}
	ch := make(chan string, 8)
	a.mu.Lock()
	a.subs[turnID] = append(a.subs[turnID], ch)
	a.mu.Unlock()
	defer func() {
		a.mu.Lock()
		list := a.subs[turnID]
		for i, item := range list {
			if item == ch {
				a.subs[turnID] = append(list[:i], list[i+1:]...)
				break
			}
		}
		a.mu.Unlock()
	}()

	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Connection", "keep-alive")
	fmt.Fprint(w, "event: ready\ndata: {}\n\n")
	flusher.Flush()

	for {
		select {
		case <-r.Context().Done():
			return
		case msg, open := <-ch:
			if !open {
				return
			}
			fmt.Fprint(w, msg)
			flusher.Flush()
		}
	}
}

type createInput struct {
	OperationID   string `json:"operation_id"`
	SessionID     string `json:"session_id"`
	LanguageHint  string `json:"language_hint"`
	Mode          string `json:"mode"`
	RetainTxcript bool   `json:"retain_transcript"`
}

func (a *API) handleCreate(w http.ResponseWriter, r *http.Request) {
	var in createInput
	if err := decode(w, r, 4096, &in); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	if in.OperationID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "operation_required", "需要 operation_id 才能去重")
		return
	}
	if in.RetainTxcript {
		// 本阶段不保存转写，明确拒绝而不是静默忽略。
		httpx.WriteError(w, r, http.StatusBadRequest, "retention_not_supported",
			"本轮不保存转写文本，文字仅用于当前回合")
		return
	}
	if !a.allowTurnCreate(w, r, in.SessionID) {
		return
	}

	// 本场术语表：由对阵两队与固定术语生成，版本记到回合上。
	teams, _ := a.svc.MatchTeams(r.Context(), in.SessionID)
	_, vocabVersion := vocabulary.Build(teams, a.hotwords)

	t, err := a.svc.Create(r.Context(), in.SessionID, in.OperationID, string(a.cfg.Mode),
		segment.DefaultFormatVersion, ContractVersion, vocabVersion, a.ttl)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusCreated, map[string]any{
		"turn_id":             t.TurnID,
		"session_id":          t.SessionID,
		"state":               t.State,
		"capture_state":       t.CaptureState,
		"contract_version":    ContractVersion,
		"audio_contract":      segment.Default(),
		"expires_at":          t.ExpiresAt,
		"max_turn_seconds":    segment.MaxTurnSeconds,
		"asr_mode":            string(a.cfg.Mode),
		"asr_stub":            a.cfg.Mode != asr.ModeEngine,
		"vocabulary_version":  vocabVersion,
		"vocabulary_terms_ok": len(teams) > 0,
		"plain_user_notice":   "只在你主动开始的这一段内接收声音；随时可以停止。",
	})
}

type startInput struct {
	OperationID string `json:"operation_id"`
}

func (a *API) handleStart(w http.ResponseWriter, r *http.Request) {
	var in startInput
	if err := decode(w, r, 4096, &in); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	t, err := a.svc.Start(r.Context(), r.PathValue("id"), in.OperationID)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	// 用户明确开始后才向引擎开会话：没有开始就没有识别。
	a.openEngineSession(r.Context(), t.TurnID)
	httpx.WriteJSON(w, http.StatusOK, statusBody(t))
}

func (a *API) handleFrames(w http.ResponseWriter, r *http.Request) {
	var env segment.Envelope
	if err := decode(w, r, 65536, &env); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	env.TurnID = r.PathValue("id")

	t, err := a.svc.AddSegment(r.Context(), env.TurnID, env)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}

	// 有引擎会话就把这段音频喂过去，拿到临时文字供显示；失败不影响收帧。
	partial := ""
	if raw, decErr := base64.StdEncoding.DecodeString(env.AudioB64); decErr == nil && len(raw) > 0 {
		a.mu.Lock()
		sessionID, hasSession := a.engineIDs[t.TurnID]
		a.mu.Unlock()
		if hasSession && a.engine != nil {
			text, chunkErr := a.appendAudio(r.Context(), t.TurnID, sessionID, raw)
			if chunkErr != nil {
				a.logger.Warn("引擎分块识别失败", "err", chunkErr.Error())
			} else if text != "" {
				a.publishPartial(t.TurnID, text)
				partial = text
			}
		}
	}

	httpx.WriteJSON(w, http.StatusOK, map[string]any{
		"turn_id":       t.TurnID,
		"segment_id":    env.SegmentID,
		"sequence":      env.Sequence,
		"received":      true,
		"turn_state":    t.State,
		"last_sequence": t.LastSequence,
		"partial_text":  partial,
	})
}

type sealInput struct {
	OperationID  string `json:"operation_id"`
	LastSegment  string `json:"last_segment_id"`
	LastSequence int    `json:"last_sequence"`
}

func (a *API) handleSeal(w http.ResponseWriter, r *http.Request) {
	var in sealInput
	if err := decode(w, r, 4096, &in); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}

	t, err := a.svc.Seal(r.Context(), r.PathValue("id"), in.OperationID, in.LastSequence)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}

	res := asr.Result{State: t.State, Stub: true}
	if t.State == turn.StateSealing {
		if t.LastSequence == 0 {
			// 一个分段都没收到就封口：不调用任何识别，按"没听清"返回空文字。
			// 否则桩或引擎会凭空产出一段可采用的文字（59 号 SC10 / 任务卡 TG9）。
			a.mu.Lock()
			_, hasSession := a.engineIDs[t.TurnID]
			a.mu.Unlock()
			if hasSession {
				a.closeEngineSession(r.Context(), t.TurnID)
			}
			res = asr.Result{State: turn.StateUncertain, Reason: "no_speech", Stub: true}
		} else {
			res = a.finalize(r.Context(), t)
		}
		finished, err := a.svc.Complete(r.Context(), t.TurnID, res.State, res.State)
		if err != nil && !errors.Is(err, store.ErrTurnCancelled) {
			a.writeStoreError(w, r, err)
			return
		}
		if errors.Is(err, store.ErrTurnCancelled) {
			a.writeStoreError(w, r, err)
			return
		}
		t = finished
	}

	body := statusBody(t)
	body["transcript"] = map[string]any{
		"state":  t.State,
		"text":   res.Text,
		"reason": res.Reason,
		"stub":   res.Stub,
	}
	httpx.WriteJSON(w, http.StatusOK, body)
}

// finalize 取终稿：有引擎会话就走大模型加热词；引擎不可用则明确失败，
// 绝不拿桩的固定句子冒充识别结果。
func (a *API) finalize(ctx context.Context, t *store.Turn) asr.Result {
	a.mu.Lock()
	sessionID, hasSession := a.engineIDs[t.TurnID]
	a.mu.Unlock()

	if hasSession && a.engine != nil {
		// 先把不满 600 毫秒的零头发过去，再要终稿；引擎会在终稿时裁掉尾部静音。
		a.flushAudio(ctx, t.TurnID, sessionID)
		teams, _ := a.svc.MatchTeams(ctx, t.SessionID)
		terms, _ := vocabulary.Build(teams, a.hotwords)
		text, err := a.engine.Final(ctx, sessionID, terms)
		a.closeEngineSession(ctx, t.TurnID)
		if err == nil && text != "" {
			return asr.Result{State: turn.StateReview, Text: text, Stub: false}
		}
		if err != nil {
			a.logger.Warn("引擎终稿失败", "err", err.Error())
		}
		return asr.Result{State: turn.StateFailed, Reason: "TRANSCRIPT_UNAVAILABLE"}
	}

	// 本轮没有引擎会话：要么是桩模式，要么引擎一直没起来。
	if a.cfg.Mode == asr.ModeEngine {
		return asr.Result{State: turn.StateFailed, Reason: "TRANSCRIPT_UNAVAILABLE"}
	}
	return a.cfg.Recognizer.Recognize(ctx, t.TurnID, t.LastSequence)
}

type cancelInput struct {
	OperationID string `json:"operation_id"`
	Reason      string `json:"reason"`
}

func (a *API) handleCancel(w http.ResponseWriter, r *http.Request) {
	var in cancelInput
	if err := decode(w, r, 4096, &in); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	t, err := a.svc.Cancel(r.Context(), r.PathValue("id"), in.OperationID)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	// 取消要连引擎一起断：引擎内存里的音频也一并丢弃。
	a.closeEngineSession(r.Context(), t.TurnID)
	httpx.WriteJSON(w, http.StatusOK, statusBody(t))
}

type adoptInput struct {
	OperationID string `json:"operation_id"`
}

// handleAdopt 记录"用户确认这段字"。
//
// 语音服务自己不提交问答：文字由客户端带着 source_voice_turn_id 交给陪看回合（50 号）。
func (a *API) handleAdopt(w http.ResponseWriter, r *http.Request) {
	var in adoptInput
	if err := decode(w, r, 4096, &in); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	t, err := a.svc.Adopt(r.Context(), r.PathValue("id"))
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	a.publish(t.TurnID, "voice.transcript_adopted", fmt.Sprintf(`{"turn_id":%q,"state":%q}`, t.TurnID, t.State))
	body := statusBody(t)
	body["user_notice"] = "这段文字已记下。点发送后我会按本场可见的信息回答；不点发送就不会提交。"
	httpx.WriteJSON(w, http.StatusOK, body)
}

func (a *API) handleGet(w http.ResponseWriter, r *http.Request) {
	t, err := a.svc.Get(r.Context(), r.PathValue("id"))
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, statusBody(t))
}

func statusBody(t *store.Turn) map[string]any {
	body := map[string]any{
		"turn_id":       t.TurnID,
		"session_id":    t.SessionID,
		"state":         t.State,
		"capture_state": t.CaptureState,
		"last_sequence": t.LastSequence,
		"created_at":    t.CreatedAt,
		"expires_at":    t.ExpiresAt,
	}
	if t.SealedAt != nil {
		body["sealed_at"] = t.SealedAt
	}
	if t.CancelledAt != nil {
		body["cancelled_at"] = t.CancelledAt
	}
	if t.AdoptedAt != nil {
		body["adopted_at"] = t.AdoptedAt
	}
	return body
}

func decode(w http.ResponseWriter, r *http.Request, limit int64, dst any) error {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	return dec.Decode(dst)
}

// writeStoreError 把访问层错误映射成统一的 {code, message, request_id}。
func (a *API) writeStoreError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, store.ErrSessionNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
	case errors.Is(err, store.ErrSessionNotActive):
		httpx.WriteError(w, r, http.StatusConflict, "session_not_active", "本场已经结束，语音已停止")
	case errors.Is(err, store.ErrTurnNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "turn_not_found", "没有找到这一轮语音")
	case errors.Is(err, store.ErrTurnCancelled):
		httpx.WriteError(w, r, http.StatusConflict, "VOICE_TURN_CANCELLED", "这一轮已取消")
	case errors.Is(err, store.ErrTurnExpired):
		httpx.WriteError(w, r, http.StatusConflict, "VOICE_TURN_EXPIRED", "这一轮已过期，请重新开始")
	case errors.Is(err, store.ErrTurnNotActive):
		httpx.WriteError(w, r, http.StatusConflict, "VOICE_TURN_NOT_ACTIVE", "这一轮当前不接收音频")
	case errors.Is(err, store.ErrOutOfOrder):
		httpx.WriteError(w, r, http.StatusConflict, "SEGMENT_OUT_OF_ORDER", "这段语音没有完整送达")
	case errors.Is(err, store.ErrNotFinal):
		httpx.WriteError(w, r, http.StatusConflict, "TRANSCRIPT_NOT_FINAL", "这段文字还不能采用，请等到最终结果")
	case errors.Is(err, store.ErrTooManyFrames):
		httpx.WriteError(w, r, http.StatusTooManyRequests, "VOICE_RATE_LIMITED", "这段语音无法继续处理，可以用文字或稍后再试")
	case errors.Is(err, segment.ErrFormatUnsupported), errors.Is(err, segment.ErrFrameTooLong), errors.Is(err, segment.ErrPayloadSize):
		httpx.WriteError(w, r, http.StatusBadRequest, "AUDIO_FORMAT_UNSUPPORTED", "音频格式不符合协商结果")
	default:
		a.logger.Error("语音请求失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
			"暂时无法完成这次语音请求，可以用文字继续")
	}
}
