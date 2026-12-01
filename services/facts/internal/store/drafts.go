package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/facts/internal/ledger"
)

// 草稿与复核错误。
var (
	ErrDraftNotFound     = errors.New("draft not found")
	ErrDraftRevision     = errors.New("draft revision mismatch")
	ErrDraftTransition   = errors.New("draft transition not allowed")
	ErrCandidateInvalid  = errors.New("candidate entry invalid")
	ErrCandidateSlot     = errors.New("candidate slot not publishable")
	ErrConflictOpen      = errors.New("conflict cluster open")
	ErrSourceUnavailable = errors.New("candidate source unavailable")
	ErrMatchNotRunning   = errors.New("match not running")
	ErrSelfReview        = errors.New("reviewer is draft creator")
	ErrSnapshotStale     = errors.New("snapshot version stale")
)

// Draft 是运营整理对象。
type Draft struct {
	DraftID          string    `json:"draft_id"`
	MatchID          string    `json:"match_id"`
	CandidateEntryID string    `json:"candidate_entry_id"`
	Kind             string    `json:"kind"`
	MatchTime        *string   `json:"match_time"`
	SourceClass      string    `json:"source_class"`
	Status           string    `json:"status"`
	BasedOnVersion   *int      `json:"based_on_snapshot_version"`
	ReasonSummary    string    `json:"reason_summary"`
	CreatedBy        string    `json:"created_by"`
	CreatedRole      string    `json:"created_role"`
	Revision         int       `json:"revision"`
	CreatedAt        time.Time `json:"created_at"`
	UpdatedAt        time.Time `json:"updated_at"`
}

// DecisionOutcome 是一次复核的结果。
type DecisionOutcome struct {
	Draft           Draft  `json:"draft"`
	FactEntryID     string `json:"fact_entry_id,omitempty"`
	SnapshotVersion int    `json:"snapshot_version,omitempty"`
	Replayed        bool   `json:"replayed"`
}

// GetDraft 读取草稿。
func (s *Store) GetDraft(ctx context.Context, draftID string) (*Draft, error) {
	return getDraft(ctx, s.pool, draftID, false)
}

type rowQuerier interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func getDraft(ctx context.Context, q rowQuerier, draftID string, forUpdate bool) (*Draft, error) {
	sql := `select draft_id, match_id, candidate_entry_id, kind, match_time, source_class,
	        status, based_on_snapshot_version, reason_summary, created_by, created_role,
	        revision, created_at, updated_at
	from app.operator_drafts where draft_id = $1`
	if forUpdate {
		sql += ` for update`
	}
	var d Draft
	err := q.QueryRow(ctx, sql, draftID).Scan(&d.DraftID, &d.MatchID, &d.CandidateEntryID,
		&d.Kind, &d.MatchTime, &d.SourceClass, &d.Status, &d.BasedOnVersion,
		&d.ReasonSummary, &d.CreatedBy, &d.CreatedRole, &d.Revision, &d.CreatedAt, &d.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrDraftNotFound
	}
	if err != nil {
		return nil, err
	}
	return &d, nil
}

