// 进球确认主动提醒：登记本场、轮询事实版本、按配额与资格生成模板投递。
//
// 约束（openspec: proactive-alert）：
//
//	· 双重开关：部署开关由 main 控制是否启动；会话级 allow_proactive 每次重读；
//	· 只对已确认进球；同一事实版本只投一次；重启后按投递表去重；
//	· 每场 ≤2 条、间隔 ≥90s、用户活跃 30s 内不发；
//	· 安静/仅文字/低动态/共享显示/暂停不主动；
//	· 防剧透由 eligibility 决定：strict 且进度未知时不发。
package main

import (
	"context"
	"fmt"
	"log/slog"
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
	proactiveMax      = 2
	proactiveTTL      = 60 * time.Second
	proactivePending  = 3 * time.Minute
)

type proactiveState struct {
	matchID       string
	initialized   bool
	version       string
	versionSeenAt time.Time
	home, away    *int
	pending       bool
	delivered     int
	lastDelivered time.Time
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

// Register 由投递列表读取调用：客户端轮询即登记本场。
func (w *proactiveWatcher) Register(sessionID string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if _, ok := w.sessions[sessionID]; !ok {
		w.sessions[sessionID] = &proactiveState{}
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

func (w *proactiveWatcher) tick(ctx context.Context, sessionID string) {
	// 只读会话：不刷新 last_seen_at，避免导演台自己把用户伪装成活跃。
	sess, err := w.src.SessionState(ctx, sessionID, sessionID)
	if err != nil {
		w.forget(sessionID)
		return
	}
	if !sess.AllowProactive {
		_, _ = w.dst.CancelSession(ctx, sessionID, "proactive_off")
		return
	}
	// 仅文字（静音）不阻止纯文字提醒；安静、低动态、结束与共享显示才抑制。
	if sess.State != "active" || sess.Quiet || sess.LowMotion ||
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
		st = &proactiveState{}
		w.sessions[sessionID] = st
	}
	st.matchID = sess.MatchID
	if !st.initialized {
		st.initialized = true
		st.version = snap.SnapshotVersion
		st.versionSeenAt = now
		st.home, st.away = snap.Score.Home, snap.Score.Away
		w.mu.Unlock()
		return
	}
	if snap.SnapshotVersion != st.version {
		prevH, prevA := st.home, st.away
		st.version = snap.SnapshotVersion
		st.versionSeenAt = now
		st.home, st.away = snap.Score.Home, snap.Score.Away
		st.pending = scoreIncreased(prevH, prevA, st.home, st.away)
	} else if st.pending && now.Sub(st.versionSeenAt) > proactivePending {
		st.pending = false
	}
	if !st.pending {
		w.mu.Unlock()
		return
	}
	if st.delivered >= proactiveMax ||
		(!st.lastDelivered.IsZero() && now.Sub(st.lastDelivered) < proactiveMinGap) {
		w.mu.Unlock()
		w.logger.Info("proactive.suppressed", "session", sessionID, "reason", "quota")
		return
	}
	confirmedAt := st.versionSeenAt
	home, away := st.home, st.away
	w.mu.Unlock()

	factVersion, err := parseFactVersion(snap.SnapshotVersion)
	if err != nil || factVersion <= 0 {
		return
	}
	if has, err := w.dst.HasFactVersion(ctx, sessionID, factVersion); err != nil || has {
		return
	}

	in := eligibility.Input{
		SessionID:        sessionID,
		MatchID:          sess.MatchID,
		Status:           eligibility.Confirmed,
		FactVersion:      factVersion,
		OccurredAt:       confirmedAt,
		ConfirmedAt:      confirmedAt,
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

	copyText := proactiveCopy(home, away)
	_, _, err = w.dst.Record(ctx, dstore.Record{
		SessionID:      sessionID,
		MatchID:        sess.MatchID,
		FactVersion:    factVersion,
		ControlVersion: sess.ControlVersion,
		SpoilerMode:    sess.SpoilerMode,
		FrontierSource: "unknown",
		Decision:       "deliver",
		ReasonCode:     "proactive_goal",
		ExpiresAt:      now.Add(proactiveTTL),
	}, delivery.EnqueueInput{
		Intent: delivery.IntentKeyFact,
		Level:  "F1",
		Copy:   &copyText,
	})
	if err != nil {
		w.logger.Warn("proactive.enqueue_failed", "session", sessionID, "err", err.Error())
		return
	}
	w.mu.Lock()
	st.pending = false
	st.delivered++
	st.lastDelivered = now
	w.mu.Unlock()
	w.logger.Info("proactive.delivered", "session", sessionID,
		"fact_version", factVersion, "copy_len", len([]rune(copyText)))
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

func proactiveCopy(home, away *int) string {
	if home != nil && away != nil {
		return fmt.Sprintf("进球确认了，主队 %d:%d 客队。", *home, *away)
	}
	return "进球确认了，比分还在核对。"
}
