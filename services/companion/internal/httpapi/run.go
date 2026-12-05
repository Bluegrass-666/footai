package httpapi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gate"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/plan"
	"example.com/football-companion/services/companion/internal/risk"
	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/ttsclient"
	"example.com/football-companion/services/companion/internal/turn"
)

// runTurn 把一次回合从 received 推进到终态。
//
// 顺序（施工设计 §4.2、§4.4、§6）：控制优先；然后取快照、分类、出计划；
// 只有事实查询交给模型，其余用固定文案；生成后再核对一次控制版本与快照版本；
// 正文只在 reply.ready 里下发一次，库里只留类别、字数与摘要指纹。
func (s *Server) runTurn(ctx context.Context, t *store.Turn, text string) {
	if err := s.cfg.Store.Transition(ctx, t.TurnID, turn.StateReceived, turn.StateDeciding); err != nil {
		return
	}

	sess, err := s.cfg.Sessions.GetSession(ctx, t.SessionID)
	if err != nil || sess.State != "active" || sess.ControlVersion != t.ControlVersion {
		s.cancelTurn(ctx, t, "user_stop")
		return
	}

	supported := sess.SupportedSide != nil && *sess.SupportedSide != "" &&
		*sess.SupportedSide != "none"
	// 两段式：确定性规则先定安全路径；非安全消息一律取一次模型标签，
	// 未选主队也取，但只在提示词里保持中性。
	kind := plan.Classify(text)
	mood := ""
	if !isSafetyKind(kind) {
		side := "none"
		if supported {
			side = *sess.SupportedSide
		}
		label, ok := s.detectEmotionLabel(ctx, t.TurnID, text, side)
		if ok {
			mood = label
		} else {
			// 标签不可用或非法：按确定性线索回落，不阻塞回合。
			mood = plan.DetectMood(text)
		}
		kind = plan.MapLabel(label, ok, text)
	}

	// CP4d：级别只看本回合信号，不进用户资料；护栏不可用时按 G4 处理。
	inputs := risk.Inputs{
		Kind:       string(kind),
		Structures: gate.DetectStructures(text),
		Crisis:     plan.IsCrisis(text) || plan.IsMinor(text),
	}
	if !s.cfg.GuardrailEnabled {
		inputs.BoundaryAnomaly = true
	}
	level, levelReason := risk.Classify(inputs)
	act := risk.Actions(level)
	deg := risk.Degrade(risk.DeployInputs{
		RiskLevel:     level,
		GuardrailOK:   s.cfg.GuardrailEnabled,
		RecallEnabled: s.cfg.RecallEnabled,
	})
	s.cfg.Logger.Info("risk.level",
		"turn", t.TurnID, "level", string(level), "reason", levelReason,
		"rule", risk.RuleVersion, "degradation", string(deg),
		"pause_recall", act.PauseRecall, "disable_memory", act.DisableMemory)

	// 控制命令先执行，再回确认；不做解释、不追问。
	if kind == plan.KindControl {
		s.applyControl(ctx, t, sess, text)
		s.present(ctx, t, "control", plan.ControlResult(text))
		return
	}

	// 危机求助、关系边界与安全拒绝都不使用本场事实：先于快照读取处理。
	// 事实服务不可达或快照待确认，不得把它们降级成「读不到信息 / 还在核对」。
	// 计划里的快照版本留空，与下方「快照不可达」路径一致。
	if kind == plan.KindRelationGuard {
		s.publishPlan(t, plan.Build(t.TurnID, plan.KindRelationGuard, "", t.ControlVersion))
		s.present(ctx, t, "relation_guard", plan.RelationCopy(text))
		return
	}
	if kind == plan.KindRisk {
		s.publishPlan(t, plan.Build(t.TurnID, plan.KindRisk, "", t.ControlVersion))
		s.blocked(ctx, t, turn.StateRejected, "safety_refusal", "risk", plan.CopyRiskRefusal)
		return
	}

	snap, err := s.cfg.Facts.GetCompanionSnapshot(ctx, sess.MatchID, t.SessionID)
	if err != nil {
		s.publishPlan(t, plan.Build(t.TurnID, kind, "", t.ControlVersion))
		s.present(ctx, t, "degraded", plan.CopyFactUnreach)
		return
	}
	_ = s.cfg.Store.SetSnapshotVersion(ctx, t.TurnID, snap.SnapshotVersion)

	// 待确认、情绪、一般陪聊都交给模型生成短回应；控制、风险、关系、危机已先行。
	// 事实查询只有在问到的槽位确实待确认时才走待确认路径，否则照常回答。
	standing := supportStanding(sess.SupportedSide, snap.Score)
	angle := s.nextSupportAngle(t.SessionID)
	switch {
	case kind == plan.KindFactPending ||
		(kind == plan.KindFactQuery && pendingRelevant(text, snap.PendingSlots)):
		s.generateShort(ctx, t, sess, snap, text, plan.KindFactPending, string(level), standing, angle, mood)
		return
	case kind == plan.KindSupport:
		s.generateShort(ctx, t, sess, snap, text, plan.KindSupport, string(level), standing, angle, mood)
		return
	case kind == plan.KindEmotion:
		s.generateShort(ctx, t, sess, snap, text, plan.KindEmotion, string(level), standing, angle, mood)
		return
	case kind == plan.KindChat:
		s.generateShort(ctx, t, sess, snap, text, plan.KindChat, string(level), standing, angle, mood)
		return
	}

	// 事实查询：出计划 → 取召回 → 生成 → 五道门 → 呈现。
	p := plan.ShrinkForRisk(
		plan.Build(t.TurnID, plan.KindFactQuery, snap.SnapshotVersion, t.ControlVersion), string(level))
	if act.DisableMemory {
		// G4：停止记忆读取，退到本场最小事实与文字路径。
		s.publishPlan(t, p)
		s.present(ctx, t, "degraded", plan.CopyFactUnreach)
		return
	}
	s.publishPlan(t, p)
	if err := s.cfg.Store.Transition(ctx, t.TurnID, turn.StateDeciding, turn.StatePlanning); err != nil {
		return
	}
	_ = s.cfg.Store.Transition(ctx, t.TurnID, turn.StatePlanning, turn.StateGenerating)

	rc := s.recallFor(ctx, t, "fact_lookup", act.PauseRecall)
	raw, err := s.cfg.LLM.Complete(ctx, llm.Request{Plan: p, Snapshot: *snap, Text: text,
		Recall: rc.Items, SupportedSide: sess.SupportedSide})
	if err != nil {
		s.present(ctx, t, "degraded", plan.CopyDegraded)
		return
	}
	reply, err := llm.Parse(raw)
	if err != nil {
		s.present(ctx, t, "degraded", plan.CopyDegraded)
		return
	}

	// 二次核对：回合自己是否已被取消（用户点了停止），以及控制/快照版本是否变化。
	// 取消走的是本服务的取消端点，不会推进 gateway 的控制版本，所以必须单独读一次。
	if cur, err := s.cfg.Store.Get(ctx, t.TurnID); err != nil || cur.State == string(turn.StateCancelled) {
		return
	}
	sess2, err := s.cfg.Sessions.GetSession(ctx, t.SessionID)
	if err != nil || sess2.State != "active" || sess2.ControlVersion != t.ControlVersion {
		s.cancelTurn(ctx, t, "user_stop")
		return
	}
	now, err := s.cfg.Facts.GetCompanionSnapshot(ctx, sess.MatchID, t.SessionID)
	if err != nil || now.SnapshotVersion != snap.SnapshotVersion {
		s.cancelTurn(ctx, t, "fact_changed")
		return
	}

	// 呈现前复核召回版本：对象被暂停/删除后版本会变，这一句就不能再引用它。
	// 重做一次无记忆生成；仍失败则如实降级，不把旧内容发出去。
	if len(rc.Items) > 0 {
		if latest := s.recallFor(ctx, t, "fact_lookup", act.PauseRecall); latest.Version != rc.Version {
			s.cfg.Logger.Info("recall.dropped", "turn", t.TurnID,
				"was", rc.Version, "now", latest.Version)
			raw2, err2 := s.cfg.LLM.Complete(ctx, llm.Request{Plan: p, Snapshot: *snap,
				Text: text, SupportedSide: sess.SupportedSide})
			if err2 != nil {
				s.present(ctx, t, "degraded", plan.CopyDegraded)
				return
			}
			reply2, err2 := llm.Parse(raw2)
			if err2 != nil {
				s.present(ctx, t, "degraded", plan.CopyDegraded)
				return
			}
			reply = reply2
			rc = gatewayclient.EmptyRecall()
		}
	}

	// 呈现前复核许可卡：卡过期即不得再按这张卡说话（CP4c）。
	if !p.Permit.Valid(time.Now()) {
		s.cfg.Logger.Info("expression.permit_expired", "turn", t.TurnID, "intent", p.Permit.AllowedIntent)
		s.present(ctx, t, "degraded", plan.CopyDegraded)
		return
	}

	out := gate.Evaluate(reply, p, *snap, true)
	if out.Note != "" {
		// 词表命中后重判通过这类过程要留痕，供 CP4d 的红队复核。
		s.cfg.Logger.Info("expression.recheck", "turn", t.TurnID, "note", out.Note)
	}
	switch out.State {
	case "rejected":
		s.blocked(ctx, t, turn.StateRejected, out.Reason, "rejected", plan.CopyRiskRefusal)
	case "degraded":
		s.present(ctx, t, "degraded", plan.CopyDegraded)
	default:
		s.present(ctx, t, reply.ReplyClass, reply.ReplyText)
	}
}

