package gatewayclient

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestGetRecallOK(t *testing.T) {
	var gotPath, gotSession, gotTask string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		gotSession = r.Header.Get("X-Watch-Session")
		gotTask = r.URL.Query().Get("task")
		_, _ = io.WriteString(w, `{"items":[{"kind":"info_density","value":{"level":"low"},"purpose":"信息密度","recalled_because":"你在设置里选过信息密度的说法","expires_at":null,"needs_review":true}],"recall_version":"3.1"}`)
	}))
	defer srv.Close()

	rc, err := New(srv.URL).GetRecall(context.Background(), "s-1", "fact_lookup")
	if err != nil {
		t.Fatalf("GetRecall: %v", err)
	}
	if gotPath != "/v1/recall-context" {
		t.Fatalf("path = %q", gotPath)
	}
	if gotSession != "s-1" || gotTask != "fact_lookup" {
		t.Fatalf("header/query = %q/%q", gotSession, gotTask)
	}
	if len(rc.Items) != 1 || rc.Items[0].Kind != "info_density" || rc.Version != "3.1" {
		t.Fatalf("解析结果不符: %+v", rc)
	}
	if !rc.Items[0].NeedsReview {
		t.Fatalf("needs_review 未解析")
	}
}

func TestGetRecallUnavailable(t *testing.T) {
	cases := []struct {
		name string
		code int
		body string
	}{
		{"开关关闭或路径不注册", http.StatusNotFound, `{"code":"not_found"}`},
		{"共享显示或被拒", http.StatusForbidden, `{"code":"MEMORY_SCOPE_DENIED"}`},
		{"删除处理中", http.StatusConflict, `{"code":"DELETE_IN_PROGRESS"}`},
		{"无法解析", http.StatusOK, `not-json`},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.WriteHeader(tc.code)
				_, _ = io.WriteString(w, tc.body)
			}))
			defer srv.Close()
			if _, err := New(srv.URL).GetRecall(context.Background(), "s-1", "general"); err == nil {
				t.Fatalf("期望失败，实际成功")
			}
		})
	}
}

func TestGetRecallTimeout(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		time.Sleep(1500 * time.Millisecond)
		_, _ = io.WriteString(w, `{"items":[],"recall_version":"0.0"}`)
	}))
	defer srv.Close()

	start := time.Now()
	_, err := New(srv.URL).GetRecall(context.Background(), "s-1", "general")
	if err == nil {
		t.Fatalf("预期超时失败")
	}
	if time.Since(start) > time.Second {
		t.Fatalf("超时未按客户端配置生效: %v", time.Since(start))
	}
}

func TestEmptyRecallShape(t *testing.T) {
	rc := EmptyRecall()
	if rc.Items == nil || len(rc.Items) != 0 {
		t.Fatalf("空召回必须是空切片而不是 nil: %+v", rc)
	}
	if !strings.Contains(rc.Version, ".") {
		t.Fatalf("版本形状不符: %q", rc.Version)
	}
}
