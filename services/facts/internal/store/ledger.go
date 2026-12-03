package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/facts/internal/ledger"
)

// CandidateFile 是一次候选输入。
type CandidateFile struct {
	SourceID      string               `json:"source_id"`
	SourceVersion string               `json:"source_version"`
	Operations    []CandidateOperation `json:"operations"`
}

// CandidateOperation 是一条候选动作。
//
// Action 为空或 upsert 时走候选/确认流程；correct / retract 追加更正或撤回条目，
// 通过 TargetEventKey（进球）或最近的有效确认定位被作用条目。
type CandidateOperation struct {
	OperationID     string          `json:"operation_id"`
	MatchExternalID string          `json:"match_external_id"`
	Slot            ledger.Slot     `json:"slot"`
	Action          string          `json:"action,omitempty"`
	TargetEventKey  string          `json:"target_event_key,omitempty"`
	Payload         json.RawMessage `json:"payload"`
}

// LedgerResult 是一次候选应用结果。
type LedgerResult struct {
	Confirmed int `json:"confirmed"`
	Conflicts int `json:"conflicts"`
	Rejected  int `json:"rejected"`
	Corrected int `json:"corrected"`
	Retracted int `json:"retracted"`
	Unchanged int `json:"unchanged"`
	Pending   int `json:"pending"`
}

// ApplyCandidates 校验并追加候选；无冲突自动确认，互斥建冲突簇。
// operatorMode 为 true 时只记录候选，不自动确认（54 号运营模式）。
func (s *Store) ApplyCandidates(ctx context.Context, fx *CandidateFile, dryRun, operatorMode bool) (*LedgerResult, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var tier, state string
	if err := tx.QueryRow(ctx,
		`select tier, state from app.fact_sources where source_id = $1`, fx.SourceID).
		Scan(&tier, &state); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrSourceNotFound
		}
		return nil, err
	}
	if state != "active" {
		return nil, ErrSourceNotActive
	}
	if tier != "S3" {
		return nil, fmt.Errorf("候选来源必须是 S3，当前 %s", tier)
	}

	res := &LedgerResult{}
	for _, op := range fx.Operations {
		exists, err := operationExists(ctx, tx, op.OperationID)
		if err != nil {
			return nil, err
		}
		if exists {
			res.Unchanged++
			continue
		}

		matchID, err := resolveMatchByExternal(ctx, tx, op.MatchExternalID)
		if err != nil {
			return nil, err
		}
		// 串行化同一场次的 position
		if _, err := tx.Exec(ctx, `select 1 from app.matches where match_id = $1 for update`, matchID); err != nil {
			return nil, err
		}
		pos, err := nextPosition(ctx, tx, matchID)
		if err != nil {
			return nil, err
		}

		payload := op.Payload
		if len(payload) == 0 {
			payload = json.RawMessage(`{}`)
		}

		// 更正/撤回不改写旧条目，只追加一条指向原确认的新条目。
		switch strings.ToLower(strings.TrimSpace(op.Action)) {
		case "", "upsert":
			// 走候选/确认流程
		case "correct", "retract":
			handled, err := s.applyRevision(ctx, tx, matchID, pos, &op, fx, payload)
			if err != nil {
				return nil, err
			}
			switch handled {
			case "correct":
				res.Corrected++
			case "retract":
				res.Retracted++
			default:
				res.Rejected++
			}
			continue
		default:
			if err := insertEntry(ctx, tx, matchID, pos, ledger.TypeRejected, op.Slot, payload,
				fx.SourceID, fx.SourceVersion, op.OperationID, nil, "system",
				"未知候选动作: "+op.Action); err != nil {
				return nil, err
			}
			res.Rejected++
			continue
		}

		if err := ledger.ValidatePayload(op.Slot, payload); err != nil {
			if err := insertEntry(ctx, tx, matchID, pos, ledger.TypeRejected, op.Slot, payload,
				fx.SourceID, fx.SourceVersion, op.OperationID, nil, "system", err.Error()); err != nil {
				return nil, err
			}
			res.Rejected++
			continue
		}

		// 可累加事件按 event_key 判身份：同键同内容是重复投递，同键不同内容才冲突；
		// 状态槽位（阶段、终场）保持「载荷不同即互斥」。
		conflictWith := ""
		if ledger.IsAdditiveSlot(op.Slot) {
			existingID, same, err := findExistingAdditive(ctx, tx, matchID, op.Slot, payload)
			if err != nil {
				return nil, err
			}
			if same {
				res.Unchanged++
				continue
			}
			conflictWith = existingID
		} else {
			conflictWith, err = findConflict(ctx, tx, matchID, op.Slot, payload)
			if err != nil {
				return nil, err
			}
		}

		candID, err := newULID()
		if err != nil {
			return nil, err
		}
		if err := insertEntryWithID(ctx, tx, candID, matchID, pos, ledger.TypeCandidate, op.Slot, payload,
			fx.SourceID, fx.SourceVersion, op.OperationID, nil, "system", nil); err != nil {
			return nil, err
		}

		if conflictWith != "" {
			clusterID, err := openClusterFor(ctx, tx, matchID, op.Slot)
			if err != nil {
				return nil, err
			}
			if clusterID == "" {
				clusterID, err = createCluster(ctx, tx, matchID, op.Slot, candID, conflictWith)
				if err != nil {
					return nil, err
				}
			} else if err := addMember(ctx, tx, clusterID, candID, "candidate"); err != nil {
				return nil, err
			}
			if _, err := s.projectAndWrite(ctx, tx, matchID); err != nil {
				return nil, err
			}
			res.Conflicts++
			continue
		}

		if operatorMode {
			// 运营模式：候选只等待草稿与复核，不自动确认。
			res.Pending++
			continue
		}

		confID, err := newULID()
		if err != nil {
			return nil, err
		}
		if err := insertEntryWithID(ctx, tx, confID, matchID, pos+1, ledger.TypeConfirmed, op.Slot, payload,
			fx.SourceID, fx.SourceVersion, op.OperationID+"-confirm", &candID, "system", nil); err != nil {
			return nil, err
		}
		if _, err := s.projectAndWrite(ctx, tx, matchID); err != nil {
			return nil, err
		}
		res.Confirmed++
	}

	if dryRun {
		return res, nil
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return res, nil
}

