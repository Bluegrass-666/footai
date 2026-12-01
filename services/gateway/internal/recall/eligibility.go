// Package recall 判定"已保存的内容什么时候可以被提起"。
//
// 四项召回资格（51 号 §4.4）在这里落成纯函数：
//  1. 对象仍有效（未删除、未暂停）
//  2. 没有撤回屏障，且未到期
//  3. 与当前任务有直接关系（kind → task 的静态映射）
//  4. 用户没有安静/缩小范围（由调用方在传参前决定是否调用）
//
// 判定必须是确定性的：同一组输入永远得到同一结果，不允许模型参与。
package recall

import (
	"encoding/json"
	"sort"
	"time"
)

// Task 是调用方传入的任务提示。
type Task string

const (
	TaskFactLookup    Task = "fact_lookup"
	TaskPreferenceUse Task = "preference_use"
	TaskGeneral       Task = "general"
)

// 对象类别。
const (
	KindInfoDensity      = "info_density"
	KindSoundMode        = "sound_mode"
	KindLowMotionDefault = "low_motion_default"
	KindQuietDefault     = "quiet_default"
	KindTeamPreference   = "team_preference"
	KindExplainsTerms    = "explains_terms"
	KindSharedRecord     = "shared_record"
)

// Object 是一条候选对象的事实快照。
type Object struct {
	Kind       string
	Value      json.RawMessage
	Purpose    string
	Active     bool // 未删除且未暂停
	Consented  bool // 对应许可仍生效
	ExpiresAt  *time.Time
	Tombstoned bool
	Version    int
}

// Item 是召回结果的一条。
type Item struct {
	Kind            string          `json:"kind"`
	Value           json.RawMessage `json:"value,omitempty"`
	Purpose         string          `json:"purpose"`
	RecalledBecause string          `json:"recalled_because"`
	ExpiresAt       *time.Time      `json:"expires_at"`
	NeedsReview     bool            `json:"needs_review"`
	ObjectID        string          `json:"-"`
}

// ValidTask 校验任务提示；未知提示按 general 处理，不报错也不扩大召回。
func ValidTask(t string) Task {
	switch Task(t) {
	case TaskFactLookup, TaskPreferenceUse, TaskGeneral:
		return Task(t)
	default:
		return TaskGeneral
	}
}

// KindRelated 是 kind → task 的静态映射。
//
// 表达类偏好只影响"怎么说"，因此在任何任务里都适用；
// 观赛类偏好只影响事实解释，不参与"帮我按偏好做选择"；
// 共同记录不能用来断言事实。
func KindRelated(kind string, task Task) bool {
	switch kind {
	case KindInfoDensity, KindSoundMode, KindLowMotionDefault, KindQuietDefault:
		return true
	case KindTeamPreference, KindExplainsTerms:
		return task == TaskFactLookup || task == TaskGeneral
	case KindSharedRecord:
		return task == TaskGeneral || task == TaskPreferenceUse
	default:
		return false
	}
}

// Eligible 判定单条对象此刻是否可以被提起。
func Eligible(o Object, task Task, now time.Time) bool {
	if !o.Active || o.Tombstoned || !o.Consented {
		return false
	}
	if o.ExpiresAt != nil && !o.ExpiresAt.After(now) {
		return false
	}
	return KindRelated(o.Kind, task)
}

// RecallReason 是"为什么这次提起"的固定文案，不拼接对象内容。
func RecallReason(kind string) string {
	switch kind {
	case KindInfoDensity:
		return "你在设置里选过信息密度的说法"
	case KindSoundMode:
		return "你在设置里选过声音方式"
	case KindLowMotionDefault:
		return "你在设置里选过低动态"
	case KindQuietDefault:
		return "你在设置里选过默认安静"
	case KindTeamPreference:
		return "你保存过主队偏好，用来过滤解释"
	case KindExplainsTerms:
		return "你选择过顺带解释术语"
	case KindSharedRecord:
		return "你自己保存过这一场的一条记录"
	default:
		return ""
	}
}

// Build 过滤出可召回条目，按 kind 排序保证结果稳定。
func Build(objects []Object, task Task, now time.Time) []Item {
	items := make([]Item, 0, len(objects))
	for _, o := range objects {
		if !Eligible(o, task, now) {
			continue
		}
		items = append(items, Item{
			Kind:            o.Kind,
			Value:           o.Value,
			Purpose:         o.Purpose,
			RecalledBecause: RecallReason(o.Kind),
			ExpiresAt:       o.ExpiresAt,
			NeedsReview:     o.ExpiresAt == nil,
		})
	}
	sort.SliceStable(items, func(i, j int) bool {
		if items[i].Kind == items[j].Kind {
			return false
		}
		return items[i].Kind < items[j].Kind
	})
	return items
}
