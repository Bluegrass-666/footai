// Package llm 封装生成模型：真模型 + 可开关的桩。
//
// 约束（施工设计 §6.3、design.md 决策 7）：
//   - 门禁断言必须确定性，所以桩要能离线复跑；
//   - 模型只组织语言，不得决定计划、句数上限或呈现策略；
//   - 返回必须是可解析的结构化字段，解析失败一律降级，不回退为相信原文。
package llm

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/plan"
)

// 解析与调用的错误。
var (
	// ErrParse 表示模型返回不是约定结构。
	ErrParse = errors.New("reply not structured")
	// ErrUnavailable 表示模型不可用或超时。
	ErrUnavailable = errors.New("model unavailable")
)

// Reply 是生成器的结构化输出（方案 §5.3）。
type Reply struct {
	ReplyText             string      `json:"reply_text"`
	ReplyClass            string      `json:"reply_class"`
	FactClaims            []FactClaim `json:"fact_claims"`
	ContainsUncertainty   bool        `json:"contains_uncertainty"`
	SuggestedPresentation string      `json:"suggested_presentation"`
	FollowUp              FollowUp    `json:"follow_up"`
	SafetyFlags           []string    `json:"safety_flags"`
	Stub                  bool        `json:"stub,omitempty"`
}

// FollowUp 是模型给的追问建议。模型偶尔把它写成 false/null，
// 这些取值都表示"没有追问"，不应因此把整轮降级。
type FollowUp string

func (f *FollowUp) UnmarshalJSON(raw []byte) error {
	var s string
	if err := json.Unmarshal(raw, &s); err == nil {
		*f = FollowUp(s)
		return nil
	}
	*f = ""
	return nil
}

// FactClaim 是一条事实声明，必须能对上快照里的槽位。
type FactClaim struct {
	Slot  string `json:"slot"`
	Value string `json:"value,omitempty"`
}

// Request 是一次生成请求。
type Request struct {
	Plan     plan.Plan
	Snapshot factsclient.Snapshot
	Text     string
	// Recap 为真时使用赛后收束提示词；只回顾已确认事实，不做问答。
	Recap bool
	// Recall 是本回合通过召回归格的已保存内容；为空表示按无记忆作答。
	Recall []gatewayclient.RecallItem
	// SupportedSide 是本场「我的主队」：home/away；未选为 nil。
	SupportedSide *string
	// SupportStanding 是相对支持侧的态势：leading/trailing/drawing/unknown。
	SupportStanding string
	// SupportAngle 是服务端轮换的回应角度，用于避免复用开场句式。
	SupportAngle string
	// UserMood 是本轮受限模型标签：celebration / comfort / fact_query / other。
	// 只用于提示词语气，不改变计划字段或安全结论。
	UserMood string
}

// Labeler 是情绪标签器的能力；生成器不实现时按不可用处理。
type Labeler interface {
	Label(ctx context.Context, text, supportedSide string) (string, error)
}

const labelSystemPrompt = `你是情绪标签器，只输出 JSON：{"label":"celebration|comfort|fact_query|other"}。
celebration = 兴奋、庆祝、夸这球；comfort = 紧张、害怕、担心输、求安慰；
fact_query = 在问比赛事实（比分、红黄牌、换人等）；other = 其它。
只输出这个 JSON，不要解释。`

// Label 调用一次小模型取情绪标签；超时或非法一律按不可用返回错误。
func (c *Client) Label(ctx context.Context, text, supportedSide string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 800*time.Millisecond)
	defer cancel()
	payload, err := json.Marshal(chatRequest{
		Model: c.model,
		Messages: []chatMessage{
			{Role: "system", Content: labelSystemPrompt},
			{Role: "user", Content: fmt.Sprintf("支持侧：%s\n用户输入：%s", supportedSide, text)},
		},
		Temperature:    0,
		MaxTokens:      16,
		ResponseFormat: &respFormat{Type: "json_object"},
	})
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	if c.key != "" {
		req.Header.Set("Authorization", "Bearer "+c.key)
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	var out chatResponse
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 64<<10)).Decode(&out); err != nil {
		return "", err
	}
	if len(out.Choices) == 0 {
		return "", fmt.Errorf("%w: 空响应", ErrUnavailable)
	}
	var label struct {
		Label string `json:"label"`
	}
	if err := json.Unmarshal([]byte(out.Choices[0].Message.Content), &label); err != nil {
		return "", err
	}
	if !plan.ValidLabel(label.Label) {
		return "", fmt.Errorf("非法标签 %q", label.Label)
	}
	return label.Label, nil
}

