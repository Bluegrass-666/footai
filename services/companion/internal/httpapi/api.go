// Package httpapi 暴露陪看回合的 HTTP 与 SSE 接口。
//
// 约束（施工设计 §8）：
//   - 建立回合要求 Idempotency-Key，同键同请求返回原回合；
//   - 取消幂等，重复取消不产生额外文案；
//   - 事件只推状态与类别，回复正文随 reply.ready 下发一次。
package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/ttsclient"
	"example.com/football-companion/services/companion/internal/turn"
)

// 事件名，与 packages/contracts/events/events.md 一致。
const (
	EventReplyPlanned    = "reply.planned"
	EventReplyReady      = "reply.ready"
	EventReplyCancelled  = "reply.cancelled"
	EventSessionDegraded = "session.degraded"
	EventAudioReady      = "audio.ready"
)

// Config 是 handler 的依赖。
type Config struct {
	Store    Store
	Sessions *gatewayclient.Client
	Facts    *factsclient.Client
	Logger   *slog.Logger
	// Mode 为 llm.ModeOff 时不生成，回合停在裁决之后（CP1 行为）。
	Mode llm.Mode
	// LLM 是生成器；Mode=stub 时用桩，Mode=live 时用真模型。
	LLM llm.Completer
	// TTS 是合成器；nil 表示本进程不请求合成（默认）。
	TTS Synthesizer
	// RecallEnabled 为真时才向 gateway 拉取召回上下文；关闭时一次请求都不发。
	RecallEnabled bool
	// GuardrailEnabled 为假时视为护栏不可用：按 G4 处理，退到无记忆的最小路径。
	GuardrailEnabled bool
}

// Synthesizer 是本包需要的合成能力。抽成接口便于离线测试。
type Synthesizer interface {
	Synthesize(ctx context.Context, req ttsclient.Request) (*ttsclient.Result, error)
}

// Store 是本包需要的持久层行为。抽成接口是为了让 handler 的错误映射与
// 幂等分支可以离线测试，不需要数据库。
type Store interface {
	Create(ctx context.Context, in store.CreateInput) (*store.Turn, bool, error)
	Get(ctx context.Context, turnID string) (*store.Turn, error)
	Cancel(ctx context.Context, turnID string) (*store.Turn, error)
	Transition(ctx context.Context, turnID string, from, to turn.State) error
	SetSnapshotVersion(ctx context.Context, turnID, version string) error
	MarkPresented(ctx context.Context, turnID, class string, chars int, sha string) error
	MarkBlocked(ctx context.Context, turnID string, to turn.State, reason string) error
}

// Server 持有 broker 与依赖。
type Server struct {
	cfg      Config
	broker   *broker
	mu       sync.Mutex
	fails    map[string]int       // session_id -> 连续合成失败次数
	cooldown map[string]time.Time // session_id -> 冷却截止时间
	now      func() time.Time
	// recaps 是赛后收束的内存短缓存：只保证同会话幂等，进程重启即失效。
	recapMu sync.Mutex
	recaps  map[string]recapEntry
	// shortLast 记录同会话上一句短回应，用于服务端去重；只驻内存。
	shortMu   sync.Mutex
	shortLast map[string]string
	// angleSeq 让同一会话的短回应角度轮换，避免连续几次都落在同一个安慰落点。
	angleSeq map[string]int
}

// New 创建并注册路由。
func New(cfg Config) *Server {
	return &Server{
		cfg:       cfg,
		broker:    newBroker(),
		fails:     map[string]int{},
		cooldown:  map[string]time.Time{},
		now:       time.Now,
		recaps:    map[string]recapEntry{},
		shortLast: map[string]string{},
		angleSeq:  map[string]int{},
	}
}

// Register 注册路由。
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/companion-turns", s.handleOpen)
	mux.HandleFunc("GET /v1/companion-turns/{id}", s.handleGet)
	mux.HandleFunc("POST /v1/companion-turns/{id}/cancel", s.handleCancel)
	mux.HandleFunc("GET /v1/companion-turns/{id}/events", s.handleEvents)
	mux.HandleFunc("POST /v1/session-recaps", s.handleRecap)
}

type openRequest struct {
	SessionID         string `json:"session_id"`
	Origin            string `json:"origin"`
	Text              string `json:"text"`
	SourceVoiceTurnID string `json:"source_voice_turn_id"`
	ClientNonce       string `json:"client_nonce"`
}

