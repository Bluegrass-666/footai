// Package httpapi 暴露合成与音频读取接口。
//
// 约束（CP3 施工设计 §4）：
//   - 只接受合格回合的定稿文本，不改写、不扩写；
//   - 硬超时 12 秒、队列上限 4，满载快速失败；
//   - 同一 turn_id 幂等，返回同一 speech_id；
//   - 音频只在内存，读取时再核对会话状态、可见性与控制版本。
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
	"strconv"
	"strings"
	"sync"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/tts/internal/audiostream"
	"example.com/football-companion/services/tts/internal/session"
	"example.com/football-companion/services/tts/internal/synth"
)

// Config 是 handler 的依赖。
type Config struct {
	// Synth 为 nil 表示合成关闭（TTS_MODE=off）。
	Synth    synth.Synth
	Mode     synth.Mode
	Store    *audiostream.Store
	Sessions session.Provider
	Logger   *slog.Logger
	// Timeout 是单次合成的硬超时，默认 12 秒。
	Timeout time.Duration
	// QueueCap 是同时合成的上限，默认 4。
	QueueCap int
	// MaxChars 是单条文本的字数上限，默认 200。
	MaxChars int
	// VoiceSlots 是部署级语音租约的槽位数，默认 2。
	// 实测 3090 Ti：1 路首声约 4 秒；2 路并发时各约 8 秒，3 路起超预算。
	VoiceSlots int
}

// Server 持有合成队列与会话读取。
type Server struct {
	cfg    Config
	sem    chan struct{}
	mu     sync.Mutex
	turn   map[string]string // turn_id -> speech_id
	byText map[string]string // 语言+文字 -> speech_id（预热命中用）
	fails  map[string]int    // session_id -> 连续失败次数
	// 部署级语音租约：同时最多 VoiceSlots 个会话出声。MVP 单实例，只驻内存。
	slots      map[string]time.Time
	voiceSlots int
	now        func() time.Time
	logger     *slog.Logger
}

// voiceLeaseTTL 是语音租约的静默有效期；同一会话的每次请求都会刷新。
const voiceLeaseTTL = 15 * time.Second

// New 创建 Server。
func New(cfg Config) *Server {
	if cfg.Timeout <= 0 {
		cfg.Timeout = 12 * time.Second
	}
	if cfg.QueueCap <= 0 {
		cfg.QueueCap = 4
	}
	if cfg.MaxChars <= 0 {
		cfg.MaxChars = 200
	}
	if cfg.VoiceSlots <= 0 {
		cfg.VoiceSlots = 2
	}
	logger := cfg.Logger
	if logger == nil {
		logger = slog.Default()
	}
	return &Server{
		cfg:        cfg,
		sem:        make(chan struct{}, cfg.QueueCap),
		turn:       map[string]string{},
		byText:     map[string]string{},
		slots:      map[string]time.Time{},
		voiceSlots: cfg.VoiceSlots,
		fails:      map[string]int{},
		now:        time.Now,
		logger:     logger,
	}
}

// acquireVoice 申请部署级语音租约。
//
// 同时最多 voiceSlots 个会话出声；同一会话的多段合成续租。槽位满时新会话被拒
// （409 voice_in_use），文字照常。租约在 15 秒无新请求后过期。
func (s *Server) acquireVoice(sessionID string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for id, until := range s.slots {
		if now.After(until) {
			delete(s.slots, id)
		}
	}
	if _, ok := s.slots[sessionID]; ok || len(s.slots) < s.voiceSlots {
		s.slots[sessionID] = now.Add(voiceLeaseTTL)
		return true
	}
	return false
}

// Register 挂载路由。
func (s *Server) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/speech", s.handleCreate)
	mux.HandleFunc("POST /v1/speech/warm", s.handleWarm)
	mux.HandleFunc("GET /v1/speech/{id}/audio", s.handleAudio)
}

