// voice —— 语音回合、分段接收与（桩）转写。
//
// VP1 只实现前半段：
//
//	POST /v1/voice-turns                     创建协商结果
//	POST /v1/voice-turns/{id}/start           用户明确开始
//	POST /v1/voice-turns/{id}/frames          接收一段音频
//	POST /v1/voice-turns/{id}/seal            封口并返回候选文字
//	POST /v1/voice-turns/{id}/cancel          取消并清理
//	GET  /v1/voice-turns/{id}                 读取当前状态
//
// 仍不做：真识别、/adopt、临时文本流式、音频落盘、TTS。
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
	"example.com/football-companion/services/voice/internal/asr"
	"example.com/football-companion/services/voice/internal/httpapi"
	"example.com/football-companion/services/voice/internal/store"
)

const (
	// turnTTL 是协商结果的寿命，过期后 start 直接失败。
	turnTTL = 5 * time.Minute
	// segmentGrace 是终态回合同分段的保留时间。
	segmentGrace = 60 * time.Second
	// turnRetention 是回合元数据的保留时间，用于对账与查错。
	turnRetention = 24 * time.Hour
	// cleanupInterval 是后台清理周期。
	cleanupInterval = 30 * time.Second
)

func main() {
	cfg, err := config.Load("voice")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	mode, err := asr.ParseMode(os.Getenv("VOICE_ASR_MODE"))
	if err != nil {
		fmt.Fprintf(os.Stderr, "VOICE_ASR_MODE 非法: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)
	if mode != asr.ModeFinalFixed {
		logger.Warn("识别处于非默认模式", "mode", string(mode))
	}

	// 真识别模式才连引擎；桩模式不依赖引擎进程。
	var engine *asr.Engine
	if mode == asr.ModeEngine {
		engineURL := strings.TrimSpace(os.Getenv("ASR_ENGINE_URL"))
		if engineURL == "" {
			engineURL = "http://127.0.0.1:8090"
		}
		engine = asr.NewEngine(engineURL)
		logger.Info("识别引擎已配置", "url", engineURL)
	}
	hotwords := splitList(os.Getenv("VOICE_HOTWORDS"))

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

	httpapi.New(st, httpapi.Config{
		// 桩按 VOICE_ASR_MODE 构造：uncertain/off 用于验证不确定与降级路径，
		// engine 模式下桩不参与（见 httpapi 的引擎分支），作为引擎故障时的兜底。
		Recognizer: asr.NewStub(mode),
		Engine:     engine,
		Mode:       mode,
		Hotwords:   hotwords,
		TurnTTL:    turnTTL,
		Logger:     logger,
	}).Register(mux)

	go cleanupLoop(logger, st)

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// splitList 把逗号分隔的配置拆成切片。
func splitList(raw string) []string {
	parts := strings.Split(raw, ",")
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		if v := strings.TrimSpace(p); v != "" {
			out = append(out, v)
		}
	}
	return out
}

// cleanupLoop 周期删除过期分段与回合。失败只记日志，不影响接请求。
func cleanupLoop(logger *slog.Logger, st *store.Store) {
	ticker := time.NewTicker(cleanupInterval)
	defer ticker.Stop()
	for range ticker.C {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		segments, turns, err := st.Cleanup(ctx, segmentGrace, turnRetention)
		cancel()
		if err != nil {
			logger.Warn("语音数据清理失败", "err", err.Error())
			continue
		}
		if segments > 0 || turns > 0 {
			logger.Info("语音数据已清理", "segments", segments, "turns", turns)
		}
	}
}
