package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// 暂停目标与作用域。
const (
	SafetyVoice     = "voice"
	SafetyAction    = "action"
	SafetyProactive = "proactive"

	SafetyScopeMatch  = "match"
	SafetyScopeGlobal = "global"
)

// 安全暂停错误。
var (
	ErrPauseNotFound       = errors.New("safety pause not found")
	ErrPauseSelfConfirm    = errors.New("requester cannot confirm release")
	ErrReasonRequired      = errors.New("reason required before release")
	ErrPauseReleased       = errors.New("safety pause already released")
	ErrPauseTransition     = errors.New("safety pause transition not allowed")
	ErrInvalidSafetyTarget = errors.New("invalid safety target")
)

// SafetyPause 是一条暂停记录。
type SafetyPause struct {
	PauseID            string    `json:"pause_id"`
	Scope              string    `json:"scope"`
	MatchID            *string   `json:"match_id"`
	Target             string    `json:"target"`
	Status             string    `json:"status"`
	ReasonCategory     string    `json:"reason_category"`
	ReasonText         *string   `json:"reason_text"`
	ReasonOK           bool      `json:"reason_ok"`
	ReasonDueAt        time.Time `json:"reason_due_at"`
	StartedBy          string    `json:"started_by"`
	StartedAt          time.Time `json:"started_at"`
	ReleaseRequestedBy *string   `json:"release_requested_by"`
	ReleaseConfirmedBy *string   `json:"release_confirmed_by"`
	Version            int       `json:"version"`
}

// SafetyState 是三项开关的并集结果。
type SafetyState struct {
	Voice         bool  `json:"voice"`
	Action        bool  `json:"action"`
	Proactive     bool  `json:"proactive"`
	SafetyVersion int64 `json:"safety_version"`
}

// ValidSafetyTarget 判断目标开关是否合法。
func ValidSafetyTarget(t string) bool {
	switch t {
	case SafetyVoice, SafetyAction, SafetyProactive:
		return true
	}
	return false
}

const pauseColumns = `pause_id, scope, match_id, target, status, reason_category,
	reason_text, reason_ok, reason_due_at, started_by, started_at,
	release_requested_by, release_confirmed_by, version`

func scanPause(row pgx.Row) (*SafetyPause, error) {
	var p SafetyPause
	err := row.Scan(&p.PauseID, &p.Scope, &p.MatchID, &p.Target, &p.Status, &p.ReasonCategory,
		&p.ReasonText, &p.ReasonOK, &p.ReasonDueAt, &p.StartedBy, &p.StartedAt,
		&p.ReleaseRequestedBy, &p.ReleaseConfirmedBy, &p.Version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrPauseNotFound
	}
	if err != nil {
		return nil, err
	}
	return &p, nil
}

// GetPause 读取一条暂停记录。
func (s *Store) GetPause(ctx context.Context, pauseID string) (*SafetyPause, error) {
	return scanPause(s.pool.QueryRow(ctx,
		`select `+pauseColumns+` from app.operator_safety_pause where pause_id = $1`, pauseID))
}

// CreatePauses 为每个目标创建（或返回已有的）暂停记录。
func (s *Store) CreatePauses(ctx context.Context, scope, matchID string, targets []string,
	reasonCategory, reasonText, operatorID, operatorRole, operationKey string) ([]SafetyPause, bool, error) {
	if scope == SafetyScopeMatch && matchID == "" {
		return nil, false, ErrInvalidSafetyTarget
	}
	if scope == SafetyScopeGlobal && matchID != "" {
		return nil, false, ErrInvalidSafetyTarget
	}

	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var matchArg any
	if scope == SafetyScopeMatch {
		matchArg = matchID
	}

	now := time.Now()
	due := now.Add(30 * time.Minute)
	out := make([]SafetyPause, 0, len(targets))
	replayed := false

	for _, target := range targets {
		if !ValidSafetyTarget(target) {
			return nil, false, ErrInvalidSafetyTarget
		}
		id, err := newULID()
		if err != nil {
			return nil, false, err
		}
		var textArg any
		if reasonText != "" {
			textArg = reasonText
		}
		_, err = tx.Exec(ctx, `
			insert into app.operator_safety_pause
			    (pause_id, scope, match_id, target, status, reason_category, reason_text,
			     reason_due_at, reason_ok, started_by, operation_key)
			values ($1,$2,$3,$4,'active',$5,$6,$7,$8,$9,$10)`,
			id, scope, matchArg, target, reasonCategory, textArg, due,
			reasonText != "", operatorID, operationKey+"-"+target)
		if err != nil {
			var pgErr *pgconn.PgError
			if errors.As(err, &pgErr) && pgErr.Code == "23505" {
				existing, err := getActivePause(ctx, tx, scope, matchArg, target)
				if err != nil {
					return nil, false, err
				}
				out = append(out, *existing)
				replayed = true
				continue
			}
			return nil, false, err
		}
		if err := bumpSafetyVersion(ctx, tx, scope, matchID); err != nil {
			return nil, false, err
		}
		pauseID := id
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "safety.pause", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: auditMatchID(scope, matchID), ObjectType: "match", ObjectID: pauseID,
			ReasonCategory: reasonCategory, ImpactScope: "planned_presentation",
			Result: "executed", OperationKey: operationKey + "-" + target,
		}); err != nil {
			return nil, false, err
		}
		p, err := getPauseTx(ctx, tx, id)
		if err != nil {
			return nil, false, err
		}
		out = append(out, *p)
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, false, err
	}
	return out, replayed, nil
}

