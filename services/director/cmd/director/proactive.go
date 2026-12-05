// 主动提醒：登记本场、按事件变更 diff、按分类与优先级生成模板投递。
//
// 约束（openspec: proactive-alert / PR-2）：
//
//	· 部署开关由 main 控制；会话级 allow_proactive 与 proactive_kinds 每次重读；
//	· 只对登记的关键事件：进球、红牌、点球/VAR、已推送事件的更正/撤回；
//	· 更正只对已送达过原事件的会话产生；
//	· 每场 ≤3 条、间隔 ≥90s、用户活跃 30s 内不发；优先级 goal > key_decision > correction。
package main

import (
	"context"
	"fmt"
	"log/slog"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"example.com/football-companion/services/director/internal/delivery"
	"example.com/football-companion/services/director/internal/eligibility"
	"example.com/football-companion/services/director/internal/source"
	dstore "example.com/football-companion/services/director/internal/store"
)

const (
	proactiveInterval = 5 * time.Second
	proactiveMinGap   = 90 * time.Second
	proactiveUserIdle = 30 * time.Second
	proactiveMax      = 3
	proactiveTTL      = 60 * time.Second
)

type proactiveState struct {
	matchID       string
	initialized   bool
	seen          map[string]bool
	delivered     int
	lastDelivered time.Time
	// lastFactVersion 是上一次看到的快照版本；版本倒退说明本场被重置。
	lastFactVersion int
	// 预热：终场文案与它所属的那次回放。
	prewarmedReplay string
	prewarmedText   string
	// 开场白：已经为哪次回放生成过，重复点击不再生成。
	openedReplayID string
}

func newProactiveState() *proactiveState {
	return &proactiveState{seen: map[string]bool{}}
}

type proactiveWatcher struct {
	dst    *delivery.Store
	src    *source.Client
	logger *slog.Logger
	// 回放解说：与主动提醒并列的另一条路径，由 REPLAY_COMMENTARY 控制，
	// 不以 allow_proactive 为授权（用户点击回放即授权）。
	commentary bool
	commenter  *commentaryClient
	prewarm    bool
	// closingCopy 是 match_id → 固定终场结语；设置后该场不再走模型生成。
	closingCopy map[string]string

	mu       sync.Mutex
	sessions map[string]*proactiveState
}

func newProactiveWatcher(dst *delivery.Store, src *source.Client, logger *slog.Logger, commentary bool, commenter *commentaryClient, prewarm bool, closingCopy map[string]string) *proactiveWatcher {
	return &proactiveWatcher{
		dst:         dst,
		src:         src,
		logger:      logger,
		commentary:  commentary,
		commenter:   commenter,
		prewarm:     prewarm,
		closingCopy: closingCopy,
		sessions:    map[string]*proactiveState{},
	}
}

// fixedClosing 返回某场的固定终场结语；没有配置时返回 false。
func (w *proactiveWatcher) fixedClosing(matchID string) (string, bool) {
	if w.closingCopy == nil {
		return "", false
	}
	text := strings.TrimSpace(w.closingCopy[matchID])
	if text == "" {
		return "", false
	}
	return ensureClosingPrefix(text), true
}

// ensureClosingPrefix 保证结语以「终场哨响」开头：客户端靠这个前缀识别终场。
func ensureClosingPrefix(text string) string {
	text = strings.TrimSpace(text)
	if !strings.HasPrefix(text, "终场哨响") {
		text = "终场哨响，" + strings.TrimLeft(text, "，,。 ")
	}
	return text
}

func (w *proactiveWatcher) Register(sessionID string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if _, ok := w.sessions[sessionID]; !ok {
		w.sessions[sessionID] = newProactiveState()
	}
}

func (w *proactiveWatcher) forget(sessionID string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	delete(w.sessions, sessionID)
}

