// gateway —— 会话、权限与外部入口。
//
// S3 垂直切片只实现「进入本场」与「结束本场」两个动作：
//   POST /v1/watch-sessions            建立访客本场会话
//   POST /v1/watch-sessions/{id}/end   结束会话（幂等，不可逆）
//   GET  /v1/watch-sessions/{id}       读取会话状态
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
	"time"

	"example.com/football-companion/packages/gokit/buildinfo"
	"example.com/football-companion/packages/gokit/config"
	"example.com/football-companion/packages/gokit/health"
	"example.com/football-companion/packages/gokit/httpmw"
	"example.com/football-companion/packages/gokit/httpserver"
	"example.com/football-companion/packages/gokit/httpx"
	"example.com/football-companion/packages/gokit/logging"
	"example.com/football-companion/services/gateway/internal/store"
)

// 首轮只允许「安静看球」（21 号 §7.2）。
var allowedModes = map[string]bool{"quiet": true}

func main() {
	cfg, err := config.Load("gateway")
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

	mux.HandleFunc("POST /v1/watch-sessions", handleCreateSession(st, logger))
	mux.HandleFunc("POST /v1/watch-sessions/{id}/end", handleEndSession(st, logger))
	mux.HandleFunc("PATCH /v1/watch-sessions/{id}/controls", handleUpdateControls(st, logger))
	mux.HandleFunc("GET /v1/watch-sessions/{id}", handleGetSession(st, logger))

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
		httpx.WriteJSON(w, http.StatusCreated, sess)
	}
}

func handleEndSession(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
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
		// 重复调用返回同一 ended 结果，状态码保持 200
		httpx.WriteJSON(w, http.StatusOK, sess)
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

type controlsRequest struct {
	Quiet           *bool `json:"quiet"`
	TextOnly        *bool `json:"text_only"`
	LowMotion       *bool `json:"low_motion"`
	ExpectedVersion *int  `json:"expected_version"`
}

// handleUpdateControls 更新本场控制。
//
// 语义（45 号 §8.1）：成功时新版本立即生效；失败时不改动其它设置，并说明能否重试。
func handleUpdateControls(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req controlsRequest
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "bad_request", "请求格式不正确")
			return
		}
		if req.Quiet == nil && req.TextOnly == nil && req.LowMotion == nil {
			httpx.WriteError(w, r, http.StatusBadRequest, "no_change", "没有需要更新的设置")
			return
		}

		sess, err := st.UpdateControls(r.Context(), r.PathValue("id"), store.ControlUpdate{
			Quiet:           req.Quiet,
			TextOnly:        req.TextOnly,
			LowMotion:       req.LowMotion,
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
		httpx.WriteJSON(w, http.StatusOK, sess)
	}
}

func handleGetSession(st *store.Store, logger *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		sess, err := st.GetSession(r.Context(), r.PathValue("id"))
		if err != nil {
			if writeSessionError(w, r, err) {
				return
			}
			logger.Error("读取会话失败", "err", err.Error())
			httpx.WriteError(w, r, http.StatusServiceUnavailable, "dependency_unavailable",
				"暂时无法读取本场状态")
			return
		}
		httpx.WriteJSON(w, http.StatusOK, sess)
	}
}
