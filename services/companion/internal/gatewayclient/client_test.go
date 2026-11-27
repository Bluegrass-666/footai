package gatewayclient

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestGetSessionOK(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/watch-sessions/s-1" {
			t.Fatalf("路径不对: %s", r.URL.Path)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"session_id":"s-1","match_id":"m-1","state":"active","quiet":true,"text_only":true,"spoiler_mode":"strict","control_version":7}`))
	}))
	defer srv.Close()

	s, err := New(srv.URL).GetSession(context.Background(), "s-1")
	if err != nil {
		t.Fatalf("期望成功: %v", err)
	}
	if s.ControlVersion != 7 || s.State != "active" || !s.Quiet {
		t.Fatalf("字段不对: %+v", s)
	}
}

func TestGetSessionNotFound(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	}))
	defer srv.Close()

	_, err := New(srv.URL).GetSession(context.Background(), "missing")
	if !errors.Is(err, ErrSessionNotFound) {
		t.Fatalf("期望 ErrSessionNotFound，得到 %v", err)
	}
}

func TestGetSessionTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		time.Sleep(1500 * time.Millisecond)
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	start := time.Now()
	_, err := New(srv.URL).GetSession(context.Background(), "s-1")
	if !errors.Is(err, ErrUnavailable) {
		t.Fatalf("期望 ErrUnavailable，得到 %v", err)
	}
	if elapsed := time.Since(start); elapsed > 1200*time.Millisecond {
		t.Fatalf("超时未生效，耗时 %v", elapsed)
	}
}

func TestGetSessionRejectsMissingControlVersion(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"session_id":"s-1","state":"active"}`))
	}))
	defer srv.Close()

	if _, err := New(srv.URL).GetSession(context.Background(), "s-1"); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("缺 control_version 必须视为不可用，得到 %v", err)
	}
}
