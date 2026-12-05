package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"example.com/football-companion/packages/gokit/httpx"
)

// 回放解说的生成调用。
//
// 合同（openspec: replay-commentary）：只传公开事实与支持侧；800ms 超时即失败，
// 由调用方用确定性文案继续播报，不阻塞事件。

type commentaryRequest struct {
	MatchID       string `json:"match_id"`
	Slot          string `json:"slot"`
	Team          string `json:"team"`
	Player        string `json:"player"`
	Assist        string `json:"assist"`
	Minute        int    `json:"minute"`
	ScoreHome     *int   `json:"score_home"`
	ScoreAway     *int   `json:"score_away"`
	SupportedSide string `json:"supported_side"`
	EventKey      string `json:"event_key"`
}

type commentaryClient struct {
	base string
	hc   *http.Client
}

func newCommentaryClient() *commentaryClient {
	base := strings.TrimSpace(baseURL("COMPANION_BASE_URL", "http://127.0.0.1:8082"))
	return &commentaryClient{
		base: strings.TrimSuffix(base, "/"),
		hc:   &http.Client{Timeout: 1800 * time.Millisecond},
	}
}

// Comment 请求 companion 生成一句解说；失败或超时返回错误，调用方自行降级。
func (c *commentaryClient) Comment(ctx context.Context, req commentaryRequest) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()

	body, err := json.Marshal(req)
	if err != nil {
		return "", err
	}
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+"/v1/commentary", bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	httpx.PropagateRequestID(ctx, httpReq)

	resp, err := c.hc.Do(httpReq)
	if err != nil {
		return "", err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("commentary status %d", resp.StatusCode)
	}
	var out struct {
		Text string `json:"text"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 4<<10)).Decode(&out); err != nil {
		return "", err
	}
	if strings.TrimSpace(out.Text) == "" {
		return "", errors.New("commentary empty")
	}
	return out.Text, nil
}
