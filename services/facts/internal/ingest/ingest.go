// Package ingest 定义来源适配器合同与 fixture 读取。
//
// 46 号 §4：适配器只保留来源差异、拒绝不完整资料、输出最小候选；
// 未知映射保持 unknown，不猜球队、场次或状态。
package ingest

import (
	"encoding/json"
	"fmt"
	"os"
	"time"
)

// Competition 是 fixture 中的赛事。
type Competition struct {
	ExternalID string `json:"external_id"`
	Name       string `json:"name"`
	Season     string `json:"season"`
}

// Team 是 fixture 中的球队。
type Team struct {
	ExternalID string `json:"external_id"`
	Name       string `json:"name"`
	ShortName  string `json:"short_name"`
}

// Match 是 fixture 中的场次输入。
type Match struct {
	ExternalID      string `json:"external_id"`
	CompetitionID   string `json:"competition_id"`
	HomeTeamID      string `json:"home_team_id"`
	AwayTeamID      string `json:"away_team_id"`
	Kickoff         string `json:"kickoff"`
	PreviousKickoff string `json:"previous_kickoff"`
	Timezone        string `json:"timezone"`
	Status          string `json:"status"`

	// 解析结果
	KickoffAt         *time.Time `json:"-"`
	PreviousKickoffAt *time.Time `json:"-"`
	TimeStatus        string     `json:"-"`
}

// Fixture 是一次静态赛程输入。
type Fixture struct {
	SourceID      string        `json:"source_id"`
	SourceVersion string        `json:"source_version"`
	FetchedAt     time.Time     `json:"fetched_at"`
	Competitions  []Competition `json:"competitions"`
	Teams         []Team        `json:"teams"`
	Matches       []Match       `json:"matches"`
}

var allowedStatus = map[string]bool{
	"scheduled": true, "live": true, "finished": true,
	"postponed": true, "cancelled": true, "interrupted": true,
}

// Load 读取并校验 fixture；错误时拒绝整个刷新，不做部分修正。
func Load(path string) (*Fixture, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("读取 fixture: %w", err)
	}
	var fx Fixture
	if err := json.Unmarshal(raw, &fx); err != nil {
		return nil, fmt.Errorf("解析 fixture: %w", err)
	}
	if fx.SourceID == "" || fx.SourceVersion == "" {
		return nil, fmt.Errorf("fixture 缺少 source_id 或 source_version")
	}
	if fx.FetchedAt.IsZero() {
		return nil, fmt.Errorf("fixture 缺少 fetched_at")
	}

	competitions := map[string]bool{}
	for _, c := range fx.Competitions {
		if c.ExternalID == "" || c.Name == "" {
			return nil, fmt.Errorf("赛事缺少标识或名称")
		}
		if competitions[c.ExternalID] {
			return nil, fmt.Errorf("赛事标识重复: %s", c.ExternalID)
		}
		competitions[c.ExternalID] = true
	}
	teams := map[string]bool{}
	for _, t := range fx.Teams {
		if t.ExternalID == "" || t.Name == "" {
			return nil, fmt.Errorf("球队缺少标识或名称")
		}
		if teams[t.ExternalID] {
			return nil, fmt.Errorf("球队标识重复: %s", t.ExternalID)
		}
		teams[t.ExternalID] = true
	}

	seenMatches := map[string]bool{}
	for i := range fx.Matches {
		m := &fx.Matches[i]
		if m.ExternalID == "" {
			return nil, fmt.Errorf("场次缺少 external_id")
		}
		if seenMatches[m.ExternalID] {
			return nil, fmt.Errorf("场次标识重复: %s", m.ExternalID)
		}
		seenMatches[m.ExternalID] = true
		if !competitions[m.CompetitionID] {
			return nil, fmt.Errorf("场次 %s 引用未知赛事 %s", m.ExternalID, m.CompetitionID)
		}
		if !teams[m.HomeTeamID] || !teams[m.AwayTeamID] {
			return nil, fmt.Errorf("场次 %s 引用未知球队", m.ExternalID)
		}
		if !allowedStatus[m.Status] {
			return nil, fmt.Errorf("场次 %s 状态未知: %s", m.ExternalID, m.Status)
		}
		if m.Kickoff != "" {
			t, err := time.Parse(time.RFC3339, m.Kickoff)
			if err != nil {
				return nil, fmt.Errorf("场次 %s 开球时间非法: %w", m.ExternalID, err)
			}
			m.KickoffAt = &t
		}
		if m.PreviousKickoff != "" {
			t, err := time.Parse(time.RFC3339, m.PreviousKickoff)
			if err != nil {
				return nil, fmt.Errorf("场次 %s 原定时间非法: %w", m.ExternalID, err)
			}
			m.PreviousKickoffAt = &t
		}
		switch {
		case m.KickoffAt == nil:
			m.TimeStatus = "unknown"
		case m.Timezone == "":
			m.TimeStatus = "tentative"
		default:
			m.TimeStatus = "confirmed"
		}
	}
	return &fx, nil
}