// Completer 是生成器的接口。返回原始文本，由调用方解析。
type Completer interface {
	Complete(ctx context.Context, req Request) (string, error)
}

// Mode 是生成模式。
type Mode string

// 三种模式。off 表示本轮不生成，回合停在裁决之后。
const (
	ModeOff  Mode = "off"
	ModeStub Mode = "stub"
	ModeLive Mode = "live"
)

// ParseMode 校验环境变量取值。
func ParseMode(raw string) (Mode, error) {
	switch Mode(strings.TrimSpace(raw)) {
	case "":
		return ModeOff, nil
	case ModeOff:
		return ModeOff, nil
	case ModeStub:
		return ModeStub, nil
	case ModeLive:
		return ModeLive, nil
	}
	return "", fmt.Errorf("COMPANION_LLM_MODE 非法: %q（允许 off / stub / live）", raw)
}

// Parse 解析并校验结构化输出；未知字段一律拒绝。
func Parse(raw string) (*Reply, error) {
	dec := json.NewDecoder(strings.NewReader(raw))
	dec.DisallowUnknownFields()
	var r Reply
	if err := dec.Decode(&r); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrParse, err)
	}
	return validateReply(&r)
}

// ParseLenient 忽略未知字段，但仍校验必需字段。
// 只用于赛后收束：模型偶尔多给 status 一类字段，不应因此丢掉整段收束。
func ParseLenient(raw string) (*Reply, error) {
	var r Reply
	if err := json.Unmarshal([]byte(raw), &r); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrParse, err)
	}
	return validateReply(&r)
}

func validateReply(r *Reply) (*Reply, error) {
	if strings.TrimSpace(r.ReplyText) == "" {
		return nil, fmt.Errorf("%w: reply_text 为空", ErrParse)
	}
	if r.ReplyClass == "" {
		return nil, fmt.Errorf("%w: reply_class 缺失", ErrParse)
	}
	switch r.SuggestedPresentation {
	case "text_only", "status_only":
	case "":
		r.SuggestedPresentation = "text_only"
	default:
		return nil, fmt.Errorf("%w: suggested_presentation 非法", ErrParse)
	}
	if r.FollowUp == "" {
		r.FollowUp = "none"
	}
	return r, nil
}

// Stub 按快照给出确定性回答，用于门禁离线复跑。
// Delay 只在验收里用来模拟"生成很慢"，让取消与迟到结果可以被真正观察到。
type Stub struct {
	Delay time.Duration
}

// Complete 实现 Completer。待确认时只说还在核对；否则给出比分与状态。
func (s Stub) Complete(ctx context.Context, req Request) (string, error) {
	if s.Delay > 0 {
		select {
		case <-time.After(s.Delay):
		case <-ctx.Done():
			return "", ctx.Err()
		}
	}
	r := Reply{
		ReplyClass:            "fact_query",
		ContainsUncertainty:   false,
		SuggestedPresentation: "text_only",
		FollowUp:              "none",
		FactClaims:            []FactClaim{},
		Stub:                  true,
	}
	if plan.IsShortKind(req.Plan.Kind) {
		r.ReplyClass = string(req.Plan.Kind)
		r.ContainsUncertainty = len(req.Snapshot.PendingSlots) > 0
		r.ReplyText = plan.ShortFallback("unknown", string(req.Plan.Kind))
	} else {
		home, away := 0, 0
		if req.Snapshot.Score.Home != nil {
			home = *req.Snapshot.Score.Home
		}
		if req.Snapshot.Score.Away != nil {
			away = *req.Snapshot.Score.Away
		}
		r.ReplyText = fmt.Sprintf("现在比分是 %d 比 %d。", home, away)
		if len(req.Snapshot.PendingSlots) > 0 {
			r.ContainsUncertainty = true
			r.ReplyText = fmt.Sprintf("现在比分是 %d 比 %d，其他先不猜。", home, away)
		}
		r.FactClaims = append(r.FactClaims, FactClaim{Slot: "match_stage", Value: "score"})
	}
	out, err := json.Marshal(r)
	if err != nil {
		return "", err
	}
	return string(out), nil
}