func (w *proactiveWatcher) snapshotIDs() []string {
	w.mu.Lock()
	defer w.mu.Unlock()
	ids := make([]string, 0, len(w.sessions))
	for id := range w.sessions {
		ids = append(ids, id)
	}
	return ids
}

func (w *proactiveWatcher) Run(ctx context.Context) {
	ticker := time.NewTicker(proactiveInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			for _, id := range w.snapshotIDs() {
				w.tick(ctx, id)
			}
		}
	}
}

type candidate struct {
	change   source.RecentChange
	category string
	priority int
}

func (w *proactiveWatcher) tick(ctx context.Context, sessionID string) {
	sess, err := w.src.SessionState(ctx, sessionID, sessionID)
	if err != nil {
		w.forget(sessionID)
		return
	}
	if !sess.AllowProactive && !w.commentary {
		_, _ = w.dst.CancelSession(ctx, sessionID, "proactive_off")
		return
	}
	// 安静不再抑制文字提醒：安静只表示不闲聊、不出声，由客户端决定语音。
	if sess.State != "active" || sess.LowMotion ||
		sess.DisplayMode == "shared" {
		return
	}
	now := time.Now()
	if safety, err := w.src.Safety(ctx, sess.MatchID); err != nil || safety.Proactive {
		return
	}
	snap, err := w.src.CompanionFacts(ctx, sess.MatchID, sessionID)
	if err != nil {
		return
	}

	w.mu.Lock()
	st := w.sessions[sessionID]
	if st == nil {
		st = newProactiveState()
		w.sessions[sessionID] = st
	}
	st.matchID = sess.MatchID

	// 回放前会重置本场，快照版本从 1 重新开始；事件键不变。
	// 这时必须丢掉「已播过」名单与基线，否则新一轮的事件会被当成重复全部跳过。
	if version, err := parseFactVersion(snap.SnapshotVersion); err == nil {
		if st.lastFactVersion > 0 && version < st.lastFactVersion {
			st.seen = map[string]bool{}
			st.initialized = false
			st.delivered = 0
			st.prewarmedReplay = ""
			st.prewarmedText = ""
		}
		st.lastFactVersion = version
	}

	if !st.initialized {
		// 首次只建立基线，不为历史事件补发提醒。
		for _, ch := range snap.RecentChanges {
			st.seen[changeKey(ch)] = true
		}
		st.initialized = true
		w.mu.Unlock()
		return
	}
	// 基线之后再判断可见与完整性：否则第一粒进球确认前，
	// 快照一直是 waiting，基线永远建立不起来，第一粒进球会被当成历史。
	if snap.Visibility != "eligible-for-this-session" || snap.State != "confirmed" {
		w.mu.Unlock()
		return
	}
	fresh := make([]source.RecentChange, 0, len(snap.RecentChanges))
	for _, ch := range snap.RecentChanges {
		key := changeKey(ch)
		if st.seen[key] {
			continue
		}
		st.seen[key] = true
		fresh = append(fresh, ch)
	}
	w.mu.Unlock()

	if len(fresh) == 0 {
		return
	}

	// 终场预热：进入最后 5 分钟后生成一次终场文案并合成，终场直接复用。
	if w.commentary && w.prewarm && w.commenter != nil {
		w.maybePrewarmClosing(ctx, sessionID, st, sess, snap)
	}

	allowed := map[string]bool{}
	for _, k := range sess.ProactiveKinds {
		allowed[k] = true
	}
	if w.commentary {
		// 回放解说覆盖每个事件，不看会话的主动提醒分类授权。
		for _, k := range []string{"goal", "key_decision", "card", "substitution", "stage", "correction"} {
			allowed[k] = true
		}
	}
	cands := make([]candidate, 0, len(fresh))
	for _, ch := range fresh {
		c, ok := classify(ch, allowed)
		if !ok {
			continue
		}
		if c.category == "correction" {
			// 更正只对已推送过原事件的会话产生。
			if has, err := w.dst.HasEventDelivery(ctx, sessionID, ch.EventKey); err != nil || !has {
				continue
			}
		}
		cands = append(cands, c)
	}
	if len(cands) == 0 {
		return
	}
	// 同一分钟可能有多条事件：按优先级再按账本位置依次播报，不丢事件。
	sort.SliceStable(cands, func(i, j int) bool {
		if cands[i].priority != cands[j].priority {
			return cands[i].priority > cands[j].priority
		}
		return cands[i].change.Position < cands[j].change.Position
	})

	goalScores := scoreByGoal(cands, snap.Score.Home, snap.Score.Away)

	factVersion, err := parseFactVersion(snap.SnapshotVersion)
	if err != nil || factVersion <= 0 {
		return
	}

	for _, c := range cands {
		reasonCode := "proactive_" + c.category
		if has, err := w.dst.HasReasonDelivery(ctx, sessionID, c.change.EventKey, reasonCode); err != nil || has {
			continue
		}
		in := eligibility.Input{
			SessionID:        sessionID,
			MatchID:          sess.MatchID,
			Status:           eligibility.Confirmed,
			FactVersion:      factVersion,
			OccurredAt:       now,
			ConfirmedAt:      now,
			Mode:             eligibility.Mode(sess.SpoilerMode),
			ControlVersion:   sess.ControlVersion,
			State:            eligibility.State(sess.State),
			Quiet:            false,
			Frontier:         frontierFor(w.commentary, now),
			SourceHealthy:    true,
			Class:            eligibility.ClassKeyFact,
			ExpiresAt:        now.Add(proactiveTTL),
			Now:              now,
			Proactive:        true,
			ProactiveAllowed: true,
		}
		res := eligibility.Evaluate(in, eligibility.DefaultConfig())
		if res.Decision != eligibility.Deliver {
			w.logger.Info("proactive.suppressed", "session", sessionID,
				"reason", res.Reason, "mode", sess.SpoilerMode, "event", c.change.EventKey)
			continue
		}
		home, away := snap.Score.Home, snap.Score.Away
		if score, ok := goalScores[c.change.EventKey]; ok {
			h, a := score[0], score[1]
			home, away = &h, &a
		}
		copyText := proactiveCopyForSide(c.change, home, away, sess.SupportedSide)
		if c.change.Slot == "match_end" {
			if fixed, ok := w.fixedClosing(sess.MatchID); ok {
				// 固定文案优先：该场不再走模型生成。
				copyText = fixed
			} else if st.prewarmedText != "" {
				// 终场必须与预热语音是同一段文字，否则缓存不命中。
				copyText = st.prewarmedText
			} else if text := w.commentaryText(ctx, sess, c, home, away); text != "" {
				copyText = text
			}
		} else if text := w.commentaryText(ctx, sess, c, home, away); text != "" {
			copyText = text
		}
		if copyText == "" {
			continue
		}
		eventKey := c.change.EventKey
		_, _, err = w.dst.Record(ctx, dstore.Record{
			SessionID:      sessionID,
			MatchID:        sess.MatchID,
			FactVersion:    factVersion,
			ControlVersion: sess.ControlVersion,
			SpoilerMode:    sess.SpoilerMode,
			FrontierSource: "unknown",
			Decision:       "deliver",
			ReasonCode:     reasonCode,
			ExpiresAt:      now.Add(proactiveTTL),
		}, delivery.EnqueueInput{
			Intent:   delivery.IntentKeyFact,
			Level:    "F1",
			Copy:     &copyText,
			EventKey: &eventKey,
		})
		if err != nil {
			w.logger.Warn("proactive.enqueue_failed", "session", sessionID, "err", err.Error())
			continue
		}
		w.mu.Lock()
		st.delivered++
		st.lastDelivered = now
		w.mu.Unlock()
		w.logger.Info("proactive.delivered", "session", sessionID,
			"category", c.category, "event", eventKey, "copy_len", len([]rune(copyText)))
	}
}

