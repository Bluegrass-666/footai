package store

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"
)

// TestTombstoneRejectsLateControlWrite 是 DB3 契约测试。
//
// 对应 56 号 §5.3 / §7.3：撤回屏障（墓碑）建立后，迟到的写入 MUST 被拒绝，
// MUST NOT 借由重新创建对象把已删除的内容带回可用状态。
//
// 需要真实数据库：设置 POSTGRES_DSN 才会运行；未设置时跳过并打印固定标记，
// 由 scripts/acceptance.ps1 判定为"未验证"，不计为通过。
func TestTombstoneRejectsLateControlWrite(t *testing.T) {
	dsn := os.Getenv("POSTGRES_DSN")
	if dsn == "" {
		t.Skip("UNVERIFIED: POSTGRES_DSN 未设置，删除屏障契约未验证")
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	st, err := Open(ctx, dsn, DefaultConfig())
	if err != nil {
		t.Fatalf("连接数据库失败: %v", err)
	}
	defer st.Close()

	stamp := time.Now().Format("20060102150405.000000")
	matchID := "m-tombstone-" + stamp
	sessionID := "s-tombstone-" + stamp

	if _, err := st.pool.Exec(ctx, `
		INSERT INTO app.matches (match_id, home_team, away_team, kickoff_at, status)
		VALUES ($1, '测试主队', '测试客队', now(), 'live')`, matchID); err != nil {
		t.Fatalf("准备场次失败: %v", err)
	}
	if _, err := st.pool.Exec(ctx, `
		INSERT INTO app.watch_sessions (session_id, match_id, subject_kind, state, mode,
			started_at, last_seen_at, expires_at, display_mode, visibility_profile, spoiler_mode)
		VALUES ($1, $2, 'guest', 'active', 'quiet', now(), now(),
			now() + interval '1 hour', 'personal', 'private', 'strict')`, sessionID, matchID); err != nil {
		t.Fatalf("准备会话失败: %v", err)
	}
	t.Cleanup(func() {
		c, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_, _ = st.pool.Exec(c,
			`DELETE FROM app.privacy_tombstones WHERE object_type = 'watch_session' AND object_id = $1`, sessionID)
		_, _ = st.pool.Exec(c, `DELETE FROM app.watch_sessions WHERE session_id = $1`, sessionID)
		_, _ = st.pool.Exec(c, `DELETE FROM app.matches WHERE match_id = $1`, matchID)
	})

	// 模拟隐私服务完成删除：先写屏障，再删除对象本体（顺序不可颠倒）。
	if _, err := st.pool.Exec(ctx, `
		INSERT INTO app.privacy_tombstones (object_type, object_id, reason)
		VALUES ('watch_session', $1, 'user_deletion')`, sessionID); err != nil {
		t.Fatalf("写撤回屏障失败: %v", err)
	}
	if _, err := st.pool.Exec(ctx, `DELETE FROM app.watch_sessions WHERE session_id = $1`, sessionID); err != nil {
		t.Fatalf("删除会话失败: %v", err)
	}

	// 迟到写入：控制变更必须被拒绝，不能静默成功，也不能重建会话。
	if _, err := st.UpdateControls(ctx, sessionID, ControlUpdate{}); !errors.Is(err, ErrSessionDeleted) {
		t.Fatalf("屏障后的控制写入应返回 ErrSessionDeleted，实际: %v", err)
	}

	// 屏障本身仍可查询：拒绝不是"查不到会话"造成的偶然后果。
	var barrier bool
	if err := st.pool.QueryRow(ctx, `
		SELECT EXISTS (SELECT 1 FROM app.privacy_tombstones
		               WHERE object_type = 'watch_session' AND object_id = $1)`,
		sessionID).Scan(&barrier); err != nil {
		t.Fatalf("查询屏障失败: %v", err)
	}
	if !barrier {
		t.Fatal("屏障应仍然存在")
	}
}
