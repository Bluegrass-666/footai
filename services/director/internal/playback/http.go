package playback

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
)

// Handler 提供播放状态的读取与迁移。
type Handler struct{ Store *Store }

// Register 挂载路由。
func (h Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/playback/{session_id}", h.handleGet)
	mux.HandleFunc("POST /v1/playback/{session_id}", h.handleTransition)
}

func (h Handler) handleGet(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("session_id"))
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "缺少本场")
		return
	}
	httpx.WriteJSON(w, http.StatusOK, h.Store.Get(sessionID))
}

type transitionBody struct {
	TurnID         string `json:"turn_id"`
	State          string `json:"state"`
	Reason         string `json:"reason"`
	ControlVersion int    `json:"control_version"`
}

func (h Handler) handleTransition(w http.ResponseWriter, r *http.Request) {
	sessionID := strings.TrimSpace(r.PathValue("session_id"))
	var req transitionBody
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求不合法")
		return
	}

	snap, err := h.Store.Apply(sessionID, Transition{
		TurnID:         strings.TrimSpace(req.TurnID),
		State:          State(strings.TrimSpace(req.State)),
		Reason:         strings.TrimSpace(req.Reason),
		ControlVersion: req.ControlVersion,
	})
	switch {
	case errors.Is(err, ErrBadRequest):
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少回合、状态或控制版本")
	case errors.Is(err, ErrStale):
		httpx.WriteError(w, r, http.StatusConflict, "stale_control_version", "设置已被更新")
	case errors.Is(err, ErrIllegal):
		httpx.WriteError(w, r, http.StatusConflict, "illegal_transition", "这个状态不能这样切换")
	case err != nil:
		httpx.WriteError(w, r, http.StatusInternalServerError, "internal_error", "暂时无法记录播放状态")
	default:
		httpx.WriteJSON(w, http.StatusOK, snap)
	}
}
