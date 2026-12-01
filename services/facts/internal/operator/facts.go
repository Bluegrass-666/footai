package operator

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/store"
)

// handleCorrect 更正一条已确认事实。
func (s *Service) handleCorrect(w http.ResponseWriter, r *http.Request) {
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
		Payload                 json.RawMessage `json:"payload"`
		ReasonCategory          string          `json:"reason_category"`
		ExpectedSnapshotVersion int             `json:"expected_snapshot_version"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	if len(req.Payload) == 0 || !validReasonCategory(strings.TrimSpace(req.ReasonCategory)) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少 payload，或理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RolePublishReviewer)
	if !ok {
		return
	}
	entry, err := s.st.GetFactEntry(r.Context(), r.PathValue("entry_id"))
	if err != nil {
		s.writeFactLookupError(w, r, err)
		return
	}
	if !s.requireScope(w, r, op, RolePublishReviewer, entry.MatchID, "fact.correct", "fact", entry.EntryID) {
		return
	}
	if s.replayIdempotent(w, r, key, "fact.correct", raw, op.ID()) {
		return
	}

	change, err := s.st.CorrectFact(r.Context(), entry, req.Payload, req.ExpectedSnapshotVersion,
		req.ReasonCategory, op.ID(), string(RolePublishReviewer), key)
	if err != nil {
		s.writeFactChangeError(w, r, err)
		return
	}
	s.respond(w, r, key, "fact.correct", op.ID(), raw, http.StatusOK, change)
}

// handleRetract 撤回一条已确认事实。
func (s *Service) handleRetract(w http.ResponseWriter, r *http.Request) {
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
		ReasonCategory          string `json:"reason_category"`
		ExpectedSnapshotVersion int    `json:"expected_snapshot_version"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	if !validReasonCategory(strings.TrimSpace(req.ReasonCategory)) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RolePublishReviewer)
	if !ok {
		return
	}
	entry, err := s.st.GetFactEntry(r.Context(), r.PathValue("entry_id"))
	if err != nil {
		s.writeFactLookupError(w, r, err)
		return
	}
	if !s.requireScope(w, r, op, RolePublishReviewer, entry.MatchID, "fact.retract", "fact", entry.EntryID) {
		return
	}
	if s.replayIdempotent(w, r, key, "fact.retract", raw, op.ID()) {
		return
	}

	change, err := s.st.RetractFact(r.Context(), entry, req.ExpectedSnapshotVersion,
		req.ReasonCategory, op.ID(), string(RolePublishReviewer), key)
	if err != nil {
		s.writeFactChangeError(w, r, err)
		return
	}
	s.respond(w, r, key, "fact.retract", op.ID(), raw, http.StatusOK, change)
}

func (s *Service) writeFactLookupError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, store.ErrFactNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "没有找到这条事实")
	case errors.Is(err, store.ErrFactNotConfirmed):
		httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "只能更正或撤回已确认事实")
	default:
		s.logger.Error("读取事实失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "事实暂时不可用")
	}
}

func (s *Service) writeFactChangeError(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, store.ErrAlreadyRetracted):
		httpx.WriteError(w, r, http.StatusConflict, "already_retracted", "这条事实已经撤回")
	case errors.Is(err, store.ErrAlreadyCorrected):
		httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "这条事实已经更正过，需先撤回再发布")
	case errors.Is(err, store.ErrSnapshotStale):
		httpx.WriteError(w, r, http.StatusConflict, "stale_revision", "快照版本已变化，请重新读取")
	case errors.Is(err, store.ErrFactNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "没有找到这条事实")
	case errors.Is(err, store.ErrFactNotConfirmed):
		httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "只能更正或撤回已确认事实")
	case errors.Is(err, store.ErrInvalidPayload):
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "载荷不符合槽位要求")
	default:
		s.logger.Error("事实变更失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "事实暂时无法变更")
	}
}
