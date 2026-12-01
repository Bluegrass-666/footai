package operator

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/store"
)

// AuditSink 是拒绝审计的落点；生产实现是 *store.Store，测试可替换。
type AuditSink interface {
	InsertAudit(ctx context.Context, rec store.AuditRecord) error
}

// IdempotencySink 是操作键记录的落点；生产实现是 *store.Store，测试可替换。
type IdempotencySink interface {
	LookupIdempotency(ctx context.Context, key string) (*store.IdempotencyRecord, error)
	SaveIdempotency(ctx context.Context, rec store.IdempotencyRecord) error
}

// Service 是运营面的 HTTP 层：名册鉴权 + 场次状态/草稿/复核/更正/审计。
type Service struct {
	roster *Roster
	st     *store.Store
	audit  AuditSink
	idem   IdempotencySink
	logger *slog.Logger
	now    func() time.Time
}

// New 组装运营服务。
func New(roster *Roster, st *store.Store, logger *slog.Logger) *Service {
	return &Service{roster: roster, st: st, audit: st, idem: st, logger: logger, now: time.Now}
}

// Register 注册运营入口。调用方负责只在 local 且名册启用时调用。
func (s *Service) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/admin/operator/match-state", s.handleMatchState)
	mux.HandleFunc("POST /v1/admin/operator/drafts", s.handleCreateDraft)
	mux.HandleFunc("POST /v1/admin/operator/drafts/{id}/submit", s.handleSubmitDraft)
	mux.HandleFunc("POST /v1/admin/operator/drafts/{id}/decisions", s.handleDecideDraft)
	mux.HandleFunc("POST /v1/admin/operator/facts/{entry_id}/corrections", s.handleCorrect)
	mux.HandleFunc("POST /v1/admin/operator/facts/{entry_id}/retractions", s.handleRetract)
	mux.HandleFunc("GET /v1/admin/operator/audit", s.handleAudit)
	mux.HandleFunc("POST /v1/admin/operator/safety-pauses", s.handleCreatePause)
	mux.HandleFunc("GET /v1/admin/operator/safety-pauses", s.handleListPauses)
	mux.HandleFunc("POST /v1/admin/operator/safety-pauses/{id}/reasons", s.handleAddPauseReason)
	mux.HandleFunc("POST /v1/admin/operator/safety-pauses/{id}/release-requests", s.handleReleaseRequest)
	mux.HandleFunc("POST /v1/admin/operator/safety-pauses/{id}/release-confirmations", s.handleReleaseConfirm)
}

// Wrap 用运营令牌保护既有管理端点（名册存在时替代 X-Admin-Token）。
// 校验身份、有效期与角色；场次范围由端点按对象判断（见 FromRequest）。
func (s *Service) Wrap(role Role, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		op, ok := s.roster.Authenticate(r.Header.Get("X-Operator-Token"))
		if !ok {
			httpx.WriteError(w, r, http.StatusNotFound, "not_found", "资源不存在")
			return
		}
		if !op.Active(s.now()) {
			httpx.WriteError(w, r, http.StatusForbidden, "expired", "授权已过期")
			return
		}
		if !op.HasRole(role) {
			httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "这个角色不能执行该操作")
			return
		}
		next(w, r.WithContext(context.WithValue(r.Context(), operatorCtxKey{}, op)))
	}
}

type operatorCtxKey struct{}

// FromRequest 取出 Wrap 放进上下文的操作者；fixture 模式返回 nil。
func FromRequest(r *http.Request) *Operator {
	op, _ := r.Context().Value(operatorCtxKey{}).(*Operator)
	return op
}

// authenticate 只做身份、有效期与角色检查；不判断场次范围。
// 用于先鉴权、再读取对象（避免未认证的探测）。
func (s *Service) authenticate(w http.ResponseWriter, r *http.Request, role Role) (*Operator, bool) {
	op, ok := s.roster.Authenticate(r.Header.Get("X-Operator-Token"))
	if !ok {
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "资源不存在")
		return nil, false
	}
	if !op.Active(s.now()) {
		httpx.WriteError(w, r, http.StatusForbidden, "expired", "授权已过期")
		return nil, false
	}
	if !op.HasRole(role) {
		httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "这个角色不能执行该操作")
		return nil, false
	}
	return op, true
}

