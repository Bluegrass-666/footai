package store

import (
	"context"
	"encoding/json"
	"errors"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/facts/internal/ledger"
)

// 公开事件时间线。只读。
//
// 合同（openspec: fact-timeline）：
//   - 只返回已确认、已更正、已撤回事件与待确认槽位名；
//   - 不返回候选载荷、来源凭据、来源版本号或账本条目原文；
//   - 事件与快照来自同一次读取，比分影响复用 ledger.Project。

// TimelineEvent 是一条公开事件。
type TimelineEvent struct {
	EventKey  string       `json:"event_key"`
	Slot      string       `json:"slot"`
	Kind      string       `json:"kind"`
	Status    string       `json:"status"`
	Minute    *int         `json:"minute"`
	Team      *string      `json:"team"`
	Detail    *EventDetail `json:"detail,omitempty"`
	ScoreHome *int         `json:"score_home"`
	ScoreAway *int         `json:"score_away"`
	Position  int64        `json:"position"`
}

// TimelinePending 是待确认槽位：只有槽位名与原因。
type TimelinePending struct {
	Slot     string `json:"slot"`
	Reason   string `json:"reason"`
	Position int64  `json:"position"`
}

// MatchTimeline 是时间线响应。
type MatchTimeline struct {
	MatchID         string            `json:"match_id"`
	SnapshotVersion string            `json:"snapshot_version"`
	LedgerPosition  int64             `json:"ledger_position"`
	State           string            `json:"state"`
	Completeness    string            `json:"completeness"`
	Note            *string           `json:"note"`
	UpdatedAt       time.Time         `json:"updated_at"`
	Events          []TimelineEvent   `json:"events"`
	Pending         []TimelinePending `json:"pending"`
}

// Timeline 返回截至最新快照位置的公开事件线与待确认槽位。
func (s *Store) Timeline(ctx context.Context, matchID string, afterPosition int64, limit int) (*MatchTimeline, error) {
	if limit <= 0 {
		limit = 50
	}
	if limit > 200 {
		limit = 200
	}

	sn, err := s.LatestSnapshot(ctx, matchID)
	noSnapshot := false
	if err != nil {
		if !errors.Is(err, pgx.ErrNoRows) {
			return nil, err
		}
		noSnapshot = true
	}

	var upTo int64
	if !noSnapshot {
		upTo = sn.LedgerPosition
	}
	entries, err := loadEntries(ctx, s.pool, matchID, upTo)
	if err != nil {
		return nil, err
	}
	open, err := openConflictSlots(ctx, s.pool, matchID)
	if err != nil {
		return nil, err
	}

	events := collapseEvents(entries)
	// 每条事件的比分影响复用同一投影函数，避免第二套比分规则。
	for i := range events {
		prefix := entriesUpTo(entries, events[i].Position)
		snap := ledger.Project(matchID, prefix, open)
		events[i].ScoreHome = snap.ScoreHome
		events[i].ScoreAway = snap.ScoreAway
	}
	sort.Slice(events, func(i, j int) bool { return events[i].Position < events[j].Position })

	out := make([]TimelineEvent, 0, len(events))
	for _, ev := range events {
		if ev.Position <= afterPosition {
			continue
		}
		if len(out) == limit {
			break
		}
		out = append(out, ev)
	}

	pending, err := s.timelinePending(ctx, matchID, upTo)
	if err != nil {
		return nil, err
	}

	tl := &MatchTimeline{
		MatchID:         matchID,
		SnapshotVersion: "fact-v0",
		State:           "waiting",
		Completeness:    "waiting",
		Events:          out,
		Pending:         pending,
	}
	if !noSnapshot {
		tl.SnapshotVersion = "fact-v" + itoa(sn.Version)
		tl.LedgerPosition = sn.LedgerPosition
		tl.State = sn.State
		tl.Completeness = sn.Completeness
		tl.Note = sn.Note
		tl.UpdatedAt = sn.UpdatedAt
	}
	return tl, nil
}

