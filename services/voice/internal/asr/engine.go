// engine.go —— 本地识别引擎的 HTTP 客户端。
//
// 引擎是独立常驻进程（见 asr/README.md）。本文件只负责说话：
// 开会话、送音频、要终稿、销毁会话。它不缓存文字，也不落盘音频。
package asr

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"time"
)

// ErrEngineUnavailable 表示引擎没开、超时或返回异常。调用方据此降级。
var ErrEngineUnavailable = errors.New("asr engine unavailable")

// Engine 是引擎客户端。
type Engine struct {
	baseURL string
	client  *http.Client
}

// NewEngine 创建客户端，baseURL 形如 http://127.0.0.1:8090。
func NewEngine(baseURL string) *Engine {
	return &Engine{baseURL: baseURL, client: &http.Client{Timeout: 30 * time.Second}}
}

func (e *Engine) post(ctx context.Context, path string, payload any, out any) error {
	body, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, e.baseURL+path, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := e.client.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrEngineUnavailable, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return fmt.Errorf("%w: status %d", ErrEngineUnavailable, resp.StatusCode)
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

// Health 查询引擎是否就绪。
func (e *Engine) Health(ctx context.Context) (bool, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, e.baseURL+"/health", nil)
	if err != nil {
		return false, err
	}
	resp, err := e.client.Do(req)
	if err != nil {
		return false, fmt.Errorf("%w: %v", ErrEngineUnavailable, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return false, nil
	}
	var body struct {
		Status string `json:"status"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		return false, fmt.Errorf("%w: %v", ErrEngineUnavailable, err)
	}
	return body.Status == "ready", nil
}

// Open 开一个识别会话。
func (e *Engine) Open(ctx context.Context) (string, error) {
	var out struct {
		SessionID string `json:"session_id"`
	}
	if err := e.post(ctx, "/session", map[string]any{}, &out); err != nil {
		return "", err
	}
	if out.SessionID == "" {
		return "", fmt.Errorf("%w: empty session id", ErrEngineUnavailable)
	}
	return out.SessionID, nil
}

// Chunk 送一块音频，返回增量与累计文字。
func (e *Engine) Chunk(ctx context.Context, sessionID string, audio []byte, isFinal bool) (string, string, error) {
	var out struct {
		Delta string `json:"delta"`
		Text  string `json:"text"`
	}
	err := e.post(ctx, "/session/"+sessionID+"/chunk", map[string]any{
		"audio_b64": base64.StdEncoding.EncodeToString(audio),
		"is_final":  isFinal,
	}, &out)
	return out.Delta, out.Text, err
}

// Final 封口并取终稿。hotwords 为空表示不带热词。
func (e *Engine) Final(ctx context.Context, sessionID string, hotwords []string) (string, error) {
	var out struct {
		Text string `json:"text"`
	}
	if err := e.post(ctx, "/session/"+sessionID+"/final", map[string]any{"hotwords": hotwords}, &out); err != nil {
		return "", err
	}
	return out.Text, nil
}

// Close 销毁引擎会话，丢弃其内存中的音频。
func (e *Engine) Close(ctx context.Context, sessionID string) {
	req, err := http.NewRequestWithContext(ctx, http.MethodDelete, e.baseURL+"/session/"+sessionID, nil)
	if err != nil {
		return
	}
	if resp, err := e.client.Do(req); err == nil {
		_ = resp.Body.Close()
	}
}