type speechRequest struct {
	SpeechID            string `json:"speech_id"`
	TurnID              string `json:"turn_id"`
	SessionID           string `json:"session_id"`
	ControlVersion      int    `json:"control_version"`
	FactSnapshotVersion string `json:"fact_snapshot_version"`
	VoicePolicy         string `json:"voice_policy"`
	Text                string `json:"text"`
	MaxDurationMs       int    `json:"max_duration_ms"`
	SegmentIndex        int    `json:"segment_index"`
	SegmentCount        int    `json:"segment_count"`
	Lang                string `json:"lang"`
}

func (s *Server) handleCreate(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Synth == nil {
		httpx.WriteError(w, r, http.StatusConflict, "speech_not_eligible", "本场没有声音输出")
		return
	}
	var req speechRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求不合法")
		return
	}
	req.SpeechID = strings.TrimSpace(req.SpeechID)
	req.TurnID = strings.TrimSpace(req.TurnID)
	req.SessionID = strings.TrimSpace(req.SessionID)
	req.Text = strings.TrimSpace(req.Text)

	if req.SpeechID == "" || req.TurnID == "" || req.SessionID == "" || req.Text == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少语音包、回合、本场或文字")
		return
	}
	if req.VoicePolicy != "voice_optional" {
		httpx.WriteError(w, r, http.StatusConflict, "speech_not_eligible", "本场没有声音输出")
		return
	}
	if req.SegmentCount <= 0 {
		req.SegmentCount = 1
	}
	if req.SegmentIndex < 0 || req.SegmentIndex >= req.SegmentCount {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "段序号不合法")
		return
	}
	if len([]rune(req.Text)) > s.cfg.MaxChars {
		httpx.WriteError(w, r, http.StatusConflict, "speech_too_long", "这条回答太长，只有文字")
		return
	}
	if est := synth.EstimateDuration(req.Text); req.MaxDurationMs > 0 && est > req.MaxDurationMs {
		httpx.WriteError(w, r, http.StatusConflict, "speech_too_long", "这条回答太长，只有文字")
		return
	}

	// 幂等：同一回合的同一段返回同一个语音包；不同段互不覆盖。
	key := fmt.Sprintf("%s|%d", req.TurnID, req.SegmentIndex)
	s.mu.Lock()
	if id, ok := s.turn[key]; ok {
		s.mu.Unlock()
		if it, err := s.cfg.Store.Get(id); err == nil {
			writeAccepted(w, it)
			return
		}
		s.mu.Lock()
		delete(s.turn, key)
	}
	s.mu.Unlock()

	sess, err := s.cfg.Sessions.GetSession(r.Context(), req.SessionID)
	if err != nil {
		s.reject(w, r, err, "speech_not_eligible")
		return
	}
	if sess.State != "active" || sess.ControlVersion != req.ControlVersion || sess.DisplayMode != "personal" {
		httpx.WriteError(w, r, http.StatusConflict, "speech_not_eligible", "这个回合已经不能出声")
		return
	}

	// 部署级两路准入：最多两个会话同时出声，第三个本轮只留文字。
	if !s.acquireVoice(req.SessionID) {
		httpx.WriteError(w, r, http.StatusConflict, "voice_in_use", "另一位正在使用声音，本句只有文字")
		return
	}

	// 预热命中：同语言同文字已合成过，直接复用那份音频；仍受语音租约约束。
	// 缓存条目可能属于别的会话（预热、欢迎语、模板文案），不能直接把它交给当前会话：
	// 读取音频时会按 session 校验，跨会话的语音包会 404。这里复制字节，
	// 换成本次请求的语音包身份（id / 会话 / 控制版本）。
	if id, ok := s.cachedTextID(req.Lang, req.Text); ok {
		if it, err := s.cfg.Store.Get(id); err == nil {
			if it.SessionID == req.SessionID && it.ControlVersion == req.ControlVersion {
				writeAccepted(w, it)
				return
			}
			clone := &audiostream.Item{
				ID:             req.SpeechID,
				TurnID:         req.TurnID,
				SessionID:      req.SessionID,
				ControlVersion: req.ControlVersion,
				Mode:           it.Mode,
				SegmentIndex:   req.SegmentIndex,
				SegmentCount:   req.SegmentCount,
				Data:           it.Data,
				DurationMs:     it.DurationMs,
			}
			s.cfg.Store.Put(clone)
			s.rememberText(req.Lang, req.Text, clone.ID)
			s.mu.Lock()
			s.turn[key] = clone.ID
			delete(s.fails, req.SessionID)
			s.mu.Unlock()
			writeAccepted(w, clone)
			return
		}
		s.forgetText(req.Lang, req.Text)
	}

	// 队列满时直接失败，不排队等待。
	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	default:
		s.countFailure(r.Context(), req.SessionID)
		httpx.WriteError(w, r, http.StatusBadGateway, "speech_failed", "合成暂时不可用")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), s.cfg.Timeout)
	defer cancel()

	type result struct {
		pcm []byte
		dur int
		err error
	}
	done := make(chan result, 1)
	go func() {
		pcm, dur, err := s.cfg.Synth.Synthesize(ctx, req.Text, req.MaxDurationMs)
		done <- result{pcm: pcm, dur: dur, err: err}
	}()

	var res result
	select {
	case res = <-done:
	case <-ctx.Done():
		s.countFailure(r.Context(), req.SessionID)
		httpx.WriteError(w, r, http.StatusGatewayTimeout, "speech_timeout", "合成超时，先看文字")
		return
	}
	if res.err != nil {
		s.countFailure(r.Context(), req.SessionID)
		if errors.Is(res.err, synth.ErrEngineTimeout) {
			httpx.WriteError(w, r, http.StatusGatewayTimeout, "speech_timeout", "合成超时，先看文字")
			return
		}
		httpx.WriteError(w, r, http.StatusBadGateway, "speech_failed", "合成暂时不可用")
		return
	}

	item := &audiostream.Item{
		ID:             req.SpeechID,
		TurnID:         req.TurnID,
		SessionID:      req.SessionID,
		ControlVersion: req.ControlVersion,
		Mode:           string(s.cfg.Mode),
		SegmentIndex:   req.SegmentIndex,
		SegmentCount:   req.SegmentCount,
		Data:           res.pcm,
		DurationMs:     res.dur,
	}
	expires := s.cfg.Store.Put(item)
	s.rememberText(req.Lang, req.Text, item.ID)

	s.mu.Lock()
	s.turn[key] = item.ID
	delete(s.fails, req.SessionID)
	s.mu.Unlock()

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusAccepted)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"speech_id":     item.ID,
		"mode":          item.Mode,
		"segment_index": item.SegmentIndex,
		"segment_count": item.SegmentCount,
		"duration_ms":   item.DurationMs,
		"expires_at":    expires.UTC().Format(time.RFC3339Nano),
	})
}