func changeKey(ch source.RecentChange) string {
	return ch.EventKey + "|" + ch.Status
}

func classify(ch source.RecentChange, allowed map[string]bool) (candidate, bool) {
	switch ch.Status {
	case "corrected", "retracted":
		if !allowed["correction"] {
			return candidate{}, false
		}
		return candidate{change: ch, category: "correction", priority: 1}, true
	case "confirmed":
		switch ch.Slot {
		case "goal_event":
			if !allowed["goal"] {
				return candidate{}, false
			}
			return candidate{change: ch, category: "goal", priority: 5}, true
		case "card_event":
			if ch.Detail == nil {
				break
			}
			if ch.Detail.Card == "red" && allowed["key_decision"] {
				return candidate{change: ch, category: "key_decision", priority: 4}, true
			}
			if allowed["card"] {
				return candidate{change: ch, category: "card", priority: 3}, true
			}
		case "referee_decision":
			if allowed["key_decision"] && ch.Detail != nil {
				switch ch.Detail.Decision {
				case "penalty_awarded", "penalty_retracted", "var_review":
					return candidate{change: ch, category: "key_decision", priority: 4}, true
				}
			}
		case "substitution":
			if allowed["substitution"] {
				return candidate{change: ch, category: "substitution", priority: 2}, true
			}
		case "period_event":
			if allowed["stage"] {
				return candidate{change: ch, category: "stage", priority: 6}, true
			}
		case "match_end":
			// 终场结语排在所有事件之后（priority 0）。
			if allowed["stage"] {
				return candidate{change: ch, category: "stage", priority: 0}, true
			}
		}
	}
	return candidate{}, false
}

