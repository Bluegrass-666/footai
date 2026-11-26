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

// 冲突与裁决相关错误；HTTP 层据此映射状态码。
var (
	ErrClusterNotFound = errors.New("conflict cluster not found")
	ErrClusterResolved = errors.New("conflict cluster already resolved")
	ErrInvalidDecision = errors.New("invalid decision")
	ErrNotMember       = errors.New("entry is not a member of this cluster")
)

// Member 是冲突簇成员引用。
type Member struct {
	EntryID string `json:"entry_id"`
	Role    string `json:"role"`
}

// Cluster 是冲突簇与管理端点返回结构。
type Cluster struct {
	ClusterID  string      `json:"cluster_id"`
	MatchID    string      `json:"match_id"`
	Slot       ledger.Slot `json:"slot"`
	Status     string      `json:"status"`
	Strategy   string      `json:"strategy"`
	CreatedAt  time.Time   `json:"created_at"`
	UpdatedAt  time.Time   `json:"updated_at"`
	ResolvedAt *time.Time  `json:"resolved_at"`
	Members    []Member    `json:"members"`
}

// DecisionRequest 是一次裁决输入。
type DecisionRequest struct {
	Decision string `json:"decision"`
	EntryID  string `json:"entry_id"`
	Reason   string `json:"reason"`
}

// DecisionResult 是裁决结果，与契约 ConflictDecisionResult 对齐。
type DecisionResult struct {
	ClusterID string `json:"cluster_id"`
	Status    string `json:"status"`
	EntryID   string `json:"entry_id"`
	EntryType string `json:"entry_type"`
}

