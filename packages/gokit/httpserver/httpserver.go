// Package httpserver 提供带超时与优雅退出的 HTTP 服务外壳。
//
// 约束（施工设计 §6.5）：
//   - 默认只监听本机回环地址；绑定非回环地址时告警
//   - 收到 SIGINT / SIGTERM 后 5 秒内完成退出
//   - 未捕获错误返回 500 JSON，不含堆栈
package httpserver

import (
	"context"
	"errors"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"log/slog"
)

// New 创建配置好超时的 Server。
func New(addr string, handler http.Handler) *http.Server {
	return &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
}

// Run 启动服务并阻塞直到收到退出信号。
func Run(srv *http.Server, logger *slog.Logger) error {
	if !isLoopback(srv.Addr) {
		logger.Warn("服务绑定在非回环地址", "addr", srv.Addr,
			"hint", "本机开发应使用 127.0.0.1；对外暴露需要显式决策")
	}

	errCh := make(chan error, 1)
	go func() {
		logger.Info("服务启动", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)

	select {
	case err := <-errCh:
		return err
	case sig := <-stop:
		logger.Info("收到退出信号，开始优雅退出", "signal", sig.String())
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			logger.Error("优雅退出超时", "err", err.Error())
			return err
		}
		logger.Info("已退出")
		return nil
	}
}

func isLoopback(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		host = addr
	}
	host = strings.Trim(host, "[]")
	if host == "" || host == "localhost" {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}