func (s *Server) handleOpen(w http.ResponseWriter, r *http.Request) {
	nonce := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if nonce == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required", "缺少幂等键")
		return
	}
	var req openRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求不合法")
		return
	}
	if strings.TrimSpace(req.ClientNonce) != "" && req.ClientNonce != nonce {
		httpx.WriteError(w, r, http.StatusConflict, "idempotency_conflict", "幂等键与请求体不一致")
		return
	}
	req.SessionID = strings.TrimSpace(req.SessionID)
	req.Text = strings.TrimSpace(req.Text)
	if req.SessionID == "" || req.Text == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少本场会话或文字")
		return
	}
	switch req.Origin {
	case "user_text", "user_voice":
	default:
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "输入来源不合法")
		return
	}

	sess, err := s.cfg.Sessions.GetSession(r.Context(), req.SessionID)
	if errors.Is(err, gatewayclient.ErrSessionNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
		return
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "COMPANION_CONTROL_UNAVAILABLE", "暂时无法确认本场状态")
		return
	}
	if sess.State != "active" {
		httpx.WriteError(w, r, http.StatusConflict, "COMPANION_SESSION_NOT_ACTIVE", "本场已经结束，问答已停止")
		return
	}

	policy := "text_only"
	if !sess.TextOnly && s.cfg.TTS != nil {
		policy = "voice_optional"
		// 安全暂停优先于默认策略；读不到安全状态时按文字处理。
		if s.cfg.Facts != nil {
			if safety, err := s.cfg.Facts.Safety(r.Context(), sess.MatchID); err != nil || safety.Voice {
				policy = "text_only"
			}
		}
	}

	t, created, err := s.cfg.Store.Create(r.Context(), store.CreateInput{
		SessionID:          req.SessionID,
		ClientNonce:        nonce,
		Origin:             req.Origin,
		ControlVersion:     sess.ControlVersion,
		SourceVoiceTurnID:  req.SourceVoiceTurnID,
		PresentationPolicy: policy,
	})
	if errors.Is(err, store.ErrSessionMissing) {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
		return
	}
	if err != nil {
		s.cfg.Logger.Error("建立回合失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusInternalServerError, "internal_error", "暂时无法建立回合")
		return
	}

	status := http.StatusOK
	if created {
		status = http.StatusCreated
		s.kickoff(t, req.Text)
	}
	httpx.WriteJSON(w, status, t)
}

// kickoff 在后台推进一次回合。Mode=off 时保持 CP1 行为：不生成，停在 received。
func (s *Server) kickoff(t *store.Turn, text string) {
	if s.cfg.Mode == llm.ModeOff || s.cfg.LLM == nil {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		s.runTurn(ctx, t, text)
	}()
}

func (s *Server) handleGet(w http.ResponseWriter, r *http.Request) {
	t, err := s.cfg.Store.Get(r.Context(), r.PathValue("id"))
	if errors.Is(err, store.ErrTurnNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "turn_not_found", "回合不存在")
		return
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusInternalServerError, "internal_error", "暂时无法读取回合")
		return
	}
	httpx.WriteJSON(w, http.StatusOK, t)
}

type cancelRequest struct {
	Reason         string `json:"reason"`
	ControlVersion int    `json:"control_version"`
}

func (s *Server) handleCancel(w http.ResponseWriter, r *http.Request) {
	var req cancelRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少取消原因")
		return
	}
	switch req.Reason {
	case "user_stop", "quiet", "session_end", "mode_change", "fact_changed", "timeout":
	default:
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "取消原因不合法")
		return
	}

	t, err := s.cfg.Store.Cancel(r.Context(), r.PathValue("id"))
	if errors.Is(err, store.ErrTurnNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "turn_not_found", "回合不存在")
		return
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusInternalServerError, "internal_error", "暂时无法取消回合")
		return
	}
	s.broker.publish(t.TurnID, EventReplyCancelled, map[string]any{
		"turn_id": t.TurnID, "state": t.State, "reason": req.Reason,
	})
	httpx.WriteJSON(w, http.StatusOK, t)
}

