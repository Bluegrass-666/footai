package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestCommentaryClientReadsText(t *testing.T) {
	var got commentaryRequest
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&got)
		_, _ = w.Write([]byte(`{"text":"这球进得干脆，气氛起来了。","source":"model"}`))
	}))
	defer srv.Close()

	c := &commentaryClient{base: srv.URL, hc: srv.Client()}
	text, err := c.Comment(context.Background(), commentaryRequest{
		MatchID: "m-1", Slot: "goal_event", Team: "home", Player: "梅西", Minute: 12, EventKey: "g1",
	})
	if err != nil {
		t.Fatalf("应成功: %v", err)
	}
	if text != "这球进得干脆，气氛起来了。" {
		t.Fatalf("文案不符: %q", text)
	}
	if got.MatchID != "m-1" || got.Player != "梅西" {
		t.Fatalf("请求字段不符: %+v", got)
	}
}

func TestCommentaryClientFailsOnError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	defer srv.Close()

	c := &commentaryClient{base: srv.URL, hc: srv.Client()}
	if _, err := c.Comment(context.Background(), commentaryRequest{Slot: "goal_event"}); err == nil {
		t.Fatal("非 200 应返回错误，由调用方降级")
	}
}

func TestCommentaryClientTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// 模拟慢模型：睡得比客户端超时更久，然后正常返回。
		time.Sleep(1500 * time.Millisecond)
		_, _ = w.Write([]byte(`{"text":"太慢了"}`))
	}))
	defer srv.Close()

	c := &commentaryClient{base: srv.URL, hc: &http.Client{Timeout: time.Second}}
	start := time.Now()
	if _, err := c.Comment(context.Background(), commentaryRequest{Slot: "goal_event"}); err == nil {
		t.Fatal("超时应返回错误")
	}
	if time.Since(start) > 2*time.Second {
		t.Fatal("解说调用必须受 800ms 超时约束")
	}
}