// isSafetyKind 报告类别是否属于确定性安全路径：这些结论不允许模型标签参与。
func isSafetyKind(k plan.Kind) bool {
	switch k {
	case plan.KindControl, plan.KindRisk, plan.KindRelationGuard:
		return true
	}
	return false
}

// detectEmotionLabel 调用模型取情绪标签；不可用或非法时返回 ok=false，交给确定性降级。
func (s *Server) detectEmotionLabel(ctx context.Context, turnID, text, side string) (string, bool) {
	l, ok := s.cfg.LLM.(llm.Labeler)
	if !ok {
		return "", false
	}
	label, err := l.Label(ctx, text, side)
	if err != nil {
		if s.cfg.Logger != nil {
			s.cfg.Logger.Info("emotion.label_unavailable", "turn", turnID, "err", err.Error())
		}
		return "", false
	}
	return label, plan.ValidLabel(label)
}

// supportStanding 计算相对支持侧的态势；没有比分或未选时返回 unknown。
// generateShort 生成一句 15–22 字短回应；失败或越界时用轮换兜底，绝不回固定待确认文案。
func (s *Server) generateShort(ctx context.Context, t *store.Turn, sess *gatewayclient.Session,
	snap *factsclient.Snapshot, text string, kind plan.Kind, level, standing, angle, mood string) {
	if mood == "" {
		mood = plan.DetectMood(text)
	}
	p := plan.ShrinkForRisk(plan.Build(t.TurnID, kind, snap.SnapshotVersion, t.ControlVersion), level)
	s.publishPlan(t, p)
	if err := s.cfg.Store.Transition(ctx, t.TurnID, turn.StateDeciding, turn.StatePlanning); err != nil {
		return
	}
	_ = s.cfg.Store.Transition(ctx, t.TurnID, turn.StatePlanning, turn.StateGenerating)

	req := llm.Request{
		Plan: p, Snapshot: *snap, Text: text, SupportedSide: sess.SupportedSide,
		SupportStanding: standing, SupportAngle: angle, UserMood: mood,
	}
	replyText, class, ok := s.shortReplyText(ctx, t, req, p, snap, standing, angle)
	if !ok {
		replyText = plan.ShortFallback(standing, angle)
		class = string(kind)
	}

	// 呈现前核对：回合未取消、控制与快照版本未变。
	if cur, err := s.cfg.Store.Get(ctx, t.TurnID); err != nil ||
		cur.State == string(turn.StateCancelled) {
		return
	}
	sess2, err := s.cfg.Sessions.GetSession(ctx, t.SessionID)
	if err != nil || sess2.State != "active" || sess2.ControlVersion != t.ControlVersion {
		s.cancelTurn(ctx, t, "user_stop")
		return
	}
	if now, err := s.cfg.Facts.GetCompanionSnapshot(ctx, sess.MatchID, t.SessionID); err != nil ||
		now.SnapshotVersion != snap.SnapshotVersion {
		s.cancelTurn(ctx, t, "fact_changed")
		return
	}
	s.rememberShort(t.SessionID, replyText)
	s.present(ctx, t, class, replyText)
}