func (s *Server) handleAudio(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.URL.Query().Get("session_id"))
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "缺少本场")
		return
	}
	item, err := s.cfg.Store.Get(r.PathValue("id"))
	if err != nil {
		httpx.WriteError(w, r, http.StatusGone, "speech_expired", "这段声音已失效")
		return
	}
	if item.SessionID != sessionID {
		httpx.WriteError(w, r, http.StatusNotFound, "speech_not_found", "没有这段声音")
		return
	}

	sess, err := s.cfg.Sessions.GetSession(r.Context(), sessionID)
	if err != nil {
		if errors.Is(err, session.ErrNotFound) {
			httpx.WriteError(w, r, http.StatusGone, "speech_expired", "这段声音已失效")
			return
		}
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法确认本场状态")
		return
	}
	if sess.DisplayMode != "personal" {
		httpx.WriteError(w, r, http.StatusForbidden, "unauthorized_scope", "共享显示下不返回声音")
		return
	}
	if sess.State != "active" || sess.ControlVersion != item.ControlVersion {
		httpx.WriteError(w, r, http.StatusGone, "speech_expired", "这段声音已失效")
		return
	}

	w.Header().Set("Content-Type", "audio/wav")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Length", strconv.Itoa(len(item.Data)))
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(item.Data)
}

