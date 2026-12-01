package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// 运营面错误；HTTP 层据此映射状态码。
var (
	ErrMatchNotFound        = errors.New("match not found")
	ErrStaleRevision        = errors.New("stale revision")
	ErrTransitionNotAllowed = errors.New("transition not allowed")
	ErrInvalidCloseReason   = errors.New("invalid close reason")
)

// 场次运营状态取值。
const (
	MatchPreparing  = "preparing"
	MatchRunning    = "running"
	MatchCollecting = "collecting"
	MatchClosed     = "closed"
)

// MatchState 是场次运营阶段。
type MatchState struct {
	MatchID     string     `json:"match_id"`
	State       string     `json:"state"`
	CloseReason *string    `json:"close_reason"`
	Version     int        `json:"version"`
	UpdatedBy   string     `json:"updated_by"`
	UpdatedAt   *time.Time `json:"updated_at,omitempty"`
}

// AuditRecord 是一条最小责任线索。
type AuditRecord struct {
	Action         string
	OperatorID     string
	OperatorRole   string
	MatchID        string
	ObjectType     string
	ObjectID       string
	ObjectRevision *int
	ReasonCategory string
	ImpactScope    string
	Result         string
	OperationKey   string
}

// MatchExists 判断场次是否存在。
func (s *Store) MatchExists(ctx context.Context, matchID string) (bool, error) {
	var ok bool
	err := s.pool.QueryRow(ctx,
		`select exists(select 1 from app.matches where match_id = $1)`, matchID).Scan(&ok)
	return ok, err
}

// GetMatchState 读取场次运营状态；缺行视为 preparing（version 0）。
func (s *Store) GetMatchState(ctx context.Context, matchID string) (*MatchState, error) {
	var st MatchState
	var updatedAt time.Time
	err := s.pool.QueryRow(ctx, `
		select match_id, state, close_reason, version, updated_by, updated_at
		from app.operator_match_state where match_id = $1`, matchID).
		Scan(&st.MatchID, &st.State, &st.CloseReason, &st.Version, &st.UpdatedBy, &updatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return &MatchState{MatchID: matchID, State: MatchPreparing, Version: 0}, nil
	}
	if err != nil {
		return nil, err
	}
	st.UpdatedAt = &updatedAt
	return &st, nil
}

// SetMatchState 以预期版本切换场次运营状态，并在同一事务写审计。
func (s *Store) SetMatchState(ctx context.Context, matchID, toState, closeReason string,
	expectedVersion int, reasonCategory, operatorID, operatorRole, operationKey string) (*MatchState, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var exists bool
	if err := tx.QueryRow(ctx,
		`select exists(select 1 from app.matches where match_id = $1)`, matchID).Scan(&exists); err != nil {
		return nil, err
	}
	if !exists {
		return nil, ErrMatchNotFound
	}
	// 串行化同一场次的状态切换。
	if _, err := tx.Exec(ctx, `select 1 from app.matches where match_id = $1 for update`, matchID); err != nil {
		return nil, err
	}

	cur := MatchState{MatchID: matchID, State: MatchPreparing, Version: 0}
	var updatedAt time.Time
	err = tx.QueryRow(ctx, `
		select match_id, state, close_reason, version, updated_by, updated_at
		from app.operator_match_state where match_id = $1`, matchID).
		Scan(&cur.MatchID, &cur.State, &cur.CloseReason, &cur.Version, &cur.UpdatedBy, &updatedAt)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}
	if cur.Version != expectedVersion {
		return nil, ErrStaleRevision
	}
	if !allowedTransition(cur.State, toState) {
		return nil, ErrTransitionNotAllowed
	}

	var closePtr *string
	if toState == MatchClosed {
		want := "collected"
		if cur.State == MatchPreparing {
			want = "cancelled"
		}
		if closeReason != "" && closeReason != want {
			return nil, ErrInvalidCloseReason
		}
		closePtr = &want
	} else if closeReason != "" {
		return nil, ErrInvalidCloseReason
	}

	next := cur.Version + 1
	st := MatchState{MatchID: matchID, State: toState, CloseReason: closePtr, Version: next, UpdatedBy: operatorID}
	if _, err := tx.Exec(ctx, `
		insert into app.operator_match_state (match_id, state, close_reason, version, updated_by, updated_at)
		values ($1, $2, $3, $4, $5, now())
		on conflict (match_id) do update
		set state = excluded.state, close_reason = excluded.close_reason,
		    version = excluded.version, updated_by = excluded.updated_by, updated_at = now()`,
		matchID, toState, closePtr, next, operatorID); err != nil {
		return nil, err
	}

	rev := next
	if err := insertAudit(ctx, tx, AuditRecord{
		Action: "match.state", OperatorID: operatorID, OperatorRole: operatorRole,
		MatchID: matchID, ObjectType: "match", ObjectID: matchID, ObjectRevision: &rev,
		ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "executed",
		OperationKey: operationKey,
	}); err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return &st, nil
}

func allowedTransition(from, to string) bool {
	switch from {
	case MatchPreparing:
		return to == MatchRunning || to == MatchClosed
	case MatchRunning:
		return to == MatchCollecting
	case MatchCollecting:
		return to == MatchClosed
	default:
		return false
	}
}

// InsertAudit 写入一条最小责任线索（供其他运营动作复用）。
func (s *Store) InsertAudit(ctx context.Context, rec AuditRecord) error {
	id, err := newULID()
	if err != nil {
		return err
	}
	_, err = s.pool.Exec(ctx, auditSQL,
		id, rec.Action, rec.OperatorID, rec.OperatorRole, rec.MatchID,
		rec.ObjectType, rec.ObjectID, rec.ObjectRevision, rec.ReasonCategory,
		rec.ImpactScope, rec.Result, rec.OperationKey)
	return err
}

const auditSQL = `
	insert into app.operator_audit
	    (audit_id, action, operator_id, operator_role, match_id, object_type, object_id,
	     object_revision, reason_category, impact_scope, result, operation_key)
	values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`

func insertAudit(ctx context.Context, tx pgx.Tx, rec AuditRecord) error {
	id, err := newULID()
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, auditSQL,
		id, rec.Action, rec.OperatorID, rec.OperatorRole, rec.MatchID,
		rec.ObjectType, rec.ObjectID, rec.ObjectRevision, rec.ReasonCategory,
		rec.ImpactScope, rec.Result, rec.OperationKey)
	return err
}
