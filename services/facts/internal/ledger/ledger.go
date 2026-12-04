// Package ledger 定义事实账本的条目、候选校验与投影规则。
//
// 47 号 §2/§5：只追加；候选不投影；比分只来自有效进球；冲突冻结槽位。
// 本包不访问数据库，便于单测与回放验证。
package ledger

import (
	"encoding/json"
	"fmt"
	"sort"
	"time"
)

// Slot 是事实槽位。
type Slot string

const (
	SlotMatchStage      Slot = "match_stage"
	SlotGoalEvent       Slot = "goal_event"
	SlotMatchEnd        Slot = "match_end"
	SlotCardEvent       Slot = "card_event"
	SlotSubstitution    Slot = "substitution"
	SlotRefereeDecision Slot = "referee_decision"
	SlotPeriodEvent     Slot = "period_event"
)

// IsAdditiveSlot 报告槽位是否为可累加事件：不同 event_key 并存，
// 同键同内容去重，同键矛盾进冲突。状态槽位（阶段、终场）返回 false。
func IsAdditiveSlot(s Slot) bool {
	switch s {
	case SlotGoalEvent, SlotCardEvent, SlotSubstitution, SlotRefereeDecision,
		SlotPeriodEvent:
		return true
	default:
		return false
	}
}

// Kind 返回事件类型在时间线与快照里的 kind。
func Kind(s Slot) string {
	switch s {
	case SlotGoalEvent:
		return "goal"
	case SlotMatchStage:
		return "stage"
	case SlotMatchEnd:
		return "end"
	case SlotCardEvent:
		return "card"
	case SlotSubstitution:
		return "substitution"
	case SlotRefereeDecision:
		return "decision"
	case SlotPeriodEvent:
		return "period"
	default:
		return "event"
	}
}

// EntryType 是账本条目类别。
type EntryType string

const (
	TypeCandidate EntryType = "candidate"
	TypeConfirmed EntryType = "confirmed"
	TypeRejected  EntryType = "rejected"
	TypeCorrected EntryType = "corrected"
	TypeRetracted EntryType = "retracted"
	TypeDecision  EntryType = "decision"
)

// Entry 是一条只追加的账本记录。
type Entry struct {
	ID             string          `json:"entry_id"`
	MatchID        string          `json:"match_id"`
	Position       int64           `json:"position"`
	Type           EntryType       `json:"entry_type"`
	Slot           Slot            `json:"slot"`
	Payload        json.RawMessage `json:"payload"`
	SourceID       *string         `json:"source_id"`
	SourceVersion  *string         `json:"source_version"`
	OperationID    string          `json:"operation_id"`
	RelatedEntryID *string         `json:"related_entry_id"`
	Actor          string          `json:"actor"`
	Reason         *string         `json:"reason"`
	CreatedAt      time.Time       `json:"created_at"`
}

// GoalPayload 是进球槽位的载荷。
type GoalPayload struct {
	Team     string `json:"team"`
	Minute   int    `json:"minute"`
	Player   string `json:"player,omitempty"`
	Assist   string `json:"assist,omitempty"`
	EventKey string `json:"event_key"`
}

// StagePayload 是比赛阶段载荷。
type StagePayload struct {
	Stage string `json:"stage"`
}

// PeriodPayload 是比赛阶段提示事件：中场休息与补时。
// 与 match_stage 不同，它是可累加事件，不改变比赛状态。
type PeriodPayload struct {
	Phase    string `json:"phase"` // half_time | stoppage
	Half     int    `json:"half"`  // 1 | 2
	Minute   int    `json:"minute"`
	EventKey string `json:"event_key"`
}

// EndPayload 是终场/取消载荷。
type EndPayload struct {
	Result string `json:"result"`
}

// CardPayload 是红黄牌载荷。
type CardPayload struct {
	Team     string `json:"team"`
	Minute   int    `json:"minute"`
	Player   string `json:"player"`
	Card     string `json:"card"`
	EventKey string `json:"event_key"`
}

// SubstitutionPayload 是换人载荷。
type SubstitutionPayload struct {
	Team      string `json:"team"`
	Minute    int    `json:"minute"`
	PlayerIn  string `json:"player_in"`
	PlayerOut string `json:"player_out"`
	EventKey  string `json:"event_key"`
}