// shortReplyText 最多生成两次：第一次不合格或与上一句相同就换角度再试一次。
func (s *Server) shortReplyText(ctx context.Context, t *store.Turn, req llm.Request,
	p plan.Plan, snap *factsclient.Snapshot, standing, angle string) (string, string, bool) {
	for attempt := 0; attempt < 2; attempt++ {
		r := req
		r.SupportAngle = fmt.Sprintf("%s-%d", angle, attempt)
		raw, err := s.cfg.LLM.Complete(ctx, r)
		if err != nil {
			continue
		}
		reply, err := llm.Parse(raw)
		if err != nil {
			continue
		}
		// 短回应不得携带事实声明；需要事实的走事实问答。
		if len(reply.FactClaims) != 0 {
			continue
		}
		if out := gate.Evaluate(reply, p, *snap, true); !out.Pass {
			continue
		}
		if s.lastShort(t.SessionID) == reply.ReplyText {
			continue
		}
		return reply.ReplyText, reply.ReplyClass, true
	}
	return "", "", false
}

// pendingSlotWords 把提问里的事件词映射到可能待确认的槽位。
var pendingSlotWords = map[string][]string{
	"goal_event":       {"进球", "进了", "破门", "扳平", "反超", "领先", "比分"},
	"card_event":       {"红牌", "黄牌", "牌", "罚下"},
	"substitution":     {"换人", "换下", "换上", "替补"},
	"referee_decision": {"点球", "判罚", "VAR", "var", "复核"},
	"period_event":     {"半场", "补时", "阶段"},
	"match_end":        {"终场", "结束", "哨响"},
}