// CreateDraft 由候选条目创建草稿；同一 (match, client_draft_id) 重复创建返回原草稿。
func (s *Store) CreateDraft(ctx context.Context, matchID, candidateEntryID, clientDraftID,
	reasonSummary string, matchTime *string, operatorID, operatorRole, operationKey string) (*Draft, bool, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var slot ledger.Slot
	var sourceID *string
	err = tx.QueryRow(ctx, `
		select slot, source_id from app.fact_ledger_entries
		where entry_id = $1 and entry_type = 'candidate' and match_id = $2`,
		candidateEntryID, matchID).Scan(&slot, &sourceID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, ErrCandidateInvalid
	}
	if err != nil {
		return nil, false, err
	}
	kind, ok := kindForSlot(slot)
	if !ok {
		return nil, false, fmt.Errorf("%w: 槽位 %s 本轮不可发布", ErrCandidateSlot, slot)
	}
	if sourceID == nil || *sourceID == "" {
		return nil, false, fmt.Errorf("%w: 候选没有登记来源", ErrCandidateInvalid)
	}
	var tier string
	if err := tx.QueryRow(ctx,
		`select tier from app.fact_sources where source_id = $1`, *sourceID).Scan(&tier); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, false, fmt.Errorf("%w: 来源未登记", ErrCandidateInvalid)
		}
		return nil, false, err
	}

	var snapVersion int
	if err := tx.QueryRow(ctx,
		`select coalesce(max(version), 0) from app.match_snapshots where match_id = $1`,
		matchID).Scan(&snapVersion); err != nil {
		return nil, false, err
	}

	draftID, err := newULID()
	if err != nil {
		return nil, false, err
	}
	tag, err := tx.Exec(ctx, `
		insert into app.operator_drafts
		    (draft_id, match_id, candidate_entry_id, kind, match_time, source_class, status,
		     based_on_snapshot_version, reason_summary, created_by, created_role, revision,
		     client_draft_id, operation_key)
		values ($1,$2,$3,$4,$5,$6,'draft',$7,$8,$9,$10,1,$11,$12)
		on conflict (match_id, client_draft_id) do nothing`,
		draftID, matchID, candidateEntryID, kind, matchTime, tier, snapVersion,
		reasonSummary, operatorID, operatorRole, clientDraftID, operationKey)
	if err != nil {
		return nil, false, err
	}

	if tag.RowsAffected() == 0 {
		var existingID string
		if err := tx.QueryRow(ctx, `
			select draft_id from app.operator_drafts
			where match_id = $1 and client_draft_id = $2`, matchID, clientDraftID).Scan(&existingID); err != nil {
			return nil, false, err
		}
		d, err := getDraft(ctx, tx, existingID, false)
		if err != nil {
			return nil, false, err
		}
		if err := tx.Commit(ctx); err != nil {
			return nil, false, err
		}
		return d, true, nil
	}

	rev := 1
	if err := insertAudit(ctx, tx, AuditRecord{
		Action: "draft.create", OperatorID: operatorID, OperatorRole: operatorRole,
		MatchID: matchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
		ReasonCategory: "source_confirmed", ImpactScope: "facts", Result: "executed",
		OperationKey: operationKey,
	}); err != nil {
		return nil, false, err
	}

	d, err := getDraft(ctx, tx, draftID, false)
	if err != nil {
		return nil, false, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, false, err
	}
	return d, false, nil
}

// SubmitDraft 把草稿提交复核。
func (s *Store) SubmitDraft(ctx context.Context, draftID string, expectedRevision int,
	reasonCategory, operatorID, operatorRole, operationKey string) (*Draft, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	d, err := getDraft(ctx, tx, draftID, true)
	if err != nil {
		return nil, err
	}
	if d.Revision != expectedRevision {
		return nil, ErrDraftRevision
	}
	if d.Status != "draft" && d.Status != "waiting" {
		return nil, ErrDraftTransition
	}

	rev := d.Revision + 1
	if _, err := tx.Exec(ctx, `
		update app.operator_drafts
		set status = 'awaiting_review', revision = $2, updated_at = now()
		where draft_id = $1`, draftID, rev); err != nil {
		return nil, err
	}
	if err := insertAudit(ctx, tx, AuditRecord{
		Action: "draft.submit", OperatorID: operatorID, OperatorRole: operatorRole,
		MatchID: d.MatchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
		ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "executed",
		OperationKey: operationKey,
	}); err != nil {
		return nil, err
	}
	d, err = getDraft(ctx, tx, draftID, false)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return d, nil
}

// DecideDraft 执行发布、等待、退回或拒绝。
func (s *Store) DecideDraft(ctx context.Context, draftID, action string, expectedRevision, expectedSnapshotVersion int,
	reasonCategory string, operatorID, operatorRole, operationKey string) (*DecisionOutcome, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	d, err := getDraft(ctx, tx, draftID, true)
	if err != nil {
		return nil, err
	}
	if d.Revision != expectedRevision {
		return nil, ErrDraftRevision
	}
	if d.Status != "awaiting_review" {
		return nil, ErrDraftTransition
	}

	// 串行化同场次的账本位置。
	if _, err := tx.Exec(ctx, `select 1 from app.matches where match_id = $1 for update`, d.MatchID); err != nil {
		return nil, err
	}

	rev := d.Revision + 1
	out := &DecisionOutcome{}

	switch action {
	case "publish":
		if d.CreatedBy == operatorID {
			return nil, ErrSelfReview
		}
		if err := checkGate(ctx, tx, d, expectedSnapshotVersion); err != nil {
			return nil, err
		}
		factID, snapVersion, err := s.publishDraft(ctx, tx, d, operatorID, operationKey)
		if err != nil {
			return nil, err
		}
		out.FactEntryID = factID
		out.SnapshotVersion = snapVersion
		if _, err := tx.Exec(ctx, `
			update app.operator_drafts set status = 'published', revision = $2, updated_at = now()
			where draft_id = $1`, draftID, rev); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "review.publish", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: d.MatchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
			ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "executed",
			OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	case "wait":
		if _, err := tx.Exec(ctx, `
			update app.operator_drafts set status = 'waiting', revision = $2, updated_at = now()
			where draft_id = $1`, draftID, rev); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "review.wait", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: d.MatchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
			ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "needs_review",
			OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	case "return":
		if _, err := tx.Exec(ctx, `
			update app.operator_drafts set status = 'draft', revision = $2, updated_at = now()
			where draft_id = $1`, draftID, rev); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "review.return", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: d.MatchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
			ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "needs_review",
			OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	case "reject":
		if _, err := tx.Exec(ctx, `
			update app.operator_drafts set status = 'abandoned', revision = $2, updated_at = now()
			where draft_id = $1`, draftID, rev); err != nil {
			return nil, err
		}
		if err := insertAudit(ctx, tx, AuditRecord{
			Action: "review.reject", OperatorID: operatorID, OperatorRole: operatorRole,
			MatchID: d.MatchID, ObjectType: "draft", ObjectID: draftID, ObjectRevision: &rev,
			ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "rejected",
			OperationKey: operationKey,
		}); err != nil {
			return nil, err
		}
	default:
		return nil, ErrDraftTransition
	}

	d, err = getDraft(ctx, tx, draftID, false)
	if err != nil {
		return nil, err
	}
	out.Draft = *d
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return out, nil
}

