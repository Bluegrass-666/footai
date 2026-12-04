package store

import (
	"context"
	"encoding/json"
	"sort"

	"example.com/football-companion/services/facts/internal/ledger"
)

// EventDetail 是事件的最小公开详情；只含公开比赛事实。
type EventDetail struct {
	Card      string `json:"card,omitempty"`
	Player    string `json:"player,omitempty"`
	Assist    string `json:"assist,omitempty"`
	Phase     string `json:"phase,omitempty"`
	Half      int    `json:"half,omitempty"`
	PlayerIn  string `json:"player_in,omitempty"`
	PlayerOut string `json:"player_out,omitempty"`
	Decision  string `json:"decision,omitempty"`
}

// detailFromPayload 解析事件详情；未知槽位或解析失败返回 nil，不猜测。
func detailFromPayload(slot ledger.Slot, payload []byte) *EventDetail {
	switch slot {
	case ledger.SlotGoalEvent:
		var p ledger.GoalPayload
		if json.Unmarshal(payload, &p) != nil {
			return nil
		}
		if p.Player == "" && p.Assist == "" {
			return nil
		}
		return &EventDetail{Player: p.Player, Assist: p.Assist}
	case ledger.SlotCardEvent:
		var p ledger.CardPayload
		if json.Unmarshal(payload, &p) != nil {
			return nil
		}
		return &EventDetail{Card: p.Card, Player: p.Player}
	case ledger.SlotSubstitution:
		var p ledger.SubstitutionPayload
		if json.Unmarshal(payload, &p) != nil {
			return nil
		}
		return &EventDetail{PlayerIn: p.PlayerIn, PlayerOut: p.PlayerOut}
	case ledger.SlotRefereeDecision:
		var p ledger.DecisionPayload
		if json.Unmarshal(payload, &p) != nil {
			return nil
		}
		return &EventDetail{Decision: p.Decision}
	case ledger.SlotPeriodEvent:
		var p ledger.PeriodPayload
		if json.Unmarshal(payload, &p) != nil {
			return nil
		}
		return &EventDetail{Phase: p.Phase, Half: p.Half}
	default:
		return nil
	}
}

// eventMinuteAndTeam 提取事件的比赛分钟与队伍；没有时返回 nil。
func eventMinuteAndTeam(slot ledger.Slot, payload []byte) (*int, *string) {
	var minute *int
	var team *string
	takeMinute := func(m int) { v := m; minute = &v }
	takeTeam := func(t string) {
		if t == "home" || t == "away" {
			v := t
			team = &v
		}
	}
	switch slot {
	case ledger.SlotGoalEvent:
		var p ledger.GoalPayload
		if json.Unmarshal(payload, &p) == nil {
			takeMinute(p.Minute)
			takeTeam(p.Team)
		}
	case ledger.SlotCardEvent:
		var p ledger.CardPayload
		if json.Unmarshal(payload, &p) == nil {
			takeMinute(p.Minute)
			takeTeam(p.Team)
		}
	case ledger.SlotSubstitution:
		var p ledger.SubstitutionPayload
		if json.Unmarshal(payload, &p) == nil {
			takeMinute(p.Minute)
			takeTeam(p.Team)
		}
	case ledger.SlotRefereeDecision:
		var p ledger.DecisionPayload
		if json.Unmarshal(payload, &p) == nil {
			takeMinute(p.Minute)
			takeTeam(p.Team)
		}
	case ledger.SlotPeriodEvent:
		var p ledger.PeriodPayload
		if json.Unmarshal(payload, &p) == nil {
			takeMinute(p.Minute)
		}
	}
	return minute, team
}

// RecentEvents 返回有界事件列表：只含已确认与更正后事件，
// 按比赛分钟倒序，空分钟最后，最多 limit 条。
func (s *Store) RecentEvents(ctx context.Context, matchID string, atPosition int64, limit int) ([]RecentEvent, error) {
	if limit <= 0 {
		limit = 20
	}
	entries, err := loadEntries(ctx, s.pool, matchID, atPosition)
	if err != nil {
		return nil, err
	}
	events := collapseEvents(entries)

	out := make([]RecentEvent, 0, len(events))
	for _, ev := range events {
		if ev.Status != "confirmed" && ev.Status != "corrected" {
			continue // 撤回不得被引用
		}
		out = append(out, RecentEvent{
			EventKey: ev.EventKey,
			Slot:     ev.Slot,
			Kind:     ev.Kind,
			Status:   ev.Status,
			Minute:   ev.Minute,
			Team:     ev.Team,
			Detail:   ev.Detail,
			Position: ev.Position,
		})
	}
	sort.Slice(out, func(i, j int) bool {
		am, bm := out[i].Minute, out[j].Minute
		if am == nil && bm == nil {
			return out[i].Position > out[j].Position
		}
		if am == nil {
			return false
		}
		if bm == nil {
			return true
		}
		if *am != *bm {
			return *am > *bm
		}
		return out[i].Position > out[j].Position
	})
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// RecentChange 是快照里的有界变更项：含已确认、已更正与已撤回。
type RecentChange struct {
	EventKey string       `json:"event_key"`
	Slot     string       `json:"slot"`
	Kind     string       `json:"kind"`
	Status   string       `json:"status"`
	Minute   *int         `json:"minute"`
	Team     *string      `json:"team"`
	Detail   *EventDetail `json:"detail,omitempty"`
	Position int64        `json:"position"`
}

// RecentChanges 返回有界变更列表：含 confirmed/corrected/retracted，
// 按账本位置倒序，最多 limit 条。只给事件本身，不给候选。
func (s *Store) RecentChanges(ctx context.Context, matchID string, atPosition int64, limit int) ([]RecentChange, error) {
	if limit <= 0 {
		limit = 20
	}
	entries, err := loadEntries(ctx, s.pool, matchID, atPosition)
	if err != nil {
		return nil, err
	}
	events := collapseEvents(entries)
	out := make([]RecentChange, 0, len(events))
	for _, ev := range events {
		out = append(out, RecentChange{
			EventKey: ev.EventKey,
			Slot:     ev.Slot,
			Kind:     ev.Kind,
			Status:   ev.Status,
			Minute:   ev.Minute,
			Team:     ev.Team,
			Detail:   ev.Detail,
			Position: ev.Position,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Position > out[j].Position })
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// ConfirmedEventCount 返回本场已确认或更正后的公开事件总数（不含撤回）。
// recent_events 有 20 条上限，收束文案需要真实总数，不能用列表长度代替。
func (s *Store) ConfirmedEventCount(ctx context.Context, matchID string, atPosition int64) (int, error) {
	entries, err := loadEntries(ctx, s.pool, matchID, atPosition)
	if err != nil {
		return 0, err
	}
	n := 0
	for _, ev := range collapseEvents(entries) {
		if ev.Status == "confirmed" || ev.Status == "corrected" {
			n++
		}
	}
	return n, nil
}

// RecentEvent 是会话快照里的有界事件项。
type RecentEvent struct {
	EventKey string       `json:"event_key"`
	Slot     string       `json:"slot"`
	Kind     string       `json:"kind"`
	Status   string       `json:"status"`
	Minute   *int         `json:"minute"`
	Team     *string      `json:"team"`
	Detail   *EventDetail `json:"detail,omitempty"`
	Position int64        `json:"position"`
}