// collapseEvents 把更正与撤回折叠到被作用的事件上，只保留每个事件的最新状态。
func collapseEvents(entries []ledger.Entry) []TimelineEvent {
	events := make([]TimelineEvent, 0, len(entries))
	index := map[string]int{}

	for _, e := range entries {
		switch e.Type {
		case ledger.TypeConfirmed:
			index[e.ID] = len(events)
			events = append(events, timelineEventFrom(e, "confirmed"))
		case ledger.TypeCorrected:
			if e.RelatedEntryID != nil {
				if idx, ok := index[*e.RelatedEntryID]; ok {
					events[idx] = timelineEventFrom(e, "corrected")
					index[e.ID] = idx
					continue
				}
			}
			index[e.ID] = len(events)
			events = append(events, timelineEventFrom(e, "corrected"))
		case ledger.TypeRetracted:
			if e.RelatedEntryID != nil {
				if idx, ok := index[*e.RelatedEntryID]; ok {
					events[idx].Status = "retracted"
					events[idx].Position = e.Position
					index[e.ID] = idx
					continue
				}
			}
			ev := timelineEventFrom(e, "retracted")
			index[e.ID] = len(events)
			events = append(events, ev)
		}
	}
	return events
}

func timelineEventFrom(e ledger.Entry, status string) TimelineEvent {
	ev := TimelineEvent{
		Slot:     string(e.Slot),
		Kind:     ledger.Kind(e.Slot),
		Status:   status,
		Position: e.Position,
		Detail:   detailFromPayload(e.Slot, e.Payload),
	}
	ev.Minute, ev.Team = eventMinuteAndTeam(e.Slot, e.Payload)

	switch e.Slot {
	case ledger.SlotGoalEvent, ledger.SlotCardEvent,
		ledger.SlotSubstitution, ledger.SlotRefereeDecision,
		ledger.SlotPeriodEvent:
		var p struct {
			EventKey string `json:"event_key"`
		}
		if json.Unmarshal(e.Payload, &p) == nil && p.EventKey != "" {
			ev.EventKey = ledger.Kind(e.Slot) + ":" + p.EventKey
		} else {
			ev.EventKey = ledger.Kind(e.Slot) + "@" + e.ID
		}
	case ledger.SlotMatchStage:
		var p struct {
			Stage string `json:"stage"`
		}
		if json.Unmarshal(e.Payload, &p) == nil && p.Stage != "" {
			ev.EventKey = "stage:" + p.Stage
		} else {
			ev.EventKey = "stage@" + e.ID
		}
	case ledger.SlotMatchEnd:
		var p struct {
			Result string `json:"result"`
		}
		if json.Unmarshal(e.Payload, &p) == nil && p.Result != "" {
			ev.EventKey = "end:" + p.Result
		} else {
			ev.EventKey = "end@" + e.ID
		}
	}
	return ev
}

// entriesUpTo 返回位置不大于 pos 的前缀（entries 已按位置排序）。
func entriesUpTo(entries []ledger.Entry, pos int64) []ledger.Entry {
	n := sort.Search(len(entries), func(i int) bool { return entries[i].Position > pos })
	return entries[:n]
}

func (s *Store) timelinePending(ctx context.Context, matchID string, upTo int64) ([]TimelinePending, error) {
	rows, err := s.pool.Query(ctx, `
		select slot, reason, min(position) as position from (
			select c.slot,
			       'conflict'::text as reason,
			       coalesce(max(e.position), 1) as position
			from app.conflict_clusters c
			left join app.conflict_members m on m.cluster_id = c.cluster_id
			left join app.fact_ledger_entries e on e.entry_id = m.entry_id
			where c.match_id = $1 and c.status in ('collecting', 'waiting')
			group by c.cluster_id, c.slot
			union all
			select e.slot, 'pending'::text, e.position
			from app.fact_ledger_entries e
			where e.match_id = $1 and e.entry_type = 'candidate' and e.position <= $2
			  and not exists (
				select 1 from app.fact_ledger_entries c
				where c.match_id = e.match_id and c.slot = e.slot
				  and c.entry_type in ('confirmed', 'corrected', 'retracted')
				  and c.position >= e.position)
		) t
		group by slot, reason
		order by slot`, matchID, upTo)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]TimelinePending, 0, 3)
	for rows.Next() {
		var p TimelinePending
		if err := rows.Scan(&p.Slot, &p.Reason, &p.Position); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}
