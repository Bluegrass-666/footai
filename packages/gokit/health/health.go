// Package health 提供三个健康端点与依赖检查注册表。
//
// 三个端点的语义不可混用（施工设计 §6.2）：
//   - /healthz 只证明进程活着，不查依赖
//   - /readyz  回答"本进程能否接业务流量"，依赖不可达时 503
//   - /version 回答"我是谁"，禁止输出密钥、用户数据或安装路径
package health

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"sync"
	"time"
)

// CheckFunc 是一次依赖检查，返回 nil 表示就绪。
type CheckFunc func(ctx context.Context) error

type check struct {
	name string
	fn   CheckFunc
}

// Registry 保存某个服务的依赖检查列表。
type Registry struct {
	service string
	mu      sync.RWMutex
	checks  []check
}

// NewRegistry 创建检查注册表。
func NewRegistry(service string) *Registry {
	return &Registry{service: service}
}

// Add 注册一个具名检查。
func (r *Registry) Add(name string, fn CheckFunc) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.checks = append(r.checks, check{name: name, fn: fn})
}

type checkResult struct {
	Name      string `json:"name"`
	OK        bool   `json:"ok"`
	LatencyMS int64  `json:"latency_ms"`
}

// Run 并发执行全部检查，单项超时 2 秒。
func (r *Registry) Run(ctx context.Context) []checkResult {
	r.mu.RLock()
	items := make([]check, len(r.checks))
	copy(items, r.checks)
	r.mu.RUnlock()

	results := make([]checkResult, len(items))
	var wg sync.WaitGroup
	for i, c := range items {
		wg.Add(1)
		go func(i int, c check) {
			defer wg.Done()
			cctx, cancel := context.WithTimeout(ctx, 2*time.Second)
			defer cancel()
			start := time.Now()
			err := c.fn(cctx)
			results[i] = checkResult{
				Name:      c.name,
				OK:        err == nil,
				LatencyMS: time.Since(start).Milliseconds(),
			}
		}(i, c)
	}
	wg.Wait()
	return results
}

// TCPCheck 通过建立 TCP 连接判断依赖端口是否可达。
// 只证明"能连上"，不证明"已就绪"——真正的就绪判定留给各服务在 S3 之后补齐。
func TCPCheck(addr string, timeout time.Duration) CheckFunc {
	return func(ctx context.Context) error {
		if addr == "" {
			return errUnconfigured
		}
		d := net.Dialer{Timeout: timeout}
		conn, err := d.DialContext(ctx, "tcp", addr)
		if err != nil {
			return err
		}
		return conn.Close()
	}
}

type unconfiguredError struct{}

func (unconfiguredError) Error() string { return "依赖地址未配置" }

var errUnconfigured = unconfiguredError{}

// Info 是 /version 返回的服务识别信息。
type Info struct {
	Service         string
	Version         string
	Commit          string
	BuiltAt         string
	ContractVersion string
	AppEnv          string
	Features        map[string]bool
}

// Handler 承载三个健康端点。
type Handler struct {
	reg  *Registry
	info Info
}

// NewHandler 创建端点处理器。
func NewHandler(reg *Registry, info Info) *Handler {
	return &Handler{reg: reg, info: info}
}

// Register 把三个端点与兜底 404 挂到 mux 上。
func (h *Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("/healthz", h.handleHealthz)
	mux.HandleFunc("/readyz", h.handleReadyz)
	mux.HandleFunc("/version", h.handleVersion)
	mux.HandleFunc("/", h.handleNotFound)
}

func (h *Handler) handleHealthz(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, errorBody(r, "method_not_allowed", "该端点只接受 GET"))
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{
		"status":  "ok",
		"service": h.reg.service,
	})
}

func (h *Handler) handleReadyz(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, errorBody(r, "method_not_allowed", "该端点只接受 GET"))
		return
	}
	results := h.reg.Run(r.Context())
	ready := true
	for _, res := range results {
		if !res.OK {
			ready = false
			break
		}
	}
	status := http.StatusOK
	if !ready {
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, map[string]any{
		"ready":   ready,
		"service": h.reg.service,
		"checks":  results,
	})
}

func (h *Handler) handleVersion(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, errorBody(r, "method_not_allowed", "该端点只接受 GET"))
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"service":          h.info.Service,
		"version":          h.info.Version,
		"commit":           h.info.Commit,
		"built_at":         h.info.BuiltAt,
		"contract_version": h.info.ContractVersion,
		"app_env":          h.info.AppEnv,
		"features":         h.info.Features,
	})
}

func (h *Handler) handleNotFound(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusNotFound, errorBody(r, "not_found", "路径不存在"))
}

func errorBody(r *http.Request, code, message string) map[string]string {
	reqID := ""
	if r != nil {
		reqID = r.Header.Get("X-Request-Id")
	}
	return map[string]string{
		"code":       code,
		"message":    message,
		"request_id": reqID,
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
