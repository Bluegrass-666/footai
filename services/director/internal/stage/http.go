package stage

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/director/internal/source"
)

// EventName 是登记事件名。
const EventName = "stage.degraded"

// ConfigStore 是舞台配置的读写口：会话级可见性与当前角色。
//
// 定义成接口是为了让 HTTP 层能在没有数据库的情况下验证默认值、
// 合法切换与未知角色的处理；实现只有 *Store。
type ConfigStore interface {
	Get(ctx context.Context, sessionID string) (*View, Control, string, error)
	Set(ctx context.Context, sessionID string, update Update) (*View, error)
}

// Handler 提供舞台可见性、表演状态与动作请求。
type Handler struct {
	Store   ConfigStore
	Runtime *Runtime
	// Source 用于读取快照的确认状态；为 nil 时按"未知"处理（状态停在等待）。
	Source *source.Client
	// Ledger 是资产台账；为 nil 时按"没有任何可用资产"处理（失败关闭）。
	Ledger *Ledger
	// LedgerPath 非空时每次判定都重新读台账：下架与过期必须当场生效，不靠重启。
	LedgerPath string
	Logger     *slog.Logger
}

// Register 挂载路由。
func (h Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/watch-sessions/{id}/stage", h.handleGet)
	mux.HandleFunc("PATCH /v1/watch-sessions/{id}/stage", h.handleSet)
	mux.HandleFunc("POST /v1/watch-sessions/{id}/stage/actions", h.handleAction)
	mux.HandleFunc("GET /v1/watch-sessions/{id}/stage/presentations", h.handleCurrentPlan)
	mux.HandleFunc("POST /v1/watch-sessions/{id}/stage/presentations/{pid}/cancel", h.handleCancelPlan)
	mux.HandleFunc("POST /v1/watch-sessions/{id}/stage/presentations/{pid}/receipt", h.handleReceipt)
}

type updateBody struct {
	Visibility      string `json:"visibility"`
	CharacterID     string `json:"character_id"`
	ExpectedVersion int    `json:"expected_version"`
}

type actionBody struct {
	ActionID            string `json:"action_id"`
	FactSnapshotVersion string `json:"fact_snapshot_version"`
}

func (h Handler) handleGet(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "缺少本场")
		return
	}
	v, ctrl, matchID, err := h.Store.Get(r.Context(), sessionID)
	if err != nil {
		h.writeError(w, r, err)
		return
	}
	ctrl.UserObserved = h.userObserved(r.Context(), sessionID, r.Header.Get("X-Watch-Session"))
	v.State = string(DeriveState(ctrl, h.factState(r.Context(), matchID), false))
	v.Degradation = string(DegradeStage(DegradeInputs{
		Visibility:   Visibility(v.Visibility),
		LowMotion:    ctrl.LowMotion,
		AssetsUsable: h.assetsUsable(time.Now(), Visibility(v.Visibility)),
		RenderOK:     true,
	}))
	if h.Runtime != nil {
		if last := h.Runtime.LastAction(sessionID); last != "" {
			v.LastAction = &last
		}
	}

	// 派生为隐藏或关闭时写一条降级日志：舞台因边界条件收缩。
	if v.DerivedFromSession != FromSelf {
		h.logDegraded(r, sessionID, v)
	}
	httpx.WriteJSON(w, http.StatusOK, v)
}

func (h Handler) handleSet(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	var req updateBody
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	update := Update{ExpectedVersion: req.ExpectedVersion}
	if raw := strings.TrimSpace(req.Visibility); raw != "" {
		want := Visibility(raw)
		update.Visibility = &want
	}
	if raw := strings.TrimSpace(req.CharacterID); raw != "" {
		update.CharacterID = &raw
	}
	// 边界先校验一次：未知角色与空更新不落到存储层。
	if update.Visibility == nil && update.CharacterID == nil {
		h.writeError(w, r, ErrEmptyUpdate)
		return
	}
	if update.Visibility != nil && !Selectable(*update.Visibility) {
		h.writeError(w, r, ErrInvalidVisibility)
		return
	}
	if update.CharacterID != nil {
		if _, ok := SelectableCharacter(*update.CharacterID); !ok {
			h.writeError(w, r, ErrInvalidCharacter)
			return
		}
	}
	v, err := h.Store.Set(r.Context(), sessionID, update)
	if err != nil {
		h.writeError(w, r, err)
		return
	}
	// 用户收紧呈现（隐藏）即视为打断：本场不再触发同类动作。
	if update.Visibility != nil && *update.Visibility == Hidden && h.Runtime != nil {
		h.Runtime.Shrink(sessionID)
	}
	httpx.WriteJSON(w, http.StatusOK, v)
}