// DecisionPayload 是裁判判罚载荷；team 可空（如 VAR 复核）。
type DecisionPayload struct {
	Team     string `json:"team,omitempty"`
	Minute   int    `json:"minute"`
	Decision string `json:"decision"`
	EventKey string `json:"event_key"`
}

var cardValues = map[string]bool{"yellow": true, "second_yellow": true, "red": true}
var decisionValues = map[string]bool{
	"penalty_awarded": true, "penalty_retracted": true, "var_review": true,
}

var stageValues = map[string]bool{
	"first_half": true, "half_time": true, "second_half": true,
	"finished": true, "interrupted": true,
}
var endValues = map[string]bool{"finished": true, "cancelled": true, "postponed": true}

// ValidatePayload 校验槽位载荷；未知槽位或字段缺失返回错误。
func ValidatePayload(slot Slot, raw json.RawMessage) error {
	switch slot {
	case SlotGoalEvent:
		var p GoalPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("进球载荷非法: %w", err)
		}
		if p.Team != "home" && p.Team != "away" {
			return fmt.Errorf("进球队伍必须是 home 或 away")
		}
		if p.Minute < 0 || p.Minute > 130 {
			return fmt.Errorf("进球分钟超出范围")
		}
		if p.EventKey == "" {
			return fmt.Errorf("进球缺少 event_key")
		}
		return nil
	case SlotPeriodEvent:
		var p PeriodPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("阶段事件载荷非法: %w", err)
		}
		if p.Phase != "half_time" && p.Phase != "stoppage" {
			return fmt.Errorf("阶段事件取值未知: %s", p.Phase)
		}
		if p.Half != 1 && p.Half != 2 {
			return fmt.Errorf("阶段事件半场必须是 1 或 2")
		}
		if p.Minute < 0 || p.Minute > 130 {
			return fmt.Errorf("阶段事件分钟超出范围")
		}
		if p.EventKey == "" {
			return fmt.Errorf("阶段事件缺少 event_key")
		}
		return nil
	case SlotMatchStage:
		var p StagePayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("阶段载荷非法: %w", err)
		}
		if !stageValues[p.Stage] {
			return fmt.Errorf("阶段取值未知: %s", p.Stage)
		}
		return nil
	case SlotMatchEnd:
		var p EndPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("终场载荷非法: %w", err)
		}
		if !endValues[p.Result] {
			return fmt.Errorf("终场取值未知: %s", p.Result)
		}
		return nil
	case SlotCardEvent:
		var p CardPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("牌载荷非法: %w", err)
		}
		if p.Team != "home" && p.Team != "away" {
			return fmt.Errorf("牌事件队伍必须是 home 或 away")
		}
		if p.Minute < 0 || p.Minute > 130 {
			return fmt.Errorf("牌事件分钟超出范围")
		}
		if !cardValues[p.Card] {
			return fmt.Errorf("牌色未知: %s", p.Card)
		}
		if p.Player == "" || p.EventKey == "" {
			return fmt.Errorf("牌事件缺少 player 或 event_key")
		}
		return nil
	case SlotSubstitution:
		var p SubstitutionPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("换人载荷非法: %w", err)
		}
		if p.Team != "home" && p.Team != "away" {
			return fmt.Errorf("换人队伍必须是 home 或 away")
		}
		if p.Minute < 0 || p.Minute > 130 {
			return fmt.Errorf("换人分钟超出范围")
		}
		if p.PlayerIn == "" || p.PlayerOut == "" || p.PlayerIn == p.PlayerOut {
			return fmt.Errorf("换人必须给出不同的上场与下场球员")
		}
		if p.EventKey == "" {
			return fmt.Errorf("换人缺少 event_key")
		}
		return nil
	case SlotRefereeDecision:
		var p DecisionPayload
		if err := json.Unmarshal(raw, &p); err != nil {
			return fmt.Errorf("判罚载荷非法: %w", err)
		}
		if p.Team != "" && p.Team != "home" && p.Team != "away" {
			return fmt.Errorf("判罚队伍必须是 home、away 或留空")
		}
		if p.Minute < 0 || p.Minute > 130 {
			return fmt.Errorf("判罚分钟超出范围")
		}
		if !decisionValues[p.Decision] {
			return fmt.Errorf("判罚类型未知: %s", p.Decision)
		}
		if p.EventKey == "" {
			return fmt.Errorf("判罚缺少 event_key")
		}
		return nil
	default:
		return fmt.Errorf("未知事实槽位: %s", slot)
	}
}

