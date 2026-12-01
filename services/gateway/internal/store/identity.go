package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"math/big"
	"time"

	"github.com/jackc/pgx/v5"
)

// D3 领域错误。
var (
	ErrIdentityRequired   = errors.New("identity required")
	ErrAlreadyVerified    = errors.New("already verified")
	ErrChallengeInvalid   = errors.New("challenge invalid")
	ErrSharedEnvironment  = errors.New("shared environment")
	ErrObjectDeleted      = errors.New("object deleted")
	ErrIdempotencyConflict = errors.New("idempotency conflict")
)

// Subject 是身份主体。
type Subject struct {
	ID          string     `json:"subject_id"`
	Kind        string     `json:"kind"`
	State       string     `json:"state"`
	DisplayName *string    `json:"display_name"`
	CreatedAt   time.Time  `json:"created_at"`
	UpgradedAt  *time.Time `json:"upgraded_at"`
	ExpiresAt   *time.Time `json:"expires_at"`
	ClosedAt    *time.Time `json:"closed_at"`
}

const subjectColumns = `subject_id, kind, state, display_name, created_at, upgraded_at,
	expires_at, closed_at`

// Viewer 是一次资料请求的上下文：会话、主体与环境。
type Viewer struct {
	SessionID         string
	SubjectID         string
	SubjectKind       string
	SessionState      string
	DisplayMode       string
	VisibilityProfile string
}

// Challenge 是一次 stub 身份确认。
// demo_code 只在 stub 模式下返回：没有真实渠道，用户需要看到演示确认码。
type Challenge struct {
	ID        string    `json:"challenge_id"`
	DemoCode  string    `json:"demo_code"`
	ExpiresAt time.Time `json:"expires_at"`
}

// GetViewer 读取资料请求的上下文。
func (s *Store) GetViewer(ctx context.Context, sessionID string) (*Viewer, error) {
	var v Viewer
	err := s.pool.QueryRow(ctx, `
		select s.session_id, coalesce(s.subject_id, ''), coalesce(sub.kind, ''),
		       s.state, s.display_mode, s.visibility_profile
		from app.watch_sessions s
		left join app.subjects sub on sub.subject_id = s.subject_id
		where s.session_id = $1`, sessionID).
		Scan(&v.SessionID, &v.SubjectID, &v.SubjectKind, &v.SessionState, &v.DisplayMode, &v.VisibilityProfile)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, s.pool, sessionID)
	}
	if err != nil {
		return nil, err
	}
	return &v, nil
}

// GetSubject 读取主体。
func (s *Store) GetSubject(ctx context.Context, subjectID string) (*Subject, error) {
	row := s.pool.QueryRow(ctx, `select `+subjectColumns+` from app.subjects where subject_id = $1`, subjectID)
	sub, err := scanSubject(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSessionNotFound
	}
	return sub, err
}

// CreateIdentityChallenge 为访客会话发起一次身份确认。
// 只允许个人显示的 active/paused 会话；已确认主体返回 ErrAlreadyVerified。
func (s *Store) CreateIdentityChallenge(ctx context.Context, sessionID string, displayName *string) (*Challenge, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state, display, visibility, subjectID, kind string
	err = tx.QueryRow(ctx, `
		select s.state, s.display_mode, s.visibility_profile,
		       coalesce(s.subject_id, ''), coalesce(sub.kind, '')
		from app.watch_sessions s
		left join app.subjects sub on sub.subject_id = s.subject_id
		where s.session_id = $1 for update of s`, sessionID).
		Scan(&state, &display, &visibility, &subjectID, &kind)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, tx, sessionID)
	}
	if err != nil {
		return nil, err
	}
	switch state {
	case "ended":
		return nil, ErrSessionEnded
	case "deleted":
		return nil, ErrSessionDeleted
	}
	if display == "shared" || visibility == "shared" {
		return nil, ErrSharedEnvironment
	}
	if kind == "verified" {
		return nil, ErrAlreadyVerified
	}
	if subjectID == "" {
		return nil, ErrIdentityRequired
	}

	// 挑战作废后的会话冷却：锁定期内不允许再发起，也不删除旧挑战。
	now := time.Now()
	until, err := attemptLock(ctx, tx, sessionID, authAttemptIdentity)
	if err != nil {
		return nil, err
	}
	if err := ensureNotLocked(until, now, authAttemptIdentity); err != nil {
		return nil, err
	}

	// 同一会话只保留一个未使用挑战，避免旧码与新码同时有效
	if _, err := tx.Exec(ctx,
		`delete from app.identity_challenges where session_id = $1 and used_at is null`,
		sessionID); err != nil {
		return nil, err
	}

	challengeID, err := newID()
	if err != nil {
		return nil, err
	}
	code, err := newDigits(6)
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256([]byte(code))

	var expiresAt time.Time
	err = tx.QueryRow(ctx, `
		insert into app.identity_challenges
		    (challenge_id, session_id, display_name, code_hash, expires_at)
		values ($1, $2, $3, $4, now() + interval '10 minutes')
		returning expires_at`,
		challengeID, sessionID, displayName, hex.EncodeToString(sum[:])).Scan(&expiresAt)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return &Challenge{ID: challengeID, DemoCode: code, ExpiresAt: expiresAt}, nil
}