// applyRevision 追加一条 corrected 或 retracted 条目，返回实际结果类别。
func (s *Store) applyRevision(ctx context.Context, tx pgx.Tx, matchID string, pos int64,
	op *CandidateOperation, fx *CandidateFile, payload json.RawMessage) (string, error) {
	action := strings.ToLower(strings.TrimSpace(op.Action))

	if action == "correct" {
		if err := ledger.ValidatePayload(op.Slot, payload); err != nil {
			if err := insertEntry(ctx, tx, matchID, pos, ledger.TypeRejected, op.Slot, payload,
				fx.SourceID, fx.SourceVersion, op.OperationID, nil, "system", err.Error()); err != nil {
				return "", err
			}
			return "rejected", nil
		}
	}

	targetID, err := findActiveConfirmed(ctx, tx, matchID, op.Slot, op.TargetEventKey)
	if err != nil {
		return "", err
	}
	if targetID == "" {
		if err := insertEntry(ctx, tx, matchID, pos, ledger.TypeRejected, op.Slot, payload,
			fx.SourceID, fx.SourceVersion, op.OperationID, nil, "system",
			"找不到可作用的有效确认"); err != nil {
			return "", err
		}
		return "rejected", nil
	}

	typ := ledger.TypeCorrected
	if action == "retract" {
		typ = ledger.TypeRetracted
	}
	id, err := newULID()
	if err != nil {
		return "", err
	}
	if err := insertEntryWithID(ctx, tx, id, matchID, pos, typ, op.Slot, payload,
		fx.SourceID, fx.SourceVersion, op.OperationID, &targetID, "system", nil); err != nil {
		return "", err
	}
	if _, err := s.projectAndWrite(ctx, tx, matchID); err != nil {
		return "", err
	}
	return action, nil
}