// Snapshot 是投影结果。
type Snapshot struct {
	MatchID      string
	Version      int
	LedgerPos    int64
	State        string
	Completeness string
	Note         string
	ScoreHome    *int
	ScoreAway    *int
}

// OpenConflict 描述一个未关闭的冲突簇。
type OpenConflict struct {
	Slot Slot
}

// Project 从条目与 open 冲突重放快照；纯函数。
func Project(matchID string, entries []Entry, open map[Slot]bool) Snapshot {
	sorted := append([]Entry(nil), entries...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].Position < sorted[j].Position })

	active := map[string]*Entry{} // 当前有效确认，按 entry_id
	scoreHome, scoreAway := 0, 0
	seenGoals := map[string]bool{}
	stage := ""
	end := ""
	maxPos := int64(0)
	lastType := EntryType("")

	for i := range sorted {
		e := &sorted[i]
		if e.Position > maxPos {
			maxPos = e.Position
		}
		lastType = e.Type
		switch e.Type {
		case TypeConfirmed:
			active[e.ID] = e
		case TypeCorrected:
			if e.RelatedEntryID != nil {
				if base, ok := active[*e.RelatedEntryID]; ok {
					base.Payload = e.Payload
				}
			}
		case TypeRetracted:
			if e.RelatedEntryID != nil {
				delete(active, *e.RelatedEntryID)
			}
		}
	}

	// 按位置排序后再取值，避免 map 遍历顺序影响阶段/终场结果。
	ordered := make([]*Entry, 0, len(active))
	for _, e := range active {
		ordered = append(ordered, e)
	}
	sort.Slice(ordered, func(i, j int) bool { return ordered[i].Position < ordered[j].Position })

	for _, e := range ordered {
		switch e.Slot {
		case SlotGoalEvent:
			var p GoalPayload
			if json.Unmarshal(e.Payload, &p) != nil || seenGoals[p.EventKey] {
				continue
			}
			seenGoals[p.EventKey] = true
			if p.Team == "home" {
				scoreHome++
			} else if p.Team == "away" {
				scoreAway++
			}
		case SlotMatchStage:
			var p StagePayload
			if json.Unmarshal(e.Payload, &p) == nil {
				stage = p.Stage
			}
		case SlotMatchEnd:
			var p EndPayload
			if json.Unmarshal(e.Payload, &p) == nil {
				end = p.Result
			}
		}
	}
	_ = stage
	_ = end

	// 完整性只看最后一条条目的类型；旧影响是否消失由 active 推导，不用累计标记。
	// 拒绝只在没有任何有效确认时才算"确认中"，否则被拒绝的候选不影响已确认比分。
	completeness := "confirmed"
	switch {
	case len(open) > 0:
		completeness = "conflicted"
	case lastType == TypeRetracted:
		completeness = "retracted"
	case lastType == TypeCorrected:
		completeness = "corrected"
	case lastType == TypeCandidate || lastType == TypeDecision || lastType == "":
		completeness = "waiting"
	case lastType == TypeRejected && len(active) == 0:
		completeness = "waiting"
	}

	state := "confirmed"
	if completeness == "conflicted" {
		state = "conflicted"
	} else if completeness == "waiting" {
		state = "waiting"
	}

	h, a := scoreHome, scoreAway
	note := ""
	switch completeness {
	case "conflicted":
		note = "比分确认中"
	case "corrected":
		note = "已更正"
	case "retracted":
		note = "此前事件已撤回"
	case "waiting":
		note = "比分确认中"
	}
	return Snapshot{
		MatchID: matchID, LedgerPos: maxPos, State: state,
		Completeness: completeness, Note: note,
		ScoreHome: &h, ScoreAway: &a,
	}
}
