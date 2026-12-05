package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/facts/internal/replay"
	"example.com/football-companion/services/facts/internal/store"
)

// 回放管理端点。
//
// 合同（openspec: replay-control）：
//   - 只在 REPLAY_ADMIN_ENABLED=true 时注册；未注册时一律 404，不暴露存在。
//   - 请求只提供 match_id（可选 speed、dry_run），脚本路径由服务端按白名单解析。
//   - 同一场次运行中重复启动返回 409 replay_in_progress，并带上同一个 replay_id。
//   - 日志只记 match_id、replay_id 与结果，不记请求体。

const defaultReplayFixturesRoot = "scripts/fixtures"

const defaultReplayConcurrency = 2

// candidateApplier 是回放写入账本所需的最小接口；生产用 *store.Store。
type candidateApplier interface {
	ApplyCandidates(ctx context.Context, fx *store.CandidateFile, dryRun, operatorMode bool) (*store.LedgerResult, error)
}

// matchResetter 把某一场恢复到开赛前；生产用 *store.Store。
//
// 只在 REPLAY_RESET_BEFORE_START=true 时被调用，表名白名单在 store 里硬编码。
type matchResetter interface {
	ResetMatchFacts(ctx context.Context, matchID string) error
}

type replayAdmin struct {
	index      *replay.ScriptIndex
	runner     *replay.Runner
	ledger     candidateApplier
	resetter   matchResetter
	resetFirst bool
	logger     *slog.Logger
	now        func() time.Time

	// runs 记录每场最近一次回放的倍速与总时长，供只读状态查询使用（不写库）。
	mu   sync.Mutex
	runs map[string]runMeta
}

type runMeta struct {
	speed           float64
	durationMinutes int
}

type replayStartRequest struct {
	MatchID string  `json:"match_id"`
	Speed   float64 `json:"speed"`
	DryRun  bool    `json:"dry_run"`
}

// newReplayAdmin 读取 fixtures 根目录并建立脚本索引。
func newReplayAdmin(ledger candidateApplier, resetter matchResetter, resetFirst bool, logger *slog.Logger) (*replayAdmin, error) {
	root := strings.TrimSpace(os.Getenv("REPLAY_FIXTURES_ROOT"))
	if root == "" {
		root = defaultReplayFixturesRoot
	}
	idx, err := replay.LoadScriptIndex(root)
	if err != nil {
		return nil, err
	}
	if resetFirst && resetter == nil {
		return nil, fmt.Errorf("开启了回放前重置但缺少重置实现")
	}
	return &replayAdmin{
		index:      idx,
		runner:     replay.NewRunner(defaultReplayConcurrency),
		ledger:     ledger,
		resetter:   resetter,
		resetFirst: resetFirst,
		logger:     logger,
		now:        time.Now,
		runs:       map[string]runMeta{},
	}, nil
}

// adminToken401 校验管理令牌；缺失或错误返回 401，不执行任何副作用。
func adminToken401(token string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		got := r.Header.Get("X-Admin-Token")
		if token == "" || subtle.ConstantTimeCompare([]byte(got), []byte(token)) != 1 {
			httpx.WriteError(w, r, http.StatusUnauthorized, "admin_token_required", "需要管理令牌")
			return
		}
		next(w, r)
	}
}