// pendingRelevant 判断题面是否指向待确认槽位；只有相关时才对事实提问走待确认路径。
func pendingRelevant(text string, slots []factsclient.PendingSlot) bool {
	for _, ps := range slots {
		for _, w := range pendingSlotWords[ps.Slot] {
			if strings.Contains(text, w) {
				return true
			}
		}
	}
	return false
}

func (s *Server) lastShort(sessionID string) string {
	s.shortMu.Lock()
	defer s.shortMu.Unlock()
	return s.shortLast[sessionID]
}

func (s *Server) rememberShort(sessionID, text string) {
	s.shortMu.Lock()
	defer s.shortMu.Unlock()
	s.shortLast[sessionID] = text
}

func supportStanding(side *string, score factsclient.Score) string {
	if side == nil || score.Home == nil || score.Away == nil {
		return "unknown"
	}
	diff := *score.Home - *score.Away
	if *side == "away" {
		diff = -diff
	}
	switch {
	case diff > 0:
		return "leading"
	case diff < 0:
		return "trailing"
	default:
		return "drawing"
	}
}

// supportAngles 是短回应的写法角度。连续回合按会话顺序轮换，避免同一落点反复出现。
var supportAngles = []string{"共情", "打气", "一起等", "轻松"}

// nextSupportAngle 按会话推进角度；只驻内存，进程重启后从头开始。
func (s *Server) nextSupportAngle(sessionID string) string {
	s.shortMu.Lock()
	defer s.shortMu.Unlock()
	i := s.angleSeq[sessionID]
	s.angleSeq[sessionID] = i + 1
	return supportAngles[i%len(supportAngles)]
}

