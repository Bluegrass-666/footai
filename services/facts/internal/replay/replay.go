// Package replay 解析合成事实流脚本，并转换为账本候选批次。
//
// 合同（openspec: fact-stream-ingestion）：
//   - 只接受已登记的六个事件槽位与 match_stage / match_end，以及 upsert / correct / retract；
//   - 只产出候选，确认与投影由既有账本规则决定；
//   - 操作标识由来源、脚本版本、动作与事件稳定键组成，重排或重复投递不产生第二条。
//
// 本包不访问数据库，也不发起网络请求。
package replay

import (
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"

	"example.com/football-companion/services/facts/internal/ledger"
)

// DefaultSpeed 是默认回放倍速：1 个比赛分钟对应 1 秒墙钟。
const DefaultSpeed = 1.0

// MaxMinute 是脚本允许的最大比赛分钟。
const MaxMinute = 130

// Script 是一次回放输入。
type Script struct {
	MatchExternalID string  `json:"match_external_id"`
	SourceID        string  `json:"source_id"`
	SourceVersion   string  `json:"source_version"`
	Speed           float64 `json:"speed,omitempty"`
	Events          []Event `json:"events"`
}

// Event 是脚本中的一条事件。
type Event struct {
	AtMinute int             `json:"at_minute"`
	Slot     ledger.Slot     `json:"slot"`
	Action   string          `json:"action,omitempty"`
	Payload  json.RawMessage `json:"payload"`
}

// Operation 是一条已校验、可投递的候选操作。
type Operation struct {
	OperationID string
	AtMinute    int
	Slot        ledger.Slot
	Action      string
	// TargetKey 只对 correct / retract 生效：进球用 event_key 定位原确认；
	// 阶段与终场按槽位定位最近一条有效确认，留空。
	TargetKey string
	Payload   json.RawMessage
}

var allowedSlots = map[ledger.Slot]bool{
	ledger.SlotMatchStage:      true,
	ledger.SlotGoalEvent:       true,
	ledger.SlotMatchEnd:        true,
	ledger.SlotCardEvent:       true,
	ledger.SlotSubstitution:    true,
	ledger.SlotRefereeDecision: true,
	ledger.SlotPeriodEvent:     true,
}

var allowedActions = map[string]bool{
	"upsert":  true,
	"correct": true,
	"retract": true,
}

