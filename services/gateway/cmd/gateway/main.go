// gateway —— 会话、权限与外部入口。
//
// S3 切片实现「进入本场」「结束本场」与「本场控制」；
// D2 增补会话到期、暂停/恢复与设备环境：
//
//	POST  /v1/watch-sessions              建立访客本场会话（含到期时间）
//	GET   /v1/watch-sessions/{id}         读取会话；到期会话先结算为 ended/expired
//	PATCH /v1/watch-sessions/{id}/controls 更新安静/仅文字/低动态
//	POST  /v1/watch-sessions/{id}/pause   暂停本场（幂等）
//	POST  /v1/watch-sessions/{id}/resume  恢复本场（幂等）
//	PATCH /v1/watch-sessions/{id}/environment 设备环境（个人/共享显示）
//	POST  /v1/watch-sessions/{id}/end     结束会话（幂等，不可逆）
//
// 仍不做：权限分级、稳定身份、跨设备同步、事实写入。
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpmw"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/logging"
	"github.com/redis/go-redis/v9"

	"example.com/football-companion/services/gateway/internal/factsclient"
	"example.com/football-companion/services/gateway/internal/store"
)

// 首轮只允许「安静看球」（21 号 §7.2）。
var allowedModes = map[string]bool{"quiet": true}

// 设备环境取值（D2）：显示方式与可见性档位分离，但共享可见只在共享显示下成立。
var allowedDisplayModes = map[string]bool{"personal": true, "shared": true}
var allowedVisibility = map[string]bool{"private": true, "shared": true}

