package store

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// D6 恢复错误。
var (
	ErrRecoveryCodeInvalid      = errors.New("recovery code invalid")
	ErrRecoveryChallengeInvalid = errors.New("recovery challenge invalid")
)

// RecoveryCode 是生成给用户的一次性恢复码（仅返回一次）。
type RecoveryCode struct {
	Code      string    `json:"code"`
	ExpiresAt time.Time `json:"expires_at"`
}

// RecoveryChallenge 是新设备上的待确认恢复。
// 不包含主体标识或显示名：确认前不预览私人资料。
type RecoveryChallenge struct {
	ID        string    `json:"challenge_id"`
	ExpiresAt time.Time `json:"expires_at"`
}

// IssueRecoveryCode 为已验证主体生成一次性恢复码。
func (s *Store) IssueRecoveryCode(ctx context.Context, subjectID string) (*RecoveryCode, error) {
	if err := ensureVerified(ctx, s.pool, subjectID); err != nil {
		return nil, err
	}
	code, err := newDigits(8)
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256([]byte(code))
	id, err := newID()
	if err != nil {
		return nil, err
	}
	var expiresAt time.Time
	err = s.pool.QueryRow(ctx, `
		insert into app.recovery_codes (code_id, subject_id, code_hash, expires_at)
		values ($1, $2, $3, now() + interval '10 minutes')
		returning expires_at`,
		id, subjectID, hex.EncodeToString(sum[:])).Scan(&expiresAt)
	if err != nil {
		return nil, err
	}
	return &RecoveryCode{Code: code, ExpiresAt: expiresAt}, nil
}

// StartRecovery 在新设备的访客会话上验证恢复码，创建一个待确认挑战。
// 只允许个人显示；共享显示直接拒绝，避免在大屏上恢复。
func (s *Store) StartRecovery(ctx context.Context, sessionID, subjectID, code string) (*RecoveryChallenge, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state, display, visibility string
	err = tx.QueryRow(ctx, `
		select state, display_mode, visibility_profile
		from app.watch_sessions where session_id = $1 for update`, sessionID).
		Scan(&state, &display, &visibility)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, tx, sessionID)
	}
	if err != nil {
		return nil, err
	}
	if state == "ended" || state == "deleted" {
		return nil, ErrSessionEnded
	}
	if display == "shared" || visibility == "shared" {
		return nil, ErrSharedEnvironment
	}

	// 恢复开始的会话冷却：锁定期内不校验码值，直接拒绝。
	now := time.Now()
	until, err := attemptLock(ctx, tx, sessionID, authAttemptRecovery)
	if err != nil {
		return nil, err
	}
	if err := ensureNotLocked(until, now, authAttemptRecovery); err != nil {
		return nil, err
	}
	// 所有"码无效"的分支都计数，且返回同一个错误，不泄露主体是否存在。
	// 计数必须先提交：直接返回错误会让 defer Rollback 把计数一起回滚。
	failInvalid := func() error {
		if _, err := recordAuthFailure(ctx, tx, sessionID, authAttemptRecovery, time.Now()); err != nil {
			return err
		}
		if err := tx.Commit(ctx); err != nil {
			return err
		}
		return ErrRecoveryCodeInvalid
	}

	var subjectKind string
	if err := tx.QueryRow(ctx,
		`select kind from app.subjects where subject_id = $1`, subjectID).Scan(&subjectKind); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, failInvalid()
		}
		return nil, err
	}
	if subjectKind != "verified" {
		return nil, failInvalid()
	}

	sum := sha256.Sum256([]byte(code))
	var codeID string
	err = tx.QueryRow(ctx, `
		select code_id from app.recovery_codes
		where subject_id = $1 and code_hash = $2 and used_at is null and expires_at > now()
		for update`, subjectID, hex.EncodeToString(sum[:])).Scan(&codeID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, failInvalid()
	}
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx,
		`update app.recovery_codes set used_at = now() where code_id = $1`, codeID); err != nil {
		return nil, err
	}

	challengeID, err := newID()
	if err != nil {
		return nil, err
	}
	var expiresAt time.Time
	err = tx.QueryRow(ctx, `
		insert into app.recovery_challenges (challenge_id, session_id, subject_id, expires_at)
		values ($1, $2, $3, now() + interval '5 minutes')
		returning expires_at`, challengeID, sessionID, subjectID).Scan(&expiresAt)
	if err != nil {
		return nil, err
	}
	if err := clearAttempts(ctx, tx, sessionID, authAttemptRecovery); err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return &RecoveryChallenge{ID: challengeID, ExpiresAt: expiresAt}, nil
}

// ConfirmRecovery 把新设备会话挂到待恢复主体，并返回主体。
func (s *Store) ConfirmRecovery(ctx context.Context, sessionID, challengeID string) (*Subject, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var subjectID, sessionState string
	var usedAt *time.Time
	var expiresAt time.Time
	err = tx.QueryRow(ctx, `
		select c.subject_id, c.used_at, c.expires_at, s.state
		from app.recovery_challenges c
		join app.watch_sessions s on s.session_id = c.session_id
		where c.challenge_id = $1 and c.session_id = $2
		for update of c`, challengeID, sessionID).Scan(&subjectID, &usedAt, &expiresAt, &sessionState)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrRecoveryChallengeInvalid
	}
	if err != nil {
		return nil, err
	}
	if sessionState == "ended" || sessionState == "deleted" {
		return nil, ErrSessionEnded
	}
	if usedAt != nil || time.Now().After(expiresAt) {
		return nil, ErrRecoveryChallengeInvalid
	}

	var kind string
	if err := tx.QueryRow(ctx,
		`select kind from app.subjects where subject_id = $1`, subjectID).Scan(&kind); err != nil {
		return nil, ErrRecoveryChallengeInvalid
	}
	if kind != "verified" {
		return nil, ErrRecoveryChallengeInvalid
	}

	if _, err := tx.Exec(ctx,
		`update app.recovery_challenges set used_at = now() where challenge_id = $1`,
		challengeID); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx,
		`update app.watch_sessions set subject_id = $2, last_seen_at = now() where session_id = $1`,
		sessionID, subjectID); err != nil {
		return nil, err
	}

	row := tx.QueryRow(ctx, `select `+subjectColumns+` from app.subjects where subject_id = $1`, subjectID)
	sub, err := scanSubject(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sub, nil
}