// reject 把会话读取失败映射成对外错误。
func (s *Server) reject(w http.ResponseWriter, r *http.Request, err error, code string) {
	if errors.Is(err, session.ErrNotFound) {
		httpx.WriteError(w, r, http.StatusConflict, code, "这个回合已经不能出声")
		return
	}
	httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法确认本场状态")
}

// countFailure 记录连续失败；连续三次即由上层停止为本场请求合成。
func (s *Server) countFailure(ctx context.Context, sessionID string) {
	s.mu.Lock()
	s.fails[sessionID]++
	n := s.fails[sessionID]
	s.mu.Unlock()
	if n >= 3 {
		s.logger.Warn("合成连续失败，本场应转无声",
			"request_id", logging.RequestID(ctx), "fails", n)
	}
}

func writeAccepted(w http.ResponseWriter, it *audiostream.Item) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusAccepted)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"speech_id":     it.ID,
		"mode":          it.Mode,
		"segment_index": it.SegmentIndex,
		"segment_count": it.SegmentCount,
		"duration_ms":   it.DurationMs,
		"expires_at":    it.ExpiresAt.UTC().Format(time.RFC3339Nano),
	})
}

// FailureCount 返回本场连续失败次数，供测试与上层判断。
func (s *Server) FailureCount(sessionID string) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.fails[sessionID]
}

// textKey 把语言与文字压成一个稳定键；只用于内存命中，不落盘。
func textKey(lang, text string) string {
	sum := sha256.Sum256([]byte(lang + "" + text))
	return hex.EncodeToString(sum[:16])
}

func (s *Server) cachedTextID(lang, text string) (string, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	id, ok := s.byText[textKey(lang, text)]
	return id, ok
}

func (s *Server) rememberText(lang, text, id string) {
	s.mu.Lock()
	s.byText[textKey(lang, text)] = id
	s.mu.Unlock()
}

func (s *Server) forgetText(lang, text string) {
	s.mu.Lock()
	delete(s.byText, textKey(lang, text))
	s.mu.Unlock()
}

type warmRequest struct {
	Text string `json:"text"`
	Lang string `json:"lang"`
}

// handleWarm 只合成并缓存，不绑定会话、不返回音频。
//
// 用途：回放在终场前把下一句要播的话先合成好，终场请求同一段文字时直接命中。
func (s *Server) handleWarm(w http.ResponseWriter, r *http.Request) {
	if s.cfg.Synth == nil {
		httpx.WriteError(w, r, http.StatusConflict, "speech_not_eligible", "本场没有声音输出")
		return
	}
	var req warmRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求不合法")
		return
	}
	req.Text = strings.TrimSpace(req.Text)
	if req.Text == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少文字")
		return
	}
	if len([]rune(req.Text)) > s.cfg.MaxChars {
		httpx.WriteError(w, r, http.StatusConflict, "speech_too_long", "这段文字太长")
		return
	}

	key := textKey(req.Lang, req.Text)
	if id, ok := s.cachedTextID(req.Lang, req.Text); ok {
		if _, err := s.cfg.Store.Get(id); err == nil {
			s.logger.Info("speech.warm_hit", "chars", len([]rune(req.Text)))
			httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"cached": true, "speech_id": id})
			return
		}
		s.forgetText(req.Lang, req.Text)
	}

	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	default:
		httpx.WriteError(w, r, http.StatusBadGateway, "speech_failed", "合成暂时不可用")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), s.cfg.Timeout)
	defer cancel()
	pcm, dur, err := s.cfg.Synth.Synthesize(ctx, req.Text, 20000)
	if err != nil {
		httpx.WriteError(w, r, http.StatusBadGateway, "speech_failed", "合成暂时不可用")
		return
	}

	id := "warm-" + key
	item := &audiostream.Item{
		ID:           id,
		TurnID:       "warm",
		Mode:         "warm",
		SegmentIndex: 0,
		SegmentCount: 1,
		Data:         pcm,
		DurationMs:   dur,
	}
	s.cfg.Store.Put(item)
	s.rememberText(req.Lang, req.Text, id)
	s.logger.Info("speech.warm", "chars", len([]rune(req.Text)), "duration_ms", dur)
	httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"cached": true, "speech_id": id})
}
