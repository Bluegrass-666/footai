// companion —— 对话编排、许可检查与降级。
//
// S2 阶段只实现：配置加载、日志、健康三端点、优雅退出。
// 不生成任何内容、不保存输入、不做关系表达。
package main

import (
	"fmt"
	"net/http"
	"os"
	"time"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/logging"
)

func main() {
	cfg, err := config.Load("companion")
	if err != nil {
		fmt.Fprintf(os.Stderr, "配置错误: %v\n", err)
		os.Exit(2)
	}

	logger := logging.New(cfg.Service, cfg.LogLevel)

	reg := health.NewRegistry(cfg.Service)
	reg.Add("postgres", health.TCPCheck(cfg.PostgresAddr, 2*time.Second))
	reg.Add("redis", health.TCPCheck(cfg.RedisAddr, 2*time.Second))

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

	srv := httpserver.New(cfg.Addr, logging.Middleware(mux, logger))
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}
