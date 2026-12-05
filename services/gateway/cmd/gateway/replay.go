package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/services/gateway/internal/store"
)

// 房间回放入口。
//
// 合同（openspec: replay-control / api-contract）：
//   - 客户端只调用这个会话级入口，管理令牌留在服务端。
//   - 请求头里的会话必须与路径一致；不一致按已有约定返回 404，不暴露会话存在性。
//   - 场次来自会话本身，不由客户端指定。
//   - 开关关闭时不注册，访问结果 404。

type sessionLookup interface {
	GetSessionReadOnly(ctx context.Context, sessionID string) (*store.Session, error)
}

type replayProxy struct {
	sessions sessionLookup
	factsURL string
	token    string
	client   *http.Client
	logger   *slog.Logger
}

func newReplayProxy(sessions sessionLookup, logger *slog.Logger) *replayProxy {
	return &replayProxy{
		sessions: sessions,
		factsURL: strings.TrimSuffix(factsBaseURL(), "/"),
		token:    strings.TrimSpace(os.Getenv("REPLAY_ADMIN_TOKEN")),
		client:   &http.Client{Timeout: 15 * time.Second},
		logger:   logger,
	}
}

// replayForwardRequest 是转发给 facts 的请求体：只带场次与可选参数。
type replayForwardRequest struct {
	MatchID string  `json:"match_id"`
	Speed   float64 `json:"speed,omitempty"`
	DryRun  bool    `json:"dry_run,omitempty"`
}

type replayClientRequest struct {
	Speed  float64 `json:"speed"`
	DryRun bool    `json:"dry_run"`
}

func (p *replayProxy) handleStart(w http.ResponseWriter, r *http.Request) {
	id, ok := sessionBound(w, r)
	if !ok {
		return
	}

	var req replayClientRequest
	if r.Body != nil {
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&req); err != nil && !errors.Is(err, io.EOF) {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求体不合法")
			return
		}
	}
	if req.Speed < 0 {
		httpx.WriteError(w, r, http.StatusUnprocessableEntity, "replay_script_invalid", "倍速必须为正数")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	sess, err := p.sessions.GetSessionReadOnly(ctx, id)
	if err != nil {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
		return
	}

	body, _ := json.Marshal(replayForwardRequest{
		MatchID: sess.MatchID,
		Speed:   req.Speed,
		DryRun:  req.DryRun,
	})
	upReq, err := http.NewRequestWithContext(r.Context(), http.MethodPost,
		p.factsURL+"/v1/admin/replays", bytes.NewReader(body))
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "回放暂时无法启动")
		return
	}
	upReq.Header.Set("Content-Type", "application/json")
	upReq.Header.Set("X-Admin-Token", p.token)
	httpx.PropagateRequestID(r.Context(), upReq)

	resp, err := p.client.Do(upReq)
	if err != nil {
		p.logger.Error("转发回放请求失败", "match_id", sess.MatchID, "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "回放暂时无法启动")
		return
	}
	defer func() { _ = resp.Body.Close() }()

	payload, _ := io.ReadAll(io.LimitReader(resp.Body, 16<<10))
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(resp.StatusCode)
	_, _ = w.Write(payload)
}

// handleStatus 返回本场回放的只读状态；场次来自会话，令牌留在服务端。
func (p *replayProxy) handleStatus(w http.ResponseWriter, r *http.Request) {
	id, ok := sessionBound(w, r)
	if !ok {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	sess, err := p.sessions.GetSessionReadOnly(ctx, id)
	if err != nil {
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
		return
	}

	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet,
		p.factsURL+"/v1/admin/replays/"+url.PathEscape(sess.MatchID), nil)
	if err != nil {
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "回放状态暂时不可用")
		return
	}
	req.Header.Set("X-Admin-Token", p.token)
	httpx.PropagateRequestID(r.Context(), req)

	resp, err := p.client.Do(req)
	if err != nil {
		p.logger.Error("查询回放状态失败", "match_id", sess.MatchID, "err", err.Error())
		httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable", "回放状态暂时不可用")
		return
	}
	defer func() { _ = resp.Body.Close() }()
	payload, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<10))
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(resp.StatusCode)
	_, _ = w.Write(payload)
}

// finishReplay 让某场正在运行的回放立刻跑完；结束本场时调用，失败只记日志。
//
// 比直接停止更温和：剩余事件会被快速确认完，进入页仍显示最终比分。
func (p *replayProxy) finishReplay(ctx context.Context, matchID string) {
	p.postReplayAction(ctx, matchID, "finish")
}

// stopReplay 停止某场正在运行的回放；运维排障用，失败只记日志。
func (p *replayProxy) stopReplay(ctx context.Context, matchID string) {
	p.postReplayAction(ctx, matchID, "cancel")
}

func (p *replayProxy) postReplayAction(ctx context.Context, matchID, action string) {
	if p == nil || matchID == "" {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		p.factsURL+"/v1/admin/replays/"+url.PathEscape(matchID)+"/"+action, nil)
	if err != nil {
		return
	}
	req.Header.Set("X-Admin-Token", p.token)
	resp, err := p.client.Do(req)
	if err != nil {
		p.logger.Warn("停止回放失败", "match_id", matchID, "err", err.Error())
		return
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusAccepted && resp.StatusCode != http.StatusNotFound {
		p.logger.Warn("停止回放返回异常状态", "match_id", matchID, "status", resp.StatusCode)
	}
}