// ConfirmIdentity 校验一次性挑战，并把访客主体原地升级为 verified。
// 同一挑战最多允许 MaxAuthAttempts 次失败；第 5 次失败作废挑战并给会话 15 分钟冷却。
func (s *Store) ConfirmIdentity(ctx context.Context, challengeID, code string) (*Subject, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var sessionID string
	err = tx.QueryRow(ctx,
		`select session_id from app.identity_challenges where challenge_id = $1`, challengeID).
		Scan(&sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrChallengeInvalid
	}
	if err != nil {
		return nil, err
	}

	// 先锁会话、再锁挑战；与 CreateIdentityChallenge 的锁顺序一致。
	if err := lockSessionForAttempts(ctx, tx, sessionID); err != nil {
		if errors.Is(err, ErrSessionNotFound) {
			return nil, ErrChallengeInvalid
		}
		return nil, err
	}

	var codeHash, subjectID, sessionState string
	var displayName *string
	var usedAt *time.Time
	var expiresAt time.Time
	var attempts int
	err = tx.QueryRow(ctx, `
		select c.code_hash, c.display_name, c.used_at, c.expires_at, c.attempts,
		       coalesce(s.subject_id, ''), s.state
		from app.identity_challenges c
		join app.watch_sessions s on s.session_id = c.session_id
		where c.challenge_id = $1
		for update of c`, challengeID).
		Scan(&codeHash, &displayName, &usedAt, &expiresAt, &attempts, &subjectID, &sessionState)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrChallengeInvalid
	}
	if err != nil {
		return nil, err
	}
	switch sessionState {
	case "ended":
		return nil, ErrSessionEnded
	case "deleted":
		return nil, ErrSessionDeleted
	}

	now := time.Now()
	until, err := attemptLock(ctx, tx, sessionID, authAttemptIdentity)
	if err != nil {
		return nil, err
	}
	if err := ensureNotLocked(until, now, authAttemptIdentity); err != nil {
		return nil, err
	}
	if usedAt != nil || now.After(expiresAt) {
		return nil, ErrChallengeInvalid
	}
	sum := sha256.Sum256([]byte(code))
	if hex.EncodeToString(sum[:]) != codeHash {
		attempts++
		if _, err := tx.Exec(ctx,
			`update app.identity_challenges set attempts = $2 where challenge_id = $1`,
			challengeID, attempts); err != nil {
			return nil, err
		}
		if attempts >= MaxAuthAttempts {
			if _, err := tx.Exec(ctx,
				`update app.identity_challenges set used_at = now() where challenge_id = $1`,
				challengeID); err != nil {
				return nil, err
			}
			if err := setAttemptLock(ctx, tx, sessionID, authAttemptIdentity,
				now.Add(AuthAttemptCooldown)); err != nil {
				return nil, err
			}
		}
		// 失败计数必须先落库：直接返回错误会让 defer Rollback 把计数一起回滚。
		if err := tx.Commit(ctx); err != nil {
			return nil, err
		}
		return nil, ErrChallengeInvalid
	}
	if _, err := tx.Exec(ctx,
		`update app.identity_challenges set used_at = now() where challenge_id = $1`,
		challengeID); err != nil {
		return nil, err
	}
	if err := clearAttempts(ctx, tx, sessionID, authAttemptIdentity); err != nil {
		return nil, err
	}

	row := tx.QueryRow(ctx, `
		update app.subjects
		set kind = 'verified',
		    state = 'active',
		    display_name = coalesce($2, display_name),
		    upgraded_at = now(),
		    expires_at = null
		where subject_id = $1 and kind = 'guest'
		returning `+subjectColumns, subjectID, displayName)

	sub, err := scanSubject(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrAlreadyVerified
	}
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return sub, nil
}

// CloseSubject 注销身份：先立墓碑，再删除资料与主体；会话保留但不再挂主体。
func (s *Store) CloseSubject(ctx context.Context, subjectID string) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := tx.Exec(ctx, `
		insert into app.privacy_tombstones (object_type, object_id, reason)
		values ('identity_subject', $1, 'user_deletion')
		on conflict (object_type, object_id) do nothing`, subjectID); err != nil {
		return err
	}
	for _, stmt := range []string{
		`delete from app.preferences where subject_id = $1`,
		`delete from app.reminders where subject_id = $1`,
		`delete from app.shared_records where subject_id = $1`,
		`delete from app.authorization_grants where subject_id = $1`,
		`delete from app.subjects where subject_id = $1`,
	} {
		if _, err := tx.Exec(ctx, stmt, subjectID); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

func scanSubject(row pgx.Row) (*Subject, error) {
	var sub Subject
	if err := row.Scan(&sub.ID, &sub.Kind, &sub.State, &sub.DisplayName,
		&sub.CreatedAt, &sub.UpgradedAt, &sub.ExpiresAt, &sub.ClosedAt); err != nil {
		return nil, err
	}
	return &sub, nil
}

// newDigits 生成指定长度的数字串，仅用于 stub 演示确认码。
func newDigits(n int) (string, error) {
	max := new(big.Int).Exp(big.NewInt(10), big.NewInt(int64(n)), nil)
	v, err := rand.Int(rand.Reader, max)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%0*d", n, v.Int64()), nil
}
