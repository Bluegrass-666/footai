// Package projection 定义快照只由已确认事实推导的合同。
//
// 45 号 §6.2 / §6.3：
//   - 快照是已确认事件的投影；比分不由角色文本、观察或缓存拼凑
//   - 同一事件只采用最新版本；撤回与未确认不得进入结论
//   - 内部五值（confirmed/pending/source_conflict/unavailable/corrected/retracted）
//     对外投影为四值，避免旧端把冲突或不可用读成新能力
//
// 本包不访问数据库，也不实现候选队列与冲突调和（47 章）。
package projection

// EventStatus 是事实事件的内部确认态（41 号五值，撤回与更正分开）。
type EventStatus string

const (
	Confirmed      EventStatus = "confirmed"
	Pending        EventStatus = "pending"
	SourceConflict EventStatus = "source_conflict"
	Unavailable    EventStatus = "unavailable"
	Corrected      EventStatus = "corrected"
	Retracted      EventStatus = "retracted"
)

// WireState 把内部确认态投影为线上四值（42 号信封）。
// 未知输入一律收缩为 unknown，不猜测。
func WireState(s EventStatus) string {
	switch s {
	case Confirmed:
		return "confirmed"
	case Corrected, Retracted:
		return "corrected_or_retracted"
	default:
		return "unknown"
	}
}

// Event 是一条事实事件；同一 ID 的更高 Version 覆盖较低版本。
type Event struct {
	ID        string
	Kind      string // goal / card / substitution / other
	Status    EventStatus
	Version   int
	HomeDelta int
	AwayDelta int
}

// Snapshot 是当前可公开的最小比赛状态。
type Snapshot struct {
	State     string // confirmed / unknown
	Version   int
	ScoreHome *int
	ScoreAway *int
}

// Project 只从已确认或已更正的事件推导快照：
//   - 任一未确认、冲突或不可用事件 → unknown，不给出比分
//   - 撤回的事件不计入比分
//   - 比分只累加 goal 事件的增量
func Project(events []Event) Snapshot {
	latest := make(map[string]Event, len(events))
	for _, e := range events {
		if cur, ok := latest[e.ID]; !ok || e.Version > cur.Version {
			latest[e.ID] = e
		}
	}

	home, away := 0, 0
	maxVersion := 0
	allConfirmed := len(latest) > 0
	for _, e := range latest {
		if e.Version > maxVersion {
			maxVersion = e.Version
		}
		switch e.Status {
		case Confirmed, Corrected:
			if e.Kind == "goal" {
				home += e.HomeDelta
				away += e.AwayDelta
			}
		default:
			allConfirmed = false
		}
	}

	snap := Snapshot{State: "unknown", Version: maxVersion}
	if allConfirmed {
		snap.State = "confirmed"
		snap.ScoreHome = &home
		snap.ScoreAway = &away
	}
	return snap
}