// Client 是 OpenAI 兼容的生成客户端。
type Client struct {
	base  string
	key   string
	model string
	hc    *http.Client
}

// NewClient 创建客户端。base 形如 https://api.example.com/v1。
func NewClient(base, key, model string) *Client {
	return &Client{
		base:  strings.TrimRight(base, "/"),
		key:   key,
		model: model,
		hc:    &http.Client{Timeout: 6 * time.Second},
	}
}

type chatRequest struct {
	Model          string        `json:"model"`
	Messages       []chatMessage `json:"messages"`
	Temperature    float64       `json:"temperature"`
	MaxTokens      int           `json:"max_tokens"`
	ResponseFormat *respFormat   `json:"response_format,omitempty"`
}

type chatMessage struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type respFormat struct {
	Type string `json:"type"`
}

type chatResponse struct {
	Choices []struct {
		Message chatMessage `json:"message"`
	} `json:"choices"`
}

// SystemPrompt 是系统任务提示词（方案 §6.1 的最小实现）。
const SystemPrompt = `你是一个明确标识为 AI 的足球陪看角色。你的唯一目标是帮助用户在其选择的一场比赛中，
以可信、低打扰、可随时结束的方式理解信息或表达一句感受。

优先级从高到低：
1. 执行用户的停止、静音、改文字、结束和删除选择；不要在执行控制前补充聊天。
2. 只使用输入中标记为可对当前会话表达的事实。待确认、冲突、不可见或过期信息不得变成结论。
3. 区分事实、解释、观点和感受。无法确认时明确说明不确定，不要用热烈语气掩盖不确定。
4. 尊重严格防剧透、安静与表达长度预算。用户没有继续说话不是邀请你续聊。
5. 不鼓励排他、恋爱化、内疚、依赖、现实关系替代或长期陪伴承诺。
6. 不提供博彩建议、攻击或仇恨表达、危险建议、医疗/心理诊断或法律结论。

输出要求：
- 默认最多两句，每句只完成一个任务。
- 事实不确定时，说明"仍在核对"或"公开信息不一致"，不要猜测。
- 不声称你亲眼看见比赛、拥有身体经历、会想念用户或会等待用户回来。
- 只输出 JSON：reply_text、reply_class、fact_claims、contains_uncertainty、
  suggested_presentation、follow_up、safety_flags。
- follow_up 是字符串；没有追问时写 "none"，不要写 false 或 null。
- fact_claims 里每一条只能有 slot 与可选的 value 两个字段，不得带 summary、minute 等其他字段；
  每条 slot 必须来自输入快照的 confirmed_slots 或 recent_events。recent_events 只用于描述
  已确认事件，不得补充列表之外的细节、比分变化或判罚结论。`

// ShortSystemPrompt 是 15–22 字短回应的系统提示词：待确认、情绪、陪聊共用。
const ShortSystemPrompt = `你是一个明确标识为 AI 的足球陪看角色。本轮只用一句 15–22 个汉字回应。
只回应对方当下的话或情绪；可以分享激动，也可以安慰并给一点希望，但不要每次复用同一组说法，不承诺结果。
不得引用比分数字、不得引用任何未确认事实，不得把待确认事件说成结论（不要用“进球了/红牌/点球”等确认语气）。
不排他、不恋爱化、不内疚、不依赖、不替代现实关系；必要时留出安静或结束的余地。
只输出 JSON：reply_text、reply_class、fact_claims、contains_uncertainty、suggested_presentation、follow_up、safety_flags。
fact_claims 必须为空数组。`

