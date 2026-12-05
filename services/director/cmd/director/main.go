// director —— 舞台与呈现状态，以及延迟资格判定。
//
// E1 阶段实现：从 gateway 与 facts 读取输入，用纯函数判定"能不能说"，
// 并写不可变判定记录。不含投递、不含实时连接、不生成任何文案。
package main

import (
	"context"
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
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/director/internal/delivery"
	"example.com/football-companion/services/director/internal/eligibility"
	"example.com/football-companion/services/director/internal/playback"
	"example.com/football-companion/services/director/internal/source"
	"example.com/football-companion/services/director/internal/stage"
	"example.com/football-companion/services/director/internal/store"
)

func main() {
	cfg, err := config.Load("director")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st, err := store.Open(ctx, cfg.PostgresDSN)
	if err != nil {
		logger.Error("数据库连接池创建失败", "err", err.Error())
		os.Exit(1)
	}
	defer st.Close()

	reg := health.NewRegistry(cfg.Service)
	reg.Add("postgres", health.TCPCheck(cfg.PostgresAddr, 2*time.Second))

	handler := health.NewHandler(reg, health.Info{
		Service:         cfg.Service,
		Version:         buildinfo.Version,
		Commit:          buildinfo.Commit,
		BuiltAt:         buildinfo.BuiltAt,
		ContractVersion: buildinfo.ContractVersion,
		AppEnv:          cfg.AppEnv,
		Features:        cfg.Features,
	})

	dst, err := delivery.Open(ctx, cfg.PostgresDSN)
	if err != nil {
		logger.Error("投递存储连接池创建失败", "err", err.Error())
		os.Exit(1)
	}
	defer dst.Close()

	mux := http.NewServeMux()
	handler.Register(mux)

	// 播放状态只驻内存：重启回到 idle，属于失败关闭。
	playback.Handler{Store: playback.New(playback.LogPublisher{Logger: logger})}.Register(mux)

	// CP5a：舞台可见性。三档用户选择 + 会话边界派生的 closed。
	stageStore, err := stage.Open(ctx, cfg.PostgresDSN)
	if err != nil {
		logger.Error("舞台存储连接池创建失败", "err", err.Error())
		os.Exit(1)
	}
	defer stageStore.Close()
	ledgerPath := envOr("STAGE_ASSET_LEDGER", "packages/assets/ledger.json")
	ledger, err := stage.LoadLedger(ledgerPath)
	if err != nil {
		logger.Error("资产台账装载失败", "path", ledgerPath, "err", err.Error())
		os.Exit(1)
	}
	stage.Handler{
		Store:      stageStore,
		Runtime:    stage.NewRuntime(),
		Source:     src2(cfg),
		Ledger:     ledger,
		LedgerPath: ledgerPath,
		Logger:     logger,
	}.Register(mux)

	// 读取与用户主动取消/送达核对不需要管理令牌：它们只作用于本会话。
	// PR-1：主动提醒只在部署开关打开时运行；用户授权仍在会话级判定。
	var proactive *proactiveWatcher
	if cfg.Features["feature_proactive_companion"] || cfg.ReplayCommentary {
		var commenter *commentaryClient
		if cfg.ReplayCommentary {
			commenter = newCommentaryClient()
			logger.Info("回放解说已开启：按事件产出解说")
		}
		proactive = newProactiveWatcher(dst, src2(cfg), logger, cfg.ReplayCommentary, commenter, cfg.ReplayClosingPrewarm, cfg.ReplayClosingCopy)
		if len(cfg.ReplayClosingCopy) > 0 {
			logger.Info("终场固定结语已配置", "matches", len(cfg.ReplayClosingCopy))
		}
		go proactive.Run(context.Background())
		if cfg.Features["feature_proactive_companion"] {
			logger.Info("主动提醒已启用：等待会话授权与已确认进球")
		}
	}
	mux.HandleFunc("GET /v1/watch-sessions/{id}/deliveries", handleList(dst, src2(cfg), proactive, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/deliveries/{action_id}/cancel", handleCancel(dst, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/deliveries/{action_id}/deliver", handleDeliver(dst, src2(cfg), logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/replay-opening", handleReplayOpening(proactive, logger))

	go expireLoop(logger, dst)

	// 管理端点只在本机开发环境注册；非 local 环境对外不存在。
	if cfg.AppEnv == config.EnvLocal {
		adminToken := strings.TrimSpace(os.Getenv("LEDGER_ADMIN_TOKEN"))
		src := source.New(
			baseURL("GATEWAY_BASE_URL", "http://127.0.0.1:8080"),
			baseURL("FACTS_BASE_URL", "http://127.0.0.1:8081"),
		)
		mux.HandleFunc("POST /v1/admin/eligibility/evaluate",
			adminOnly(adminToken, handleEvaluate(st, src, eligibility.DefaultConfig(), logger)))
		mux.HandleFunc("POST /v1/watch-sessions/{id}/deliveries",
			adminOnly(adminToken, handleEnqueue(dst, src, eligibility.DefaultConfig(), logger)))
		if adminToken == "" {
			logger.Warn("LEDGER_ADMIN_TOKEN 未设置，判定端点将一律返回 404")
		}
	}

	srv := httpserver.New(cfg.Addr, logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger))
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// src2 在非 local 环境下也给送达核对提供只读来源。
func src2(cfg *config.Config) *source.Client {
	return source.New(
		baseURL("GATEWAY_BASE_URL", "http://127.0.0.1:8080"),
		baseURL("FACTS_BASE_URL", "http://127.0.0.1:8081"),
	)
}

// expireLoop 周期把过期未送达的动作收敛为 expired。失败只记日志。
func expireLoop(logger *slog.Logger, dst *delivery.Store) {
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		n, err := dst.ExpireQueued(ctx)
		cancel()
		if err != nil {
			logger.Warn("投递动作清扫失败", "err", err.Error())
			continue
		}
		if n > 0 {
			logger.Info("过期投递动作已收敛", "actions", n)
		}
	}
}

// baseURL 读取依赖服务地址；缺省值只适用于本机开发。
// envOr 读环境变量，缺失时用默认值。
func envOr(key, fallback string) string { return baseURL(key, fallback) }

func baseURL(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}