// 终场结语约 30 字，按主队胜负给不同态度；必须以「终场哨响」开头，
// 客户端靠这个前缀识别终场并收束回放状态。
const (
	matchEndHomeWinCopy  = "终场哨响，主队今天踢得真好，传接配合默契，攻防都踢出了气势，这场胜利看得太过瘾了！"
	matchEndHomeLoseCopy = "终场哨响，主队这场有些可惜，拼到最后还是差一点，别灰心，下一场再把胜利拿回来。"
	matchEndDrawCopy     = "终场哨响，双方都拼到了最后，节奏紧凑、对抗激烈，这场平局同样看得人热血沸腾。"
)

// matchEndCopyFor 按主队胜/负/平给出结语；比分未知时用中性版本。
func matchEndCopyFor(home, away *int) string {
	if home == nil || away == nil {
		return matchEndDrawCopy
	}
	switch {
	case *home > *away:
		return matchEndHomeWinCopy
	case *home < *away:
		return matchEndHomeLoseCopy
	default:
		return matchEndDrawCopy
	}
}

// proactiveCopyForSide 在事实文案外加一层情绪：只对已确认进球生效，
// 事实片段仍由 proactiveCopyFor 从快照生成，偏好不参与比分或归属。
func proactiveCopyForSide(ch source.RecentChange, home, away *int, side *string) string {
	base := proactiveCopyFor(ch, home, away)
	if base == "" || ch.Status != "confirmed" || ch.Slot != "goal_event" {
		return base
	}
	if side == nil || *side == "" || *side == "none" || ch.Team == nil {
		return base
	}
	if *side == *ch.Team {
		return "太好了！" + base
	}
	// 对方进球：鼓励但不断言结果，队名与比分保持事实口径。
	return "别灰心，还有时间。" + base
}

