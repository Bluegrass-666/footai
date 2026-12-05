// 回放开场白：用户点击回放成功后，生成一句短开场并入队。
//
// 约束（openspec: replay-commentary）：
//   - 以「点击回放」为授权，不读 allow_proactive；
//   - 只有真正新启动的回放才生成（409 已在跑由客户端跳过，服务端按 replay_id 再去重一次）；
//   - 10–20 个汉字，不提比分/球员/事件/赛果，不剧透；
//   - 模型不可用时用确定性文案，不沉默；共享显示不生成。
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"time"
	"unicode"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/director/internal/delivery"
	"example.com/football-companion/services/director/internal/source"
	dstore "example.com/football-companion/services/director/internal/store"
)

// replayOpeningTTL 是开场白的排队时效；用户很快就能看到，不需要长保留。
const replayOpeningTTL = 60 * time.Second

// openingFallbacks 按回放标识轮换，保证不同回放不总是同一句。
var openingFallbacks = []string{
	"开球了，一起看这场怎么走。",
	"坐好了？我们慢慢看。",
	"回放开始，先看两边节奏。",
	"别急，这场有的看。",
	"从第一分钟开始，陪你看着。",
}

// Opening 为一次新回放生成开场白并入队；同一次回放只生成一次。
func (w *proactiveWatcher) Opening(ctx context.Context, sessionID, replayID string) error {
	if replayID == "" {
		return fmt.Errorf("缺少回放标识")
	}
	sess, err := w.src.SessionState(ctx, sessionID, sessionID)
	if err != nil {
		return err
	}
	if sess.State != "active" || sess.DisplayMode == "shared" {
		return nil
	}

	w.mu.Lock()
	st := w.sessions[sessionID]
	if st == nil {
		st = newProactiveState()
		w.sessions[sessionID] = st
	}
	if st.openedReplayID == replayID {
		w.mu.Unlock()
		return nil
	}
	st.openedReplayID = replayID
	w.mu.Unlock()

	text := w.openingText(ctx, sess, replayID)
	if text == "" {
		w.resetOpening(sessionID, replayID)
		return fmt.Errorf("开场白不可用")
	}

	factVersion := 0
	if snap, err := w.src.CompanionFacts(ctx, sess.MatchID, sessionID); err == nil {
		if v, perr := parseFactVersion(snap.SnapshotVersion); perr == nil {
			factVersion = v
		}
	}
	key := "replay:open:" + replayID
	_, _, err = w.dst.Record(ctx, dstore.Record{
		SessionID:      sessionID,
		MatchID:        sess.MatchID,
		FactVersion:    factVersion,
		ControlVersion: sess.ControlVersion,
		SpoilerMode:    sess.SpoilerMode,
		FrontierSource: "unknown",
		Decision:       "deliver",
		ReasonCode:     "replay_open",
		ExpiresAt:      time.Now().Add(replayOpeningTTL),
	}, delivery.EnqueueInput{
		Intent:   delivery.IntentKeyFact,
		Level:    "F1",
		Copy:     &text,
		EventKey: &key,
	})
	if err != nil {
		w.resetOpening(sessionID, replayID)
		return err
	}
	w.logger.Info("replay_opening.enqueued", "session", sessionID,
		"replay_id", replayID, "copy_len", len([]rune(text)))
	return nil
}

// resetOpening 在生成或入队失败时释放去重标记，允许用户重试。
func (w *proactiveWatcher) resetOpening(sessionID, replayID string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if st := w.sessions[sessionID]; st != nil && st.openedReplayID == replayID {
		st.openedReplayID = ""
	}
}

func (w *proactiveWatcher) openingText(ctx context.Context, sess *source.Session, replayID string) string {
	key := "replay:open:" + replayID
	if w.commentary && w.commenter != nil {
		text, err := w.commenter.Comment(ctx, commentaryRequest{
			MatchID:       sess.MatchID,
			Slot:          "replay_start",
			EventKey:      key,
			SupportedSide: sideOrNone(sess.SupportedSide),
		})
		if err == nil {
			if t, ok := normalizeOpening(text); ok {
				return t
			}
		}
	}
	return openingFallback(key)
}

// normalizeOpening 清理模型输出并检查长度与事实边界：不出现数字（比分/分钟）。
func normalizeOpening(text string) (string, bool) {
	text = strings.TrimSpace(text)
	text = strings.Trim(text, "\"“”")
	text = strings.Join(strings.Fields(text), "")
	n := len([]rune(text))
	if n < 8 || n > 24 {
		return "", false
	}
	for _, r := range text {
		if unicode.IsDigit(r) {
			return "", false
		}
	}
	return text, true
}

func openingFallback(key string) string {
	sum := 0
	for _, r := range key {
		sum += int(r)
	}
	return openingFallbacks[sum%len(openingFallbacks)]
}

// handleReplayOpening 接收客户端「回放已启动」的通知；会话头必须与路径一致。
func handleReplayOpening(watcher *proactiveWatcher, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sessionID := r.PathValue("id")
		if sessionID == "" || r.Header.Get("X-Watch-Session") != sessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			return
		}
		var req struct {
			ReplayID string `json:"replay_id"`
		}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求体不合法")
			return
		}
		if watcher == nil {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
		defer cancel()
		if err := watcher.Opening(ctx, sessionID, strings.TrimSpace(req.ReplayID)); err != nil {
			logger.Warn("replay_opening.failed", "session", sessionID, "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "开场白暂时不可用")
			return
		}
		httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"queued": true})
	}
}
