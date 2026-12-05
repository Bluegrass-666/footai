package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"example.com/football-companion/services/facts/internal/store"
)

const testAdminToken = "test-token"

type fakeLedger struct {
	mu    sync.Mutex
	calls int
	block chan struct{}
	err   error
}

func (f *fakeLedger) ApplyCandidates(ctx context.Context, fx *store.CandidateFile, dryRun, operatorMode bool) (*store.LedgerResult, error) {
	f.mu.Lock()
	f.calls++
	block := f.block
	f.mu.Unlock()
	if block != nil {
		select {
		case <-block:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	if f.err != nil {
		return nil, f.err
	}
	return &store.LedgerResult{}, nil
}

func (f *fakeLedger) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls
}

func fixtureRoot(t *testing.T, matchID string) string {
	t.Helper()
	root := t.TempDir()
	dir := filepath.Join(root, "fixture-"+matchID)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	body := `{
  "match_external_id": "` + matchID + `",
  "source_id": "test-source",
  "source_version": "v1",
  "speed": 1000,
  "events": [
    {"at_minute": 0, "slot": "goal_event", "payload": {"team": "home", "minute": 0, "player": "测试球员", "event_key": "` + matchID + `-g1"}}
  ]
}`
	if err := os.WriteFile(filepath.Join(dir, "events.json"), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return root
}

type fakeResetter struct {
	mu    sync.Mutex
	calls int
	err   error
}

func (f *fakeResetter) ResetMatchFacts(ctx context.Context, matchID string) error {
	f.mu.Lock()
	f.calls++
	f.mu.Unlock()
	return f.err
}

func (f *fakeResetter) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls
}

func newTestAdmin(t *testing.T, ledger *fakeLedger, logBuf *bytes.Buffer) *replayAdmin {
	t.Helper()
	var logger *slog.Logger
	if logBuf != nil {
		logger = slog.New(slog.NewJSONHandler(logBuf, &slog.HandlerOptions{Level: slog.LevelInfo}))
	} else {
		logger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	ra, err := newReplayAdmin(ledger, &fakeResetter{}, false, logger)
	if err != nil {
		t.Fatalf("建管理端点失败: %v", err)
	}
	return ra
}

func doStart(t *testing.T, h http.HandlerFunc, token, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/v1/admin/replays", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("X-Admin-Token", token)
	}
	rec := httptest.NewRecorder()
	adminToken401(testAdminToken, h).ServeHTTP(rec, req)
	return rec
}

func TestReplayAdminRequiresToken(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ra := newTestAdmin(t, &fakeLedger{}, nil)

	rec := doStart(t, ra.handleStart, "", `{"match_id":"m-a"}`)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("缺令牌应 401，实际 %d", rec.Code)
	}
}

func TestReplayAdminUnknownMatch(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ra := newTestAdmin(t, &fakeLedger{}, nil)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-missing"}`)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("未知场次应 404，实际 %d", rec.Code)
	}
}

func TestReplayAdminRejectsExtraFields(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ra := newTestAdmin(t, &fakeLedger{}, nil)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a","script_path":"/etc/passwd"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("带路径字段应 400，实际 %d", rec.Code)
	}
}

func TestReplayAdminInvalidScriptAfterIndex(t *testing.T) {
	root := fixtureRoot(t, "m-a")
	t.Setenv("REPLAY_FIXTURES_ROOT", root)
	ra := newTestAdmin(t, &fakeLedger{}, nil)

	// 索引建立后再把脚本改坏：请求时必须返回 422，而不是启动。
	path := filepath.Join(root, "fixture-m-a", "events.json")
	if err := os.WriteFile(path, []byte("{broken"), 0o644); err != nil {
		t.Fatal(err)
	}
	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if rec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("脚本非法应 422，实际 %d", rec.Code)
	}
}

