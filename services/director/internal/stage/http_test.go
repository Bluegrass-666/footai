package stage

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// fakeConfigStore 让 HTTP 层在没有数据库时也能验证默认值、合法切换与未知角色。
type fakeConfigStore struct {
	view *View
	got  *Update
	err  error
}

func (f *fakeConfigStore) Get(context.Context, string) (*View, Control, string, error) {
	if f.err != nil {
		return nil, Control{}, "", f.err
	}
	return f.view, Control{}, "m-1", nil
}

func (f *fakeConfigStore) Set(_ context.Context, _ string, u Update) (*View, error) {
	f.got = &u
	if f.err != nil {
		return nil, f.err
	}
	v := *f.view
	if u.Visibility != nil {
		v.Visibility = string(*u.Visibility)
	}
	if u.CharacterID != nil {
		v.CharacterID = *u.CharacterID
	}
	v.Version++
	return &v, nil
}

func newTestHandler(store *fakeConfigStore) http.Handler {
	mux := http.NewServeMux()
	Handler{Store: store}.Register(mux)
	return mux
}

func do(t *testing.T, h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func defaultView() *View {
	return &View{
		SessionID:   "s-1",
		Visibility:  string(Static),
		Version:     3,
		Characters:  Characters(),
		CharacterID: DefaultCharacterID,
	}
}

func TestStageGetServesCharactersAndDefault(t *testing.T) {
	h := newTestHandler(&fakeConfigStore{view: defaultView()})
	rec := do(t, h, http.MethodGet, "/v1/watch-sessions/s-1/stage", "")

	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d", rec.Code)
	}
	var got View
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.CharacterID != DefaultCharacterID {
		t.Fatalf("默认角色应为 rabbit，得到 %q", got.CharacterID)
	}
	if len(got.Characters) == 0 || got.Characters[0].ID != DefaultCharacterID {
		t.Fatalf("角色清单应至少包含 rabbit: %+v", got.Characters)
	}
}

func TestStagePatchCharacterOnly(t *testing.T) {
	store := &fakeConfigStore{view: defaultView()}
	h := newTestHandler(store)
	rec := do(t, h, http.MethodPatch, "/v1/watch-sessions/s-1/stage",
		`{"character_id":"lixiaozhi","expected_version":3}`)

	if rec.Code != http.StatusOK {
		t.Fatalf("期望 200，得到 %d: %s", rec.Code, rec.Body.String())
	}
	if store.got == nil || store.got.CharacterID == nil || *store.got.CharacterID != "lixiaozhi" {
		t.Fatalf("应把角色写入传下去: %+v", store.got)
	}
	if store.got.Visibility != nil {
		t.Fatal("只换角色时不应改写可见性")
	}
}

func TestStagePatchUnknownCharacter(t *testing.T) {
	store := &fakeConfigStore{view: defaultView()}
	h := newTestHandler(store)
	rec := do(t, h, http.MethodPatch, "/v1/watch-sessions/s-1/stage",
		`{"character_id":"ghost"}`)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("未知角色应返回 400，得到 %d", rec.Code)
	}
	if store.got != nil {
		t.Fatal("未知角色不应落到存储层")
	}
}

func TestStagePatchNotReadyCharacter(t *testing.T) {
	h := newTestHandler(&fakeConfigStore{view: defaultView()})
	rec := do(t, h, http.MethodPatch, "/v1/watch-sessions/s-1/stage",
		`{"character_id":"heixiaosong"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("尚未制作的角色应返回 400，得到 %d", rec.Code)
	}
}

func TestStagePatchEmptyUpdate(t *testing.T) {
	h := newTestHandler(&fakeConfigStore{view: defaultView()})
	rec := do(t, h, http.MethodPatch, "/v1/watch-sessions/s-1/stage",
		`{"expected_version":3}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("空更新应返回 400，得到 %d", rec.Code)
	}
}

func TestStagePatchVersionConflict(t *testing.T) {
	store := &fakeConfigStore{view: defaultView(), err: ErrVersionConflict}
	h := newTestHandler(store)
	rec := do(t, h, http.MethodPatch, "/v1/watch-sessions/s-1/stage",
		`{"character_id":"rabbit","expected_version":1}`)
	if rec.Code != http.StatusConflict {
		t.Fatalf("版本冲突应返回 409，得到 %d", rec.Code)
	}
}
