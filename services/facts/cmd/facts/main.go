// facts —— 比赛事实、来源、确认与更正。
//
// S3 垂直切片只实现只读查询：场次列表与当前快照。
// 仍不做事实写入、不接收用户观察、不做更正流程。
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpmw"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/facts/internal/operator"
	"example.com/football-companion/services/facts/internal/store"
)

func main() {
	cfg, err := config.Load("facts")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)

	// 运营名册是可选配置：未设置表示不开启运营面；设置了但非法则拒绝启动。
	roster, err := operator.LoadFile(os.Getenv("OPERATOR_ROSTER_FILE"))
	if err != nil {
		logger.Error("运营名册配置错误", "err", err.Error())
		os.Exit(2)
	}
	if roster.Enabled() {
		logger.Info("运营模式已启用", "operators", roster.Count())
	} else {
		logger.Info("运营模式未配置：运营入口不注册，保持 fixture 行为")
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st, err := store.Open(ctx, cfg.PostgresDSN)
	if err != nil {
		logger.Error("数据库连接池创建失败", "err", err.Error())
		os.Exit(1)
	}
	defer st.Close()

	reg := health.NewRegistry(cfg.Service)
	reg.Add("postgres", func(ctx context.Context) error { return st.Ping(ctx) })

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

	mux.HandleFunc("GET /v1/matches", handleListMatches(st, logger))
	mux.HandleFunc("GET /v1/matches/{id}/snapshot", handleSnapshot(st, logger))
	mux.HandleFunc("GET /v1/matches/{id}/safety", handleMatchSafety(st, logger))
	mux.HandleFunc("GET /v1/matches/{id}/companion-snapshot", handleCompanionSnapshot(st, logger))
	mux.HandleFunc("GET /v1/matches/{id}/timeline", handleTimeline(st, logger))

	// 管理端点只在 local 环境注册；非 local 连路由都不存在。
	// 名册存在时进入运营模式：运营入口注册，旧 X-Admin-Token 失效。
	if cfg.AppEnv == config.EnvLocal {
		if roster.Enabled() {
			ops := operator.New(roster, st, logger)
			ops.Register(mux)
			mux.HandleFunc("GET /v1/admin/fact-conflicts/{id}",
				ops.Wrap(operator.RolePublishReviewer, handleGetConflict(st, logger)))
			mux.HandleFunc("POST /v1/admin/fact-conflicts/{id}/decisions",
				ops.Wrap(operator.RolePublishReviewer, handleDecideConflict(st, logger)))
			logger.Info("管理端点改用运营令牌：X-Admin-Token 不再被接受")
		} else {
			adminToken := strings.TrimSpace(os.Getenv("LEDGER_ADMIN_TOKEN"))
			mux.HandleFunc("GET /v1/admin/fact-conflicts/{id}",
				adminOnly(adminToken, handleGetConflict(st, logger)))
			mux.HandleFunc("POST /v1/admin/fact-conflicts/{id}/decisions",
				adminOnly(adminToken, handleDecideConflict(st, logger)))
			if adminToken == "" {
				logger.Warn("LEDGER_ADMIN_TOKEN 未设置，管理端点将一律返回 404")
			}
		}
	}

	// 受控回放：只在开关开启时注册；未开启时连路由都不存在。
	if cfg.ReplayAdminEnabled {
		if ra, err := newReplayAdmin(st, st, cfg.ReplayResetBeforeStart, logger); err != nil {
			logger.Error("回放脚本索引不可用，回放端点不注册", "err", err.Error())
		} else {
			mux.HandleFunc("POST /v1/admin/replays",
				adminToken401(cfg.ReplayAdminToken, ra.handleStart))
			mux.HandleFunc("GET /v1/admin/replays/{match_id}",
				adminToken401(cfg.ReplayAdminToken, ra.handleStatus))
			mux.HandleFunc("POST /v1/admin/replays/{match_id}/cancel",
				adminToken401(cfg.ReplayAdminToken, ra.handleCancel))
			mux.HandleFunc("POST /v1/admin/replays/{match_id}/finish",
				adminToken401(cfg.ReplayAdminToken, ra.handleFinish))
			logger.Info("受控回放端点已注册", "fixtures_root", ra.index.Root())
		}
	}

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

func handleListMatches(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		matches, err := st.ListMatches(r.Context())
		if err != nil {
			logger.Error("查询场次失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛信息暂时不可用，请稍后再试")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{
			"matches": matches,
			"count":   len(matches),
		})
	}
}