// findActiveConfirmed 定位可被更正/撤回的有效确认；没有则返回空串。
func findActiveConfirmed(ctx context.Context, tx pgx.Tx, matchID string, slot ledger.Slot, eventKey string) (string, error) {
	const noRetracted = ` and not exists (
		select 1 from app.fact_ledger_entries r
		where r.entry_type = 'retracted' and r.related_entry_id = e.entry_id)`

	var id string
	var err error
	if slot == ledger.SlotGoalEvent {
		if strings.TrimSpace(eventKey) == "" {
			return "", nil
		}
		err = tx.QueryRow(ctx, `
			select e.entry_id from app.fact_ledger_entries e
			where e.match_id = $1 and e.slot = $2 and e.entry_type = 'confirmed'
			  and e.payload->>'event_key' = $3`+noRetracted+`
			order by e.position desc limit 1`, matchID, slot, eventKey).Scan(&id)
	} else {
		err = tx.QueryRow(ctx, `
			select e.entry_id from app.fact_ledger_entries e
			where e.match_id = $1 and e.slot = $2 and e.entry_type = 'confirmed'`+noRetracted+`
			order by e.position desc limit 1`, matchID, slot).Scan(&id)
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return id, err
}

func operationExists(ctx context.Context, tx pgx.Tx, operationID string) (bool, error) {
	var exists bool
	err := tx.QueryRow(ctx,
		`select exists(select 1 from app.fact_ledger_entries where operation_id = $1)`,
		operationID).Scan(&exists)
	return exists, err
}

func resolveMatchByExternal(ctx context.Context, q querier, externalID string) (string, error) {
	var internalID string
	err := q.QueryRow(ctx, `
		select internal_id from app.fact_source_refs
		where entity_type = 'match' and external_id = $1 and valid_to is null
		order by valid_from desc limit 1`, externalID).Scan(&internalID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", fmt.Errorf("未知场次映射: %s", externalID)
	}
	return internalID, err
}

func nextPosition(ctx context.Context, tx pgx.Tx, matchID string) (int64, error) {
	var pos int64
	err := tx.QueryRow(ctx, `
		select coalesce(max(position), 0) + 1 from app.fact_ledger_entries where match_id = $1`,
		matchID).Scan(&pos)
	return pos, err
}

func insertEntry(ctx context.Context, tx pgx.Tx, matchID string, pos int64, typ ledger.EntryType,
	slot ledger.Slot, payload json.RawMessage, sourceID, sourceVersion, operationID string,
	related *string, actor, reason string) error {
	id, err := newULID()
	if err != nil {
		return err
	}
	return insertEntryWithID(ctx, tx, id, matchID, pos, typ, slot, payload,
		sourceID, sourceVersion, operationID, related, actor, &reason)
}

func insertEntryWithID(ctx context.Context, tx pgx.Tx, id, matchID string, pos int64,
	typ ledger.EntryType, slot ledger.Slot, payload json.RawMessage,
	sourceID, sourceVersion, operationID string, related *string, actor string, reason *string) error {
	_, err := tx.Exec(ctx, `
		insert into app.fact_ledger_entries
		    (entry_id, match_id, position, entry_type, slot, payload,
		     source_id, source_version, operation_id, related_entry_id, actor, reason)
		values ($1,$2,$3,$4,$5,$6,nullif($7,''),nullif($8,''),$9,$10,$11,$12)`,
		id, matchID, pos, typ, slot, string(payload), sourceID, sourceVersion,
		operationID, related, actor, reason)
	return err
}

// findConflict 返回互斥的有效确认条目 ID；无冲突返回空串。
func findConflict(ctx context.Context, tx pgx.Tx, matchID string, slot ledger.Slot, payload json.RawMessage) (string, error) {
	rows, err := tx.Query(ctx, `
		select entry_id, payload from app.fact_ledger_entries
		where match_id = $1 and slot = $2 and entry_type = 'confirmed'
		order by position desc`, matchID, slot)
	if err != nil {
		return "", err
	}
	defer rows.Close()

	if slot == ledger.SlotGoalEvent {
		var newGoal ledger.GoalPayload
		_ = json.Unmarshal(payload, &newGoal)
		for rows.Next() {
			var id string
			var raw []byte
			if err := rows.Scan(&id, &raw); err != nil {
				return "", err
			}
			var old ledger.GoalPayload
			if json.Unmarshal(raw, &old) == nil && old.EventKey == newGoal.EventKey && old.Team != newGoal.Team {
				return id, nil
			}
		}
		return "", rows.Err()
	}

	var firstID string
	var firstPayload []byte
	if rows.Next() {
		if err := rows.Scan(&firstID, &firstPayload); err != nil {
			return "", err
		}
	}
	if err := rows.Err(); err != nil {
		return "", err
	}
	if firstID != "" && string(firstPayload) != string(payload) {
		return firstID, nil
	}
	return "", nil
}

// findExistingAdditive 按 event_key 查找同槽位的有效确认。
// 返回 (existingID, sameContent, err)；sameContent 为 true 表示重复投递。
// 已撤回的条目（及其更正）不参与判重，允许重新确认。
func findExistingAdditive(ctx context.Context, q querier, matchID string, slot ledger.Slot, payload json.RawMessage) (string, bool, error) {
	var probe struct {
		EventKey string `json:"event_key"`
	}
	if err := json.Unmarshal(payload, &probe); err != nil || probe.EventKey == "" {
		return "", false, nil
	}

	rows, err := q.Query(ctx, `
		select e.entry_id, e.payload
		from app.fact_ledger_entries e
		where e.match_id = $1 and e.slot = $2
		  and e.entry_type in ('confirmed', 'corrected')
		  and e.payload->>'event_key' = $3
		  and not exists (
			select 1 from app.fact_ledger_entries r
			where r.entry_type = 'retracted'
			  and (r.related_entry_id = e.entry_id
			       or r.related_entry_id = e.related_entry_id))
		order by e.position desc`, matchID, string(slot), probe.EventKey)
	if err != nil {
		return "", false, err
	}
	defer rows.Close()

	for rows.Next() {
		var id string
		var raw []byte
		if err := rows.Scan(&id, &raw); err != nil {
			return "", false, err
		}
		return id, canonicalJSON(raw) == canonicalJSON(payload), nil
	}
	return "", false, rows.Err()
}

// canonicalJSON 把载荷规范化后比较，忽略字段顺序与空白差异。
func canonicalJSON(raw []byte) string {
	var v any
	if err := json.Unmarshal(raw, &v); err != nil {
		return string(raw)
	}
	b, err := json.Marshal(v)
	if err != nil {
		return string(raw)
	}
	return string(b)
}

func createCluster(ctx context.Context, tx pgx.Tx, matchID string, slot ledger.Slot, candID, confirmedID string) (string, error) {
	clusterID, err := newULID()
	if err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `
		insert into app.conflict_clusters (cluster_id, match_id, slot, status, strategy)
		values ($1, $2, $3, 'waiting', 'manual')`, clusterID, matchID, slot); err != nil {
		return "", err
	}
	for _, m := range []struct {
		id   string
		role string
	}{{candID, "candidate"}, {confirmedID, "confirmed"}} {
		if err := addMember(ctx, tx, clusterID, m.id, m.role); err != nil {
			return "", err
		}
	}
	return clusterID, nil
}

