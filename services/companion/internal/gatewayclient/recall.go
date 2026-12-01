package gatewayclient

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"

	"example.com/football-companion/packages/gokit/httpx"
)

// RecallItem 是一条可以被提起的已保存内容。
//
// 只保留来源与用途：没有对话原文，也没有对象之外的上下文。
type RecallItem struct {
	Kind            string          `json:"kind"`
	Value           json.RawMessage `json:"value,omitempty"`
	Purpose         string          `json:"purpose"`
	RecalledBecause string          `json:"recalled_because"`
	ExpiresAt       *string         `json:"expires_at"`
	NeedsReview     bool            `json:"needs_review"`
}

// RecallContext 是本回合的召回结果。
//
// Version 用于生成前与呈现前各复核一次：版本不同即丢弃召回内容。
type RecallContext struct {
	Items   []RecallItem `json:"items"`
	Version string       `json:"recall_version"`
}

// EmptyRecall 是"这次不引用任何已保存内容"的显式值。
func EmptyRecall() *RecallContext {
	return &RecallContext{Items: []RecallItem{}, Version: "0.0"}
}

// GetRecall 读取本回合可被提起的内容。
//
// 超时、5xx、解析失败一律返回 ErrUnavailable，由调用方降级为无记忆作答——
// 召回属可放弃能力，不得因为它拖垮本回合。
func (c *Client) GetRecall(ctx context.Context, sessionID, task string) (*RecallContext, error) {
	q := url.Values{}
	if task != "" {
		q.Set("task", task)
	}
	endpoint := fmt.Sprintf("%s/v1/recall-context?%s", c.base, q.Encode())
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	httpx.PropagateRequestID(ctx, req)
	req.Header.Set("X-Watch-Session", sessionID)
	resp, err := c.hc.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("%w: status %d", ErrUnavailable, resp.StatusCode)
	}
	var out RecallContext
	dec := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, c.maxLen))
	if err := dec.Decode(&out); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	if out.Items == nil {
		out.Items = []RecallItem{}
	}
	return &out, nil
}
