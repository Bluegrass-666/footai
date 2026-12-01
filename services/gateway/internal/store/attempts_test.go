package store

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"
)

// 这组测试对应 58 号施工设计 W2-A：身份确认与恢复的失败尝试限制。
// 需要真实数据库：设置 POSTGRES_DSN 才会运行；未设置时跳过并打印固定标记。

func attemptTestStore(t *testing.T) *Store {
	t.Helper()
	dsn := os.Getenv("POSTGRES_DSN")
	if dsn == "" {
		t.Skip("UNVERIFIED: POSTGRES_DSN 未设置，尝试限制契约未验证")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st, err := Open(ctx, dsn, DefaultConfig())
	if err != nil {
		t.Fatalf("连接数据库失败: %v", err)
	}
	t.Cleanup(st.Close)
	return st
}

func newAttemptSession(t *testing.T, st *Store) *Session {
	t.Helper()
	ctx := context.Background()
	stamp := time.Now().Format("20060102150405.000000000")
	matchID := "m-attempts-" + stamp
	if _, err := st.pool.Exec(ctx, `
		insert into app.matches (match_id, home_team, away_team, kickoff_at, status)
		values ($1, '测试主队', '测试客队', now(), 'live')`, matchID); err != nil {
		t.Fatalf("准备场次失败: %v", err)
	}
	sess, err := st.CreateSession(ctx, matchID, "quiet")
	if err != nil {
		t.Fatalf("创建会话失败: %v", err)
	}
	t.Cleanup(func() {
		c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_, _ = st.pool.Exec(c, `delete from app.watch_sessions where session_id = $1`, sess.ID)
		_, _ = st.pool.Exec(c, `delete from app.subjects where subject_id = $1`, sess.SubjectID)
		_, _ = st.pool.Exec(c, `delete from app.matches where match_id = $1`, matchID)
	})
	return sess
}

func wrongIdentityCode(demo string) string {
	if demo == "000000" {
		return "111111"
	}
	return "000000"
}

func TestConfirmIdentityAllowsSuccessBeforeThreshold(t *testing.T) {
	st := attemptTestStore(t)
	sess := newAttemptSession(t, st)
	ctx := context.Background()

	ch, err := st.CreateIdentityChallenge(ctx, sess.ID, nil)
	if err != nil {
		t.Fatalf("发起挑战失败: %v", err)
	}
	wrong := wrongIdentityCode(ch.DemoCode)
	for i := 0; i < MaxAuthAttempts-1; i++ {
		if _, err := st.ConfirmIdentity(ctx, ch.ID, wrong); !errors.Is(err, ErrChallengeInvalid) {
			t.Fatalf("第 %d 次错误码应返回 ErrChallengeInvalid，实际 %v", i+1, err)
		}
	}
	sub, err := st.ConfirmIdentity(ctx, ch.ID, ch.DemoCode)
	if err != nil {
		t.Fatalf("阈值内正确码应成功: %v", err)
	}
	if sub.Kind != "verified" {
		t.Fatalf("确认后主体应为 verified，实际 %q", sub.Kind)
	}
	var count int
	if err := st.pool.QueryRow(ctx,
		`select count(*) from app.auth_attempts where session_id = $1 and kind = 'identity'`,
		sess.ID).Scan(&count); err != nil {
		t.Fatalf("读取计数失败: %v", err)
	}
	if count != 0 {
		t.Fatalf("成功后计数应清零，实际 %d", count)
	}
}

func TestConfirmIdentityLocksAfterThreshold(t *testing.T) {
	st := attemptTestStore(t)
	sess := newAttemptSession(t, st)
	ctx := context.Background()

	ch, err := st.CreateIdentityChallenge(ctx, sess.ID, nil)
	if err != nil {
		t.Fatalf("发起挑战失败: %v", err)
	}
	wrong := wrongIdentityCode(ch.DemoCode)
	for i := 0; i < MaxAuthAttempts; i++ {
		if _, err := st.ConfirmIdentity(ctx, ch.ID, wrong); !errors.Is(err, ErrChallengeInvalid) {
			t.Fatalf("第 %d 次错误码应返回 ErrChallengeInvalid，实际 %v", i+1, err)
		}
	}
	var tooMany *TooManyAttemptsError
	if _, err := st.ConfirmIdentity(ctx, ch.ID, ch.DemoCode); !errors.As(err, &tooMany) {
		t.Fatalf("第 5 次失败后正确码应返回冷却错误，实际 %v", err)
	}
	if _, err := st.CreateIdentityChallenge(ctx, sess.ID, nil); !errors.As(err, &tooMany) {
		t.Fatalf("冷却期内发起新挑战应被拒，实际 %v", err)
	}

	// 冷却期满：测试直接改库，避免真的等 15 分钟。
	if _, err := st.pool.Exec(ctx, `
		update app.auth_attempts set locked_until = now() - interval '1 second'
		where session_id = $1 and kind = 'identity'`, sess.ID); err != nil {
		t.Fatalf("调整冷却时间失败: %v", err)
	}
	if _, err := st.CreateIdentityChallenge(ctx, sess.ID, nil); err != nil {
		t.Fatalf("冷却期满后应可发起新挑战: %v", err)
	}
}

func TestStartRecoveryLocksAfterThreshold(t *testing.T) {
	st := attemptTestStore(t)
	ctx := context.Background()

	sessA := newAttemptSession(t, st)
	ch, err := st.CreateIdentityChallenge(ctx, sessA.ID, nil)
	if err != nil {
		t.Fatalf("发起挑战失败: %v", err)
	}
	sub, err := st.ConfirmIdentity(ctx, ch.ID, ch.DemoCode)
	if err != nil {
		t.Fatalf("确认身份失败: %v", err)
	}
	issued, err := st.IssueRecoveryCode(ctx, sub.ID)
	if err != nil {
		t.Fatalf("生成恢复码失败: %v", err)
	}

	sessB := newAttemptSession(t, st)
	wrong := "99999999"
	if issued.Code == wrong {
		wrong = "88888888"
	}
	for i := 0; i < MaxAuthAttempts; i++ {
		if _, err := st.StartRecovery(ctx, sessB.ID, sub.ID, wrong); !errors.Is(err, ErrRecoveryCodeInvalid) {
			t.Fatalf("第 %d 次错误恢复码应返回 ErrRecoveryCodeInvalid，实际 %v", i+1, err)
		}
	}
	var tooMany *TooManyAttemptsError
	if _, err := st.StartRecovery(ctx, sessB.ID, sub.ID, issued.Code); !errors.As(err, &tooMany) {
		t.Fatalf("第 5 次失败后正确码应返回冷却错误，实际 %v", err)
	}

	if _, err := st.pool.Exec(ctx, `
		update app.auth_attempts set locked_until = now() - interval '1 second'
		where session_id = $1 and kind = 'recovery'`, sessB.ID); err != nil {
		t.Fatalf("调整冷却时间失败: %v", err)
	}
	if _, err := st.StartRecovery(ctx, sessB.ID, sub.ID, issued.Code); err != nil {
		t.Fatalf("冷却期满后应可恢复: %v", err)
	}
	var count int
	if err := st.pool.QueryRow(ctx,
		`select count(*) from app.auth_attempts where session_id = $1 and kind = 'recovery'`,
		sessB.ID).Scan(&count); err != nil {
		t.Fatalf("读取计数失败: %v", err)
	}
	if count != 0 {
		t.Fatalf("成功后计数应清零，实际 %d", count)
	}
}

func TestAuthAttemptsPruneStaleRows(t *testing.T) {
	st := attemptTestStore(t)
	sess := newAttemptSession(t, st)
	ctx := context.Background()

	if _, err := st.pool.Exec(ctx, `
		insert into app.auth_attempts (session_id, kind, failures, updated_at)
		values ($1, 'identity', 1, now() - interval '2 days')`, sess.ID); err != nil {
		t.Fatalf("准备残留行失败: %v", err)
	}
	tx, err := st.pool.Begin(ctx)
	if err != nil {
		t.Fatalf("开启事务失败: %v", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if err := lockSessionForAttempts(ctx, tx, sess.ID); err != nil {
		t.Fatalf("锁定会话失败: %v", err)
	}
	if _, err := recordAuthFailure(ctx, tx, sess.ID, authAttemptRecovery, time.Now()); err != nil {
		t.Fatalf("记录失败次数失败: %v", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("提交失败: %v", err)
	}

	var count int
	if err := st.pool.QueryRow(ctx,
		`select count(*) from app.auth_attempts where session_id = $1 and kind = 'identity'`,
		sess.ID).Scan(&count); err != nil {
		t.Fatalf("读取残留行失败: %v", err)
	}
	if count != 0 {
		t.Fatalf("超过一天的残留行应被清理，实际 %d", count)
	}
}
