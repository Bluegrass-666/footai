// Package httpapi 是 voice 服务的 HTTP 表面。
//
// 约束（施工设计 §6、§8）：
//   - 只有 active 回合接收音频；取消后一律拒绝；
//   - 封口先落状态再识别，识别期间被取消以取消为准；
//   - 响应不含原始音频、不含供应商信息、不含其它会话的任何内容。
package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/voice/internal/asr"
	"example.com/football-companion/services/voice/internal/segment"
	"example.com/football-companion/services/voice/internal/store"
	"example.com/football-companion/services/voice/internal/turn"
)

// ContractVersion 是本服务实现的契约版本。
const ContractVersion = "1.4.0"

// Service 是 httpapi 需要的持久层能力。
type Service interface {
	Create(ctx context.Context, sessionID, operationID, asrMode, formatVersion, contractVersion string, ttl time.Duration) (*store.Turn, error)
	Start(ctx context.Context, turnID, operationID string) (*store.Turn, error)
	AddSegment(ctx context.Context, turnID string, env segment.Envelope) (*store.Turn, error)
	Seal(ctx context.Context, turnID, operationID string, lastSequence int) (*store.Turn, error)
	Complete(ctx context.Context, turnID, state, captureState string) (*store.Turn, error)
	Cancel(ctx context.Context, turnID, operationID string) (*store.Turn, error)
	Get(ctx context.Context, turnID string) (*store.Turn, error)
}

// API 持有依赖。
type API struct {
	svc     Service
	rec     asr.Recognizer
	logger  *slog.Logger
	asrMode asr.Mode
	ttl     time.Duration
}

// New 创建 API。
func New(svc Service, rec asr.Recognizer, mode asr.Mode, ttl time.Duration, logger *slog.Logger) *API {
	return &API{svc: svc, rec: rec, logger: logger, asrMode: mode, ttl: ttl}
}

// Register 挂上六条路由。本阶段不注册 /adopt。
func (a *API) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/voice-turns", a.handleCreate)
	mux.HandleFunc("POST /v1/voice-turns/{id}/start", a.handleStart)
	mux.HandleFunc("POST /v1/voice-turns/{id}/frames", a.handleFrames)
	mux.HandleFunc("POST /v1/voice-turns/{id}/seal", a.handleSeal)
	mux.HandleFunc("POST /v1/voice-turns/{id}/cancel", a.handleCancel)
	mux.HandleFunc("GET /v1/voice-turns/{id}", a.handleGet)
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

	t, err := a.svc.Create(r.Context(), in.SessionID, in.OperationID, string(a.asrMode),
		segment.DefaultFormatVersion, ContractVersion, a.ttl)
	if err != nil {
		a.writeStoreError(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusCreated, map[string]any{
		"turn_id":           t.TurnID,
		"session_id":        t.SessionID,
		"state":             t.State,
		"capture_state":     t.CaptureState,
		"contract_version":  ContractVersion,
		"audio_contract":    segment.Default(),
		"expires_at":        t.ExpiresAt,
		"max_turn_seconds":  segment.MaxTurnSeconds,
		"asr_stub":          true,
		"plain_user_notice": "只在你主动开始的这一段内接收声音；随时可以停止。",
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
	httpx.WriteJSON(w, http.StatusOK, map[string]any{
		"turn_id":       t.TurnID,
		"segment_id":    env.SegmentID,
		"sequence":      env.Sequence,
		"received":      true,
		"turn_state":    t.State,
		"last_sequence": t.LastSequence,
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
		res = a.rec.Recognize(r.Context(), t.TurnID, t.LastSequence)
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
	httpx.WriteJSON(w, http.StatusOK, statusBody(t))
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