// authenticateAny 允许具备任一给定角色，不判断场次范围。
func (s *Service) authenticateAny(w http.ResponseWriter, r *http.Request, roles []Role) (*Operator, bool) {
	op, ok := s.roster.Authenticate(r.Header.Get("X-Operator-Token"))
	if !ok {
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "资源不存在")
		return nil, false
	}
	if !op.Active(s.now()) {
		httpx.WriteError(w, r, http.StatusForbidden, "expired", "授权已过期")
		return nil, false
	}
	for _, role := range roles {
		if op.HasRole(role) {
			return op, true
		}
	}
	httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "这个角色不能执行该操作")
	return nil, false
}

// requireScope 校验场次范围；失败时写 403 并留下拒绝审计。
func (s *Service) requireScope(w http.ResponseWriter, r *http.Request, op *Operator, role Role,
	matchID, action, objectType, objectID string) bool {
	if matchID == "" || op.InScope(matchID) {
		return true
	}
	s.reject(r, op, role, matchID, action, objectType, objectID, "permission")
	httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "这个场次不在你的授权范围内")
	return false
}

// authorize 执行 54 号 §5.3 的入口检查；失败时写错误并尽力留下拒绝审计。
func (s *Service) authorize(w http.ResponseWriter, r *http.Request, role Role,
	matchID, action, objectType, objectID string) (*Operator, bool) {
	return s.authorizeAny(w, r, []Role{role}, role, matchID, action, objectType, objectID)
}

// authorizeAny 允许具备任一给定角色；审计记录实际匹配的角色。
func (s *Service) authorizeAny(w http.ResponseWriter, r *http.Request, roles []Role, auditRole Role,
	matchID, action, objectType, objectID string) (*Operator, bool) {
	op, ok := s.roster.Authenticate(r.Header.Get("X-Operator-Token"))
	if !ok {
		httpx.WriteError(w, r, http.StatusNotFound, "not_found", "资源不存在")
		return nil, false
	}
	if !op.Active(s.now()) {
		s.reject(r, op, auditRole, matchID, action, objectType, objectID, "permission")
		httpx.WriteError(w, r, http.StatusForbidden, "expired", "授权已过期")
		return nil, false
	}
	matched := false
	for _, role := range roles {
		if op.HasRole(role) {
			matched = true
			auditRole = role
			break
		}
	}
	if !matched {
		s.reject(r, op, auditRole, matchID, action, objectType, objectID, "permission")
		httpx.WriteError(w, r, http.StatusForbidden, "not_authorized", "这个角色不能执行该操作")
		return nil, false
	}
	if matchID != "" && !op.InScope(matchID) {
		s.reject(r, op, auditRole, matchID, action, objectType, objectID, "permission")
		httpx.WriteError(w, r, http.StatusForbidden, "out_of_scope", "这个场次不在你的授权范围内")
		return nil, false
	}
	return op, true
}

// reject 记录一次拒绝；token 匹配才可归属，写失败只记日志。
func (s *Service) reject(r *http.Request, op *Operator, role Role,
	matchID, action, objectType, objectID, reason string) {
	if matchID == "" {
		return
	}
	if s.audit == nil {
		return
	}
	err := s.audit.InsertAudit(r.Context(), store.AuditRecord{
		Action:         action,
		OperatorID:     op.ID(),
		OperatorRole:   string(role),
		MatchID:        matchID,
		ObjectType:     objectType,
		ObjectID:       objectID,
		ReasonCategory: reason,
		ImpactScope:    "facts",
		Result:         "rejected",
		OperationKey:   strings.TrimSpace(r.Header.Get("Idempotency-Key")),
	})
	if err != nil && s.logger != nil {
		s.logger.Warn("拒绝审计写入失败", "err", err.Error())
	}
}

// readRequestBody 读取有上限的请求体。
func readRequestBody(w http.ResponseWriter, r *http.Request) ([]byte, bool) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<16))
	if err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体无法读取")
		return nil, false
	}
	return raw, true
}

// requestDigest 把作用域与请求体绑成同一摘要，用于识别同键不同内容。
// JSON 先做规范化（键排序），避免同一含义因键顺序不同被误判为冲突。
func requestDigest(scope string, body []byte) string {
	canon := body
	var v any
	if json.Unmarshal(body, &v) == nil {
		if b, err := json.Marshal(v); err == nil {
			canon = b
		}
	}
	sum := sha256.Sum256(append([]byte(scope+"\n"), canon...))
	return hex.EncodeToString(sum[:])
}