func (h *replayAdmin) handleStart(w http.ResponseWriter, r *http.Request) {
	var req replayStartRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求体不合法")
		return
	}
	req.MatchID = strings.TrimSpace(req.MatchID)
	if req.MatchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少 match_id")
		return
	}
	if req.Speed < 0 {
		httpx.WriteError(w, r, http.StatusUnprocessableEntity, "replay_script_invalid", "倍速必须为正数")
		return
	}

	path, ok := h.index.Lookup(req.MatchID)
	if !ok {
		httpx.WriteError(w, r, http.StatusNotFound, "replay_not_found", "这场没有可回放的脚本")
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		httpx.WriteError(w, r, http.StatusNotFound, "replay_not_found", "这场没有可回放的脚本")
		return
	}
	script, ops, err := replay.Parse(raw)
	if err != nil {
		h.logger.Warn("回放脚本不可用", "match_id", req.MatchID)
		httpx.WriteError(w, r, http.StatusUnprocessableEntity, "replay_script_invalid",
			"回放脚本不合法，无法启动")
		return
	}
	if req.Speed > 0 {
		script.Speed = req.Speed
	}

	durationMinutes := scriptDurationMinutes(ops)
	if req.DryRun {
		httpx.WriteJSON(w, http.StatusOK, map[string]any{
			"replay_id":        "dry-run",
			"match_id":         req.MatchID,
			"started_at":       h.now().UTC().Format(time.RFC3339),
			"speed":            script.Speed,
			"duration_minutes": durationMinutes,
		})
		return
	}

	var beforeStart func(context.Context) error
	if h.resetFirst {
		beforeStart = func(ctx context.Context) error {
			return h.resetter.ResetMatchFacts(ctx, req.MatchID)
		}
	}

	info, err := h.runner.StartWithReset(r.Context(), script, ops, script.Speed, beforeStart, h.apply, func(done replay.Info, finishErr error) {
		h.mu.Lock()
		delete(h.runs, done.MatchID)
		h.mu.Unlock()
		if finishErr != nil {
			h.logger.Error("回放失败", "match_id", done.MatchID, "replay_id", done.ReplayID)
			return
		}
		h.logger.Info("回放完成", "match_id", done.MatchID, "replay_id", done.ReplayID)
	})
	switch {
	case errors.Is(err, replay.ErrReplayInProgress):
		writeReplayInProgress(w, r, info, script.Speed, durationMinutes)
		return
	case errors.Is(err, replay.ErrReplayLimit):
		httpx.WriteError(w, r, http.StatusConflict, "replay_limit_reached", "同时进行的回放已达上限")
		return
	case errors.Is(err, replay.ErrReplayResetFailed):
		h.logger.Error("回放前重置失败", "match_id", req.MatchID)
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "reset_failed", "重置本场失败，回放未启动")
		return
	case err != nil:
		h.logger.Error("回放启动失败", "match_id", req.MatchID)
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "回放暂时无法启动")
		return
	}

	h.mu.Lock()
	h.runs[info.MatchID] = runMeta{speed: script.Speed, durationMinutes: durationMinutes}
	h.mu.Unlock()

	h.logger.Info("回放已启动", "match_id", info.MatchID, "replay_id", info.ReplayID)
	httpx.WriteJSON(w, http.StatusOK, map[string]any{
		"replay_id":        info.ReplayID,
		"match_id":         info.MatchID,
		"started_at":       info.StartedAt.UTC().Format(time.RFC3339),
		"speed":            script.Speed,
		"duration_minutes": durationMinutes,
	})
}

// writeReplayInProgress 返回 409，并带上正在运行的那次 replay_id 与时钟所需的倍速信息。
//
// elapsed_minutes 由「已跑真实秒数 × 倍速」算出，供客户端从当前进度起走时钟；
// 它只是展示用数字，不写库、不参与事实。
func writeReplayInProgress(w http.ResponseWriter, r *http.Request, info replay.Info, speed float64, durationMinutes int) {
	reqID := r.Header.Get("X-Request-Id")
	elapsed := time.Since(info.StartedAt).Seconds() * speed
	if elapsed < 0 {
		elapsed = 0
	}
	if float64(durationMinutes) > 0 && elapsed > float64(durationMinutes) {
		elapsed = float64(durationMinutes)
	}
	httpx.WriteJSON(w, http.StatusConflict, map[string]any{
		"code":             "replay_in_progress",
		"message":          "本场回放已经在进行中",
		"request_id":       reqID,
		"replay_id":        info.ReplayID,
		"speed":            speed,
		"duration_minutes": durationMinutes,
		"elapsed_minutes":  elapsed,
	})
}

// scriptDurationMinutes 取脚本最后一个事件的分钟数作为本场总时长。
func scriptDurationMinutes(ops []replay.Operation) int {
	if len(ops) == 0 {
		return 0
	}
	max := ops[0].AtMinute
	for _, op := range ops {
		if op.AtMinute > max {
			max = op.AtMinute
		}
	}
	return max
}

// apply 把一批操作提交给账本；确认与冲突语义沿用既有候选入口。
func (h *replayAdmin) apply(ctx context.Context, script *replay.Script, batch []replay.Operation) error {
	cf := &store.CandidateFile{
		SourceID:      script.SourceID,
		SourceVersion: script.SourceVersion,
	}
	for _, op := range batch {
		cf.Operations = append(cf.Operations, store.CandidateOperation{
			OperationID:     op.OperationID,
			MatchExternalID: script.MatchExternalID,
			Slot:            op.Slot,
			Action:          op.Action,
			TargetEventKey:  op.TargetKey,
			Payload:         op.Payload,
		})
	}
	_, err := h.ledger.ApplyCandidates(ctx, cf, false, false)
	return err
}