// checkGate 执行 54 号 §6.3 的五条发布门槛。
func checkGate(ctx context.Context, tx pgx.Tx, d *Draft, expectedSnapshotVersion int) error {
	var state string
	err := tx.QueryRow(ctx, `
		select state from app.operator_match_state where match_id = $1`, d.MatchID).Scan(&state)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrMatchNotRunning
	}
	if err != nil {
		return err
	}
	if state != MatchRunning {
		return ErrMatchNotRunning
	}

	var sourceState string
	var synthetic bool
	if err := tx.QueryRow(ctx, `
		select s.state, s.synthetic
		from app.fact_ledger_entries e
		join app.fact_sources s on s.source_id = e.source_id
		where e.entry_id = $1`, d.CandidateEntryID).Scan(&sourceState, &synthetic); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrSourceUnavailable
		}
		return err
	}
	if sourceState != "active" || !synthetic {
		return ErrSourceUnavailable
	}

	var slot ledger.Slot
	if err := tx.QueryRow(ctx,
		`select slot from app.fact_ledger_entries where entry_id = $1`, d.CandidateEntryID).Scan(&slot); err != nil {
		return err
	}
	open, err := openClusterFor(ctx, tx, d.MatchID, slot)
	if err != nil {
		return err
	}
	if open != "" {
		return ErrConflictOpen
	}

	var current int
	if err := tx.QueryRow(ctx,
		`select coalesce(max(version), 0) from app.match_snapshots where match_id = $1`,
		d.MatchID).Scan(&current); err != nil {
		return err
	}
	if current != expectedSnapshotVersion {
		return ErrSnapshotStale
	}
	return nil
}

// publishDraft 追加确认条目并投影快照。
func (s *Store) publishDraft(ctx context.Context, tx pgx.Tx, d *Draft, operatorID, operationKey string) (string, int, error) {
	var slot ledger.Slot
	var payload []byte
	var sourceID, sourceVersion *string
	if err := tx.QueryRow(ctx, `
		select slot, payload, source_id, source_version from app.fact_ledger_entries
		where entry_id = $1`, d.CandidateEntryID).Scan(&slot, &payload, &sourceID, &sourceVersion); err != nil {
		return "", 0, err
	}
	pos, err := nextPosition(ctx, tx, d.MatchID)
	if err != nil {
		return "", 0, err
	}
	confirmID, err := newULID()
	if err != nil {
		return "", 0, err
	}
	related := d.CandidateEntryID
	if err := insertEntryWithID(ctx, tx, confirmID, d.MatchID, pos, ledger.TypeConfirmed, slot,
		json.RawMessage(payload), derefOrEmpty(sourceID), derefOrEmpty(sourceVersion),
		operationKey+"-confirm", &related, operatorID, nil); err != nil {
		return "", 0, err
	}
	snap, err := s.projectAndWrite(ctx, tx, d.MatchID)
	if err != nil {
		return "", 0, err
	}
	return confirmID, snap.Version, nil
}

func kindForSlot(slot ledger.Slot) (string, bool) {
	switch slot {
	case ledger.SlotGoalEvent:
		return "goal", true
	case ledger.SlotMatchStage:
		return "stage", true
	case ledger.SlotMatchEnd:
		return "end", true
	default:
		return "", false
	}
}
