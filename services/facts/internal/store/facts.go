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

// 事实操作错误。
var (
	ErrFactNotFound     = errors.New("fact entry not found")
	ErrFactNotConfirmed = errors.New("target entry is not a confirmed fact")
	ErrAlreadyRetracted = errors.New("fact already retracted")
	ErrAlreadyCorrected = errors.New("fact already corrected")
	ErrInvalidPayload   = errors.New("payload invalid for slot")
)

// FactEntry 是被更正/撤回的确认条目。
type FactEntry struct {
	EntryID string
	MatchID string
	Slot    ledger.Slot
}

// FactChange 是一次更正或撤回的结果。
type FactChange struct {
	EntryID         string `json:"entry_id"`
	Slot            string `json:"slot"`
	SnapshotVersion int    `json:"snapshot_version"`
	Completeness    string `json:"completeness"`
}

// GetFactEntry 读取确认条目；不存在或不是确认条目时返回错误。
func (s *Store) GetFactEntry(ctx context.Context, entryID string) (*FactEntry, error) {
	var fe FactEntry
	var typ string
	err := s.pool.QueryRow(ctx, `
		select entry_id, match_id, slot, entry_type from app.fact_ledger_entries
		where entry_id = $1`, entryID).Scan(&fe.EntryID, &fe.MatchID, &fe.Slot, &typ)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrFactNotFound
	}
	if err != nil {
		return nil, err
	}
	if typ != string(ledger.TypeConfirmed) {
		return nil, ErrFactNotConfirmed
	}
	return &fe, nil
}

// CorrectFact 追加 corrected 条目并投影。
func (s *Store) CorrectFact(ctx context.Context, fe *FactEntry, payload json.RawMessage,
	expectedSnapshotVersion int, reasonCategory, operatorID, operatorRole, operationKey string) (*FactChange, error) {
	if err := ledger.ValidatePayload(fe.Slot, payload); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidPayload, err)
	}
	return s.appendRevision(ctx, fe, ledger.TypeCorrected, payload, expectedSnapshotVersion,
		reasonCategory, operatorID, operatorRole, operationKey)
}

// RetractFact 追加 retracted 条目并投影。
func (s *Store) RetractFact(ctx context.Context, fe *FactEntry, expectedSnapshotVersion int,
	reasonCategory, operatorID, operatorRole, operationKey string) (*FactChange, error) {
	return s.appendRevision(ctx, fe, ledger.TypeRetracted, json.RawMessage(`{}`),
		expectedSnapshotVersion, reasonCategory, operatorID, operatorRole, operationKey)
}

func (s *Store) appendRevision(ctx context.Context, fe *FactEntry, typ ledger.EntryType,
	payload json.RawMessage, expectedSnapshotVersion int, reasonCategory, operatorID, operatorRole,
	operationKey string) (*FactChange, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	// 串行化同场次的追加与投影。
	if _, err := tx.Exec(ctx, `select 1 from app.matches where match_id = $1 for update`, fe.MatchID); err != nil {
		return nil, err
	}

	var matchID string
	var slot ledger.Slot
	var entryType string
	err = tx.QueryRow(ctx, `
		select match_id, slot, entry_type from app.fact_ledger_entries
		where entry_id = $1`, fe.EntryID).Scan(&matchID, &slot, &entryType)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrFactNotFound
	}
	if err != nil {
		return nil, err
	}
	if entryType != string(ledger.TypeConfirmed) {
		return nil, ErrFactNotConfirmed
	}

	var retracted, corrected bool
	if err := tx.QueryRow(ctx, `
		select
		  exists(select 1 from app.fact_ledger_entries where related_entry_id = $1 and entry_type = 'retracted'),
		  exists(select 1 from app.fact_ledger_entries where related_entry_id = $1 and entry_type = 'corrected')`,
		fe.EntryID).Scan(&retracted, &corrected); err != nil {
		return nil, err
	}
	if retracted {
		return nil, ErrAlreadyRetracted
	}
	if typ == ledger.TypeCorrected && corrected {
		return nil, ErrAlreadyCorrected
	}

	var current int
	if err := tx.QueryRow(ctx, `
		select coalesce(max(version), 0) from app.match_snapshots where match_id = $1`,
		matchID).Scan(&current); err != nil {
		return nil, err
	}
	if current != expectedSnapshotVersion {
		return nil, ErrSnapshotStale
	}

	pos, err := nextPosition(ctx, tx, matchID)
	if err != nil {
		return nil, err
	}
	id, err := newULID()
	if err != nil {
		return nil, err
	}
	related := fe.EntryID
	if err := insertEntryWithID(ctx, tx, id, matchID, pos, typ, slot, payload,
		"", "", operationKey+"-"+string(typ), &related, operatorID, nil); err != nil {
		return nil, err
	}
	snap, err := s.projectAndWrite(ctx, tx, matchID)
	if err != nil {
		return nil, err
	}

	rev := int(snap.LedgerPos)
	action := "fact.correct"
	if typ == ledger.TypeRetracted {
		action = "fact.retract"
	}
	if err := insertAudit(ctx, tx, AuditRecord{
		Action: action, OperatorID: operatorID, OperatorRole: operatorRole,
		MatchID: matchID, ObjectType: "fact", ObjectID: fe.EntryID, ObjectRevision: &rev,
		ReasonCategory: reasonCategory, ImpactScope: "facts", Result: "executed",
		OperationKey: operationKey,
	}); err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return &FactChange{
		EntryID: id, Slot: string(slot), SnapshotVersion: snap.Version, Completeness: snap.Completeness,
	}, nil
}

// AuditItem 是查询返回的最小责任线索。
type AuditItem struct {
	AuditID        string    `json:"audit_id"`
	Action         string    `json:"action"`
	OperatorID     string    `json:"operator_id"`
	OperatorRole   string    `json:"operator_role"`
	MatchID        string    `json:"match_id"`
	ObjectType     string    `json:"object_type"`
	ObjectID       string    `json:"object_id"`
	ObjectRevision *int      `json:"object_revision"`
	ReasonCategory string    `json:"reason_category"`
	ImpactScope    string    `json:"impact_scope"`
	Result         string    `json:"result"`
	OperationKey   string    `json:"operation_key"`
	CreatedAt      time.Time `json:"created_at"`
}

// ListAudit 按场次、对象与时间窗查询审计。
func (s *Store) ListAudit(ctx context.Context, matchID, objectID string,
	from, to *time.Time, limit int) ([]AuditItem, error) {
	if limit <= 0 || limit > 500 {
		limit = 100
	}
	rows, err := s.pool.Query(ctx, `
		select audit_id, action, operator_id, operator_role, match_id, object_type, object_id,
		       object_revision, reason_category, impact_scope, result, operation_key, created_at
		from app.operator_audit
		where match_id = $1
		  and ($2 = '' or object_id = $2)
		  and ($3::timestamptz is null or created_at >= $3)
		  and ($4::timestamptz is null or created_at <= $4)
		order by created_at desc
		limit $5`, matchID, objectID, from, to, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]AuditItem, 0, limit)
	for rows.Next() {
		var it AuditItem
		if err := rows.Scan(&it.AuditID, &it.Action, &it.OperatorID, &it.OperatorRole, &it.MatchID,
			&it.ObjectType, &it.ObjectID, &it.ObjectRevision, &it.ReasonCategory, &it.ImpactScope,
			&it.Result, &it.OperationKey, &it.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, it)
	}
	return out, rows.Err()
}
