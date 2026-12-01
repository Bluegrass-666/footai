package operator

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/store"
)

// handleCreateDraft 由候选条目创建草稿。
func (s *Service) handleCreateDraft(w http.ResponseWriter, r *http.Request) {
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
		MatchID          string  `json:"match_id"`
		CandidateEntryID string  `json:"candidate_entry_id"`
		ClientDraftID    string  `json:"client_draft_id"`
		ReasonSummary    string  `json:"reason_summary"`
		MatchTime        *string `json:"match_time"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	req.MatchID = strings.TrimSpace(req.MatchID)
	req.CandidateEntryID = strings.TrimSpace(req.CandidateEntryID)
	req.ClientDraftID = strings.TrimSpace(req.ClientDraftID)
	req.ReasonSummary = strings.TrimSpace(req.ReasonSummary)
	if req.MatchID == "" || req.CandidateEntryID == "" || req.ClientDraftID == "" || req.ReasonSummary == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少场次、候选条目、草稿标识或理由")
		return
	}

	op, ok := s.authorize(w, r, RoleFactEditor, req.MatchID, "draft.create", "match", req.MatchID)
	if !ok {
		return
	}
	if s.replayIdempotent(w, r, key, "draft.create", raw, op.ID()) {
		return
	}

	d, replayed, err := s.st.CreateDraft(r.Context(), req.MatchID, req.CandidateEntryID,
		req.ClientDraftID, req.ReasonSummary, req.MatchTime, op.ID(), string(RoleFactEditor), key)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrCandidateInvalid), errors.Is(err, store.ErrCandidateSlot):
			httpx.WriteError(w, r, http.StatusUnprocessableEntity, "invalid_source", "候选条目不存在或本轮不可发布")
		default:
			s.logger.Error("创建草稿失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "草稿暂时无法创建")
		}
		return
	}
	if replayed {
		w.Header().Set("Idempotent-Replay", "true")
	}
	s.respond(w, r, key, "draft.create", op.ID(), raw, http.StatusCreated, d)
}

// handleSubmitDraft 提交草稿复核。
func (s *Service) handleSubmitDraft(w http.ResponseWriter, r *http.Request) {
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
		ExpectedRevision int    `json:"expected_revision"`
		ReasonCategory   string `json:"reason_category"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	if req.ExpectedRevision < 1 {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少 expected_revision")
		return
	}
	if strings.TrimSpace(req.ReasonCategory) == "" {
		req.ReasonCategory = "source_confirmed"
	}
	if !validReasonCategory(req.ReasonCategory) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RoleFactEditor)
	if !ok {
		return
	}
	d, err := s.st.GetDraft(r.Context(), r.PathValue("id"))
	if err != nil {
		if errors.Is(err, store.ErrDraftNotFound) {
			httpx.WriteError(w, r, http.StatusNotFound, "draft_not_found", "没有找到这个草稿")
			return
		}
		s.logger.Error("读取草稿失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "草稿暂时不可用")
		return
	}
	if !s.requireScope(w, r, op, RoleFactEditor, d.MatchID, "draft.submit", "draft", d.DraftID) {
		return
	}
	if s.replayIdempotent(w, r, key, "draft.submit", raw, op.ID()) {
		return
	}

	updated, err := s.st.SubmitDraft(r.Context(), d.DraftID, req.ExpectedRevision,
		req.ReasonCategory, op.ID(), string(RoleFactEditor), key)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrDraftRevision):
			httpx.WriteError(w, r, http.StatusConflict, "stale_revision", "草稿已被修改，请重新读取")
		case errors.Is(err, store.ErrDraftTransition):
			httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "当前状态不能提交复核")
		default:
			s.logger.Error("提交草稿失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "草稿暂时无法提交")
		}
		return
	}
	s.respond(w, r, key, "draft.submit", op.ID(), raw, http.StatusOK, updated)
}

// handleDecideDraft 发布、等待、退回或拒绝草稿。
func (s *Service) handleDecideDraft(w http.ResponseWriter, r *http.Request) {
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
		Action                  string `json:"action"`
		ExpectedRevision        int    `json:"expected_revision"`
		ExpectedSnapshotVersion int    `json:"expected_snapshot_version"`
		ReasonCategory          string `json:"reason_category"`
		Note                    string `json:"note"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	req.Action = strings.TrimSpace(req.Action)
	req.ReasonCategory = strings.TrimSpace(req.ReasonCategory)
	switch req.Action {
	case "publish", "wait", "return", "reject":
	default:
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "未知的复核动作")
		return
	}
	if req.ExpectedRevision < 1 || !validReasonCategory(req.ReasonCategory) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少修订号，或理由类别不在允许范围")
		return
	}

	op, ok := s.authenticate(w, r, RolePublishReviewer)
	if !ok {
		return
	}
	d, err := s.st.GetDraft(r.Context(), r.PathValue("id"))
	if err != nil {
		if errors.Is(err, store.ErrDraftNotFound) {
			httpx.WriteError(w, r, http.StatusNotFound, "draft_not_found", "没有找到这个草稿")
			return
		}
		s.logger.Error("读取草稿失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "草稿暂时不可用")
		return
	}
	if !s.requireScope(w, r, op, RolePublishReviewer, d.MatchID, "review."+req.Action, "draft", d.DraftID) {
		return
	}
	if s.replayIdempotent(w, r, key, "draft.decide", raw, op.ID()) {
		return
	}

	out, err := s.st.DecideDraft(r.Context(), d.DraftID, req.Action, req.ExpectedRevision,
		req.ExpectedSnapshotVersion, req.ReasonCategory, op.ID(), string(RolePublishReviewer), key)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrDraftRevision):
			httpx.WriteError(w, r, http.StatusConflict, "stale_revision", "草稿已被修改，请重新读取")
		case errors.Is(err, store.ErrDraftTransition):
			httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "当前状态不能执行该决定")
		case errors.Is(err, store.ErrSelfReview):
			httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "不能复核自己创建的草稿")
		case errors.Is(err, store.ErrMatchNotRunning):
			httpx.WriteError(w, r, http.StatusConflict, "match_collected", "场次未在运行中，不能发布新事实")
		case errors.Is(err, store.ErrSourceUnavailable):
			httpx.WriteError(w, r, http.StatusUnprocessableEntity, "invalid_source", "候选来源当前不可用或不可发布")
		case errors.Is(err, store.ErrConflictOpen):
			httpx.WriteError(w, r, http.StatusConflict, "conflict_open", "目标槽位仍有未处理的冲突")
		case errors.Is(err, store.ErrSnapshotStale):
			httpx.WriteError(w, r, http.StatusConflict, "stale_revision", "快照版本已变化，请重新读取")
		default:
			s.logger.Error("复核草稿失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "复核暂时无法完成")
		}
		return
	}
	s.respond(w, r, key, "draft.decide", op.ID(), raw, http.StatusOK, out)
}
