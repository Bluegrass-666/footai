package main

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNormalizeOpening(t *testing.T) {
	for _, s := range []string{
		"开球了，一起看这场怎么走。",
		"坐好了？我们慢慢看。",
		"从第一分钟开始，陪你看着。",
	} {
		if got, ok := normalizeOpening(s); !ok || got != s {
			t.Fatalf("合法开场白应保留原句: %q -> %q %v", s, got, ok)
		}
	}
	for _, s := range []string{
		"太短",
		"1:0 开球了",
		"“开球了，一起看这场怎么走。”", // 引号会被清理，仍应合法
		"这句开场白故意写得非常非常非常非常非常非常长肯定超过二十四个汉字",
	} {
		got, ok := normalizeOpening(s)
		if strings.HasPrefix(s, "“") {
			if !ok || got != "开球了，一起看这场怎么走。" {
				t.Fatalf("引号应清理后合法: %q -> %q %v", s, got, ok)
			}
			continue
		}
		if ok {
			t.Fatalf("应拒绝: %q -> %q", s, got)
		}
	}
}

func TestReplayOpeningRequiresSessionHeader(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	body := `{"replay_id":"rp-1"}`

	req := httptest.NewRequest(http.MethodPost, "/v1/watch-sessions/s-1/replay-opening", strings.NewReader(body))
	req.SetPathValue("id", "s-1")
	rec := httptest.NewRecorder()
	handleReplayOpening(nil, logger).ServeHTTP(rec, req)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("缺会话头应 404，实际 %d", rec.Code)
	}

	req2 := httptest.NewRequest(http.MethodPost, "/v1/watch-sessions/s-1/replay-opening", strings.NewReader(body))
	req2.SetPathValue("id", "s-1")
	req2.Header.Set("X-Watch-Session", "s-1")
	rec2 := httptest.NewRecorder()
	handleReplayOpening(nil, logger).ServeHTTP(rec2, req2)
	if rec2.Code != http.StatusNoContent {
		t.Fatalf("未启用解说时应安静跳过（204），实际 %d", rec2.Code)
	}
}
