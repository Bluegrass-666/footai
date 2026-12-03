package store

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// 会话范围的快照投影。只读，且只覆盖 match_stage / goal_event / match_end 三个槽位。
//
// 边界（50 号施工设计 §5.1）：
//   - 待确认槽位只给槽位名与原因，不给候选内容，避免模型旁路推断；
//   - 版本与账本位置来自同一次读取；
//   - 三槽位之外的事件本版本无法表达，也不得由任何调用方补充。

// CompanionSlot 是一个已确认槽位。
type CompanionSlot struct {
	Slot     string `json:"slot"`
	Position int64  `json:"position"`
	Summary  string `json:"summary,omitempty"`
	Minute   *int   `json:"minute,omitempty"`
}

// CompanionPending 是待确认槽位。只有槽位名与原因。
type CompanionPending struct {
	Slot   string `json:"slot"`
	Reason string `json:"reason"`
}

// CompanionCorrection 是一条更正记录。
type CompanionCorrection struct {
	Slot     string `json:"slot"`
	Position int64  `json:"position"`
}

// CompanionSnapshot 是给陪看运行时用的最小事实投影。
type CompanionSnapshot struct {
	MatchID         string                `json:"match_id"`
	SnapshotVersion string                `json:"snapshot_version"`
	Visibility      string                `json:"visibility"`
	State           string                `json:"state"`
	LedgerPosition  int64                 `json:"ledger_position"`
	Score           CompanionScore        `json:"score"`
	ConfirmedSlots  []CompanionSlot       `json:"confirmed_slots"`
	PendingSlots    []CompanionPending    `json:"pending_slots"`
	Corrections     []CompanionCorrection `json:"corrections"`
	RecentEvents    []RecentEvent         `json:"recent_events"`
	RecentChanges   []RecentChange        `json:"recent_changes"`
	ConfirmedEventCount int               `json:"confirmed_event_count"`
	SlotCoverage    string                `json:"slot_coverage"`
	RenderingRule   string                `json:"rendering_rule"`
	Safety          *SafetyState          `json:"safety,omitempty"`
}

// CompanionScore 是公开比分。
type CompanionScore struct {
	Home *int `json:"home"`
	Away *int `json:"away"`
}

// SlotCoverage 是本版本能表达的全部槽位。
const SlotCoverage = "match_stage,goal_event,match_end"

// RenderingRule 随快照下发，提醒调用方不得把待确认说成结论。
const RenderingRule = "Never convert pending or ineligible slots into a conclusion."

// SessionActive 报告本场会话是否存在且处于活动状态。
func (s *Store) SessionActive(ctx context.Context, sessionID string) (bool, error) {
	var state string
	err := s.pool.QueryRow(ctx,
		`select state from app.watch_sessions where session_id = $1`, sessionID).Scan(&state)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return state == "active", nil
}

// ConfirmedSlots 返回截至某账本位置仍然有效的已确认槽位。
// 回放规则：每槽位取最近一条 confirmed/corrected/retracted；retracted 视为不再有效。
func (s *Store) ConfirmedSlots(ctx context.Context, matchID string, atPosition int64) ([]CompanionSlot, []CompanionCorrection, error) {
	rows, err := s.pool.Query(ctx, `
		with last as (
			select distinct on (slot) slot, entry_type, position, payload
			from app.fact_ledger_entries
			where match_id = $1 and position <= $2
			  and entry_type in ('confirmed','corrected','retracted')
			order by slot, position desc
		)
		select slot, entry_type, position,
		       coalesce(payload->>'summary', payload->>'description', '') as summary,
		       (payload->>'minute')::int as minute
		from last
		order by position`, matchID, atPosition)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()

	confirmed := make([]CompanionSlot, 0, 3)
	corrections := make([]CompanionCorrection, 0, 1)
	for rows.Next() {
		var slot, entryType, summary string
		var position int64
		var minute *int
		if err := rows.Scan(&slot, &entryType, &position, &summary, &minute); err != nil {
			return nil, nil, err
		}
		switch entryType {
		case "confirmed":
			confirmed = append(confirmed, CompanionSlot{Slot: slot, Position: position, Summary: summary, Minute: minute})
		case "corrected":
			confirmed = append(confirmed, CompanionSlot{Slot: slot, Position: position, Summary: summary, Minute: minute})
			corrections = append(corrections, CompanionCorrection{Slot: slot, Position: position})
		}
	}
	return confirmed, corrections, rows.Err()
}

// PendingSlots 返回待确认槽位：有 open 冲突簇，或有未被确认覆盖的候选。
func (s *Store) PendingSlots(ctx context.Context, matchID string, atPosition int64) ([]CompanionPending, error) {
	rows, err := s.pool.Query(ctx, `
		select distinct slot, reason from (
			select slot, 'conflict'::text as reason
			from app.conflict_clusters
			where match_id = $1 and status in ('collecting','waiting')
			union
			select e.slot, 'pending'::text as reason
			from app.fact_ledger_entries e
			where e.match_id = $1 and e.entry_type = 'candidate' and e.position <= $2
			  and not exists (
				select 1 from app.fact_ledger_entries c
				where c.match_id = e.match_id and c.slot = e.slot
				  and c.entry_type in ('confirmed','corrected','retracted')
				  and c.position >= e.position)
		) t
		order by slot`, matchID, atPosition)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]CompanionPending, 0, 3)
	for rows.Next() {
		var p CompanionPending
		if err := rows.Scan(&p.Slot, &p.Reason); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// BuildCompanionSnapshot 把快照与槽位组装成对外响应。
// 纯函数：不查库，便于断言"待确认不带内容"。
func BuildCompanionSnapshot(sn Snapshot, eligible bool, confirmed []CompanionSlot,
	pending []CompanionPending, corrections []CompanionCorrection,
	recent []RecentEvent, changes []RecentChange) CompanionSnapshot {

	visibility := "eligible-for-this-session"
	if !eligible {
		visibility = "ineligible-for-this-session"
	}
	if confirmed == nil {
		confirmed = []CompanionSlot{}
	}
	if pending == nil {
		pending = []CompanionPending{}
	}
	if corrections == nil {
		corrections = []CompanionCorrection{}
	}
	if recent == nil {
		recent = []RecentEvent{}
	}
	if changes == nil {
		changes = []RecentChange{}
	}
	return CompanionSnapshot{
		MatchID:         sn.MatchID,
		SnapshotVersion: "fact-v" + itoa(sn.Version),
		Visibility:      visibility,
		State:           sn.State,
		LedgerPosition:  sn.LedgerPosition,
		Score:           CompanionScore{Home: sn.ScoreHome, Away: sn.ScoreAway},
		ConfirmedSlots:  confirmed,
		PendingSlots:    pending,
		Corrections:     corrections,
		RecentEvents:    recent,
		RecentChanges:   changes,
		SlotCoverage:    SlotCoverage,
		RenderingRule:   RenderingRule,
		Safety:          sn.Safety,
	}
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(buf[i:])
}