func proactiveCopyFor(ch source.RecentChange, home, away *int) string {
	if ch.Slot == "match_end" && ch.Status == "confirmed" {
		return matchEndCopyFor(home, away)
	}
	switch ch.Status {
	case "corrected":
		if ch.Slot == "goal_event" && home != nil && away != nil {
			return fmt.Sprintf("此前那条已更正，现比分 %d:%d。", *home, *away)
		}
		return "此前那条已更正。"
	case "retracted":
		return "此前那条已撤回。"
	}
	switch ch.Slot {
	case "goal_event":
		scorer, assist := "", ""
		if ch.Detail != nil {
			scorer, assist = ch.Detail.Player, ch.Detail.Assist
		}
		// 有名有姓就说人：球员与助攻都来自已确认事件载荷，不猜、不补。
		if scorer != "" && home != nil && away != nil {
			if assist != "" {
				return fmt.Sprintf("%s进球，%s助攻，主队 %d:%d 客队。",
					scorer, assist, *home, *away)
			}
			return fmt.Sprintf("%s进球，主队 %d:%d 客队。", scorer, *home, *away)
		}
		if home != nil && away != nil {
			return fmt.Sprintf("进球确认了，主队 %d:%d 客队。", *home, *away)
		}
		return "进球确认了，比分还在核对。"
	case "card_event":
		if ch.Detail == nil {
			return ""
		}
		switch ch.Detail.Card {
		case "red":
			return fmt.Sprintf("%s吃到红牌。", teamLabel(ch.Team))
		case "yellow":
			return fmt.Sprintf("%s%s吃到黄牌。", teamLabel(ch.Team), ch.Detail.Player)
		case "second_yellow":
			return fmt.Sprintf("%s%s两黄变红。", teamLabel(ch.Team), ch.Detail.Player)
		}
	case "referee_decision":
		if ch.Detail == nil {
			return ""
		}
		switch ch.Detail.Decision {
		case "penalty_awarded":
			return fmt.Sprintf("判了点球，%s。", teamLabel(ch.Team))
		case "penalty_retracted":
			return "刚才的点球判罚被撤销了。"
		case "var_review":
			return "VAR 正在复核一次判罚。"
		}
	case "period_event":
		if ch.Detail == nil {
			return ""
		}
		switch ch.Detail.Phase {
		case "half_time":
			return "上半场结束，进入中场休息。"
		case "stoppage":
			if ch.Detail.Half == 2 {
				return "下半场进入补时阶段。"
			}
			return "上半场进入补时阶段。"
		}
	case "substitution":
		if ch.Detail == nil || ch.Detail.PlayerIn == "" || ch.Detail.PlayerOut == "" {
			return ""
		}
		return fmt.Sprintf("%s换人：%s 上，%s 下。",
			teamLabel(ch.Team), ch.Detail.PlayerIn, ch.Detail.PlayerOut)
	}
	return ""
}

func teamLabel(team *string) string {
	if team == nil {
		return "场上"
	}
	switch *team {
	case "home":
		return "主队"
	case "away":
		return "客队"
	default:
		return "场上"
	}
}

func scoreIncreased(prevH, prevA, home, away *int) bool {
	if prevH == nil || prevA == nil || home == nil || away == nil {
		return false
	}
	return *home > *prevH || *away > *prevA
}

func parseFactVersion(v string) (int, error) {
	return strconv.Atoi(strings.TrimPrefix(strings.TrimSpace(v), "fact-v"))
}

// scoreByGoal 给同一轮的多粒进球还原各自比分。
// 快照只有最终比分；按位置从后往前减球，得到每粒球打进时的比分。
func scoreByGoal(cands []candidate, home, away *int) map[string][2]int {
	out := map[string][2]int{}
	if home == nil || away == nil {
		return out
	}
	ordered := make([]candidate, 0, len(cands))
	for _, c := range cands {
		if c.category == "goal" && c.change.Status == "confirmed" {
			ordered = append(ordered, c)
		}
	}
	sort.SliceStable(ordered, func(i, j int) bool {
		return ordered[i].change.Position < ordered[j].change.Position
	})
	curH, curA := *home, *away
	for i := len(ordered) - 1; i >= 0; i-- {
		out[ordered[i].change.EventKey] = [2]int{curH, curA}
		if ordered[i].change.Team != nil && *ordered[i].change.Team == "away" {
			if curA > 0 {
				curA--
			}
		} else if curH > 0 {
			curH--
		}
	}
	return out
}