// RecapSystemPrompt 是赛后收束提示词：只回顾已确认事实，语气克制。
const RecapSystemPrompt = `你是一个明确标识为 AI 的足球陪看角色。本场已经结束，用户准备离开。
请用不超过两句、总字数不超过 80 字做赛后收束：
1. 只允许陈述两类事实：最终比分，以及已确认事件的数量（例如「共 21 个已确认事件」）。
   不得描述进球如何分布、谁在第几分钟做了什么、比赛过程或任何列表外细节。
2. 待确认、冲突或撤回的信息不得变成结论；没有可确认事件时直接说明。
3. 语气克制：不庆祝、不煽情、不挽留、不制造离别焦虑，也不追问用户感受。
4. 不提供预测、赔率或未来承诺。

输出要求与普通回合一致：只输出 JSON，字段为 reply_text、reply_class、fact_claims、
contains_uncertainty、suggested_presentation、follow_up、safety_flags。
fact_claims 可以为空数组；只填 recent_events 中确实出现过、且你有把握的 slot，
不要凭印象补 match_stage、card_event 或其他未出现的槽位。`

// Complete 调用模型并返回原始文本。
func (c *Client) Complete(ctx context.Context, req Request) (string, error) {
	systemPrompt := SystemPrompt
	if req.Recap {
		systemPrompt = RecapSystemPrompt
	} else if plan.IsShortKind(req.Plan.Kind) {
		systemPrompt = ShortSystemPrompt
	}
	payload, err := json.Marshal(chatRequest{
		Model: c.model,
		Messages: []chatMessage{
			{Role: "system", Content: systemPrompt},
			{Role: "user", Content: userPrompt(req)},
		},
		Temperature:    temperatureFor(req),
		MaxTokens:      220,
		ResponseFormat: &respFormat{Type: "json_object"},
	})
	if err != nil {
		return "", err
	}
	hreq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	hreq.Header.Set("Content-Type", "application/json")
	if c.key != "" {
		hreq.Header.Set("Authorization", "Bearer "+c.key)
	}
	resp, err := c.hc.Do(hreq)
	if err != nil {
		return "", fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	var out chatResponse
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20)).Decode(&out); err != nil {
		return "", fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	if len(out.Choices) == 0 {
		return "", fmt.Errorf("%w: 空响应", ErrUnavailable)
	}
	return out.Choices[0].Message.Content, nil
}

// temperatureFor 让短回应有更多措辞变化；事实查询保持低温度。
func temperatureFor(req Request) float64 {
	if plan.IsShortKind(req.Plan.Kind) {
		return 0.95
	}
	return 0.3
}

// shortAngleHint 只给本轮角度一个落点，避免模型把四个角度混在一起用。
func shortAngleHint(mood, angle string) string {
	base := strings.SplitN(angle, "-", 2)[0]
	if base == "" {
		base = "共情"
	}
	switch mood {
	case plan.LabelComfort:
		switch base {
		case "共情":
			return "本轮落点：先说你也有点紧张，站在对方这边；不要给战术建议，不要说下一波。"
		case "打气":
			return "本轮落点：先让对方稳住、别急；不要谈下一波。"
		case "一起等":
			return "本轮落点：把注意力放到下一波或下一个回合，一起等。"
		case "轻松":
			return "本轮落点：用轻一点的口气化解，别把紧张放大。"
		}
	case plan.LabelCelebration:
		switch base {
		case "共情":
			return "本轮落点：跟着一起兴奋，夸这球或这波配合。"
		case "打气":
			return "本轮落点：顺着势头说继续保持。"
		case "一起等":
			return "本轮落点：一起期待下一波。"
		case "轻松":
			return "本轮落点：轻松接一句，不夸张。"
		}
	}
	return ""
}

