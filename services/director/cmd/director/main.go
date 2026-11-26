// director —— 舞台与呈现状态，以及延迟资格判定。
//
// E1 阶段实现：从 gateway 与 facts 读取输入，用纯函数判定"能不能说"，
// 并写不可变判定记录。不含投递、不含实时连接、不生成任何文案。
package main

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/director/internal/eligibility"
	"example.com/football-companion/services/director/internal/source"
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

	mux := http.NewServeMux()
	handler.Register(mux)

	// 管理端点只在本机开发环境注册；非 local 环境对外不存在。
	if cfg.AppEnv == config.EnvLocal {
		adminToken := strings.TrimSpace(os.Getenv("LEDGER_ADMIN_TOKEN"))
		src := source.New(
			baseURL("GATEWAY_BASE_URL", "http://127.0.0.1:8080"),
			baseURL("FACTS_BASE_URL", "http://127.0.0.1:8081"),
		)
		mux.HandleFunc("POST /v1/admin/eligibility/evaluate",
			adminOnly(adminToken, handleEvaluate(st, src, eligibility.DefaultConfig(), logger)))
		if adminToken == "" {
			logger.Warn("LEDGER_ADMIN_TOKEN 未设置，判定端点将一律返回 404")
		}
	}

	srv := httpserver.New(cfg.Addr, logging.Middleware(mux, logger))
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

// baseURL 读取依赖服务地址；缺省值只适用于本机开发。
func baseURL(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}
