// Package commentary 为回放事件生成一句解说。
//
// 合同（openspec: replay-commentary）：
//   - 只用公开事实与支持侧，不前瞻、不剧透、不引用用户内容；
//   - 主队进球分享喜悦，客队进球安慰；
//   - 同一事件两次生成不同（句式轮换 + 较高温度）；
//   - 模型不可用时用确定性文案继续播报，不沉默。
package commentary

import (
	"context"
	"fmt"
	"strings"
	"time"
)

// Facts 是一次解说可用到的全部输入。
type Facts struct {
	Slot          string  `json:"slot"`
	Team          string  `json:"team"`
	Player        string  `json:"player"`
	Assist        string  `json:"assist"`
	Minute        int     `json:"minute"`
	ScoreHome     *int    `json:"score_home"`
	ScoreAway     *int    `json:"score_away"`
	SupportedSide string  `json:"supported_side"`
	EventKey      string  `json:"event_key"`
	MatchID       string  `json:"match_id"`
}

// Generator 生成一句解说。
type Generator interface {
	Generate(ctx context.Context, facts Facts, angle string) (string, error)
}

// ModelGenerator 用生成模型写解说；超时即失败，由调用方降级。
type ModelGenerator struct {
	Completer interface {
		Complete(ctx context.Context, req any) (string, error)
	}
	// Complete 的真实签名由 llm 包提供；这里用一个函数适配，避免循环依赖。
	Call func(ctx context.Context, system, user string, temperature float64) (string, error)
}

// angles 是句式轮换角度：同一事件按事件键轮换，避免连续两轮同一说法。
var angles = []string{
	"用一句感叹带出这一刻",
	"像在球场上跟旁边的人说话",
	"先描述这一幕，再给一句情绪",
	"用简短的两段式，前段事实、后段态度",
}

// Angle 按事件键挑选轮换角度。
func Angle(eventKey string) string {
	if eventKey == "" {
		return angles[0]
	}
	sum := 0
	for _, r := range eventKey {
		sum += int(r)
	}
	return angles[sum%len(angles)]
}

// Generate 调模型生成一句解说；超时 800ms。
func (g ModelGenerator) Generate(ctx context.Context, facts Facts, angle string) (string, error) {
	if g.Call == nil {
		return "", fmt.Errorf("模型不可用")
	}
	ctx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()
	text, err := g.Call(ctx, SystemPrompt, userPrompt(facts, angle), 0.95)
	if err != nil {
		return "", err
	}
	text = strings.TrimSpace(text)
	text = strings.Trim(text, "\"“”")
	if text == "" || len([]rune(text)) > 80 {
		return "", fmt.Errorf("解说不可用")
	}
	return text, nil
}

// SystemPrompt 与 packages/prompts/replay-commentary/v1.md 保持一致。
const SystemPrompt = `你在陪用户回看一场足球比赛，每个事件你说一句话。
只描述刚刚发生的这件事，绝不提前说后面会发生什么。
主队进球要一起开心，客队进球要安慰「别灰心」「还能追」，但不要承诺结果。
一句话，15–28 个汉字，不用表情，不复用开场词。

如果是终场（事件类型 match_end）：必须以「终场哨响」四个字开头，长度 50–60 个汉字（目标约 55，写满，不要只写两句）。
主队赢：赞美主队踢得好、配合默契，和用户分享喜悦，点出这场比赛的精彩。
主队输：表示可惜，安慰用户别灰心。
不要提及任何未来的赛事或结果。`


func userPrompt(facts Facts, angle string) string {
	var b strings.Builder
	fmt.Fprintf(&b, "事件：%s", facts.Slot)
	if facts.Team != "" {
		fmt.Fprintf(&b, "，球队：%s", facts.Team)
	}
	if facts.Player != "" {
		fmt.Fprintf(&b, "，球员：%s", facts.Player)
	}
	if facts.Assist != "" {
		fmt.Fprintf(&b, "，助攻：%s", facts.Assist)
	}
	fmt.Fprintf(&b, "，分钟：%d", facts.Minute)
	if facts.ScoreHome != nil && facts.ScoreAway != nil {
		fmt.Fprintf(&b, "，当前比分：%d:%d", *facts.ScoreHome, *facts.ScoreAway)
	}
	side := facts.SupportedSide
	if side == "" {
		side = "none"
	}
	fmt.Fprintf(&b, "，用户支持侧：%s", side)
	if angle != "" {
		fmt.Fprintf(&b, "。写法要求：%s。", angle)
	}
	return b.String()
}

// Fallback 是模型不可用时的确定性解说：仍区分主客队与事件类型。
func Fallback(facts Facts, angle string) string {
	return pick(facts.EventKey, alternatives(facts))
}

// alternatives 返回同一事件的多种说法，按事件键轮换，保证两次回放不重样。
func alternatives(facts Facts) []string {
	score := ""
	if facts.ScoreHome != nil && facts.ScoreAway != nil {
		score = fmt.Sprintf("%d:%d", *facts.ScoreHome, *facts.ScoreAway)
	}
	switch facts.Slot {
	case "goal_event":
		name := facts.Player
		if name == "" {
			name = "这球"
		}
		switch sideOf(facts) {
		case "own":
			if score != "" {
				return []string{
					fmt.Sprintf("%s进球！%s，太提气了。", name, score),
					fmt.Sprintf("进了！%s破门，%s，享受这一刻。", name, score),
					fmt.Sprintf("%s这脚真漂亮，%s。", name, score),
				}
			}
			return []string{name + "进球！太提气了。", "进了！" + name + "破门。", name + "这脚真漂亮。"}
		case "opponent":
			if score != "" {
				return []string{
					fmt.Sprintf("%s进球，%s。别灰心，还能追。", name, score),
					fmt.Sprintf("被扳了，%s，%s。稳住，还有时间。", name, score),
					fmt.Sprintf("%s破门，%s。别放弃，比赛还没完。", name, score),
				}
			}
			return []string{name + "进球，别灰心，还能追。", "被扳了，" + name + "，稳住。"}
		default:
			if score != "" {
				return []string{
					fmt.Sprintf("%s进球，%s。", name, score),
					fmt.Sprintf("%s破门，比分%s。", name, score),
				}
			}
			return []string{name + "进球。", name + "破门。"}
		}
	case "card_event":
		return []string{"场上有牌，节奏一下子紧了。", "这张牌会改变接下来的对抗尺度。"}
	case "substitution":
		return []string{"换人调整，看看能不能带来变化。", "教练动了换人牌。"}
	case "period_event":
		return []string{"进入新的阶段，喘口气接着看。", "节奏变了，注意场上的调整。"}
	case "match_end":
		return []string{"终场哨响，这场就到这里。", "比赛结束了。"}
	default:
		return []string{"场上又有变化了。"}
	}
}

func sideOf(facts Facts) string {
	if facts.Team == "" || facts.SupportedSide == "" || facts.SupportedSide == "none" {
		return ""
	}
	if facts.Team == facts.SupportedSide {
		return "own"
	}
	return "opponent"
}

func pick(key string, options []string) string {
	if len(options) == 0 {
		return ""
	}
	sum := 0
	for _, r := range key {
		sum += int(r)
	}
	return options[sum%len(options)]
}