func main() {
	cfg, err := config.Load("gateway")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	voiceCap := strings.ToLower(strings.TrimSpace(os.Getenv("VOICE_CAPABILITY")))
	if voiceCap == "" {
		// 2026-11-30 负责人决定：默认开启声音（local）。
		// 决定记录见 operations/content-governance/voice-default-on-20261130.md。
		// 回退：显式设置 VOICE_CAPABILITY=off 即恢复仅文字，不需要改代码。
		voiceCap = store.VoiceCapabilityLocal
	}
	switch voiceCap {
	case store.VoiceCapabilityOff, store.VoiceCapabilityStub, store.VoiceCapabilityLocal:
	default:
		fmt.Fprintf(os.Stderr, "VOICE_CAPABILITY=%q 非法，允许: off / stub / local\n", voiceCap)
		os.Exit(2)
	}
	storeCfg := store.DefaultConfig()
	storeCfg.VoiceCapability = voiceCap

	st, err := store.Open(ctx, cfg.PostgresDSN, storeCfg)
	if err != nil {
		logger.Error("数据库连接池创建失败", "err", err.Error())
		os.Exit(1)
	}
	defer st.Close()

	// RT：票据存 Redis；开关未开时不连接，行为与今天完全一致。
	var rdb *redis.Client
	if cfg.Features["feature_realtime"] {
		if cfg.RedisAddr == "" {
			fmt.Fprintln(os.Stderr, "配置错误: FEATURE_REALTIME 已开启但 REDIS_URL 未配置或无法解析")
			os.Exit(2)
		}
		rdb = redis.NewClient(&redis.Options{Addr: cfg.RedisAddr})
		defer rdb.Close()
	}

	reg := health.NewRegistry(cfg.Service)
	reg.Add("postgres", func(ctx context.Context) error { return st.Ping(ctx) })
	if rdb != nil {
		reg.Add("redis", func(ctx context.Context) error { return rdb.Ping(ctx).Err() })
	}

	mux := http.NewServeMux()
	health.NewHandler(reg, health.Info{
		Service:         cfg.Service,
		Version:         buildinfo.Version,
		Commit:          buildinfo.Commit,
		BuiltAt:         buildinfo.BuiltAt,
		ContractVersion: buildinfo.ContractVersion,
		AppEnv:          cfg.AppEnv,
		Features:        cfg.Features,
	}).Register(mux)

	// 回放代理在开关开启时才创建；结束本场时用它停掉本场回放。
	var replayProxy *replayProxy

	mux.HandleFunc("POST /v1/watch-sessions", handleCreateSession(st, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/pause", handleSetPaused(st, true, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/resume", handleSetPaused(st, false, logger))
	mux.HandleFunc("PATCH /v1/watch-sessions/{id}/controls", handleUpdateControls(st, logger))
	mux.HandleFunc("PATCH /v1/watch-sessions/{id}/environment", handleUpdateEnvironment(st, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/observations", handleCreateObservation(st, logger))
	mux.HandleFunc("GET /v1/watch-sessions/{id}/observations", handleListObservations(st, logger))
	mux.HandleFunc("GET /v1/watch-sessions/{id}", handleGetSession(st, logger))
	mux.HandleFunc("GET /v1/watch-sessions/{id}/state", handleGetSessionState(st, logger))
	mux.HandleFunc("GET /v1/watch-sessions/{id}/snapshot", handleSessionSnapshot(st, factsclient.New(factsBaseURL()), logger))
	// 受控回放：只在开关开启时注册；未开启时路由不存在（404）。
	if cfg.ReplayAdminEnabled {
		replayProxy = newReplayProxy(st, logger)
		mux.HandleFunc("POST /v1/watch-sessions/{id}/replay", replayProxy.handleStart)
		mux.HandleFunc("GET /v1/watch-sessions/{id}/replay", replayProxy.handleStatus)
		logger.Info("房间回放入口已注册")
	}
	mux.HandleFunc("POST /v1/watch-sessions/{id}/end", handleEndSession(st, logger, replayProxy))

	// 通用反馈/举报是用户权利入口，不受关系/身份能力开关影响。
	mux.HandleFunc("POST /v1/feedback", handleCreateFeedback(st, logger))
	// RT：实时票据；FEATURE_REALTIME 关闭时整组不注册，访问 404。
	if rdb != nil {
		registerRealtimeRoutes(mux, st, rdb, logger)
	}

	// D3：身份与资料入口默认关闭；关闭时整组路由不注册，访问结果为 404。
	relationshipEnabled := cfg.Features["feature_relationship_memory"]
	if cfg.Features["feature_stable_identity"] {
		registerProfileRoutes(mux, st, logger, relationshipEnabled)
	}
	// D6：恢复需要身份与恢复两个开关同时打开。
	if cfg.Features["feature_stable_identity"] && cfg.Features["feature_identity_recovery"] {
		registerRecoveryRoutes(mux, st, logger)
	}
	// CP4a：许可与关系状态；需要身份与关系能力两个开关同时打开。
	if cfg.Features["feature_stable_identity"] && relationshipEnabled {
		registerConsentRoutes(mux, st, logger)
	}
	// CP4b：召回上下文；同一条开关，关闭时整组不注册。
	if cfg.Features["feature_stable_identity"] && relationshipEnabled {
		registerRecallRoutes(mux, st, logger)
	}
	// CP4d：边界反馈；同一条开关，关闭时不注册。
	if cfg.Features["feature_stable_identity"] && relationshipEnabled {
		registerFeedbackRoutes(mux, st, logger)
	}

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

type createSessionRequest struct {
	MatchID string `json:"match_id"`
	Mode    string `json:"mode"`
}

func handleCreateSession(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !allowAction(w, r, "session.create", "process", sessionCreateLimit, sessionCreateWindow) {
			return
		}
		var req createSessionRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if req.MatchID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "match_required", "需要指定比赛")
			return
		}
		if req.Mode == "" {
			req.Mode = "quiet" // 默认安静看球
		}
		if !allowedModes[req.Mode] {
			httpx.WriteError(w, r, http.StatusBadRequest, "mode_not_supported",
				"当前只支持安静看球模式")
			return
		}

		sess, err := st.CreateSession(r.Context(), req.MatchID, req.Mode)
		if err != nil {
			if errors.Is(err, store.ErrMatchNotFound) {
				httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛")
				return
			}
			logger.Error("创建会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法进入本场，请稍后再试")
			return
		}
		writeSession(w, http.StatusCreated, sess)
	}
}

func handleEndSession(st *store.Store, logger *slog.Logger, replay *replayProxy) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := sessionBound(w, r)
		if !ok {
			return
		}
		sess, err := st.EndSession(r.Context(), id)
		if err != nil {
			if writeSessionError(w, r, err) {
				return
			}
			logger.Error("结束会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法结束本场，请稍后再试")
			return
		}
		// 结束本场：把剩余事件立刻跑完，进入页仍能看到最终比分；
		// 回放不再处于运行中，重进房间回到 0:0 +「点击回放」。
		replay.finishReplay(r.Context(), sess.MatchID)
		// 重复调用返回同一 ended 结果，状态码保持 200
		writeSession(w, http.StatusOK, sess)
	}
}