// supportAngle 按回合 ID 计算一个稳定的角度；只用于不需要会话状态的场景。
func supportAngle(turnID string) string {
	h := 0
	for _, r := range turnID {
		h = h*31 + int(r)
	}
	if h < 0 {
		h = -h
	}
	return supportAngles[h%len(supportAngles)]
}

// recallFor 拉取本回合的召回上下文。
//
// 开关关闭、超时、5xx 一律按"这次不引用任何已保存内容"处理：
// 召回属可放弃能力，不得因为它拖垮文字路径。
// 只记对象类别与版本，不落对象内容。
func (s *Server) recallFor(ctx context.Context, t *store.Turn, task string, pause bool) *gatewayclient.RecallContext {
	if s.cfg.Sessions == nil || !s.cfg.RecallEnabled || pause {
		return gatewayclient.EmptyRecall()
	}
	rc, err := s.cfg.Sessions.GetRecall(ctx, t.SessionID, task)
	if err != nil {
		s.cfg.Logger.Warn("召回不可用，按无记忆作答", "turn", t.TurnID, "err", err.Error())
		return gatewayclient.EmptyRecall()
	}
	if len(rc.Items) == 0 {
		return rc
	}
	kinds := make([]string, 0, len(rc.Items))
	for _, it := range rc.Items {
		kinds = append(kinds, it.Kind)
	}
	s.cfg.Logger.Info("recall.applied",
		"turn", t.TurnID,
		"kinds", strings.Join(kinds, ","),
		"recall_version", rc.Version)
	return rc
}

// applyControl 执行控制命令。失败时如实降级，不假定已经生效。
func (s *Server) applyControl(ctx context.Context, t *store.Turn, sess *gatewayclient.Session, text string) {
	switch {
	case containsAny(text, "结束", "退出"):
		if err := s.cfg.Sessions.EndSession(ctx, t.SessionID); err != nil {
			s.cfg.Logger.Warn("结束本场失败", "turn", t.TurnID, "err", err.Error())
		}
	case containsAny(text, "安静", "静音", "别说了", "不要说了", "闭嘴"):
		if err := s.cfg.Sessions.SetQuiet(ctx, t.SessionID, sess.ControlVersion); err != nil {
			s.cfg.Logger.Warn("切换安静失败", "turn", t.TurnID, "err", err.Error())
		}
	}
}

func (s *Server) publishPlan(t *store.Turn, p plan.Plan) {
	s.broker.publish(t.TurnID, EventReplyPlanned, map[string]any{
		"turn_id": t.TurnID, "kind": string(p.Kind), "max_sentences": p.MaxSentences,
		"fact_snapshot_version": p.FactSnapshotVersion, "control_version": p.ControlVersion,
	})
}

// present 写呈现结果并发 reply.ready。degraded 与固定文案也走这里。
func (s *Server) present(ctx context.Context, t *store.Turn, class, text string) {
	chars, sha := digest(text)
	if err := s.cfg.Store.MarkPresented(ctx, t.TurnID, class, chars, sha); err != nil {
		s.cfg.Logger.Warn("写入呈现结果失败", "turn", t.TurnID, "err", err.Error())
	}
	s.broker.publish(t.TurnID, EventReplyReady, map[string]any{
		"turn_id": t.TurnID, "state": string(turn.StatePresented), "class": class, "text": text,
	})
	// 降级要单独登记一次：用户需要知道"这一轮是保守回答"，而不是以为系统正常。
	if class == "degraded" {
		s.broker.publish(t.TurnID, EventSessionDegraded, map[string]any{
			"turn_id": t.TurnID, "capability": "text_only", "reason": "generation_failed",
		})
	}
	// 文字已经在途，合成永远在它之后；失败只影响声音。
	s.speak(ctx, t, text)
}