func TestReplayAdminStartsAndIsIdempotent(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{block: make(chan struct{})}
	ra := newTestAdmin(t, ledger, nil)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("启动应 200，实际 %d: %s", rec.Code, rec.Body.String())
	}
	var first struct {
		ReplayID        string  `json:"replay_id"`
		MatchID         string  `json:"match_id"`
		Speed           float64 `json:"speed"`
		DurationMinutes int     `json:"duration_minutes"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &first); err != nil {
		t.Fatalf("响应不是 JSON: %v", err)
	}
	if first.ReplayID == "" || first.MatchID != "m-a" {
		t.Fatalf("响应字段不完整: %+v", first)
	}
	if first.Speed != 1000 || first.DurationMinutes != 0 {
		t.Fatalf("时钟字段应来自脚本: %+v", first)
	}

	dup := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if dup.Code != http.StatusConflict {
		t.Fatalf("重复启动应 409，实际 %d", dup.Code)
	}
	var conflict struct {
		Code        string  `json:"code"`
		ReplayID    string  `json:"replay_id"`
		Speed       float64 `json:"speed"`
		ElapsedMins float64 `json:"elapsed_minutes"`
	}
	if err := json.Unmarshal(dup.Body.Bytes(), &conflict); err != nil {
		t.Fatalf("冲突响应不是 JSON: %v", err)
	}
	if conflict.Code != "replay_in_progress" || conflict.ReplayID != first.ReplayID {
		t.Fatalf("冲突响应应带同一 replay_id: %+v", conflict)
	}
	if conflict.Speed != 1000 {
		t.Fatalf("冲突响应也应带倍速，供时钟从当前进度起走: %+v", conflict)
	}

	close(ledger.block)
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && ledger.count() == 0 {
		time.Sleep(10 * time.Millisecond)
	}
	if ledger.count() == 0 {
		t.Fatal("回放应把操作提交给账本")
	}
}

func TestReplayAdminLogsNoRequestBody(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	var buf bytes.Buffer
	ledger := &fakeLedger{}
	ra := newTestAdmin(t, ledger, &buf)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a","speed":500}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("启动应 200，实际 %d", rec.Code)
	}
	// 等回放跑完，确保结束日志也写出来。
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if strings.Contains(buf.String(), "回放完成") {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}

	logs := buf.String()
	if !strings.Contains(logs, "match_id") || !strings.Contains(logs, "replay_id") {
		t.Fatalf("日志应包含 match_id 与 replay_id: %s", logs)
	}
	if strings.Contains(logs, "speed") || strings.Contains(logs, "dry_run") {
		t.Fatalf("日志不应记录请求体字段: %s", logs)
	}
}

func newResetAdmin(t *testing.T, ledger *fakeLedger, resetter *fakeResetter) *replayAdmin {
	t.Helper()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	ra, err := newReplayAdmin(ledger, resetter, true, logger)
	if err != nil {
		t.Fatalf("建管理端点失败: %v", err)
	}
	return ra
}

func TestReplayAdminResetsBeforeStart(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{}
	resetter := &fakeResetter{}
	ra := newResetAdmin(t, ledger, resetter)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("应 200，实际 %d: %s", rec.Code, rec.Body.String())
	}
	if resetter.count() != 1 {
		t.Fatalf("应先重置一次，实际 %d", resetter.count())
	}
}

func TestReplayAdminResetFailureDoesNotStart(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{}
	resetter := &fakeResetter{err: errors.New("db down")}
	ra := newResetAdmin(t, ledger, resetter)

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("重置失败应 503，实际 %d", rec.Code)
	}
	var body struct {
		Code string `json:"code"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if body.Code != "reset_failed" {
		t.Fatalf("错误码应为 reset_failed，实际 %q", body.Code)
	}
	if ledger.count() != 0 {
		t.Fatalf("重置失败时不应开始播放，实际写入 %d 次", ledger.count())
	}

	// 槽位应已释放：把重置修好后可以立刻重新启动。
	resetter.err = nil
	again := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if again.Code != http.StatusOK {
		t.Fatalf("失败后应能重新启动，实际 %d", again.Code)
	}
}

func TestReplayAdminNoResetWhenDisabled(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{}
	resetter := &fakeResetter{}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	ra, err := newReplayAdmin(ledger, resetter, false, logger)
	if err != nil {
		t.Fatal(err)
	}

	rec := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("应 200，实际 %d", rec.Code)
	}
	if resetter.count() != 0 {
		t.Fatalf("开关关闭时不应重置，实际 %d", resetter.count())
	}
}

// 没在跑（被提前取消或进程重启）时，收束仍按脚本把缺失事件补完，
// 保证结束本场后进入页看到的是终场比分。
func TestReplayAdminFinishWithoutRunningReplayAppliesScript(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{}
	ra := newTestAdmin(t, ledger, nil)

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/admin/replays/m-a/finish", nil)
	req.SetPathValue("match_id", "m-a")
	ra.handleFinish(rec, req)

	if rec.Code != http.StatusAccepted {
		t.Fatalf("收束应 202，实际 %d: %s", rec.Code, rec.Body.String())
	}
	if ledger.count() != 1 {
		t.Fatalf("应按脚本提交一次操作，实际 %d", ledger.count())
	}
}

func TestReplayAdminFinishUnknownMatch(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ra := newTestAdmin(t, &fakeLedger{}, nil)

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/v1/admin/replays/m-missing/finish", nil)
	req.SetPathValue("match_id", "m-missing")
	ra.handleFinish(rec, req)

	if rec.Code != http.StatusNotFound {
		t.Fatalf("没有脚本的场次应 404，实际 %d", rec.Code)
	}
}

func TestReplayAdminStatus(t *testing.T) {
	t.Setenv("REPLAY_FIXTURES_ROOT", fixtureRoot(t, "m-a"))
	ledger := &fakeLedger{block: make(chan struct{})}
	ra := newTestAdmin(t, ledger, nil)

	// 不在跑（直接调 handler，鉴权由 adminToken401 的既有用例覆盖）
	rec := httptest.NewRecorder()
	req0 := httptest.NewRequest(http.MethodGet, "/v1/admin/replays/m-a", nil)
	req0.SetPathValue("match_id", "m-a")
	ra.handleStatus(rec, req0)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"running":false`) {
		t.Fatalf("未开始时应为 running=false: %d %s", rec.Code, rec.Body.String())
	}

	// 启动后
	if code := doStart(t, ra.handleStart, testAdminToken, `{"match_id":"m-a"}`).Code; code != http.StatusOK {
		t.Fatalf("启动失败: %d", code)
	}
	req := httptest.NewRequest(http.MethodGet, "/v1/admin/replays/m-a", nil)
	req.SetPathValue("match_id", "m-a")
	rec = httptest.NewRecorder()
	ra.handleStatus(rec, req)
	body := rec.Body.String()
	if !strings.Contains(body, `"running":true`) || !strings.Contains(body, `"speed"`) {
		t.Fatalf("在跑时应返回状态与倍速: %s", body)
	}

	close(ledger.block)
}
