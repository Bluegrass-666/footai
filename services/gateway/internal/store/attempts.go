package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// 身份确认与恢复的失败尝试限制（58 号施工设计 W2-A，DEC-0010）。
// 阈值与冷却时长改动需要新的决策记录，不得静默调整。
const (
	authAttemptIdentity = "identity"
	authAttemptRecovery = "recovery"

	// MaxAuthAttempts 是单挑战（身份确认）或单会话（恢复）允许的失败次数。
	MaxAuthAttempts = 5
	// AuthAttemptCooldown 是达到阈值后的冷却时长。
	AuthAttemptCooldown = 15 * time.Minute
)

// ErrTooManyAttempts 表示该会话仍在冷却期内，不能继续尝试。
var ErrTooManyAttempts = errors.New("too many attempts")

// TooManyAttemptsError 携带冷却截止时间与类别（identity/recovery），
// 供 HTTP 层生成 Retry-After 与去内容化日志；
// Is 让调用方仍可用 errors.Is(err, ErrTooManyAttempts) 判断类别。
type TooManyAttemptsError struct {
	Until time.Time
	Kind  string
}

func (e *TooManyAttemptsError) Error() string { return "too many attempts" }

func (e *TooManyAttemptsError) Is(target error) bool { return target == ErrTooManyAttempts }

// lockSessionForAttempts 锁住会话行。所有会改写计数或身份状态的路径都先取这把锁，
// 锁顺序统一为"先会话、后挑战"，避免与 CreateIdentityChallenge 形成反向等待。
func lockSessionForAttempts(ctx context.Context, tx pgx.Tx, sessionID string) error {
	var one int
	err := tx.QueryRow(ctx,
		`select 1 from app.watch_sessions where session_id = $1 for update`, sessionID).Scan(&one)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrSessionNotFound
	}
	return err
}

// attemptLock 返回该会话在给定类别下的冷却截止时间；未锁定返回零值。
func attemptLock(ctx context.Context, tx pgx.Tx, sessionID, kind string) (time.Time, error) {
	var until *time.Time
	err := tx.QueryRow(ctx,
		`select locked_until from app.auth_attempts where session_id = $1 and kind = $2`,
		sessionID, kind).Scan(&until)
	if errors.Is(err, pgx.ErrNoRows) {
		return time.Time{}, nil
	}
	if err != nil {
		return time.Time{}, err
	}
	if until == nil {
		return time.Time{}, nil
	}
	return *until, nil
}

// ensureNotLocked 在冷却期内返回携带截止时间与类别的错误。
func ensureNotLocked(until time.Time, now time.Time, kind string) error {
	if !until.IsZero() && now.Before(until) {
		return &TooManyAttemptsError{Until: until, Kind: kind}
	}
	return nil
}

// recordAuthFailure 递增失败次数；达到阈值时写入冷却并清零计数。
// 返回新的冷却截止时间（未达到阈值时为零值）。
func recordAuthFailure(ctx context.Context, tx pgx.Tx, sessionID, kind string, now time.Time) (time.Time, error) {
	var failures int
	var lockedUntil *time.Time
	err := tx.QueryRow(ctx,
		`select failures, locked_until from app.auth_attempts where session_id = $1 and kind = $2`,
		sessionID, kind).Scan(&failures, &lockedUntil)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return time.Time{}, err
	}
	// 冷却已过期：从零重新计数。
	if lockedUntil != nil && !now.Before(*lockedUntil) {
		failures = 0
		lockedUntil = nil
	}
	failures++
	var next *time.Time
	if failures >= MaxAuthAttempts {
		until := now.Add(AuthAttemptCooldown)
		next = &until
		failures = 0
	}
	if _, err := tx.Exec(ctx, `
		insert into app.auth_attempts (session_id, kind, failures, locked_until, updated_at)
		values ($1, $2, $3, $4, now())
		on conflict (session_id, kind) do update
		set failures = excluded.failures,
		    locked_until = excluded.locked_until,
		    updated_at = now()`,
		sessionID, kind, failures, next); err != nil {
		return time.Time{}, err
	}
	pruneAuthAttempts(ctx, tx)
	if next != nil {
		return *next, nil
	}
	return time.Time{}, nil
}

// setAttemptLock 直接写入冷却（身份挑战作废时使用），失败计数清零。
func setAttemptLock(ctx context.Context, tx pgx.Tx, sessionID, kind string, until time.Time) error {
	if _, err := tx.Exec(ctx, `
		insert into app.auth_attempts (session_id, kind, failures, locked_until, updated_at)
		values ($1, $2, 0, $3, now())
		on conflict (session_id, kind) do update
		set failures = 0,
		    locked_until = excluded.locked_until,
		    updated_at = now()`,
		sessionID, kind, until); err != nil {
		return err
	}
	pruneAuthAttempts(ctx, tx)
	return nil
}

// clearAttempts 在成功确认/恢复后清零该会话的计数。
func clearAttempts(ctx context.Context, tx pgx.Tx, sessionID, kind string) error {
	_, err := tx.Exec(ctx,
		`delete from app.auth_attempts where session_id = $1 and kind = $2`, sessionID, kind)
	return err
}

// pruneAuthAttempts 顺手清理一天前的残留行；不建异步任务（属 58 号差距 I）。
// 用数据库的 now()，避免参数类型推断失败把整个事务带下去。
func pruneAuthAttempts(ctx context.Context, tx pgx.Tx) {
	_, _ = tx.Exec(ctx, `
		delete from app.auth_attempts
		where updated_at < now() - interval '1 day'
		  and (locked_until is null or locked_until < now())`)
}