// actionResponse 是一次动作请求的结论。
type actionResponse struct {
	SessionID      string `json:"session_id"`
	ActionID       string `json:"action_id"`
	Decision       string `json:"decision"`
	State          string `json:"state"`
	Intensity      string `json:"intensity,omitempty"`
	MaxDuration    int    `json:"max_duration_ms,omitempty"`
	Fallback       string `json:"fallback,omitempty"`
	Reason         string `json:"reason,omitempty"`
	Plan           *Plan  `json:"plan,omitempty"`
	ControlVersion int    `json:"control_version,omitempty"`
}

func (h Handler) handleAction(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	var req actionBody
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	v, ctrl, matchID, err := h.Store.Get(r.Context(), sessionID)
	if err != nil {
		h.writeError(w, r, err)
		return
	}
	if h.Source != nil {
		if safety, err := h.Source.Safety(r.Context(), matchID); err == nil && safety.Action {
			httpx.WriteError(w, r, http.StatusConflict, "safety_paused", "舞台动作已暂停")
			return
		}
	}
	ctrl.UserObserved = h.userObserved(r.Context(), sessionID, r.Header.Get("X-Watch-Session"))
	state := DeriveState(ctrl, h.factState(r.Context(), matchID), false)
	resp := actionResponse{SessionID: sessionID, ActionID: req.ActionID, State: string(state)}

	// 可见性为隐藏或关闭时，任何动作都不执行。
	if v.Visibility == string(Hidden) || v.Visibility == string(Closed) {
		resp.Decision = string(DecisionNoMotion)
		resp.Reason = "visibility_hidden"
		httpx.WriteJSON(w, http.StatusOK, resp)
		return
	}
	// 紧凑档才允许 L1；静态档只有 L0。资产不可用即动作不可用。
	available := h.availableAssets(time.Now())
	act := Lookup(req.ActionID, available)
	if act == nil {
		resp.Decision = string(DecisionNoMotion)
		// 区分"目录里没有"与"有但资产不可用"，并记一条 asset.unavailable。
		if base := Lookup(req.ActionID, nil); base != nil {
			resp.Reason = "asset_unavailable"
			if h.Logger != nil {
				h.Logger.Info("asset.unavailable", "action_id", base.ID, "asset_id", base.Asset)
			}
		} else {
			resp.Reason = "not_in_catalog"
		}
		httpx.WriteJSON(w, http.StatusOK, resp)
		return
	}
	if act.Intensity == IntensityL1 && v.Visibility != string(Compact) {
		resp.Decision = string(DecisionNoMotion)
		resp.Reason = "compact_required"
		httpx.WriteJSON(w, http.StatusOK, resp)
		return
	}

	decision := h.Runtime.Allow(Request{
		SessionID:    sessionID,
		ActionID:     act.ID,
		FactVersion:  req.FactSnapshotVersion,
		CurrentState: state,
		Now:          time.Now(),
	}, act)
	resp.Decision = string(decision)
	switch decision {
	case DecisionMotion:
		resp.Intensity = string(act.Intensity)
		resp.MaxDuration = act.MaxDuration
		resp.Fallback = act.Fallback
		// 签发计划：客户端必须拿到计划才能播放，不得用裸动作标识。
		resp.ControlVersion = ctrl.ControlVersion
		plan := Issue(sessionID, act, state, ctrl.ControlVersion, req.FactSnapshotVersion, time.Now())
		if ok, why := CheckEligibility(plan, time.Now(), Eligibility{
			SessionActive:         true,
			CurrentControlVersion: ctrl.ControlVersion,
			Visibility:            Visibility(v.Visibility),
			LowMotion:             false,
			FactVersion:           req.FactSnapshotVersion,
			AssetsReady:           true,
			ActionInCatalog:       true,
		}); !ok {
			resp.Decision = string(DecisionNoMotion)
			resp.Reason = why
			httpx.WriteJSON(w, http.StatusOK, resp)
			return
		}
		h.Runtime.Issue(plan)
		resp.Plan = plan
	case DecisionNoMotion:
		resp.Reason = "state_not_playable"
	}
	httpx.WriteJSON(w, http.StatusOK, resp)
}

func (h Handler) handleCurrentPlan(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	if _, _, _, err := h.Store.Get(r.Context(), sessionID); err != nil {
		h.writeError(w, r, err)
		return
	}
	p := h.Runtime.Current(sessionID)
	httpx.WriteJSON(w, http.StatusOK, map[string]any{"plan": p})
}