// writeSessionError 把 store 层的领域错误映射为统一语义。
// 已删除返回 410：对象存在过，但用户已撤回，不可再被引用。
func writeSessionError(w http.ResponseWriter, r *http.Request, err error) bool {
	switch {
	case errors.Is(err, store.ErrSessionDeleted):
		httpx.WriteError(w, r, http.StatusGone, "session_deleted",
			"本场数据已删除，不会再被引用")
		return true
	case errors.Is(err, store.ErrSessionNotFound):
		httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
		return true
	}
	return false
}

// handleSetPaused 暂停或恢复本场。重复调用幂等，不产生副作用。
func handleSetPaused(st *store.Store, paused bool, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := sessionBound(w, r)
		if !ok {
			return
		}
		sess, err := st.SetPaused(r.Context(), id, paused)
		if err != nil {
			switch {
			case errors.Is(err, store.ErrSessionDeleted):
				httpx.WriteError(w, r, http.StatusGone, "session_deleted",
					"本场数据已删除，不会再被引用")
			case errors.Is(err, store.ErrSessionNotFound):
				httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			case errors.Is(err, store.ErrSessionEnded):
				httpx.WriteError(w, r, http.StatusConflict, "session_ended",
					"本场已结束或已到期，不能再暂停或恢复")
			default:
				logger.Error("暂停/恢复会话失败", "err", err.Error())
				httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
					"暂时无法更新本场状态，请稍后再试")
			}
			return
		}
		writeSession(w, http.StatusOK, sess)
	}
}

type environmentRequest struct {
	DisplayMode       *string `json:"display_mode"`
	VisibilityProfile *string `json:"visibility_profile"`
}

// handleUpdateEnvironment 更新设备环境（个人/共享显示）。
// 设备环境是会话属性，不改变身份，也不因此获得任何私人资料。
func handleUpdateEnvironment(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, ok := sessionBound(w, r); !ok {
			return
		}
		var req environmentRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if req.DisplayMode == nil && req.VisibilityProfile == nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "no_change", "没有需要更新的设备环境")
			return
		}
		if req.DisplayMode != nil && !allowedDisplayModes[*req.DisplayMode] {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_environment", "显示方式只能是 personal 或 shared")
			return
		}
		if req.VisibilityProfile != nil && !allowedVisibility[*req.VisibilityProfile] {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_environment", "可见性只能是 private 或 shared")
			return
		}

		sess, err := st.UpdateEnvironment(r.Context(), r.PathValue("id"), store.EnvironmentUpdate{
			DisplayMode:       req.DisplayMode,
			VisibilityProfile: req.VisibilityProfile,
		})
		if err != nil {
			switch {
			case errors.Is(err, store.ErrSessionDeleted):
				httpx.WriteError(w, r, http.StatusGone, "session_deleted",
					"本场数据已删除，不会再被引用")
			case errors.Is(err, store.ErrSessionNotFound):
				httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			case errors.Is(err, store.ErrSessionEnded):
				httpx.WriteError(w, r, http.StatusConflict, "session_ended",
					"本场已结束或已到期，不能更改显示方式")
			case errors.Is(err, store.ErrInvalidEnvironment):
				httpx.WriteError(w, r, http.StatusBadRequest, "invalid_environment",
					"共享可见只在共享显示下成立；切回个人显示时请同时改回私人可见")
			default:
				logger.Error("更新设备环境失败", "err", err.Error())
				httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
					"暂时无法更新显示方式，请稍后再试")
			}
			return
		}
		writeSession(w, http.StatusOK, sess)
	}
}