func handleSnapshot(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		matchID := r.PathValue("id")
		sn, err := st.LatestSnapshot(r.Context(), matchID)
		if err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				httpx.WriteError(w, r, http.StatusNotFound,
					"match_not_found", "没有找到这场比赛的公开状态")
				return
			}
			logger.Error("查询快照失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		safety, err := st.EffectiveSafety(r.Context(), matchID)
		if err != nil {
			logger.Error("查询安全状态失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "安全状态暂时不可用，请稍后再试")
			return
		}
		sn.Safety = safety
		httpx.WriteJSON(w, http.StatusOK, sn)
	}
}

// handleTimeline 是公开的只读事件时间线：只含公共事实与待确认槽位名。
func handleTimeline(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		matchID := r.PathValue("id")
		exists, err := st.MatchExists(r.Context(), matchID)
		if err != nil {
			logger.Error("查询场次失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛信息暂时不可用")
			return
		}
		if !exists {
			httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛")
			return
		}

		after := int64(0)
		if raw := r.URL.Query().Get("after_position"); raw != "" {
			v, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || v < 0 {
				httpx.WriteError(w, r, http.StatusBadRequest, "bad_request",
					"after_position 必须是非负整数")
				return
			}
			after = v
		}
		limit := 50
		if raw := r.URL.Query().Get("limit"); raw != "" {
			v, err := strconv.Atoi(raw)
			if err != nil || v < 1 {
				httpx.WriteError(w, r, http.StatusBadRequest, "bad_request",
					"limit 必须是正整数")
				return
			}
			limit = v
		}

		tl, err := st.Timeline(r.Context(), matchID, after, limit)
		if err != nil {
			logger.Error("查询时间线失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛事件暂时不可用，请稍后再试")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, tl)
	}
}

// handleMatchSafety 是公开的只读安全开关，不含运营人员与理由。
func handleMatchSafety(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		matchID := r.PathValue("id")
		exists, err := st.MatchExists(r.Context(), matchID)
		if err != nil {
			logger.Error("查询场次失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用")
			return
		}
		if !exists {
			httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛")
			return
		}
		safety, err := st.EffectiveSafety(r.Context(), matchID)
		if err != nil {
			logger.Error("查询安全状态失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "安全状态暂时不可用")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, safety)
	}
}

// handleCompanionSnapshot 返回会话范围的只读投影。
//
// 只投影 match_stage / goal_event / match_end 三个槽位；待确认槽位只给槽位名与原因。
// 观看前沿（"用户已经看到第几分钟"）由 48 号的资格判定负责，本端点只保证
// "候选与冲突不进结论"这一层，不替代防剧透判定。
func handleCompanionSnapshot(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		matchID := r.PathValue("id")
		sessionID := strings.TrimSpace(r.URL.Query().Get("session_id"))
		if sessionID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "缺少本场会话标识")
			return
		}

		active, err := st.SessionActive(r.Context(), sessionID)
		if err != nil {
			logger.Error("查询会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "本场状态暂时不可用，请稍后再试")
			return
		}
		if !active {
			httpx.WriteError(w, r, http.StatusConflict, "session_not_active", "本场已经结束，问答已停止")
			return
		}

		sn, err := st.LatestSnapshot(r.Context(), matchID)
		if err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				httpx.WriteError(w, r, http.StatusNotFound, "match_not_found", "没有找到这场比赛的公开状态")
				return
			}
			logger.Error("查询快照失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}

		safety, err := st.EffectiveSafety(r.Context(), matchID)
		if err != nil {
			logger.Error("查询安全状态失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "安全状态暂时不可用，请稍后再试")
			return
		}
		sn.Safety = safety

		confirmed, corrections, err := st.ConfirmedSlots(r.Context(), matchID, sn.LedgerPosition)
		if err != nil {
			logger.Error("回放已确认槽位失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		pending, err := st.PendingSlots(r.Context(), matchID, sn.LedgerPosition)
		if err != nil {
			logger.Error("查询待确认槽位失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		recent, err := st.RecentEvents(r.Context(), matchID, sn.LedgerPosition, 20)
		if err != nil {
			logger.Error("查询事件列表失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		changes, err := st.RecentChanges(r.Context(), matchID, sn.LedgerPosition, 20)
		if err != nil {
			logger.Error("查询变更列表失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}

		count, err := st.ConfirmedEventCount(r.Context(), matchID, sn.LedgerPosition)
		if err != nil {
			logger.Error("查询事件总数失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable,
				"dependency_unavailable", "比赛状态暂时不可用，请稍后再试")
			return
		}
		comp := store.BuildCompanionSnapshot(*sn, true, confirmed, pending, corrections, recent, changes)
		comp.ConfirmedEventCount = count
		httpx.WriteJSON(w, http.StatusOK, comp)
	}
}
