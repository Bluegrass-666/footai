// tts —— 语音合成服务（8087）。
//
// 本版本只提供桩：按字数生成等长静音，用于门禁与前端联调。
// 真实现属 CP3b，且必须等开声门实测通过；TTS_MODE=local 在本构建直接拒绝启动，
// 不静默降级成桩。
//
//	POST /v1/speech                 为已定稿的回合建立合成
//	GET  /v1/speech/{id}/audio      读取音频（只驻内存，120 秒过期）
package main

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpmw"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/tts/internal/audiostream"
	"example.com/football-companion/services/tts/internal/httpapi"
	"example.com/football-companion/services/tts/internal/session"
	"example.com/football-companion/services/tts/internal/synth"
)

const (
	// audioTTLDefault 是音频在内存中的寿命；可用 TTS_AUDIO_TTL_SECONDS 覆盖，
	// 以便回放预热（最后 5 分钟 → 终场）不因 120 秒过期。
	audioTTLDefault = 120 * time.Second
	// audioCapacity 是同时在内存中的音频条数上限。
	audioCapacity = 64
	// synthTimeout 是单次合成的硬超时。
	// 本轮两路语音的演示口径：首声预算 8 秒，留 4 秒余量给长句；
	// 产品目标仍是首声 3s，正式发布前需重测（见交接）。
	synthTimeout = 12 * time.Second
	// synthQueue 是同时合成的上限，满了快速失败。
	synthQueue = 4
	// voiceSlotsDefault 是同时允许出声的会话数；本轮演示两路，
	// 第三路收到 409 voice_in_use、只留文字。可用 TTS_VOICE_SLOTS 覆盖。
	voiceSlotsDefault = 2
)

func main() {
	cfg, err := config.Load("tts")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	mode, err := synth.ParseMode(os.Getenv("TTS_MODE"))
	if err != nil {
		fmt.Fprintf(os.Stderr, "%v\n", err)
		os.Exit(2)
	}
	var engine synth.Synth
	if mode == synth.ModeLocal {
		engineURL := strings.TrimSpace(os.Getenv("TTS_ENGINE_URL"))
		engine, err = synth.NewLocal(engineURL)
	} else {
		engine, err = synth.New(mode)
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "%v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)
	switch mode {
	case synth.ModeOff:
		logger.Info("合成为关闭状态", "mode", string(mode))
	case synth.ModeStub:
		logger.Warn("合成处于桩模式：产出静音，不得用于听感验收", "mode", string(mode))
	case synth.ModeLocal:
		logger.Info("合成使用本地引擎", "url", strings.TrimSpace(os.Getenv("TTS_ENGINE_URL")))
	}

	gatewayURL := strings.TrimSpace(os.Getenv("TTS_GATEWAY_URL"))
	if gatewayURL == "" {
		gatewayURL = "http://127.0.0.1:8080"
	}

	store := audiostream.New(audioCapacity, audioTTLFromEnv())
	voiceSlots := voiceSlotsFromEnv()
	server := httpapi.New(httpapi.Config{
		Synth:      engine,
		Mode:       mode,
		Store:      store,
		Sessions:   session.New(gatewayURL),
		Logger:     logger,
		Timeout:    synthTimeout,
		QueueCap:   synthQueue,
		VoiceSlots: voiceSlots,
	})
	logger.Info("语音租约槽位", "voice_slots", voiceSlots, "synth_timeout", synthTimeout.String())

	reg := health.NewRegistry(cfg.Service)
	reg.Add("model", func(ctx context.Context) error {
		if mode == synth.ModeOff {
			return nil
		}
		if engine == nil {
			return fmt.Errorf("合成器未就绪")
		}
		if local, ok := engine.(*synth.Local); ok {
			return local.Healthy(ctx)
		}
		return nil
	})
	reg.Add("audio_store", func(context.Context) error { return nil })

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
	server.Register(mux)

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// 保留 slog 引用，便于后续把合成耗时写入结构化日志。
var _ = slog.LevelInfo

// audioTTLFromEnv 读取音频保留期；缺省 120 秒，非法值拒绝启动（与其它配置约定一致）。
func audioTTLFromEnv() time.Duration {
	raw := strings.TrimSpace(os.Getenv("TTS_AUDIO_TTL_SECONDS"))
	if raw == "" {
		return audioTTLDefault
	}
	secs, err := strconv.Atoi(raw)
	if err != nil || secs <= 0 {
		fmt.Fprintf(os.Stderr, "TTS_AUDIO_TTL_SECONDS=%q 不是合法正整数", raw)
		os.Exit(2)
	}
	return time.Duration(secs) * time.Second
}

// voiceSlotsFromEnv 读取同时出声的会话数；缺省 2，非法值拒绝启动。
func voiceSlotsFromEnv() int {
	raw := strings.TrimSpace(os.Getenv("TTS_VOICE_SLOTS"))
	if raw == "" {
		return voiceSlotsDefault
	}
	slots, err := strconv.Atoi(raw)
	if err != nil || slots <= 0 {
		fmt.Fprintf(os.Stderr, "TTS_VOICE_SLOTS=%q 不是合法正整数", raw)
		os.Exit(2)
	}
	return slots
}