type controlsRequest struct {
	Quiet           *bool    `json:"quiet"`
	TextOnly        *bool    `json:"text_only"`
	LowMotion       *bool    `json:"low_motion"`
	AllowProactive  *bool    `json:"allow_proactive"`
	ProactiveKinds  []string `json:"proactive_kinds"`
	SpoilerMode     *string  `json:"spoiler_mode"`
	SupportedSide   *string  `json:"supported_side"`
	ExpectedVersion *int     `json:"expected_version"`
}

// validSupportedSide 只接受 home、away 与 none（none 表示清除）。
func validSupportedSide(v string) bool {
	switch strings.TrimSpace(v) {
	case "home", "away", "none":
		return true
	}
	return false
}

var proactiveKindSet = map[string]bool{
	"goal": true, "key_decision": true, "substitution": true,
	"card": true, "correction": true, "stage": true,
}

// validProactiveKinds 校验并去重主动提醒类别；空集合视为非法。
func validProactiveKinds(in []string) ([]string, bool) {
	out := make([]string, 0, len(in))
	seen := map[string]bool{}
	for _, raw := range in {
		k := strings.TrimSpace(raw)
		if !proactiveKindSet[k] {
			return nil, false
		}
		if !seen[k] {
			seen[k] = true
			out = append(out, k)
		}
	}
	if len(out) == 0 {
		return nil, false
	}
	return out, true
}

// validSpoilerMode 只接受三档；其它值一律 400 invalid_spoiler_mode（48 §2.4）。
func validSpoilerMode(m string) bool {
	switch m {
	case "strict", "balanced", "fast":
		return true
	}
	return false
}

// controlsStore 是控制端点需要的最小存储能力；生产实现是 *store.Store。
type controlsStore interface {
	UpdateControls(ctx context.Context, sessionID string, u store.ControlUpdate) (*store.Session, error)
}

// handleUpdateControls 更新本场控制。
//
// 语义（45 号 §8.1）：成功时新版本立即生效；失败时不改动其它设置，并说明能否重试。
func handleUpdateControls(st controlsStore, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, ok := sessionBound(w, r); !ok {
			return
		}
		var req controlsRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if req.Quiet == nil && req.TextOnly == nil && req.LowMotion == nil &&
			req.AllowProactive == nil && req.ProactiveKinds == nil && req.SpoilerMode == nil &&
			req.SupportedSide == nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "no_change", "没有需要更新的设置")
			return
		}
		if req.SpoilerMode != nil && !validSpoilerMode(*req.SpoilerMode) {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_spoiler_mode",
				"防剧透档位只能是 strict、balanced 或 fast")
			return
		}
		if req.SupportedSide != nil && !validSupportedSide(*req.SupportedSide) {
			httpx.WriteError(w, r, http.StatusBadRequest, "invalid_supported_side",
				"主队只能是 home、away 或 none")
			return
		}
		var kinds *[]string
		if req.ProactiveKinds != nil {
			clean, ok := validProactiveKinds(req.ProactiveKinds)
			if !ok {
				httpx.WriteError(w, r, http.StatusBadRequest, "invalid_proactive_kinds",
					"提醒类别只能是 goal、key_decision 或 correction，且至少一项")
				return
			}
			kinds = &clean
		}

		sess, err := st.UpdateControls(r.Context(), r.PathValue("id"), store.ControlUpdate{
			Quiet:           req.Quiet,
			TextOnly:        req.TextOnly,
			LowMotion:       req.LowMotion,
			AllowProactive:  req.AllowProactive,
			ProactiveKinds:  kinds,
			SpoilerMode:     req.SpoilerMode,
			SupportedSide:   req.SupportedSide,
			ExpectedVersion: req.ExpectedVersion,
		})
		if err != nil {
			switch {
			case errors.Is(err, store.ErrSessionDeleted):
				httpx.WriteError(w, r, http.StatusGone, "session_deleted",
					"本场数据已删除，不会再被引用")
			case errors.Is(err, store.ErrSessionNotFound):
				httpx.WriteError(w, r, http.StatusNotFound, "session_not_found", "没有找到这个本场会话")
			case errors.Is(err, store.ErrSessionEnded):
				httpx.WriteError(w, r, http.StatusConflict, "session_ended",
					"本场已结束，不能更改设置")
			case errors.Is(err, store.ErrVersionConflict):
				httpx.WriteError(w, r, http.StatusConflict, "version_conflict",
					"设置已被更新，请重新读取后再改")
			case errors.Is(err, store.ErrCapabilityUnavailable):
				httpx.WriteError(w, r, http.StatusConflict, "capability_unavailable",
					"本版本没有声音输出，现在只能保持仅文字")
			default:
				logger.Error("更新控制失败", "err", err.Error())
				httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
					"暂时无法更改设置，请稍后再试")
			}
			return
		}
		writeSession(w, http.StatusOK, sess)
	}
}