func (h Handler) handleCancelPlan(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	pid := strings.TrimSpace(r.PathValue("pid"))
	if !h.Runtime.Cancel(sessionID, pid) {
		httpx.WriteJSON(w, http.StatusOK, map[string]any{"presentation_id": pid, "cancelled": false})
		return
	}
	if h.Logger != nil {
		h.Logger.Info("presentation.cancel", "presentation_id", pid)
	}
	httpx.WriteJSON(w, http.StatusOK, map[string]any{"presentation_id": pid, "cancelled": true})
}

// receiptBody 是客户端回执：只含结果码与版本，不含用户内容。
type receiptBody struct {
	Result  string `json:"result"`
	Version int    `json:"version,omitempty"`
}

func (h Handler) handleReceipt(w http.ResponseWriter, r *http.Request) {
	pid := strings.TrimSpace(r.PathValue("pid"))
	var req receiptBody
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
		return
	}
	switch req.Result {
	case "applied", "cancelled", "degraded", "failed", "ignored_stale":
	default:
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "未知的回执结果")
		return
	}
	// 只记结果码与版本：不落库、不进任何用户资料。
	if h.Logger != nil {
		h.Logger.Info("presentation.receipt", "presentation_id", pid, "result", req.Result, "version", req.Version)
	}
	httpx.WriteJSON(w, http.StatusOK, map[string]any{"accepted": true})
}

// ObservationWindow 是"用户刚说过看到什么"的判定窗口。
const ObservationWindow = 60 * time.Second

// userObserved 判断用户是否在窗口内说过自己看到什么。
//
// 只看时间戳，不读观察内容；取不到一律按"没有观察"处理（更安静）。
func (h Handler) userObserved(ctx context.Context, sessionID, watchSession string) bool {
	if h.Source == nil {
		return false
	}
	at, ok, err := h.Source.LatestObservationAt(ctx, sessionID, watchSession)
	if err != nil || !ok {
		return false
	}
	return time.Since(at) <= ObservationWindow
}

// availableAssets 返回此刻可用的资产集合；没有台账时返回空集合（失败关闭）。
func (h Handler) availableAssets(now time.Time) map[string]bool {
	// 台账很小，按请求重读；下架与过期必须当场生效（52 §2.4）。
	if h.LedgerPath != "" {
		if fresh, err := LoadLedger(h.LedgerPath); err == nil {
			return fresh.Available(now)
		}
		// 读失败按"没有可用资产"处理：失败关闭。
		return map[string]bool{}
	}
	if h.Ledger == nil {
		return map[string]bool{}
	}
	return h.Ledger.Available(now)
}

// assetsUsable 判断"当前可见性所需的资产"是否可用。
//
// 紧凑档需要承载 L1 动作的资产，静态档只需要静态标识；
// 需要的那一类不可用即视为资产不可用（失败关闭）。
func (h Handler) assetsUsable(now time.Time, vis Visibility) bool {
	available := h.availableAssets(now)
	want := "placeholder_static"
	if vis == Compact {
		want = "placeholder_compact"
	}
	return available[want]
}

// factState 读取快照的确认状态；取不到时按未知处理。
func (h Handler) factState(ctx context.Context, matchID string) FactState {
	if h.Source == nil || matchID == "" {
		return FactUnknown
	}
	sn, err := h.Source.Snapshot(ctx, matchID)
	if err != nil || sn == nil {
		return FactUnknown
	}
	return NormalizeFact(sn.State, sn.Completeness)
}

// logDegraded 只写原因类别与版本，不含用户内容。
func (h Handler) logDegraded(r *http.Request, sessionID string, v *View) {
	if h.Logger == nil {
		return
	}
	reason := ""
	if v.DegradedReason != nil {
		reason = *v.DegradedReason
	}
	h.Logger.Info(EventName,
		"route", r.URL.Path,
		"reason", reason,
		"visibility", v.Visibility,
		"state", v.State,
		"version", v.Version,
		"derived", v.DerivedFromSession)
}

func (h Handler) writeError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
	case errors.Is(err, ErrInvalidVisibility):
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "只能选择不显示、静态或紧凑")
	case errors.Is(err, ErrInvalidCharacter):
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "这个角色不在可选清单内")
	case errors.Is(err, ErrEmptyUpdate):
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "至少选择一项要修改的设置")
	case errors.Is(err, ErrVersionConflict):
		httpx.WriteError(w, r, http.StatusConflict, "version_conflict", "这项设置已经被更新过，请按最新状态重试")
	case errors.Is(err, ErrStageClosed):
		httpx.WriteError(w, r, http.StatusForbidden, "unauthorized_scope", "本场当前不能调整舞台呈现")
	default:
		if h.Logger != nil {
			h.Logger.Error("舞台请求失败", "err", err.Error())
		}
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法完成这项操作，请稍后再试")
	}
}