// handleStatus 返回本场回放的只读状态：是否在跑、已进行分钟、倍速与总时长。
//
// 只读：不写库、不改注册表。客户端经 gateway 会话入口访问，管理令牌留在服务端。
func (h *replayAdmin) handleStatus(w http.ResponseWriter, r *http.Request) {
	matchID := strings.TrimSpace(r.PathValue("match_id"))
	if matchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少场次")
		return
	}
	h.mu.Lock()
	meta, known := h.runs[matchID]
	h.mu.Unlock()

	status := map[string]any{"match_id": matchID, "running": false}
	if known {
		status["speed"] = meta.speed
		status["duration_minutes"] = meta.durationMinutes
	}
	if info, ok := h.runner.Status(matchID); ok {
		elapsed := time.Since(info.StartedAt).Seconds() * meta.speed
		if elapsed < 0 {
			elapsed = 0
		}
		if float64(meta.durationMinutes) > 0 && elapsed > float64(meta.durationMinutes) {
			elapsed = float64(meta.durationMinutes)
		}
		status["running"] = true
		status["elapsed_minutes"] = elapsed
		status["replay_id"] = info.ReplayID
	}
	httpx.WriteJSON(w, http.StatusOK, status)
}

// handleCancel 停止本场正在运行的回放（结束本场时由 gateway 调用）。
func (h *replayAdmin) handleCancel(w http.ResponseWriter, r *http.Request) {
	matchID := strings.TrimSpace(r.PathValue("match_id"))
	if matchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少场次")
		return
	}
	if !h.runner.Cancel(matchID) {
		httpx.WriteError(w, r, http.StatusNotFound, "replay_not_found", "这场没有正在运行的回放")
		return
	}
	h.mu.Lock()
	delete(h.runs, matchID)
	h.mu.Unlock()
	h.logger.Info("回放已停止", "match_id", matchID)
	httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"match_id": matchID, "stopped": true})
}

// handleFinish 让本场回放立刻跑完（结束本场时由 gateway 调用）。
//
// 两种情况都收束到终场：
//  1. 正在跑：跳过剩余节奏，把剩下的事件确认完，并等账本真正落盘；
//  2. 没在跑但这场有脚本（被提前取消、进程重启）：把整份脚本再提交一次，
//     账本按 operation_id 幂等，只补缺失的事件。
//
// 这样结束本场后回到列表、再进进入页，比分一定是终场比分，而不是停在中途的分数。
func (h *replayAdmin) handleFinish(w http.ResponseWriter, r *http.Request) {
	matchID := strings.TrimSpace(r.PathValue("match_id"))
	if matchID == "" {
		httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "缺少场次")
		return
	}
	if h.runner.Finish(matchID) {
		ctx, cancel := context.WithTimeout(context.Background(), 2500*time.Millisecond)
		defer cancel()
		if !h.runner.WaitDone(ctx, matchID) {
			h.logger.Warn("回放收束未在时限内完成", "match_id", matchID)
		}
		h.logger.Info("回放收束到终场", "match_id", matchID)
		httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"match_id": matchID, "finishing": true})
		return
	}
	// 已经有人触发过收束、但还没跑完：等它结束，不重复提交脚本。
	if _, running := h.runner.Status(matchID); running {
		ctx, cancel := context.WithTimeout(context.Background(), 2500*time.Millisecond)
		defer cancel()
		_ = h.runner.WaitDone(ctx, matchID)
		httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"match_id": matchID, "finishing": true})
		return
	}

	path, ok := h.index.Lookup(matchID)
	if !ok {
		httpx.WriteError(w, r, http.StatusNotFound, "replay_not_found", "这场没有可回放的脚本")
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		httpx.WriteError(w, r, http.StatusNotFound, "replay_not_found", "这场没有可回放的脚本")
		return
	}
	script, ops, err := replay.Parse(raw)
	if err != nil {
		h.logger.Warn("回放脚本不可用", "match_id", matchID)
		httpx.WriteError(w, r, http.StatusUnprocessableEntity, "replay_script_invalid",
			"回放脚本不合法，无法收束")
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := h.apply(ctx, script, ops); err != nil {
		h.logger.Error("回放收束失败", "match_id", matchID)
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "暂时无法收束本场")
		return
	}
	h.logger.Info("回放收束到终场（无运行中回放，按脚本补完）", "match_id", matchID)
	httpx.WriteJSON(w, http.StatusAccepted, map[string]any{"match_id": matchID, "finishing": true})
}
