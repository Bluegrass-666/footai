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
}

func newProactiveState() *proactiveState {
	return &proactiveState{seen: map[string]bool{}}
}

type proactiveWatcher struct {
	dst    *delivery.Store
	src    *source.Client
	logger *slog.Logger

	mu       sync.Mutex
	sessions map[string]*proactiveState
}

func newProactiveWatcher(dst *delivery.Store, src *source.Client, logger *slog.Logger) *proactiveWatcher {
	return &proactiveWatcher{
		dst:      dst,
		src:      src,
		logger:   logger,
		sessions: map[string]*proactiveState{},
	}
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
	if !sess.AllowProactive {
		_, _ = w.dst.CancelSession(ctx, sessionID, "proactive_off")
		return
	}
	// 安静不再抑制文字提醒：安静只表示不闲聊、不出声，由客户端决定语音。
	if sess.State != "active" || sess.LowMotion ||
		sess.DisplayMode == "shared" {
		return
	}
	now := time.Now()
	if !sess.LastSeenAt.IsZero() && now.Sub(sess.LastSeenAt) < proactiveUserIdle {
		return
	}
	if safety, err := w.src.Safety(ctx, sess.MatchID); err != nil || safety.Proactive {
		return
	}
	snap, err := w.src.CompanionFacts(ctx, sess.MatchID, sessionID)
	if err != nil {
		return
	}
	if snap.Visibility != "eligible-for-this-session" || snap.State != "confirmed" {
		return
	}

	w.mu.Lock()
	st := w.sessions[sessionID]
	if st == nil {
		st = newProactiveState()
		w.sessions[sessionID] = st
	}
	st.matchID = sess.MatchID
	if !st.initialized {
		// 首次只建立基线，不为历史事件补发提醒。
		for _, ch := range snap.RecentChanges {
			st.seen[changeKey(ch)] = true
		}
		st.initialized = true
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
	delivered, lastDelivered := st.delivered, st.lastDelivered
	w.mu.Unlock()

	if len(fresh) == 0 {
		return
	}
	if delivered >= proactiveMax ||
		(!lastDelivered.IsZero() && now.Sub(lastDelivered) < proactiveMinGap) {
		w.logger.Info("proactive.suppressed", "session", sessionID, "reason", "quota")
		return
	}

	allowed := map[string]bool{}
	for _, k := range sess.ProactiveKinds {
		allowed[k] = true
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
	sort.Slice(cands, func(i, j int) bool { return cands[i].priority > cands[j].priority })
	best := cands[0]

	factVersion, err := parseFactVersion(snap.SnapshotVersion)
	if err != nil || factVersion <= 0 {
		return
	}
	reasonCode := "proactive_" + best.category
	if has, err := w.dst.HasReasonDelivery(ctx, sessionID, best.change.EventKey, reasonCode); err != nil || has {
		return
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
		Frontier:         eligibility.Frontier{Source: eligibility.Unknown},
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
			"reason", res.Reason, "mode", sess.SpoilerMode)
		return
	}

	copyText := proactiveCopyFor(best.change, snap.Score.Home, snap.Score.Away)
	if copyText == "" {
		return
	}
	eventKey := best.change.EventKey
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
		return
	}
	w.mu.Lock()
	st.delivered++
	st.lastDelivered = now
	w.mu.Unlock()
	w.logger.Info("proactive.delivered", "session", sessionID,
		"category", best.category, "event", eventKey, "copy_len", len([]rune(copyText)))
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
			return candidate{change: ch, category: "goal", priority: 4}, true
		case "card_event":
			if ch.Detail != nil && ch.Detail.Card == "red" && allowed["key_decision"] {
				return candidate{change: ch, category: "key_decision", priority: 3}, true
			}
		case "referee_decision":
			if allowed["key_decision"] && ch.Detail != nil {
				switch ch.Detail.Decision {
				case "penalty_awarded", "penalty_retracted", "var_review":
					return candidate{change: ch, category: "key_decision", priority: 3}, true
				}
			}
		case "substitution":
			if allowed["substitution"] {
				return candidate{change: ch, category: "substitution", priority: 2}, true
			}
		}
	}
	return candidate{}, false
}

func proactiveCopyFor(ch source.RecentChange, home, away *int) string {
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
		if home != nil && away != nil {
			return fmt.Sprintf("进球确认了，主队 %d:%d 客队。", *home, *away)
		}
		return "进球确认了，比分还在核对。"
	case "card_event":
		if ch.Detail != nil && ch.Detail.Card == "red" {
			return fmt.Sprintf("%s吃到红牌。", teamLabel(ch.Team))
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
