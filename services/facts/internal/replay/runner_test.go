package replay

import (
	"context"
	"errors"
	"testing"
	"time"
)

func testScript(matchID string) *Script {
	return &Script{
		MatchExternalID: matchID,
		SourceID:        "test-source",
		SourceVersion:   "v1",
		Speed:           1000,
	}
}

func testOps() []Operation {
	return []Operation{
		{AtMinute: 0, Slot: "goal_event", Action: "upsert", OperationID: "op-1"},
		{AtMinute: 1, Slot: "match_end", Action: "upsert", OperationID: "op-2"},
	}
}

func TestRunnerSingleFlightReturnsSameReplayID(t *testing.T) {
	r := NewRunner(2)
	release := make(chan struct{})
	started := make(chan struct{}, 1)
	apply := func(ctx context.Context, s *Script, batch []Operation) error {
		select {
		case started <- struct{}{}:
		default:
		}
		<-release
		return nil
	}

	first, err := r.Start(testScript("m-1"), testOps(), 1000, apply, nil)
	if err != nil {
		t.Fatalf("首次启动失败: %v", err)
	}
	<-started

	second, err := r.Start(testScript("m-1"), testOps(), 1000, apply, nil)
	if !errors.Is(err, ErrReplayInProgress) {
		t.Fatalf("重复启动应返回 ErrReplayInProgress，实际 %v", err)
	}
	if second.ReplayID != first.ReplayID {
		t.Fatalf("重复启动应返回同一个 replay_id：%q != %q", second.ReplayID, first.ReplayID)
	}

	close(release)
	waitDone(t, r, "m-1")
}

func TestRunnerLimit(t *testing.T) {
	r := NewRunner(1)
	release := make(chan struct{})
	started := make(chan struct{}, 1)
	apply := func(ctx context.Context, s *Script, batch []Operation) error {
		select {
		case started <- struct{}{}:
		default:
		}
		<-release
		return nil
	}

	if _, err := r.Start(testScript("m-1"), testOps(), 1000, apply, nil); err != nil {
		t.Fatalf("首场启动失败: %v", err)
	}
	<-started

	if _, err := r.Start(testScript("m-2"), testOps(), 1000, apply, nil); !errors.Is(err, ErrReplayLimit) {
		t.Fatalf("超过上限应返回 ErrReplayLimit，实际 %v", err)
	}

	close(release)
	waitDone(t, r, "m-1")
}

func TestRunnerFailureReleasesSlot(t *testing.T) {
	r := NewRunner(1)
	boom := errors.New("boom")
	firstErr := make(chan error, 1)

	apply := func(ctx context.Context, s *Script, batch []Operation) error { return boom }
	if _, err := r.Start(testScript("m-1"), testOps(), 1000, apply, func(_ Info, err error) {
		firstErr <- err
	}); err != nil {
		t.Fatalf("启动失败: %v", err)
	}
	if err := <-firstErr; !errors.Is(err, boom) {
		t.Fatalf("回调应收到应用错误，实际 %v", err)
	}

	// 失败后槽位应释放，可以再次启动。
	ok := make(chan error, 1)
	if _, err := r.Start(testScript("m-2"), testOps(), 1000, func(ctx context.Context, s *Script, batch []Operation) error {
		return nil
	}, func(_ Info, err error) { ok <- err }); err != nil {
		t.Fatalf("失败后应能再次启动: %v", err)
	}
	if err := <-ok; err != nil {
		t.Fatalf("第二次回放应成功: %v", err)
	}
}

func waitDone(t *testing.T, r *Runner, matchID string) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		r.mu.Lock()
		st := r.runs[matchID]
		done := st != nil && st.done
		r.mu.Unlock()
		if done {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("回放 %s 未在预期时间内结束", matchID)
}