func handleGetSession(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := sessionBound(w, r)
		if !ok {
			return
		}
		sess, err := st.GetSession(r.Context(), id)
		if err != nil {
			if writeSessionError(w, r, err) {
				return
			}
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法读取本场状态")
			return
		}
		// D6：共享显示只返回公开与低敏感字段；私人字段不出现在响应里。
		writeSession(w, http.StatusOK, sess)
	}
}

// handleGetSessionState 只读本场状态：不结算到期、不刷新 last_seen_at。
// 导演台用它判定主动提醒资格，避免自己的轮询把用户伪装成刚刚活跃。
func handleGetSessionState(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := sessionBound(w, r)
		if !ok {
			return
		}
		sess, err := st.GetSessionReadOnly(r.Context(), id)
		if err != nil {
			if writeSessionError(w, r, err) {
				return
			}
			logger.Error("只读会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法读取本场状态")
			return
		}
		writeSession(w, http.StatusOK, sess)
	}
}

// sharedSessionView 是共享显示下的白名单投影。
// 不包含 subject_kind、last_seen_at、开始/结束时间与任何主体信息。
// voice_capability 是部署能力，不是私人资料；用户端需要它区分"能力关闭"与"共享显示静音"。
type sharedSessionView struct {
	SessionID         string    `json:"session_id"`
	MatchID           string    `json:"match_id"`
	State             string    `json:"state"`
	Mode              string    `json:"mode"`
	Quiet             bool      `json:"quiet"`
	TextOnly          bool      `json:"text_only"`
	LowMotion         bool      `json:"low_motion"`
	SpoilerMode       string    `json:"spoiler_mode"`
	ControlVersion    int       `json:"control_version"`
	ExpiresAt         time.Time `json:"expires_at"`
	RetainedUntil     time.Time `json:"retained_until"`
	DisplayMode       string    `json:"display_mode"`
	VisibilityProfile string    `json:"visibility_profile"`
	VoiceCapability   string    `json:"voice_capability"`
}

// writeSession 是会话响应的统一出口。
//
// 共享显示或共享可见时一律返回白名单投影：读取、控制、显示方式、暂停与
// 结束都不能因为走的是写入接口就把主体信息带回给共享设备。
func writeSession(w http.ResponseWriter, status int, sess *store.Session) {
	if sess.DisplayMode == "shared" || sess.VisibilityProfile == "shared" {
		httpx.WriteJSON(w, status, sharedViewOf(sess))
		return
	}
	httpx.WriteJSON(w, status, sess)
}

func sharedViewOf(sess *store.Session) sharedSessionView {
	return sharedSessionView{
		SessionID:         sess.ID,
		MatchID:           sess.MatchID,
		State:             sess.State,
		Mode:              sess.Mode,
		Quiet:             sess.Quiet,
		TextOnly:          sess.TextOnly,
		LowMotion:         sess.LowMotion,
		SpoilerMode:       sess.SpoilerMode,
		ControlVersion:    sess.ControlVersion,
		ExpiresAt:         sess.ExpiresAt,
		RetainedUntil:     sess.RetainedUntil,
		DisplayMode:       sess.DisplayMode,
		VisibilityProfile: sess.VisibilityProfile,
		VoiceCapability:   sess.VoiceCapability,
	}
}
