package main

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func postCommentary(t *testing.T, body string) *httptest.ResponseRecorder {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/commentary",
		handleCommentary(nil, slog.New(slog.NewTextHandler(io.Discard, nil))))
	req := httptest.NewRequest(http.MethodPost, "/v1/commentary", strings.NewReader(body))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func TestCommentaryFallsBackWithoutModel(t *testing.T) {
	rec := postCommentary(t, `{"slot":"goal_event","team":"away","player":"萨卡","minute":27,"score_home":0,"score_away":1,"supported_side":"home","event_key":"e1"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("应 200，实际 %d", rec.Code)
	}
	body := rec.Body.String()
	if !strings.Contains(body, `"source":"fallback"`) {
		t.Fatalf("应为降级来源: %s", body)
	}
	if !strings.Contains(body, "别灰心") && !strings.Contains(body, "稳住") {
		t.Fatalf("客队进球应安慰: %s", body)
	}
}

func TestCommentaryRejectsBadBody(t *testing.T) {
	rec := postCommentary(t, `{"slot":"","team":"home"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("缺事件类型应 400，实际 %d", rec.Code)
	}
}