// handleEvents 推 SSE。回合已终态时补一条终态事件后立即结束。
func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	turnID := r.PathValue("id")
	t, err := s.cfg.Store.Get(r.Context(), turnID)
	if errors.Is(err, store.ErrTurnNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "turn_not_found", "回合不存在")
		return
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusInternalServerError, "internal_error", "暂时无法读取回合")
		return
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		httpx.WriteError(w, r, http.StatusInternalServerError, "stream_unsupported", "当前连接不支持推送")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	// 允许声音的回合在 reply.ready 之后还要等 audio.ready；等待有上限。
	voicePending := t.PresentationPolicy == "voice_optional" && s.cfg.TTS != nil
	var audioWait <-chan time.Time

	ch, cancel := s.broker.subscribe(turnID)
	defer cancel()

	// 订阅建立后先补发保留事件：回合可能在建立到订阅之间就已呈现，
	// 而且语音回合的 reply.ready 之后还有 audio.ready——只补最后一条
	// 会把正文丢掉。补发按发布顺序进行，并记下最后一个序号用于去重。
	var replayedSeq int64
	if events := s.broker.retainedEvents(turnID); len(events) > 0 {
		for _, ev := range events {
			writeEvent(w, flusher, ev.name, ev.data)
			replayedSeq = ev.seq
		}
		last := events[len(events)-1]
		switch {
		case last.name == EventReplyCancelled:
			return
		case last.name == EventAudioReady:
			if isLastSegment(last.data) {
				return
			}
			// 回放的是中间段：继续等后面的段，别被终态分支关流。
			audioWait = time.After(audioWaitLimit)
		case last.name == EventReplyReady && !voicePending:
			return
		case last.name == EventReplyReady:
			audioWait = time.After(audioWaitLimit)
		case last.name == EventSessionDegraded && voicePending && speechUnavailable(last.data):
			return
		}
	}

	if turn.IsTerminal(turn.State(t.State)) && audioWait == nil {
		// 终态却还没有保留事件：发布可能正在路上，给一个很短的窗口，
		// 超时再按真实终态回一条，绝不把 presented 说成 cancelled。
		// 写完之后仍要按事件类型决定是否继续等声音：允许声音的回合，
		// reply.ready 之后还有 audio.ready，不能在这里直接收尾。
		var wrote event
		select {
		case ev := <-ch:
			if replayedSeq > 0 && ev.seq <= replayedSeq {
				// 补发过的事件不重复写；用真实终态收尾。
				wrote = event{name: terminalEventName(t.State), data: map[string]any{"turn_id": turnID, "state": t.State}}
			} else {
				wrote = ev
			}
		case <-time.After(100 * time.Millisecond):
			wrote = event{name: terminalEventName(t.State), data: map[string]any{"turn_id": turnID, "state": t.State}}
		}
		writeEvent(w, flusher, wrote.name, wrote.data)
		switch {
		case wrote.name == EventReplyCancelled:
			return
		case wrote.name == EventAudioReady && isLastSegment(wrote.data):
			return
		case wrote.name == EventReplyReady && !voicePending:
			return
		case wrote.name == EventReplyReady:
			audioWait = time.After(audioWaitLimit)
		case wrote.name == EventAudioReady:
			audioWait = time.After(audioWaitLimit)
		}
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-audioWait:
			return
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": keep-alive\n\n")
			flusher.Flush()
		case ev, ok := <-ch:
			if !ok {
				return
			}
			// 订阅窗口内发布的事件可能既在保留列表又在通道里，按序号去重。
			if replayedSeq > 0 && ev.seq <= replayedSeq {
				continue
			}
			writeEvent(w, flusher, ev.name, ev.data)
			switch {
			case ev.name == EventReplyCancelled:
				return
			case ev.name == EventAudioReady:
				if isLastSegment(ev.data) {
					return
				}
			case ev.name == EventReplyReady && !voicePending:
				return
			case ev.name == EventReplyReady:
				audioWait = time.After(audioWaitLimit)
			case ev.name == EventSessionDegraded && voicePending && speechUnavailable(ev.data):
				return
			}
		}
	}
}

// isLastSegment 判断这条 audio.ready 是不是最后一段；缺字段时按单段处理。
func segmentOf(data any) (int, int) {
	m, ok := data.(map[string]any)
	if !ok {
		return 0, 1
	}
	idx, _ := m["segment_index"].(int)
	cnt, _ := m["segment_count"].(int)
	if cnt <= 0 {
		cnt = 1
	}
	return idx, cnt
}

// speechUnavailable 判断 session.degraded 是否表示"这一轮不会有声音"。
// 生成失败时文字仍会走合成，必须继续等 audio.ready；只有合成自身不可用才收尾。
func speechUnavailable(data any) bool {
	m, ok := data.(map[string]any)
	if !ok {
		return true
	}
	reason, _ := m["reason"].(string)
	return reason == "speech_failed" || reason == "speech_cooldown" || reason == "voice_in_use"
}