// AddReason 补录暂停理由。
func (s *Store) AddReason(ctx context.Context, pauseID, reasonCategory, reasonText,
	operatorID, operatorRole, operationKey string) (*SafetyPause, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	p, err := getPauseTxForUpdate(ctx, tx, pauseID)
	if err != nil {
		return nil, err
	}
	if p.Status == "released" {
		return nil, ErrPauseReleased
	}
	var textArg any
	if reasonText != "" {
		textArg = reasonText
	}
	if _, err := tx.Exec(ctx, `
		update app.operator_safety_pause
		set reason_category = $2, reason_text = $3, reason_ok = true,
		    version = version + 1
		where pause_id = $1`, pauseID, reasonCategory, textArg); err != nil {
		return nil, err
	}
	if err := bumpSafetyVersion(ctx, tx, p.Scope, derefMatch(p.MatchID)); err != nil {
		return nil, err
	}
	if err := insertAudit(ctx, tx, AuditRecord{
		Action: "safety.reason", OperatorID: operatorID, OperatorRole: operatorRole,
		MatchID: auditMatchID(p.Scope, derefMatch(p.MatchID)), ObjectType: "match", ObjectID: pauseID,
		ReasonCategory: reasonCategory, ImpactScope: "planned_presentation",
		Result: "executed", OperationKey: operationKey,
	}); err != nil {
		return nil, err
	}
	updated, err := getPauseTx(ctx, tx, pauseID)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return updated, nil
}

// RequestRelease 发起恢复，等待另一名复核人确认。
func (s *Store) RequestRelease(ctx context.Context, pauseID, operatorID, operatorRole,
	operationKey string) (*SafetyPause, error) {
	return s.releaseStep(ctx, pauseID, operatorID, operatorRole, operationKey, false)
}

// ConfirmRelease 由另一名复核人确认恢复。
func (s *Store) ConfirmRelease(ctx context.Context, pauseID, operatorID, operatorRole,
	operationKey string) (*SafetyPause, error) {
	return s.releaseStep(ctx, pauseID, operatorID, operatorRole, operationKey, true)
}

func (s *Store) releaseStep(ctx context.Context, pauseID, operatorID, operatorRole,
	operationKey string, confirm bool) (*SafetyPause, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	p, err := getPauseTxForUpdate(ctx, tx, pauseID)
	if err != nil {
		return nil, err
	}
	if p.Status == "released" {
		return nil, ErrPauseReleased
	}
	matchID := derefMatch(p.MatchID)

	if !confirm {
		if p.Status == "release_pending" {
			return p, nil
		}
		if _, err := tx.Exec(ctx, `
			update app.operator_safety_pause
			set status = 'release_pending', release_requested_by = $2,
			    release_requested_at = now(), version = version + 1
			where pause_id = $1`, pauseID, operatorID); err != nil {
			return nil, err
		}
		if err := bumpSafetyVersion(ctx, tx, p.Scope, matchID); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "safety.release_request", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: auditMatchID(p.Scope, matchID), ObjectType: "match", ObjectID: pauseID,
			ReasonCategory: p.ReasonCategory, ImpactScope: "planned_presentation",
			Result: "needs_review", OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	} else {
		if p.Status != "release_pending" {
			return nil, ErrPauseTransition
		}
		if p.ReleaseRequestedBy != nil && *p.ReleaseRequestedBy == operatorID {
			return nil, ErrPauseSelfConfirm
		}
		if !p.ReasonOK {
			return nil, ErrReasonRequired
		}
		if _, err := tx.Exec(ctx, `
			update app.operator_safety_pause
			set status = 'released', release_confirmed_by = $2,
			    release_confirmed_at = now(), version = version + 1
			where pause_id = $1`, pauseID, operatorID); err != nil {
			return nil, err
		}
		if err := bumpSafetyVersion(ctx, tx, p.Scope, matchID); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "safety.release_confirm", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: auditMatchID(p.Scope, matchID), ObjectType: "match", ObjectID: pauseID,
			ReasonCategory: p.ReasonCategory, ImpactScope: "planned_presentation",
			Result: "executed", OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	}

	updated, err := getPauseTx(ctx, tx, pauseID)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return updated, nil
}

