package operator

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/store"
)

// requirePauseScope 校验操作者是否覆盖该暂停的作用域。
func (s *Service) requirePauseScope(w http.ResponseWriter, r *http.Request, op *Operator,
	role Role, p *store.SafetyPause, action string) bool {
	if p.Scope == store.SafetyScopeGlobal {
		if op.Global() {
			return true
		}
		httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "全局暂停需要全局授权")
		return false
	}
	matchID := ""
	if p.MatchID != nil {
		matchID = *p.MatchID
	}
	return s.requireScope(w, r, op, role, matchID, action, "match", p.PauseID)
}

func safetyList(items []store.SafetyPause) map[string]any {
	return map[string]any{"items": items, "count": len(items)}
}

// handleCreatePause 创建暂停（可一次多个目标）。
func (s *Service) handleCreatePause(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if key == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required", "操作必须带 Idempotency-Key")
		return
	}
	raw, ok := readRequestBody(w, r)
	if !ok {
		return
	}

	var req struct {
		Scope          string   `json:"scope"`
		MatchID        string   `json:"match_id"`
		Targets        []string `json:"targets"`
		ReasonCategory string   `json:"reason_category"`
		ReasonText     string   `json:"reason_text"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	req.Scope = strings.TrimSpace(req.Scope)
	req.MatchID = strings.TrimSpace(req.MatchID)
	req.ReasonCategory = strings.TrimSpace(req.ReasonCategory)
	if req.Scope != store.SafetyScopeMatch && req.Scope != store.SafetyScopeGlobal {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "scope 只能是 match 或 global")
		return
	}
	if req.Scope == store.SafetyScopeMatch && req.MatchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "场次暂停需要 match_id")
		return
	}
	if req.Scope == store.SafetyScopeGlobal && req.MatchID != "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "全局暂停不能带 match_id")
		return
	}
	if len(req.Targets) == 0 {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "至少指定一个目标")
		return
	}
	for _, t := range req.Targets {
		if !store.ValidSafetyTarget(t) {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "未知的暂停目标")
			return
		}
	}
	if !validReasonCategory(req.ReasonCategory) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RoleSafetyObserver)
	if !ok {
		return
	}
	if req.Scope == store.SafetyScopeGlobal {
		if !op.Global() {
			httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "全局暂停需要全局授权")
			return
		}
	} else if !s.requireScope(w, r, op, RoleSafetyObserver, req.MatchID, "safety.pause", "match", req.MatchID) {
		return
	}
	if s.replayIdempotent(w, r, key, "safety.pause", raw, op.ID()) {
		return
	}

	items, replayed, err := s.st.CreatePauses(r.Context(), req.Scope, req.MatchID, req.Targets,
		req.ReasonCategory, req.ReasonText, op.ID(), string(RoleSafetyObserver), key)
	if err != nil {
		if errors.Is(err, store.ErrInvalidSafetyTarget) {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "暂停参数不合法")
			return
		}
		s.logger.Error("创建暂停失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂停暂时无法创建")
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replay", "true")
	}
	s.respond(w, r, key, "safety.pause", op.ID(), raw, http.StatusCreated, safetyList(items))
}

// handleAddPauseReason 补录理由。
func (s *Service) handleAddPauseReason(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if key == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required", "操作必须带 Idempotency-Key")
		return
	}
	raw, ok := readRequestBody(w, r)
	if !ok {
		return
	}
	var req struct {
		ReasonCategory string `json:"reason_category"`
		ReasonText     string `json:"reason_text"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	if !validReasonCategory(strings.TrimSpace(req.ReasonCategory)) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RoleSafetyObserver)
	if !ok {
		return
	}
	p, err := s.st.GetPause(r.Context(), r.PathValue("id"))
	if err != nil {
		s.writePauseLookupError(w, r, err)
		return
	}
	if !s.requirePauseScope(w, r, op, RoleSafetyObserver, p, "safety.reason") {
		return
	}
	if s.replayIdempotent(w, r, key, "safety.reason", raw, op.ID()) {
		return
	}

	updated, err := s.st.AddReason(r.Context(), p.PauseID, req.ReasonCategory, req.ReasonText,
		op.ID(), string(RoleSafetyObserver), key)
	if err != nil {
		s.writePauseChangeError(w, r, err)
		return
	}
	s.respond(w, r, key, "safety.reason", op.ID(), raw, http.StatusOK, updated)
}