// replayIdempotent 命中首次结果时直接回放并返回 true。
func (s *Service) replayIdempotent(w http.ResponseWriter, r *http.Request, key, scope string,
	body []byte, operatorID string) bool {
	rec, err := s.idem.LookupIdempotency(r.Context(), key)
	if err != nil {
		s.logger.Error("读取幂等记录失败", "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法确认该操作是否已执行")
		return true
	}
	if rec == nil {
		return false
	}
	if rec.OperatorID != operatorID || rec.Digest != requestDigest(scope, body) {
		httpx.WriteError(w, r, http.StatusConflict, "idempotency_conflict", "同一操作键被用于不同内容或不同操作者")
		return true
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Idempotent-Replay", "true")
	w.WriteHeader(rec.Status)
	_, _ = w.Write(rec.Body)
	return true
}

// respond 写出 JSON，并在成功时记录首次结果。
func (s *Service) respond(w http.ResponseWriter, r *http.Request, key, scope, operatorID string,
	body []byte, status int, v any) {
	payload, err := json.Marshal(v)
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "结果暂时无法生成")
		return
	}
	if key != "" {
		if err := s.idem.SaveIdempotency(r.Context(), store.IdempotencyRecord{
			OperationKey: key, Scope: scope, OperatorID: operatorID,
			Digest: requestDigest(scope, body), Status: status, Body: payload,
		}); err != nil {
			s.logger.Warn("幂等记录写入失败", "err", err.Error())
		}
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(payload)
}

// handleMatchState 切换场次运营状态。
func (s *Service) handleMatchState(w http.ResponseWriter, r *http.Request) {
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
		MatchID         string `json:"match_id"`
		State           string `json:"state"`
		CloseReason     string `json:"close_reason"`
		ExpectedVersion int    `json:"expected_version"`
		ReasonCategory  string `json:"reason_category"`
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "请求体不是合法 JSON")
		return
	}
	req.MatchID = strings.TrimSpace(req.MatchID)
	req.State = strings.TrimSpace(req.State)
	req.ReasonCategory = strings.TrimSpace(req.ReasonCategory)
	if req.MatchID == "" || !validTargetState(req.State) || !validReasonCategory(req.ReasonCategory) {
		httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "缺少场次、目标状态，或理由类别不在允许范围")
		return
	}

	op, ok := s.authorize(w, r, RoleMatchLead, req.MatchID, "match.state", "match", req.MatchID)
	if !ok {
		return
	}
	if s.replayIdempotent(w, r, key, "match.state", raw, op.ID()) {
		return
	}

	st, err := s.st.SetMatchState(r.Context(), req.MatchID, req.State, req.CloseReason,
		req.ExpectedVersion, req.ReasonCategory, op.ID(), string(RoleMatchLead), key)
	if err != nil {
		switch {
		case errors.Is(err, store.ErrMatchNotFound):
			httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛的运营状态")
		case errors.Is(err, store.ErrStaleRevision):
			httpx.WriteError(w, r, http.StatusConflict, "stale_revision", "场次状态已被其他人更新，请重新读取")
		case errors.Is(err, store.ErrTransitionNotAllowed):
			httpx.WriteError(w, r, http.StatusConflict, "transition_not_allowed", "当前阶段不能切换到目标状态")
		case errors.Is(err, store.ErrInvalidCloseReason):
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_request", "关闭原因与来源阶段不匹配")
		default:
			s.logger.Error("切换场次状态失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "场次状态暂时不可用")
		}
		return
	}
	s.respond(w, r, key, "match.state", op.ID(), raw, http.StatusOK, st)
}

// validReasonCategory 校验理由类别，避免非法值落到数据库 CHECK 上变成 503。
func validReasonCategory(category string) bool {
	switch category {
	case "source_confirmed", "conflict", "safety", "stale", "permission":
		return true
	}
	return false
}

func validTargetState(state string) bool {
	switch state {
	case store.MatchRunning, store.MatchCollecting, store.MatchClosed:
		return true
	}
	return false
}