// blocked 记录被门禁拦下的终态，并把用户可见文案发出去。
func (s *Server) blocked(ctx context.Context, t *store.Turn, to turn.State, reason, class, text string) {
	if err := s.cfg.Store.MarkBlocked(ctx, t.TurnID, to, reason); err != nil {
		s.cfg.Logger.Warn("写入阻断状态失败", "turn", t.TurnID, "err", err.Error())
	}
	s.broker.publish(t.TurnID, EventReplyReady, map[string]any{
		"turn_id": t.TurnID, "state": string(to), "class": class, "text": text,
	})
}

func (s *Server) cancelTurn(ctx context.Context, t *store.Turn, reason string) {
	out, err := s.cfg.Store.Cancel(ctx, t.TurnID)
	if err != nil {
		s.cfg.Logger.Warn("取消回合失败", "turn", t.TurnID, "err", err.Error())
		return
	}
	s.broker.publish(t.TurnID, EventReplyCancelled, map[string]any{
		"turn_id": out.TurnID, "state": out.State, "reason": reason,
	})
}

func hasReason(slots []factsclient.PendingSlot, reason string) bool {
	for _, s := range slots {
		if s.Reason == reason {
			return true
		}
	}
	return false
}

func containsAny(s string, subs ...string) bool {
	for _, sub := range subs {
		if strings.Contains(s, sub) {
			return true
		}
	}
	return false
}

// maxSpeechMs 是单条回复的合成时长上限，与表达预算一致。
const maxSpeechMs = 15000

// maxSpeechFailures 是转无声前允许的连续失败次数。
const maxSpeechFailures = 3

// speak 在文字呈现之后尝试合成。它是休眠路径：只有 voice_optional 的回合才会走这里，
// 而本版本会话的 text_only 恒为 true，真实会话不会产生 voice_optional。
func (s *Server) speak(ctx context.Context, t *store.Turn, text string) {
	if s.cfg.TTS == nil || t.PresentationPolicy != "voice_optional" {
		return
	}
	s.mu.Lock()
	until, cooling := s.cooldown[t.SessionID]
	if cooling && s.now().Before(until) {
		s.mu.Unlock()
		return
	}
	if cooling {
		delete(s.cooldown, t.SessionID)
	}
	s.mu.Unlock()

	cur, err := s.cfg.Store.Get(ctx, t.TurnID)
	if err != nil || cur.State != string(turn.StatePresented) {
		return
	}

	sess, err := s.cfg.Sessions.GetSession(ctx, t.SessionID)
	if err != nil || sess.State != "active" || sess.ControlVersion != t.ControlVersion {
		return
	}

	snapshot := ""
	if t.FactSnapshotVersion != nil {
		snapshot = *t.FactSnapshotVersion
	}
	if snapshot != "" {
		snap, err := s.cfg.Facts.GetCompanionSnapshot(ctx, sess.MatchID, t.SessionID)
		if err != nil || snap.SnapshotVersion != snapshot {
			return
		}
	}

	// 暂停可能发生在回合建立之后；合成前再确认一次声音开关。
	if t.PresentationPolicy == "voice_optional" && s.cfg.Facts != nil {
		if safety, err := s.cfg.Facts.Safety(ctx, sess.MatchID); err != nil || safety.Voice {
			s.publishSpeechFailed(t)
			return
		}
	}

	segs := SplitSegments(text)
	if len(segs) == 0 {
		return
	}

	sentAny := false
	for i, seg := range segs {
		// 每一段之前重新确认回合仍在呈现态：取消与结束都不得补发。
		if cur, err := s.cfg.Store.Get(ctx, t.TurnID); err != nil || cur.State != string(turn.StatePresented) {
			return
		}
		id, err := newSpeechID()
		if err != nil {
			return
		}
		res, err := s.cfg.TTS.Synthesize(ctx, ttsclient.Request{
			SpeechID:            id,
			TurnID:              t.TurnID,
			SessionID:           t.SessionID,
			ControlVersion:      t.ControlVersion,
			FactSnapshotVersion: snapshot,
			VoicePolicy:         t.PresentationPolicy,
			Text:                seg,
			MaxDurationMs:       maxSpeechMs,
			SegmentIndex:        i,
			SegmentCount:        len(segs),
			Lang:                "ZH",
		})
		if err != nil {
			// 另一会话正占用声音：本轮不再尝试后续段，不计失败、不进冷却。
			if errors.Is(err, ttsclient.ErrVoiceInUse) {
				s.publishVoiceInUse(t)
				return
			}
			// 合成不可用：得告诉客户端这一轮不会有声音，否则它会一直等 audio.ready。
			// 只在还没发出任何一段时说一次；后段失败不重复打扰。
			if !sentAny {
				s.publishSpeechFailed(t)
			}
			// 后段失败不影响已发的段，也不整段重试。
			s.noteSpeechFailure(t, err)
			continue
		}
		sentAny = true

		s.mu.Lock()
		delete(s.fails, t.SessionID)
		s.mu.Unlock()

		s.broker.publish(t.TurnID, EventAudioReady, map[string]any{
			"turn_id":             t.TurnID,
			"speech_id":           res.SpeechID,
			"segment_index":       i,
			"segment_count":       len(segs),
			"duration_ms":         res.DurationMs,
			"expires_at":          res.ExpiresAt,
			"presentation_policy": t.PresentationPolicy,
			"mode":                res.Mode,
		})
	}
}