// EffectiveSafety 返回某场次的有效暂停（场次 ∪ 全局）。
func (s *Store) EffectiveSafety(ctx context.Context, matchID string) (*SafetyState, error) {
	st := &SafetyState{}
	rows, err := s.pool.Query(ctx, `
		select target from app.operator_safety_pause
		where status <> 'released'
		  and (scope = 'global' or (scope = 'match' and match_id = $1))`, matchID)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var target string
		if err := rows.Scan(&target); err != nil {
			rows.Close()
			return nil, err
		}
		switch target {
		case SafetyVoice:
			st.Voice = true
		case SafetyAction:
			st.Action = true
		case SafetyProactive:
			st.Proactive = true
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if err := s.pool.QueryRow(ctx, `
		select coalesce(sum(version), 0) from app.operator_safety_version
		where scope = 'global' or (scope = 'match' and match_id = $1)`, matchID).
		Scan(&st.SafetyVersion); err != nil {
		return nil, err
	}
	return st, nil
}

// ListPauses 按作用域列出暂停记录。
func (s *Store) ListPauses(ctx context.Context, scope, matchID string) ([]SafetyPause, error) {
	var rows pgx.Rows
	var err error
	if scope == SafetyScopeGlobal {
		rows, err = s.pool.Query(ctx, `select `+pauseColumns+` from app.operator_safety_pause
			where scope = 'global' order by started_at desc limit 200`)
	} else {
		rows, err = s.pool.Query(ctx, `select `+pauseColumns+` from app.operator_safety_pause
			where scope = 'match' and match_id = $1 order by started_at desc limit 200`, matchID)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]SafetyPause, 0, 8)
	for rows.Next() {
		p, err := scanPause(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *p)
	}
	return out, rows.Err()
}

func getActivePause(ctx context.Context, tx pgx.Tx, scope string, matchArg any, target string) (*SafetyPause, error) {
	return scanPause(tx.QueryRow(ctx, `
		select `+pauseColumns+` from app.operator_safety_pause
		where scope = $1 and coalesce(match_id, '') = coalesce($2, '') and target = $3
		  and status <> 'released'
		order by started_at desc limit 1`, scope, matchArg, target))
}

func getPauseTx(ctx context.Context, tx pgx.Tx, pauseID string) (*SafetyPause, error) {
	return scanPause(tx.QueryRow(ctx,
		`select `+pauseColumns+` from app.operator_safety_pause where pause_id = $1`, pauseID))
}

func getPauseTxForUpdate(ctx context.Context, tx pgx.Tx, pauseID string) (*SafetyPause, error) {
	return scanPause(tx.QueryRow(ctx,
		`select `+pauseColumns+` from app.operator_safety_pause where pause_id = $1 for update`, pauseID))
}

func bumpSafetyVersion(ctx context.Context, tx pgx.Tx, scope, matchID string) error {
	key := ""
	if scope == SafetyScopeMatch {
		key = matchID
	}
	_, err := tx.Exec(ctx, `
		insert into app.operator_safety_version (scope, match_id, version)
		values ($1, $2, 1)
		on conflict (scope, match_id) do update
		set version = app.operator_safety_version.version + 1`, scope, key)
	return err
}

func auditMatchID(scope, matchID string) string {
	if scope == SafetyScopeGlobal {
		return ""
	}
	return matchID
}

func derefMatch(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}
