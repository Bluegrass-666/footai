package operator

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"example.com/football-companion/services/facts/internal/store"
)

type fakeAudit struct{ recs []store.AuditRecord }

func (f *fakeAudit) InsertAudit(_ context.Context, rec store.AuditRecord) error {
	f.recs = append(f.recs, rec)
	return nil
}

func mustRoster(t *testing.T) *Roster {
	t.Helper()
	r, err := Parse([]byte(validRosterJSON()))
	if err != nil {
		t.Fatalf("名册解析失败: %v", err)
	}
	return r
}

func callAuthorize(t *testing.T, s *Service, token string, role Role, matchID string) (*httptest.ResponseRecorder, bool) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/", nil)
	if token != "" {
		req.Header.Set("X-Operator-Token", token)
	}
	req.Header.Set("Idempotency-Key", "test-key")
	rec := httptest.NewRecorder()
	_, ok := s.authorize(rec, req, role, matchID, "match.state", "match", matchID)
	return rec, ok
}

func errorCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var body struct {
		Code string `json:"code"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("响应不是 JSON: %v", err)
	}
	return body.Code
}

func TestAuthorizeRejections(t *testing.T) {
	now := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	sink := &fakeAudit{}
	s := &Service{roster: mustRoster(t), audit: sink, now: func() time.Time { return now }}

	t.Run("错误 token", func(t *testing.T) {
		rec, ok := callAuthorize(t, s, "wrong", RoleMatchLead, "demo-match-001")
		if ok {
			t.Fatal("不应通过")
		}
		if rec.Code != http.StatusNotFound || errorCode(t, rec) != "not_found" {
			t.Fatalf("期望 404 not_found，得到 %d %s", rec.Code, errorCode(t, rec))
		}
		if len(sink.recs) != 0 {
			t.Fatal("无法归属身份的请求不应写审计")
		}
	})

	t.Run("过期", func(t *testing.T) {
		expired := &Service{roster: mustRoster(t), audit: sink,
			now: func() time.Time { return time.Date(2031, 1, 1, 0, 0, 0, 0, time.UTC) }}
		rec, ok := callAuthorize(t, expired, "demo-token-1", RoleMatchLead, "demo-match-001")
		if ok {
			t.Fatal("不应通过")
		}
		if rec.Code != http.StatusForbidden || errorCode(t, rec) != "expired" {
			t.Fatalf("期望 403 expired，得到 %d %s", rec.Code, errorCode(t, rec))
		}
		last := sink.recs[len(sink.recs)-1]
		if last.Result != "rejected" || last.ReasonCategory != "permission" {
			t.Fatalf("拒绝审计字段不对: %+v", last)
		}
	})

	t.Run("角色不足", func(t *testing.T) {
		before := len(sink.recs)
		rec, ok := callAuthorize(t, s, "demo-token-2", RoleMatchLead, "demo-match-001")
		if ok {
			t.Fatal("不应通过")
		}
		if rec.Code != http.StatusForbidden || errorCode(t, rec) != "not_authorized" {
			t.Fatalf("期望 403 not_authorized，得到 %d %s", rec.Code, errorCode(t, rec))
		}
		if len(sink.recs) != before+1 {
			t.Fatal("角色不足应写拒绝审计")
		}
	})

	t.Run("场次越范围", func(t *testing.T) {
		rec, ok := callAuthorize(t, s, "demo-token-1", RoleMatchLead, "other-match")
		if ok {
			t.Fatal("不应通过")
		}
		if rec.Code != http.StatusForbidden || errorCode(t, rec) != "out_of_scope" {
			t.Fatalf("期望 403 out_of_scope，得到 %d %s", rec.Code, errorCode(t, rec))
		}
	})

	t.Run("通过", func(t *testing.T) {
		before := len(sink.recs)
		rec, ok := callAuthorize(t, s, "demo-token-1", RoleMatchLead, "demo-match-001")
		if !ok {
			t.Fatalf("应通过，得到 %d %s", rec.Code, errorCode(t, rec))
		}
		if len(sink.recs) != before {
			t.Fatal("通过时不应写拒绝审计")
		}
	})
}

func TestWrap(t *testing.T) {
	s := &Service{roster: mustRoster(t), audit: &fakeAudit{},
		now: func() time.Time { return time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC) }}
	called := false
	h := s.Wrap(RolePublishReviewer, func(w http.ResponseWriter, _ *http.Request) {
		called = true
		w.WriteHeader(http.StatusOK)
	})

	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.Header.Set("X-Operator-Token", "demo-token-1") // 只有 match_lead/fact_editor
	rec := httptest.NewRecorder()
	h(rec, req)
	if called || rec.Code != http.StatusForbidden || errorCode(t, rec) != "not_authorized" {
		t.Fatalf("角色不足应被拒绝，得到 %d", rec.Code)
	}

	req = httptest.NewRequest(http.MethodGet, "/", nil)
	req.Header.Set("X-Operator-Token", "demo-token-2")
	rec = httptest.NewRecorder()
	h(rec, req)
	if !called || rec.Code != http.StatusOK {
		t.Fatalf("具备角色应放行，得到 %d", rec.Code)
	}
}

type fakeIdem struct {
	recs map[string]store.IdempotencyRecord
}

func newFakeIdem() *fakeIdem { return &fakeIdem{recs: map[string]store.IdempotencyRecord{}} }

func (f *fakeIdem) LookupIdempotency(_ context.Context, key string) (*store.IdempotencyRecord, error) {
	rec, ok := f.recs[key]
	if !ok {
		return nil, nil
	}
	return &rec, nil
}

func (f *fakeIdem) SaveIdempotency(_ context.Context, rec store.IdempotencyRecord) error {
	f.recs[rec.OperationKey] = rec
	return nil
}

func TestReplayIdempotent(t *testing.T) {
	idem := newFakeIdem()
	s := &Service{idem: idem}
	body := []byte(`{"a":1}`)
	idem.recs["k1"] = store.IdempotencyRecord{
		OperationKey: "k1", Scope: "draft.decide", OperatorID: "op-1",
		Digest: requestDigest("draft.decide", body), Status: 200, Body: []byte(`{"ok":true}`),
	}

	req := httptest.NewRequest(http.MethodPost, "/", nil)
	rec := httptest.NewRecorder()
	if !s.replayIdempotent(rec, req, "k1", "draft.decide", body, "op-1") {
		t.Fatal("命中应回放")
	}
	if rec.Code != 200 || rec.Header().Get("Idempotent-Replay") != "true" {
		t.Fatalf("回放响应不对: %d %q", rec.Code, rec.Header().Get("Idempotent-Replay"))
	}
	if rec.Body.String() != `{"ok":true}` {
		t.Fatalf("回放内容不对: %s", rec.Body.String())
	}

	rec = httptest.NewRecorder()
	if !s.replayIdempotent(rec, req, "k1", "draft.decide", []byte(`{"a":2}`), "op-1") {
		t.Fatal("同键不同内容应被拦截")
	}
	if rec.Code != http.StatusConflict || errorCode(t, rec) != "idempotency_conflict" {
		t.Fatalf("期望 409 idempotency_conflict，得到 %d %s", rec.Code, errorCode(t, rec))
	}

	rec = httptest.NewRecorder()
	if s.replayIdempotent(rec, req, "missing", "draft.decide", body, "op-1") {
		t.Fatal("未命中不应拦截")
	}

	rec = httptest.NewRecorder()
	if !s.replayIdempotent(rec, req, "k1", "draft.decide", body, "op-2") {
		t.Fatal("其他操作者复用同一操作键应被拦截")
	}
	if rec.Code != http.StatusConflict || errorCode(t, rec) != "idempotency_conflict" {
		t.Fatalf("期望 409 idempotency_conflict，得到 %d %s", rec.Code, errorCode(t, rec))
	}
}

func TestRespondSavesIdempotency(t *testing.T) {
	idem := newFakeIdem()
	s := &Service{idem: idem}
	req := httptest.NewRequest(http.MethodPost, "/", nil)
	rec := httptest.NewRecorder()
	body := []byte(`{"b":2}`)
	s.respond(rec, req, "k2", "draft.create", "op-1", body, http.StatusCreated, map[string]string{"ok": "yes"})

	saved, ok := idem.recs["k2"]
	if !ok {
		t.Fatal("成功响应应写入幂等记录")
	}
	if saved.Status != http.StatusCreated || saved.Digest != requestDigest("draft.create", body) {
		t.Fatalf("记录字段不对: %+v", saved)
	}
	if rec.Code != http.StatusCreated {
		t.Fatalf("响应码不对: %d", rec.Code)
	}
}
