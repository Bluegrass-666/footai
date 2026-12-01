package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSessionBound(t *testing.T) {
	cases := []struct {
		name       string
		header     string
		pathID     string
		wantOK     bool
		wantStatus int
	}{
		{"缺少请求头", "", "s1", false, http.StatusBadRequest},
		{"请求头与路径不一致", "s2", "s1", false, http.StatusNotFound},
		{"请求头与路径一致", "s1", "s1", true, http.StatusOK},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodPost, "/v1/watch-sessions/"+tc.pathID+"/end", nil)
			req.SetPathValue("id", tc.pathID)
			if tc.header != "" {
				req.Header.Set(headerSession, tc.header)
			}
			rec := httptest.NewRecorder()
			got, ok := sessionBound(rec, req)
			if ok != tc.wantOK {
				t.Fatalf("ok=%v，期望 %v", ok, tc.wantOK)
			}
			if rec.Code != tc.wantStatus {
				t.Fatalf("status=%d，期望 %d", rec.Code, tc.wantStatus)
			}
			if ok && got != tc.pathID {
				t.Fatalf("id=%q，期望 %q", got, tc.pathID)
			}
			if !ok && rec.Body.Len() == 0 {
				t.Fatal("拒绝时应返回错误体")
			}
		})
	}
}