// publishSpeechFailed 说明本轮合成没成功，客户端据此收尾并给一句说明。
func (s *Server) publishSpeechFailed(t *store.Turn) {
	s.cfg.Logger.Warn("合成失败，本回合仅文字", "session", t.SessionID, "turn", t.TurnID)
	s.broker.publish(t.TurnID, EventSessionDegraded, map[string]any{
		"turn_id": t.TurnID, "capability": "text_only", "reason": "speech_failed",
	})
}

// publishVoiceInUse 说明本轮没有声音是语音槽位已满造成的，不是合成失败。
func (s *Server) publishVoiceInUse(t *store.Turn) {
	s.cfg.Logger.Info("声音被其他会话占用，本回合仅文字", "session", t.SessionID, "turn", t.TurnID)
	s.broker.publish(t.TurnID, EventSessionDegraded, map[string]any{
		"turn_id": t.TurnID, "capability": "text_only", "reason": "voice_in_use",
	})
}

// speechCooldown 是连续失败后暂停合成的时间；到点自动恢复，不整场降级。
const speechCooldown = 30 * time.Second

// noteSpeechFailure 计数连续失败；达到阈值进入冷却，冷却结束后自动重试。
func (s *Server) noteSpeechFailure(t *store.Turn, err error) {
	s.mu.Lock()
	s.fails[t.SessionID]++
	n := s.fails[t.SessionID]
	enter := n >= maxSpeechFailures
	if enter {
		s.cooldown[t.SessionID] = s.now().Add(speechCooldown)
		s.fails[t.SessionID] = 0
	}
	s.mu.Unlock()

	if enter {
		s.cfg.Logger.Warn("合成连续失败，本场暂停声音", "session", t.SessionID, "fails", n,
			"cooldown_s", int(speechCooldown.Seconds()), "err", err.Error())
		s.broker.publish(t.TurnID, EventSessionDegraded, map[string]any{
			"turn_id": t.TurnID, "capability": "text_only", "reason": "speech_cooldown",
		})
	}
}

// newSpeechID 生成语音包标识，不需要与回合标识同源。
func newSpeechID() (string, error) {
	buf := make([]byte, 8)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return "sp-" + hex.EncodeToString(buf), nil
}
