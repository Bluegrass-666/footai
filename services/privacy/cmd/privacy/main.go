// privacy —— 删除、撤回屏障与数据生命周期。
//
// S4 首轮只实现一个范围：删除整场会话数据。
//   POST /v1/privacy/deletions          建立屏障并删除本场数据
//   GET  /v1/privacy/deletions/{id}     查询删除状态
//
// 仍不做：偏好与共同记录删除、导出、账户删除、异步清理任务。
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
	"example.com/football-companion/services/privacy/internal/store"
)

func main() {
	cfg, err := config.Load("privacy")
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

	mux.HandleFunc("POST /v1/privacy/deletions", handleRequestDeletion(st, logger))
	mux.HandleFunc("GET /v1/privacy/deletions/{id}", handleGetDeletion(st, logger))

	chain := logging.Middleware(httpmw.CORS(cfg.CORSOrigins)(mux), logger)
	srv := httpserver.New(cfg.Addr, chain)
	if err := httpserver.Run(srv, logger); err != nil {
		logger.Error("服务异常退出", "err", err.Error())
		os.Exit(1)
	}
}

type deletionInput struct {
	SessionID string `json:"session_id"`
	Scope     string `json:"scope"`
}

func handleRequestDeletion(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		// 归属证明：请求头必须存在，且与请求体指向同一会话。
		// 缺失时不读请求体；不一致时在任何事务之前返回，不建立墓碑。
		sessionHeader := strings.TrimSpace(r.Header.Get("X-Watch-Session"))
		if sessionHeader == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "session_required",
				"需要本场会话标识才能删除")
			return
		}
		var in deletionInput
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if in.SessionID == "" {
			httpx.WriteError(w, r, http.StatusBadRequest, "session_required", "需要指定要删除的本场")
			return
		}
		if sessionHeader != in.SessionID {
			httpx.WriteError(w, r, http.StatusNotFound, "session_not_found",
				"没有找到这个本场会话")
			return
		}
		// 首轮只支持整场删除
		if in.Scope != "" && in.Scope != "session" {
			httpx.WriteError(w, r, http.StatusBadRequest, "scope_not_supported",
				"当前只支持删除整场数据")
			return
		}

		req, err := st.RequestDeletion(r.Context(), in.SessionID)
		if err != nil {
			if errors.Is(err, store.ErrSessionNotFound) {
				httpx.WriteError(w, r, http.StatusNotFound, "session_not_found",
					"没有找到这个本场会话")
				return
			}
			logger.Error("删除失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法完成删除，请稍后再试")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]any{
			"request_id":   req.RequestID,
			"session_id":   req.SessionID,
			"scope":        req.Scope,
			"state":        req.State,
			"completed_at": req.CompletedAt,
			"user_notice":  "本场数据已删除，不会再被引用。",
		})
	}
}

func handleGetDeletion(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		req, err := st.GetRequest(r.Context(), r.PathValue("id"))
		if err != nil {
			logger.Error("读取删除请求失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusNotFound, "request_not_found",
				"没有找到这个删除请求")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, req)
	}
}