// openClusterFor 返回该场次该槽位未关闭的冲突簇；没有则返回空串。
// 同一槽位只允许一个 open 簇，后到的互斥候选并入已有簇。
func openClusterFor(ctx context.Context, tx pgx.Tx, matchID string, slot ledger.Slot) (string, error) {
	var id string
	err := tx.QueryRow(ctx, `
		select cluster_id from app.conflict_clusters
		where match_id = $1 and slot = $2 and status in ('collecting', 'waiting')
		order by created_at desc limit 1`, matchID, slot).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return id, err
}

func addMember(ctx context.Context, tx pgx.Tx, clusterID, entryID, role string) error {
	_, err := tx.Exec(ctx, `
		insert into app.conflict_members (cluster_id, entry_id, role)
		values ($1, $2, $3)
		on conflict (cluster_id, entry_id) do nothing`, clusterID, entryID, role)
	return err
}

func (s *Store) projectAndWrite(ctx context.Context, tx pgx.Tx, matchID string) (*ledger.Snapshot, error) {
	entries, err := loadEntries(ctx, tx, matchID, 0)
	if err != nil {
		return nil, err
	}
	open, err := openConflictSlots(ctx, tx, matchID)
	if err != nil {
		return nil, err
	}

	snap := ledger.Project(matchID, entries, open)
	var nextVersion int
	if err := tx.QueryRow(ctx, `
		select coalesce(max(version), 0) + 1 from app.match_snapshots where match_id = $1`,
		matchID).Scan(&nextVersion); err != nil {
		return nil, err
	}
	snap.Version = nextVersion
	if _, err := tx.Exec(ctx, `
		insert into app.match_snapshots
		    (match_id, version, state, score_home, score_away,
		     ledger_position, completeness, note)
		values ($1,$2,$3,$4,$5,$6,$7,$8)`,
		snap.MatchID, snap.Version, snap.State, snap.ScoreHome, snap.ScoreAway,
		snap.LedgerPos, snap.Completeness, nullIfEmpty(snap.Note)); err != nil {
		return nil, err
	}
	return &snap, nil
}