// GetCluster 读取冲突簇与成员；不存在时返回 ErrClusterNotFound。
func (s *Store) GetCluster(ctx context.Context, clusterID string) (*Cluster, error) {
	var c Cluster
	err := s.pool.QueryRow(ctx, `
		select cluster_id, match_id, slot, status, strategy, created_at, updated_at, resolved_at
		from app.conflict_clusters where cluster_id = $1`, clusterID).
		Scan(&c.ClusterID, &c.MatchID, &c.Slot, &c.Status, &c.Strategy,
			&c.CreatedAt, &c.UpdatedAt, &c.ResolvedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrClusterNotFound
	}
	if err != nil {
		return nil, err
	}
	rows, err := s.pool.Query(ctx, `
		select entry_id, role from app.conflict_members
		where cluster_id = $1 order by role, entry_id`, clusterID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	c.Members = make([]Member, 0, 4)
	for rows.Next() {
		var m Member
		if err := rows.Scan(&m.EntryID, &m.Role); err != nil {
			return nil, err
		}
		c.Members = append(c.Members, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return &c, nil
}

// DecideConflict 追加一条裁决：accept 接受候选、reject 拒绝候选、wait 继续等待。
//
// 并发由簇行锁串行化：只有第一个拿到锁且看到 open 状态的请求生效，其余返回
// ErrClusterResolved。operationID 用于幂等，重复提交返回首次结果。
func (s *Store) DecideConflict(ctx context.Context, clusterID string, req DecisionRequest,
	operationID, actor string) (*DecisionResult, error) {
	if operationID == "" {
		return nil, fmt.Errorf("%w: 缺少幂等键", ErrInvalidDecision)
	}
	switch req.Decision {
	case "accept", "reject", "wait":
	default:
		return nil, fmt.Errorf("%w: %s", ErrInvalidDecision, req.Decision)
	}
	if req.EntryID == "" {
		return nil, fmt.Errorf("%w: 需要 entry_id", ErrInvalidDecision)
	}

	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if prev, err := storedDecision(ctx, tx, operationID, clusterID); err != nil {
		return nil, err
	} else if prev != nil {
		return prev, nil
	}

	var matchID string
	var slot ledger.Slot
	var status string
	err = tx.QueryRow(ctx, `
		select match_id, slot, status from app.conflict_clusters
		where cluster_id = $1 for update`, clusterID).Scan(&matchID, &slot, &status)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrClusterNotFound
	}
	if err != nil {
		return nil, err
	}
	if status != "collecting" && status != "waiting" {
		return nil, ErrClusterResolved
	}

	payload, sourceID, sourceVersion, err := memberPayload(ctx, tx, clusterID, req.EntryID)
	if err != nil {
		return nil, err
	}

	pos, err := nextPosition(ctx, tx, matchID)
	if err != nil {
		return nil, err
	}

	decisionID, err := newULID()
	if err != nil {
		return nil, err
	}
	audit, err := json.Marshal(map[string]string{
		"decision": req.Decision, "cluster_id": clusterID, "target_entry_id": req.EntryID,
	})
	if err != nil {
		return nil, err
	}
	reason := req.Reason
	if err := insertEntryWithID(ctx, tx, decisionID, matchID, pos, ledger.TypeDecision, slot,
		audit, "", "", operationID, &req.EntryID, actor, &reason); err != nil {
		return nil, err
	}
	pos++

	res := &DecisionResult{ClusterID: clusterID, Status: "waiting"}

	switch req.Decision {
	case "accept":
		// 被接受的候选取代簇内旧确认：先撤回旧确认，再追加新确认。
		if err := retractConfirmed(ctx, tx, clusterID, req.EntryID, matchID, slot, &pos, operationID, actor); err != nil {
			return nil, err
		}
		confID, err := newULID()
		if err != nil {
			return nil, err
		}
		if err := insertEntryWithID(ctx, tx, confID, matchID, pos, ledger.TypeConfirmed, slot,
			payload, derefOrEmpty(sourceID), derefOrEmpty(sourceVersion),
			operationID+"-confirm", &req.EntryID, actor, nil); err != nil {
			return nil, err
		}
		res.EntryID, res.EntryType, res.Status = confID, "confirmed", "resolved"
	case "reject":
		rejID, err := newULID()
		if err != nil {
			return nil, err
		}
		if err := insertEntryWithID(ctx, tx, rejID, matchID, pos, ledger.TypeRejected, slot,
			payload, derefOrEmpty(sourceID), derefOrEmpty(sourceVersion),
			operationID+"-reject", &req.EntryID, actor, &reason); err != nil {
			return nil, err
		}
		res.EntryID, res.EntryType, res.Status = rejID, "rejected", "resolved"
	default: // wait
		res.EntryID, res.EntryType = decisionID, "decision"
	}

	if res.Status == "resolved" {
		if _, err := tx.Exec(ctx, `
			update app.conflict_clusters
			set status = 'resolved', updated_at = now(), resolved_at = now()
			where cluster_id = $1`, clusterID); err != nil {
			return nil, err
		}
		if _, err := s.projectAndWrite(ctx, tx, matchID); err != nil {
			return nil, err
		}
	} else {
		if _, err := tx.Exec(ctx, `
			update app.conflict_clusters set updated_at = now() where cluster_id = $1`,
			clusterID); err != nil {
			return nil, err
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return res, nil
}

// retractConfirmed 撤回簇内除被接受候选之外的有效确认，使互斥解释不再计分。
func retractConfirmed(ctx context.Context, tx pgx.Tx, clusterID, keepEntryID, matchID string,
	slot ledger.Slot, pos *int64, operationID, actor string) error {
	rows, err := tx.Query(ctx, `
		select entry_id from app.conflict_members
		where cluster_id = $1 and role = 'confirmed' and entry_id <> $2
		order by entry_id`, clusterID, keepEntryID)
	if err != nil {
		return err
	}
	ids := make([]string, 0, 2)
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	for _, id := range ids {
		retID, err := newULID()
		if err != nil {
			return err
		}
		related := id
		reason := "被裁决取代"
		if err := insertEntryWithID(ctx, tx, retID, matchID, *pos, ledger.TypeRetracted,
			slot, json.RawMessage(`{}`), "", "",
			operationID+"-retract-"+id, &related, actor, &reason); err != nil {
			return err
		}
		*pos = *pos + 1
	}
	return nil
}

// memberPayload 读取簇内成员条目的槽位载荷与来源。
func memberPayload(ctx context.Context, tx pgx.Tx, clusterID, entryID string) (json.RawMessage, *string, *string, error) {
	var payload []byte
	var sourceID, sourceVersion *string
	err := tx.QueryRow(ctx, `
		select e.payload, e.source_id, e.source_version
		from app.conflict_members m
		join app.fact_ledger_entries e on e.entry_id = m.entry_id
		where m.cluster_id = $1 and m.entry_id = $2`, clusterID, entryID).
		Scan(&payload, &sourceID, &sourceVersion)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil, nil, ErrNotMember
	}
	if err != nil {
		return nil, nil, nil, err
	}
	return payload, sourceID, sourceVersion, nil
}

// storedDecision 返回同一幂等键的首次裁决结果；没有则返回 nil。
func storedDecision(ctx context.Context, tx pgx.Tx, operationID, clusterID string) (*DecisionResult, error) {
	var entryID string
	err := tx.QueryRow(ctx, `
		select entry_id from app.fact_ledger_entries where operation_id = $1`, operationID).Scan(&entryID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}

	res := &DecisionResult{ClusterID: clusterID, EntryID: entryID, EntryType: "decision"}
	for _, suffix := range []string{"-confirm", "-reject"} {
		err := tx.QueryRow(ctx, `
			select entry_id, entry_type from app.fact_ledger_entries
			where operation_id = $1`, operationID+suffix).Scan(&res.EntryID, &res.EntryType)
		if err == nil {
			break
		}
		if !errors.Is(err, pgx.ErrNoRows) {
			return nil, err
		}
	}

	if err := tx.QueryRow(ctx, `
		select status from app.conflict_clusters where cluster_id = $1`, clusterID).Scan(&res.Status); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrClusterNotFound
		}
		return nil, err
	}
	return res, nil
}

func derefOrEmpty(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}