func isLastSegment(data any) bool {
	m, ok := data.(map[string]any)
	if !ok {
		return true
	}
	idx, _ := m["segment_index"].(int)
	cnt, _ := m["segment_count"].(int)
	if cnt <= 0 {
		return true
	}
	return idx+1 >= cnt
}

// terminalEventName 把终态映射成对应事件；presented/rejected/degraded 都是"有话说"。
func terminalEventName(state string) string {
	if state == string(turn.StateCancelled) {
		return EventReplyCancelled
	}
	return EventReplyReady
}

func writeEvent(w http.ResponseWriter, f http.Flusher, name string, data any) {
	payload, err := json.Marshal(data)
	if err != nil {
		return
	}
	_, _ = fmt.Fprintf(w, "event: %s\ndata: %s\n\n", name, payload)
	f.Flush()
}

// digest 返回正文字数与摘要指纹，用于"不落原文"的复核。
func digest(text string) (int, string) {
	sum := sha256.Sum256([]byte(text))
	return len([]rune(text)), hex.EncodeToString(sum[:])
}

// broker 是进程内的事件分发。第一版不需要跨进程可靠投递（属 55 号）。
// retainedTTL 是 broker 为每个回合保留最后一条事件的时长。
// 客户端在回合建立后才订阅 SSE，固定文案类回合可能在订阅前就已呈现；
// 让迟到订阅拿到当条事件，而不是被迫猜一个终态。
const retainedTTL = 60 * time.Second

// audioWaitLimit 是 reply.ready 之后再等声音的上限；超时即关流，前端按无声处理。
const audioWaitLimit = 10 * time.Second

// maxRetained 是每回合保留的事件条数上限。
//
// 正文（reply.ready）是第二条；多段音频的迟到订阅也能拿到此前各段。
// 再早的事件按过期处理，不无限攒内存。
const maxRetained = 8

type broker struct {
	mu       sync.Mutex
	subs     map[string]map[chan event]struct{}
	retained map[string][]retained
	seq      map[string]int64
}

type event struct {
	name string
	data any
	// seq 是回合内递增序号；补发与实时流用它去重。
	seq int64
}

type retained struct {
	ev event
	at time.Time
}

func newBroker() *broker {
	return &broker{
		subs:     map[string]map[chan event]struct{}{},
		retained: map[string][]retained{},
		seq:      map[string]int64{},
	}
}

// retainedEvents 返回回合尚未过期的保留事件，按发布顺序。
func (b *broker) retainedEvents(turnID string) []event {
	b.mu.Lock()
	defer b.mu.Unlock()
	rows := b.retained[turnID]
	out := make([]event, 0, len(rows))
	for _, r := range rows {
		if time.Since(r.at) <= retainedTTL {
			out = append(out, r.ev)
		}
	}
	return out
}

// lastEvent 返回回合最近一条事件（未过期时）。
func (b *broker) lastEvent(turnID string) (event, bool) {
	events := b.retainedEvents(turnID)
	if len(events) == 0 {
		return event{}, false
	}
	return events[len(events)-1], true
}

func (b *broker) subscribe(turnID string) (<-chan event, func()) {
	ch := make(chan event, 8)
	b.mu.Lock()
	if b.subs[turnID] == nil {
		b.subs[turnID] = map[chan event]struct{}{}
	}
	b.subs[turnID][ch] = struct{}{}
	b.mu.Unlock()

	return ch, func() {
		b.mu.Lock()
		if set, ok := b.subs[turnID]; ok {
			delete(set, ch)
			if len(set) == 0 {
				delete(b.subs, turnID)
			}
		}
		b.mu.Unlock()
	}
}

func (b *broker) publish(turnID, name string, data any) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.seq[turnID]++
	ev := event{name: name, data: data, seq: b.seq[turnID]}
	rows := append(b.retained[turnID], retained{ev: ev, at: time.Now()})
	if len(rows) > maxRetained {
		rows = append([]retained(nil), rows[len(rows)-maxRetained:]...)
	}
	b.retained[turnID] = rows
	// 过期条目只在发布时顺手清理：回合量小，不值得为它单开清扫协程。
	for id, list := range b.retained {
		kept := list[:0]
		for _, r := range list {
			if time.Since(r.at) <= retainedTTL {
				kept = append(kept, r)
			}
		}
		if len(kept) == 0 {
			delete(b.retained, id)
		} else {
			b.retained[id] = kept
		}
	}
	for ch := range b.subs[turnID] {
		select {
		case ch <- ev:
		default:
			// 订阅方读得慢时丢事件，不阻塞回合推进。
		}
	}
}