// minuteOf 取出事件分钟；缺省按 0 处理（解说仍可生成）。
func minuteOf(ch source.RecentChange) int {
	if ch.Minute != nil {
		return *ch.Minute
	}
	return 0
}

func sideOrNone(side *string) string {
	if side == nil || *side == "" {
		return "none"
	}
	return *side
}

// frontierFor 给回放解说一个已知前沿：用户此刻就在看这场的已确认事实，
// 不涉及任何未来事件。主动提醒沿用原来的"未知"保守口径。
func frontierFor(commentary bool, now time.Time) eligibility.Frontier {
	if commentary {
		return eligibility.Frontier{Source: eligibility.FromSession, At: now}
	}
	return eligibility.Frontier{Source: eligibility.Unknown}
}

// commentaryText 让陪看端生成一段事件解说；未开启或生成失败时返回空串，
// 调用方保留模板文案。终场结语统一补齐「终场哨响」前缀。
func (w *proactiveWatcher) commentaryText(ctx context.Context, sess *source.Session, c candidate, home, away *int) string {
	if !w.commentary || w.commenter == nil {
		return ""
	}
	req := commentaryRequest{
		MatchID:       sess.MatchID,
		Slot:          c.change.Slot,
		Minute:        minuteOf(c.change),
		SupportedSide: sideOrNone(sess.SupportedSide),
		EventKey:      c.change.EventKey,
		ScoreHome:     home,
		ScoreAway:     away,
	}
	if c.change.Team != nil {
		req.Team = *c.change.Team
	}
	if c.change.Detail != nil {
		req.Player = c.change.Detail.Player
		req.Assist = c.change.Detail.Assist
		if req.Player == "" {
			req.Player = c.change.Detail.PlayerIn
		}
	}
	text, err := w.commenter.Comment(ctx, req)
	if err != nil || text == "" {
		w.logger.Info("commentary.fallback", "session", sess.SessionID, "event", c.change.EventKey)
		return ""
	}
	if c.change.Slot == "match_end" {
		text = ensureClosingPrefix(text)
	}
	return text
}

// maybePrewarmClosing 在最后 5 分钟生成终场文案并预热语音；同一 replay_id 只做一次。
func (w *proactiveWatcher) maybePrewarmClosing(ctx context.Context, sessionID string, st *proactiveState, sess *source.Session, snap *source.CompanionSnapshot) {
	status, err := fetchReplayStatus(ctx, sess.MatchID)
	if err != nil || !shouldPrewarm(status) {
		return
	}
	w.mu.Lock()
	already := st.prewarmedReplay == status.ReplayID && st.prewarmedText != ""
	w.mu.Unlock()
	if already {
		return
	}

	text, fixed := w.fixedClosing(sess.MatchID)
	if !fixed {
		if w.commenter == nil {
			return
		}
		req := commentaryRequest{
			MatchID:       sess.MatchID,
			Slot:          "match_end",
			SupportedSide: sideOrNone(sess.SupportedSide),
			EventKey:      "end:finished",
			ScoreHome:     snap.Score.Home,
			ScoreAway:     snap.Score.Away,
		}
		var err error
		text, err = w.commenter.Comment(ctx, req)
		if err != nil || text == "" {
			w.logger.Info("closing_prewarm.text_failed", "session", sessionID, "match", sess.MatchID)
			return
		}
		text = ensureClosingPrefix(text)
	}

	w.mu.Lock()
	st.prewarmedReplay = status.ReplayID
	st.prewarmedText = text
	w.mu.Unlock()

	go func() {
		if err := warmSpeech(context.Background(), text); err != nil {
			w.logger.Info("closing_prewarm.audio_failed", "session", sessionID, "match", sess.MatchID)
			return
		}
		w.logger.Info("closing_prewarm.ready", "session", sessionID, "match", sess.MatchID, "copy_len", len([]rune(text)))
	}()
}