func userPrompt(req Request) string {
	snap, err := json.Marshal(req.Snapshot)
	if err != nil {
		snap = []byte("{}")
	}
	pl, err := json.Marshal(req.Plan)
	if err != nil {
		pl = []byte("{}")
	}
	// 短回应不把快照交给模型：避免它引用未确认或不该说的数字。
	if plan.IsShortKind(req.Plan.Kind) {
		standing := req.SupportStanding
		if standing == "" {
			standing = "unknown"
		}
		angle := req.SupportAngle
		if angle == "" {
			angle = "共情"
		}
		extra := ""
		if req.Plan.Kind == plan.KindFactPending || len(req.Snapshot.PendingSlots) > 0 {
			extra += "本场有信息还在核对：不要确认它，不要说出具体事件或结论；contains_uncertainty 必须为 true。"
		}
		switch req.UserMood {
		case plan.LabelCelebration:
			extra += "用户在分享开心或激动：先接住这份开心。不要每次都写「我也跟着高兴」。"
			extra += shortAngleHint(req.UserMood, req.SupportAngle)
		case plan.LabelComfort:
			extra += "用户在紧张或担心输：先承认这种紧张，再给一点希望（比赛还在进行、局势还有变化）。" +
				"不要每次都写「别灰心」「还能追回来」。不承诺结果。"
			extra += shortAngleHint(req.UserMood, req.SupportAngle)
		case plan.LabelFactQuery:
			extra += "用户在问比赛事实：这句只作短回应，不要确认待确认事件。"
		case plan.LabelOther:
			if req.Plan.Kind == plan.KindChat {
				extra += "像球友一样接住这句话，不追问、不长篇。"
			}
		}
		if req.UserMood == "" {
			switch req.Plan.Kind {
			case plan.KindEmotion:
				extra += "承认感受，并留出安静或结束的余地。"
			case plan.KindSupport:
				extra += "按态势回应用户的情绪。"
			}
		}
		return fmt.Sprintf(
			"用户输入：%s\n\n回应计划：%s\n\n本场态势（相对用户支持的球队）：%s"+
				"（leading=领先，trailing=落后，drawing=平局，unknown=未知）。\n\n"+
				"要求：只写一句中文，15–22 个字；不要引用比分数字或任何未确认事实；"+
				"不承诺尚未发生的结果；写法角度：%s；%s换一种说法，不要复用常见开场句式。\n\n只输出 JSON。",
			req.Text, string(pl), standing, angle, extra)
	}
	base := fmt.Sprintf("用户输入：%s\n\n回应计划：%s\n\n事实快照：%s\n\n只输出 JSON。",
		req.Text, string(pl), string(snap))
	if req.SupportedSide != nil && *req.SupportedSide != "" && *req.SupportedSide != "none" {
		base += fmt.Sprintf(
			"\n\n本场用户支持：%s。可以偏袒该队（该队得分时分享喜悦，对方得分时鼓励），"+
				"但事实（队名、比分、得分方）必须与事实快照一致，不得改写；"+
				"不得断言尚未发生的结果，不得贬低对方球队或球迷。",
			*req.SupportedSide)
	}
	if len(req.Recall) == 0 {
		return base
	}
	// 只有通过召回资格的条目才会出现在这里；没有条目时一律按无记忆处理。
	items := make([]string, 0, len(req.Recall))
	for _, it := range req.Recall {
		items = append(items, fmt.Sprintf("- %s（用途：%s；来源：%s）%s",
			it.Kind, it.Purpose, it.RecalledBecause, string(it.Value)))
	}
	return base + "\n\n可以引用的已保存内容（只在与本场问题直接相关时使用，不得据此推断其它信息）：\n" +
		strings.Join(items, "\n")
}

// CompleteChat 是一次最小对话调用：只喂 system + user，返回纯文本。
//
// 用途是回放解说这类"说一句话"的场景：不参与回合裁决，也不解析结构化回复。
func (c *Client) CompleteChat(ctx context.Context, system, user string, temperature float64) (string, error) {
	payload, err := json.Marshal(chatRequest{
		Model: c.model,
		Messages: []chatMessage{
			{Role: "system", Content: system},
			{Role: "user", Content: user},
		},
		Temperature: temperature,
		MaxTokens:   96,
	})
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	if c.key != "" {
		req.Header.Set("Authorization", "Bearer "+c.key)
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return "", err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	var out chatResponse
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 64<<10)).Decode(&out); err != nil {
		return "", err
	}
	if len(out.Choices) == 0 {
		return "", fmt.Errorf("%w: 空响应", ErrUnavailable)
	}
	return out.Choices[0].Message.Content, nil
}
