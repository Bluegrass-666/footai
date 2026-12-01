// realtime —— 实时连接、打断与转发。
//
// RT 切片（FEATURE_REALTIME）：票据握手、主题授权与一次快照基线。
// 开关关闭时只保留配置、日志、健康三端点与优雅退出，行为与 S2 骨架一致。
package main

import (
	"context"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"strings"

	"github.com/redis/go-redis/v9"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/realtime/internal/conn"
	"example.com/football-companion/services/realtime/internal/gateway"
)

func main() {
	cfg, err := config.Load("realtime")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)

	reg := health.NewRegistry(cfg.Service)

	var rdb *redis.Client
	if cfg.Features["feature_realtime"] {
		if cfg.RedisAddr == "" {
			fmt.Fprintln(os.Stderr, "配置错误: FEATURE_REALTIME 已开启但 REDIS_URL 未配置或无法解析")
			os.Exit(2)
		}
		rdb = redis.NewClient(&redis.Options{Addr: cfg.RedisAddr})
		defer rdb.Close()
		reg.Add("redis", func(ctx context.Context) error { return rdb.Ping(ctx).Err() })
	}

	handler := health.NewHandler(reg, health.Info{
		Service:         cfg.Service,
		Version:         buildinfo.Version,
		Commit:          buildinfo.Commit,
		BuiltAt:         buildinfo.BuiltAt,
		ContractVersion: buildinfo.ContractVersion,
		AppEnv:          cfg.AppEnv,
		Features:        cfg.Features,
	})

	mux := http.NewServeMux()
	handler.Register(mux)

	if rdb != nil {
		stats := conn.NewStats()
		gw := gateway.New(gatewayBaseURL())
		server := conn.Server{
			Tickets:        conn.NewTicketStore(rdb),
			Gateway:        gw,
			Hub:            conn.NewHub(gw, logger, stats),
			Stats:          stats,
			Logger:         logger,
			OriginPatterns: originPatterns(cfg.CORSOrigins),
		}
		server.Register(mux)
	}

	srv := httpserver.New(cfg.Addr, logging.Middleware(mux, logger))
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// gatewayBaseURL 读取 gateway 地址；缺省值只适用于本机开发。
func gatewayBaseURL() string {
	if v := strings.TrimSpace(os.Getenv("GATEWAY_BASE_URL")); v != "" {
		return v
	}
	return "http://127.0.0.1:8080"
}

// originPatterns 把 CORS 来源转成 WebSocket 允许的 host 模式。
func originPatterns(origins []string) []string {
	out := make([]string, 0, len(origins))
	for _, raw := range origins {
		u, err := url.Parse(raw)
		if err != nil || u.Host == "" {
			continue
		}
		out = append(out, u.Host)
	}
	return out
}
