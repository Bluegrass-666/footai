package replay

import (
	"context"
	"errors"
	"sync"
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

func TestRunnerBeforeStartRunsOnce(t *testing.T) {
	r := NewRunner(2)
	var calls int
	apply := func(ctx context.Context, s *Script, batch []Operation) error { return nil }

	info, err := r.StartWithReset(context.Background(), testScript("m-1"), testOps(), 1000,
		func(context.Context) error { calls++; return nil }, apply, nil)
	if err != nil {
		t.Fatalf("启动失败: %v", err)
	}
	if calls != 1 {
		t.Fatalf("重置钩子应执行一次，实际 %d", calls)
	}
	waitDone(t, r, info.MatchID)
}

func TestRunnerBeforeStartFailureReleasesSlot(t *testing.T) {
	r := NewRunner(1)
	boom := errors.New("db down")
	apply := func(ctx context.Context, s *Script, batch []Operation) error {
		t.Fatal("重置失败时不应开始播放")
		return nil
	}

	_, err := r.StartWithReset(context.Background(), testScript("m-1"), testOps(), 1000,
		func(context.Context) error { return boom }, apply, nil)
	if !errors.Is(err, ErrReplayResetFailed) {
		t.Fatalf("应返回 ErrReplayResetFailed，实际 %v", err)
	}

	// 槽位应已释放：另一场可以立刻启动。
	done := make(chan struct{})
	if _, err := r.Start(testScript("m-2"), testOps(), 1000,
		func(context.Context, *Script, []Operation) error { return nil },
		func(Info, error) { close(done) }); err != nil {
		t.Fatalf("失败后应能启动其它场次: %v", err)
	}
	<-done
}

func TestRunnerBeforeStartNotCalledForDuplicate(t *testing.T) {
	r := NewRunner(2)
	release := make(chan struct{})
	var calls int
	var mu sync.Mutex
	apply := func(ctx context.Context, s *Script, batch []Operation) error {
		<-release
		return nil
	}
	reset := func(context.Context) error {
		mu.Lock()
		calls++
		mu.Unlock()
		return nil
	}

	if _, err := r.StartWithReset(context.Background(), testScript("m-1"), testOps(), 1000, reset, apply, nil); err != nil {
		t.Fatalf("首次启动失败: %v", err)
	}
	if _, err := r.StartWithReset(context.Background(), testScript("m-1"), testOps(), 1000, reset, apply, nil); !errors.Is(err, ErrReplayInProgress) {
		t.Fatalf("重复启动应返回 ErrReplayInProgress，实际 %v", err)
	}

	mu.Lock()
	got := calls
	mu.Unlock()
	if got != 1 {
		t.Fatalf("重复启动不应再次重置，实际调用 %d 次", got)
	}

	close(release)
	waitDone(t, r, "m-1")
}

func TestRunnerFinishSkipsWaits(t *testing.T) {
	r := NewRunner(1)
	// 分钟 0 与 100 两批；speed=0.1 意味着第二批要等很久，finish 应立刻放行。
	ops := []Operation{
		{AtMinute: 0, Slot: "goal_event", Action: "upsert", OperationID: "op-1"},
		{AtMinute: 100, Slot: "match_end", Action: "upsert", OperationID: "op-2"},
	}
	started := make(chan struct{}, 1)
	applied := make(chan struct{}, 4)
	apply := func(ctx context.Context, s *Script, batch []Operation) error {
		select {
		case started <- struct{}{}:
		default:
		}
		applied <- struct{}{}
		return nil
	}
	script := testScript("m-1")
	script.Speed = 0.1
	done := make(chan struct{})
	if _, err := r.Start(script, ops, 0.1, apply, func(Info, error) { close(done) }); err != nil {
		t.Fatalf("启动失败: %v", err)
	}
	<-started
	if !r.Finish("m-1") {
		t.Fatal("应能触发收束")
	}
	// 结束本场时调用方要等账本真正落盘，否则进入页可能先读到旧比分。
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if !r.WaitDone(ctx, "m-1") {
		t.Fatal("WaitDone 应在 finish 后随回放结束返回")
	}
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("finish 后应立刻跑完，不该等 1000 秒")
	}
}