// handleReleaseRequest 发起恢复。
func (s *Service) handleReleaseRequest(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if key == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required", "操作必须带 Idempotency-Key")
		return
	}
	raw, ok := readRequestBody(w, r)
	if !ok {
		return
	}

	op, ok := s.authenticate(w, r, RoleSafetyObserver)
	if !ok {
		return
	}
	p, err := s.st.GetPause(r.Context(), r.PathValue("id"))
	if err != nil {
		s.writePauseLookupError(w, r, err)
		return
	}
	if !s.requirePauseScope(w, r, op, RoleSafetyObserver, p, "safety.release_request") {
		return
	}
	if s.replayIdempotent(w, r, key, "safety.release_request", raw, op.ID()) {
		return
	}

	updated, err := s.st.RequestRelease(r.Context(), p.PauseID, op.ID(), string(RoleSafetyObserver), key)
	if err != nil {
		s.writePauseChangeError(w, r, err)
		return
	}
	s.respond(w, r, key, "safety.release_request", op.ID(), raw, http.StatusOK, updated)
}

// handleReleaseConfirm 由另一名复核人确认恢复。
func (s *Service) handleReleaseConfirm(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if key == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "idempotency_key_required", "操作必须带 Idempotency-Key")
		return
	}
	raw, ok := readRequestBody(w, r)
	if !ok {
		return
	}

	op, ok := s.authenticate(w, r, RolePublishReviewer)
	if !ok {
		return
	}
	p, err := s.st.GetPause(r.Context(), r.PathValue("id"))
	if err != nil {
		s.writePauseLookupError(w, r, err)
		return
	}
	if !s.requirePauseScope(w, r, op, RolePublishReviewer, p, "safety.release_confirm") {
		return
	}
	if s.replayIdempotent(w, r, key, "safety.release_confirm", raw, op.ID()) {
		return
	}

	updated, err := s.st.ConfirmRelease(r.Context(), p.PauseID, op.ID(), string(RolePublishReviewer), key)
	if err != nil {
		s.writePauseChangeError(w, r, err)
		return
	}
	s.respond(w, r, key, "safety.release_confirm", op.ID(), raw, http.StatusOK, updated)
}

// handleListPauses 读取暂停记录。
func (s *Service) handleListPauses(w http.ResponseWriter, r *http.Request) {
	scope := strings.TrimSpace(r.URL.Query().Get("scope"))
	matchID := strings.TrimSpace(r.URL.Query().Get("match_id"))
	if scope == "" {
		scope = store.SafetyScopeMatch
	}
	if scope == store.SafetyScopeMatch && matchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "场次查询需要 match_id")
		return
	}

	op, ok := s.authenticateAny(w, r, []Role{RoleSafetyObserver, RolePublishReviewer})
	if !ok {
		return
	}
	if scope == store.SafetyScopeGlobal {
		if !op.Global() {
			httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "全局暂停需要全局授权")
			return
		}
	} else if !s.requireScope(w, r, op, RoleSafetyObserver, matchID, "safety.list", "match", matchID) {
		return
	}

	items, err := s.st.ListPauses(r.Context(), scope, matchID)
	if err != nil {
		s.logger.Error("读取暂停失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂停信息暂时不可用")
		return
	}
	httpx.WriteJSON(w, http.StatusOK, safetyList(items))
}

func (s *Service) writePauseLookupError(w http.ResponseWriter, r *http.Request, err error) {
	if errors.Is(err, store.ErrPauseNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "没有找到这条暂停记录")
		return
	}
	s.logger.Error("读取暂停失败", "err", err.Error())
	httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂停信息暂时不可用")
}

func (s *Service) writePauseChangeError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, store.ErrPauseSelfConfirm):
		httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "发起恢复的人不能自己确认")
	case errors.Is(err, store.ErrReasonRequired):
		httpx.WriteError(w, r, http.StatusConflict, "reason_required", "先补录理由才能确认恢复")
	case errors.Is(err, store.ErrPauseReleased):
		httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "这条暂停已经解除")
	case errors.Is(err, store.ErrPauseTransition):
		httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "当前状态不能执行该操作")
	case errors.Is(err, store.ErrPauseNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "没有找到这条暂停记录")
	default:
		s.logger.Error("暂停操作失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂停暂时无法完成")
	}
}
