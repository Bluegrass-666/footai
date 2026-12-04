package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"example.com/football-companion/services/gateway/internal/store"
)

type fakeControlsStore struct {
	called bool
	got    store.ControlUpdate
	sess   *store.Session
}

func (f *fakeControlsStore) UpdateControls(_ context.Context, _ string, u store.ControlUpdate) (*store.Session, error) {
	f.called = true
	f.got = u
	if f.sess != nil {
		return f.sess, nil
	}
	return &store.Session{ID: "s1", State: "active", ControlVersion: 2}, nil
}

func patchControls(t *testing.T, fake *fakeControlsStore, body string) *httptest.ResponseRecorder {
	t.Helper()
	h := handleUpdateControls(fake, nil)
	req := httptest.NewRequest(http.MethodPatch, "/v1/watch-sessions/s1/controls", strings.NewReader(body))
	req.SetPathValue("id", "s1")
	req.Header.Set(headerSession, "s1")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestControlsSupportedSideAccepted(t *testing.T) {
	side := "home"
	fake := &fakeControlsStore{sess: &store.Session{
		ID: "s1", State: "active", ControlVersion: 2, SupportedSide: &side,
	}}
	rec := patchControls(t, fake, `{"supported_side":"home"}`)

	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d: %s", rec.Code, rec.Body.String())
	}
	if fake.got.SupportedSide == nil || *fake.got.SupportedSide != "home" {
		t.Fatalf("应把主队写入传下去: %+v", fake.got)
	}
	var got map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got["supported_side"] != "home" {
		t.Fatalf("会话响应应包含 supported_side: %v", got)
	}
}

func TestControlsSupportedSideRejectsUnknown(t *testing.T) {
	fake := &fakeControlsStore{}
	rec := patchControls(t, fake, `{"supported_side":"draw"}`)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("非法主队应返回 400，得到 %d", rec.Code)
	}
	if fake.called {
		t.Fatal("非法值不应落到存储层")
	}
}

func TestControlsSupportedSideAbsentLeavesUnchanged(t *testing.T) {
	fake := &fakeControlsStore{}
	rec := patchControls(t, fake, `{"quiet":false}`)

	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d", rec.Code)
	}
	if fake.got.SupportedSide != nil {
		t.Fatal("缺省 supported_side 不应被当作修改")
	}
}

func TestControlsSupportedSideNoneClears(t *testing.T) {
	fake := &fakeControlsStore{}
	rec := patchControls(t, fake, `{"supported_side":"none"}`)

	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d", rec.Code)
	}
	if fake.got.SupportedSide == nil || *fake.got.SupportedSide != "none" {
		t.Fatal("none 应作为清除指令传下去")
	}
}
