// 赛后收束：用户显式结束、会话仍活动时生成不超过两句的已确认事实回顾。
//
// 约束（openspec: post-match-recap）：
//
//	· 只在用户显式结束意图时生成；超时结束不生成；
//	· 只引用快照比分与 recent_events；待确认不得断言；
//	· 正文不落库；内存短缓存只为同会话幂等；
//	· 模型失败、超时或门禁失败降级为固定收束。
package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gate"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
)

const (
	recapTTL      = 10 * time.Minute
	recapMaxChars = 80
)

type recapEntry struct {
	text      string
	degraded  bool
	version   string
	expiresAt time.Time
}

type recapResponse struct {
	SessionID           string  `json:"session_id"`
	Text                string  `json:"text"`
	Degraded            bool    `json:"degraded"`
	FactSnapshotVersion *string `json:"fact_snapshot_version"`
}

func (s *Server) handleRecap(w http.ResponseWriter, r *http.Request) {
	var req struct {
		SessionID string `json:"session_id"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求不合法")
		return
	}
	sessionID := strings.TrimSpace(req.SessionID)
	if sessionID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少本场会话")
		return
	}

	if e, ok := s.cachedRecap(sessionID); ok {
		writeRecap(w, sessionID, e)
		return
	}

	sess, err := s.cfg.Sessions.GetSession(r.Context(), sessionID)
	if errors.Is(err, gatewayclient.ErrSessionNotFound) {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "本场会话不存在")
		return
	}
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "COMPANION_CONTROL_UNAVAILABLE", "暂时无法确认本场状态")
		return
	}
	if sess.State != "active" {
		httpx.WriteError(w, r, http.StatusConflict, "COMPANION_SESSION_NOT_ACTIVE", "本场已经结束")
		return
	}

	snap, err := s.cfg.Facts.GetCompanionSnapshot(r.Context(), sess.MatchID, sessionID)
	if err != nil {
		e := recapEntry{
			text:      "本场结束了。比赛信息暂时读不到，先不猜。",
			degraded:  true,
			expiresAt: s.now().Add(recapTTL),
		}
		s.storeRecap(sessionID, e)
		writeRecap(w, sessionID, e)
		return
	}

	text, degraded := s.generateRecap(r.Context(), sess, snap)
	e := recapEntry{
		text:      text,
		degraded:  degraded,
		version:   snap.SnapshotVersion,
		expiresAt: s.now().Add(recapTTL),
	}
	s.storeRecap(sessionID, e)
	writeRecap(w, sessionID, e)
}

func (s *Server) generateRecap(ctx context.Context, sess *gatewayclient.Session, snap *factsclient.Snapshot) (string, bool) {
	fixed := fixedRecap(*snap)
	if s.cfg.Mode == llm.ModeOff || s.cfg.LLM == nil {
		return fixed, true
	}

	p := plan.Build("recap-"+sess.SessionID, plan.KindRecap, snap.SnapshotVersion, sess.ControlVersion)
	raw, err := s.cfg.LLM.Complete(ctx, llm.Request{
		Plan:     p,
		Snapshot: *snap,
		Text:     "本场结束",
		Recap:    true,
	})
	if err != nil {
		s.cfg.Logger.Warn("recap.degraded", "reason", "model_error", "err", err.Error())
		return fixed, true
	}
	reply, err := llm.ParseLenient(raw)
	if err != nil {
		s.cfg.Logger.Warn("recap.degraded", "reason", "parse", "err", err.Error())
		return fixed, true
	}
	if !p.Permit.Valid(s.now()) {
		s.cfg.Logger.Warn("recap.degraded", "reason", "permit_expired")
		return fixed, true
	}
	// 收束的模型事实声明没有增量价值：正文由严格校验兜底，忽略 claims，
	// 避免模型多写一个槽位就整段降级。
	reply.FactClaims = nil
	out := gate.Evaluate(reply, p, *snap, true)
	if !out.Pass || out.State != "presented" {
		s.cfg.Logger.Warn("recap.degraded", "reason", "gate",
			"state", out.State, "detail", out.Reason,
			"chars", len([]rune(reply.ReplyText)))
		return fixed, true
	}
	if !validRecap(reply.ReplyText) {
		s.cfg.Logger.Warn("recap.degraded", "reason", "length",
			"chars", len([]rune(reply.ReplyText)))
		return fixed, true
	}
	if !strictRecapText(reply.ReplyText, *snap) {
		s.cfg.Logger.Warn("recap.degraded", "reason", "facts",
			"chars", len([]rune(reply.ReplyText)))
		return fixed, true
	}

	// 生成期间快照变化（更正/撤回）时不得使用旧结论。
	latest, err := s.cfg.Facts.GetCompanionSnapshot(ctx, sess.MatchID, sess.SessionID)
	if err != nil || latest.SnapshotVersion != snap.SnapshotVersion {
		s.cfg.Logger.Warn("recap.degraded", "reason", "fact_changed")
		return fixed, true
	}
	return strings.TrimSpace(reply.ReplyText), false
}

// validRecap 检查两句与 80 字上限。
func validRecap(text string) bool {
	t := strings.TrimSpace(text)
	if t == "" || utf8.RuneCountInString(t) > recapMaxChars {
		return false
	}
	sentences := 0
	for _, r := range t {
		switch r {
		case '。', '！', '？', '!', '?':
			sentences++
		}
	}
	return sentences <= 2
}

// 过程描述词：收束只允许比分与事件数量，出现这些词即视为越界。
var recapForbidden = []string{
	"分钟", "第", "上半场", "下半场", "补时", "换人", "进球", "点球",
	"红牌", "黄牌", "VAR", "各入", "球",
}

var recapScoreRe = regexp.MustCompile(`([0-9]+)\s*(?:[:：\-]|比)\s*([0-9]+)`)
var recapCountRe = regexp.MustCompile(`共\s*([0-9]+)\s*个已确认事件`)

// strictRecapText 校验收束正文只含比分与事件数量，且比分与快照一致。
func strictRecapText(text string, snap factsclient.Snapshot) bool {
	if snap.Score.Home == nil || snap.Score.Away == nil {
		return false
	}
	for _, w := range recapForbidden {
		if strings.Contains(text, w) {
			return false
		}
	}
	m := recapScoreRe.FindStringSubmatch(text)
	if m == nil {
		return false
	}
	home, err1 := strconv.Atoi(m[1])
	away, err2 := strconv.Atoi(m[2])
	if err1 != nil || err2 != nil || home != *snap.Score.Home || away != *snap.Score.Away {
		return false
	}
	if cm := recapCountRe.FindStringSubmatch(text); cm != nil {
		n, err := strconv.Atoi(cm[1])
		if err != nil {
			return false
		}
		if snap.ConfirmedEventCount > 0 {
			if n != snap.ConfirmedEventCount {
				return false
			}
		} else if n > len(snap.RecentEvents) {
			return false
		}
	}
	return true
}

func fixedRecap(snap factsclient.Snapshot) string {
	n := snap.ConfirmedEventCount
	if n == 0 {
		n = len(snap.RecentEvents)
	}
	if n == 0 {
		return "本场结束了。本场没有可确认的事件。"
	}
	if snap.Score.Home != nil && snap.Score.Away != nil {
		return fmt.Sprintf("本场结束了。比分 %d:%d，共 %d 个已确认事件。",
			*snap.Score.Home, *snap.Score.Away, n)
	}
	return fmt.Sprintf("本场结束了。比分暂不可确认，共 %d 个已确认事件。", n)
}

func (s *Server) cachedRecap(sessionID string) (recapEntry, bool) {
	s.recapMu.Lock()
	defer s.recapMu.Unlock()
	e, ok := s.recaps[sessionID]
	if !ok {
		return recapEntry{}, false
	}
	if s.now().After(e.expiresAt) {
		delete(s.recaps, sessionID)
		return recapEntry{}, false
	}
	return e, true
}

func (s *Server) storeRecap(sessionID string, e recapEntry) {
	s.recapMu.Lock()
	defer s.recapMu.Unlock()
	// 惰性清理，避免缓存无限增长。
	now := s.now()
	for id, item := range s.recaps {
		if now.After(item.expiresAt) {
			delete(s.recaps, id)
		}
	}
	s.recaps[sessionID] = e
}

func writeRecap(w http.ResponseWriter, sessionID string, e recapEntry) {
	var version *string
	if e.version != "" {
		v := e.version
		version = &v
	}
	httpx.WriteJSON(w, http.StatusOK, recapResponse{
		SessionID:           sessionID,
		Text:                e.text,
		Degraded:            e.degraded,
		FactSnapshotVersion: version,
	})
}
