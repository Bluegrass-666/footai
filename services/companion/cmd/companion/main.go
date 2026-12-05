// companion —— 陪看回合运行时：回合裁决、控制优先、文字回应与降级。
//
// 本服务不保存回复原文，不做语音合成，不主动发起。语音合成与播放属 CP3（尚未实现），
// text_only 语义不变：本版本仍无声音输出。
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
	"example.com/football-companion/services/companion/internal/factsclient"
	"example.com/football-companion/services/companion/internal/gatewayclient"
	"example.com/football-companion/services/companion/internal/httpapi"
	"example.com/football-companion/services/companion/internal/llm"
	"example.com/football-companion/services/companion/internal/store"
	"example.com/football-companion/services/companion/internal/ttsclient"
)

const (
	// staleGrace 是未呈现回合的最长寿命。超过即收敛为 cancelled，不补发。
	staleGrace = 90 * time.Second
	// cleanupInterval 是后台收敛的周期。
	cleanupInterval = 30 * time.Second
)

func main() {
	cfg, err := config.Load("companion")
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

	mode, err := llm.ParseMode(os.Getenv("COMPANION_LLM_MODE"))
	if err != nil {
		fmt.Fprintf(os.Stderr, "%v\n", err)
		os.Exit(2)
	}
	var completer llm.Completer
	switch mode {
	case llm.ModeStub:
		completer = llm.Stub{Delay: envDuration("COMPANION_LLM_STUB_DELAY_MS")}
	case llm.ModeLive:
		base := envOr("MODEL_PROVIDER_BASE_URL", "")
		if base == "" || strings.Contains(base, ".invalid") || strings.Contains(base, "replace-with-") {
			fmt.Fprintln(os.Stderr, "COMPANION_LLM_MODE=live 需要 MODEL_PROVIDER_BASE_URL")
			os.Exit(2)
		}
		completer = llm.NewClient(base, os.Getenv("MODEL_PROVIDER_KEY"), envOr("COMPANION_MODEL", "deepseek-chat"))
		logger.Info("生成使用真模型", "base", base)
	default:
		logger.Info("生成未启用（COMPANION_LLM_MODE=off）")
	}

	// 合成是休眠路径：只有 COMPANION_TTS_URL 显式配置且会话 voice_optional 时才请求。
	var speaker httpapi.Synthesizer
	if ttsURL := strings.TrimSpace(os.Getenv("COMPANION_TTS_URL")); ttsURL != "" {
		speaker = ttsclient.New(ttsURL)
		logger.Info("合成已接入", "url", ttsURL)
	}

	gatewayURL := envOr("COMPANION_GATEWAY_URL", "http://127.0.0.1:8080")
	factsURL := envOr("COMPANION_FACTS_URL", "http://127.0.0.1:8081")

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

	if cfg.ReplayCommentary {
		mux.HandleFunc("POST /v1/commentary", handleCommentary(newCommentaryGenerator(completer, mode), logger))
		logger.Info("回放解说已开启")
	}

	httpapi.New(httpapi.Config{
		Store:    st,
		Sessions: gatewayclient.New(gatewayURL),
		Facts:    factsclient.New(factsURL),
		Logger:   logger,
		Mode:     mode,
		LLM:      completer,
		TTS:      speaker,
		// CP4b：召回与许可同属一条开关；关闭时 companion 一次也不请求召回。
		RecallEnabled: cfg.Features["feature_stable_identity"] && cfg.Features["feature_relationship_memory"],
		// CP4d：护栏默认可用；关掉时按 G4 退到无记忆最小路径，用于演练与排障。
		GuardrailEnabled: strings.TrimSpace(os.Getenv("COMPANION_GUARDRAIL_MODE")) != "off",
	}).Register(mux)

	go staleLoop(logger, st)

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// envDuration 读取毫秒级延迟，非法值按 0 处理（只用于验收模拟慢生成）。
func envDuration(key string) time.Duration {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return 0
	}
	var ms int
	if _, err := fmt.Sscanf(raw, "%d", &ms); err != nil || ms <= 0 {
		return 0
	}
	return time.Duration(ms) * time.Millisecond
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

// staleLoop 周期把超时未呈现的回合收敛为 cancelled。失败只记日志。
func staleLoop(logger *slog.Logger, st *store.Store) {
	ticker := time.NewTicker(cleanupInterval)
	defer ticker.Stop()
	for range ticker.C {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		n, err := st.ExpireStale(ctx, staleGrace)
		cancel()
		if err != nil {
			logger.Warn("回合收敛失败", "err", err.Error())
			continue
		}
		if n > 0 {
			logger.Info("超时回合已收敛", "turns", n)
		}
	}
}