// Parse 校验脚本并返回按比赛分钟稳定排序的操作列表。
//
// 校验失败返回可解释错误，不尝试修补或跳过事件。
func Parse(raw []byte) (*Script, []Operation, error) {
	var s Script
	if err := json.Unmarshal(raw, &s); err != nil {
		return nil, nil, fmt.Errorf("脚本不是合法 JSON: %w", err)
	}
	if strings.TrimSpace(s.MatchExternalID) == "" {
		return nil, nil, errors.New("脚本缺少 match_external_id")
	}
	if strings.TrimSpace(s.SourceID) == "" {
		return nil, nil, errors.New("脚本缺少 source_id")
	}
	if strings.TrimSpace(s.SourceVersion) == "" {
		return nil, nil, errors.New("脚本缺少 source_version")
	}
	if len(s.Events) == 0 {
		return nil, nil, errors.New("脚本没有任何事件")
	}
	if s.Speed < 0 {
		return nil, nil, fmt.Errorf("倍速必须为正数，收到 %v", s.Speed)
	}
	if s.Speed == 0 {
		s.Speed = DefaultSpeed
	}

	ops := make([]Operation, 0, len(s.Events))
	for i, ev := range s.Events {
		if !allowedSlots[ev.Slot] {
			return nil, nil, fmt.Errorf("第 %d 条事件槽位不在白名单: %q", i+1, ev.Slot)
		}
		action := strings.ToLower(strings.TrimSpace(ev.Action))
		if action == "" {
			action = "upsert"
		}
		if !allowedActions[action] {
			return nil, nil, fmt.Errorf("第 %d 条事件动作不在白名单: %q", i+1, ev.Action)
		}
		if ev.AtMinute < 0 || ev.AtMinute > MaxMinute {
			return nil, nil, fmt.Errorf("第 %d 条事件分钟超出范围 0–%d: %d", i+1, MaxMinute, ev.AtMinute)
		}
		payload := ev.Payload
		if len(payload) == 0 {
			payload = json.RawMessage(`{}`)
		}
		// 撤回不校验载荷（与账本一致：撤回按槽位与目标定位，不解释载荷）；
		// 其余动作必须通过槽位载荷校验。
		if action != "retract" {
			if err := ledger.ValidatePayload(ev.Slot, payload); err != nil {
				return nil, nil, fmt.Errorf("第 %d 条事件载荷非法: %w", i+1, err)
			}
		}

		key, err := stableKey(ev.Slot, payload)
		if err != nil {
			return nil, nil, fmt.Errorf("第 %d 条事件: %w", i+1, err)
		}
		var targetKey string
		if (action == "correct" || action == "retract") && ledger.IsAdditiveSlot(ev.Slot) {
			var p struct {
				EventKey string `json:"event_key"`
			}
			if err := json.Unmarshal(payload, &p); err != nil {
				return nil, nil, fmt.Errorf("第 %d 条事件: 载荷非法: %w", i+1, err)
			}
			if p.EventKey != "" {
				targetKey = p.EventKey
			}
		}
		ops = append(ops, Operation{
			OperationID: fmt.Sprintf("%s:%s:%s:%s", s.SourceID, s.SourceVersion, action, key),
			AtMinute:    ev.AtMinute,
			Slot:        ev.Slot,
			Action:      action,
			TargetKey:   targetKey,
			Payload:     payload,
		})
	}

	// 稳定排序：同一分钟保持脚本原顺序。
	sort.SliceStable(ops, func(i, j int) bool { return ops[i].AtMinute < ops[j].AtMinute })
	return &s, ops, nil
}

// stableKey 提取事件的内容键：进球用 event_key，阶段用 stage，终场用 result。
// 键必须来自内容而不是数组下标，重排后仍指向同一事件。
func stableKey(slot ledger.Slot, payload json.RawMessage) (string, error) {
	switch slot {
	case ledger.SlotGoalEvent, ledger.SlotCardEvent,
		ledger.SlotSubstitution, ledger.SlotRefereeDecision,
		ledger.SlotPeriodEvent:
		var p struct {
			EventKey string `json:"event_key"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return "", fmt.Errorf("事件载荷非法: %w", err)
		}
		if strings.TrimSpace(p.EventKey) == "" {
			return "", errors.New("事件缺少 event_key，无法建立稳定操作标识")
		}
		return ledger.Kind(slot) + ":" + p.EventKey, nil
	case ledger.SlotMatchStage:
		var p struct {
			Stage string `json:"stage"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return "", fmt.Errorf("阶段载荷非法: %w", err)
		}
		if strings.TrimSpace(p.Stage) == "" {
			return "", errors.New("阶段缺少 stage")
		}
		return "stage:" + p.Stage, nil
	case ledger.SlotMatchEnd:
		var p struct {
			Result string `json:"result"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return "", fmt.Errorf("终场载荷非法: %w", err)
		}
		if strings.TrimSpace(p.Result) == "" {
			return "", errors.New("终场缺少 result")
		}
		return "end:" + p.Result, nil
	default:
		return "", fmt.Errorf("未知槽位: %s", slot)
	}
}

// Batches 把操作按比赛分钟分组，保持时间顺序。
func Batches(ops []Operation) [][]Operation {
	var out [][]Operation
	for i := 0; i < len(ops); {
		j := i + 1
		for j < len(ops) && ops[j].AtMinute == ops[i].AtMinute {
			j++
		}
		out = append(out, ops[i:j])
		i = j
	}
	return out
}
