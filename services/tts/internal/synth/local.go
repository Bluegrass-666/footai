package synth

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// 引擎访问错误。
var (
	// ErrEngineTimeout 表示引擎在时限内没有返回。
	ErrEngineTimeout = errors.New("speech engine timeout")
	// ErrEngineFailed 表示引擎不可达或返回失败。
	ErrEngineFailed = errors.New("speech engine failed")
)

// Local 通过本地引擎进程合成。
//
// 引擎负责模型与音色嵌入缓存；本类型只做传输、超时与错误映射，
// 返回始终是可直接播放的 WAV（24kHz / 16bit / 单声道）。
type Local struct {
	base string
	hc   *http.Client
}

// NewLocal 创建本地引擎客户端。base 形如 http://127.0.0.1:8088。
func NewLocal(base string) (*Local, error) {
	base = strings.TrimRight(strings.TrimSpace(base), "/")
	if base == "" {
		return nil, ErrEngineURLRequired
	}
	// 12 秒与本服务的合成硬超时对齐：引擎侧也在 12 秒自检超时，
	// 两路并发时首声预算 8 秒，留出排队与返回余量。
	return &Local{base: base, hc: &http.Client{Timeout: 12 * time.Second}}, nil
}

type localRequest struct {
	Text          string `json:"text"`
	MaxDurationMs int    `json:"max_duration_ms"`
}

// Synthesize 调用引擎并返回 WAV 字节与时长。
func (l *Local) Synthesize(ctx context.Context, text string, maxDurationMs int) ([]byte, int, error) {
	body, err := json.Marshal(localRequest{Text: text, MaxDurationMs: maxDurationMs})
	if err != nil {
		return nil, 0, fmt.Errorf("%w: %v", ErrEngineFailed, err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, l.base+"/synthesize", bytes.NewReader(body))
	if err != nil {
		return nil, 0, fmt.Errorf("%w: %v", ErrEngineFailed, err)
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := l.hc.Do(req)
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, 0, ErrEngineTimeout
		}
		return nil, 0, fmt.Errorf("%w: %v", ErrEngineFailed, err)
	}
	defer func() { _ = resp.Body.Close() }()

	if resp.StatusCode == http.StatusGatewayTimeout {
		return nil, 0, ErrEngineTimeout
	}
	if resp.StatusCode != http.StatusOK {
		return nil, 0, fmt.Errorf("%w: status %d", ErrEngineFailed, resp.StatusCode)
	}

	data, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return nil, 0, fmt.Errorf("%w: %v", ErrEngineFailed, err)
	}
	duration, _ := strconv.Atoi(resp.Header.Get("X-Duration-Ms"))
	return data, duration, nil
}

// Healthy 探测引擎健康，供就绪检查使用。
func (l *Local) Healthy(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, l.base+"/healthz", nil)
	if err != nil {
		return ErrEngineFailed
	}
	resp, err := l.hc.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrEngineFailed, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%w: status %d", ErrEngineFailed, resp.StatusCode)
	}
	return nil
}
