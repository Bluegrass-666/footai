package stage

import (
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/packages/gokit/httpx"
)

// EventName 是登记事件名。
const EventName = "stage.degraded"

// Handler 提供舞台可见性的读取与切换。
type Handler struct {
	Store  *Store
	Logger *slog.Logger
}

// Register 挂载路由。
func (h Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/watch-sessions/{id}/stage", h.handleGet)
	mux.HandleFunc("PATCH /v1/watch-sessions/{id}/stage", h.handleSet)
}

type updateBody struct {
	Visibility      string `json:"visibility"`
	ExpectedVersion int    `json:"expected_version"`
}

func (h Handler) handleGet(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("id"))
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "缺少本场")
		return
	}
	v, err := h.Store.Get(r.Context(), sessionID)
	if err != nil {
		h.writeError(w, r, err)
		return
	}
	// 派生为隐藏时写一条降级日志：舞台因边界条件收缩，且用户看不到原因。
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
	v, err := h.Store.Set(r.Context(), sessionID, Visibility(strings.TrimSpace(req.Visibility)), req.ExpectedVersion)
	if err != nil {
		h.writeError(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, v)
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
		"version", v.Version,
		"derived", v.DerivedFromSession)
}

func (h Handler) writeError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
	case errors.Is(err, ErrInvalidVisibility):
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "只能选择不显示、静态或紧凑")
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
