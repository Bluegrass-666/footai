package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// 许可卡的动作与类型。一张卡 = 一个对象 + 一个用途 + 一个范围 + 一个到期。
const (
	ConsentActionExpression = "expression.preference"
	ConsentActionMatch      = "match.preference"

	ConsentTypeExpression = "expression_preference"
	ConsentTypeMatch      = "match_preference"

	// ConsentNoticeVersion 是用户作出选择时看到的说明版本。
	ConsentNoticeVersion = "consent-v1"

	consentObjectType = "preference_kind"

	ConsentStateGranted = "granted"
	ConsentStatePaused  = "paused"
	ConsentStateRevoked = "revoked"
	ConsentStateExpired = "expired"
)

// ErrConsentNotFound 表示没有这张许可卡。
var ErrConsentNotFound = errors.New("consent not found")

// Consent 是一张许可卡。
//
// State 是派生的：已撤回 > 已暂停 > 已到期 > 生效。
type Consent struct {
	ID             string     `json:"consent_id"`
	Type           string     `json:"consent_type"`
	Scope          string     `json:"scope"`
	State          string     `json:"state"`
	PurposeVersion int        `json:"purpose_version"`
	NoticeVersion  string     `json:"notice_version"`
	GrantedAt      time.Time  `json:"granted_at"`
	ExpiresAt      *time.Time `json:"expires_at"`
	RevokedAt      *time.Time `json:"revoked_at"`
}

const consentColumns = `grant_id, action, object_id,
	case
	    when revoked_at is not null then 'revoked'
	    when state = 'paused' then 'paused'
	    when expires_at is not null and expires_at <= now() then 'expired'
	    else 'granted'
	end,
	purpose_version, notice_version, granted_at, expires_at, revoked_at`

// ConsentAction 把对外类型映射到库内动作；未知类型返回空串。
func ConsentAction(consentType string) string {
	switch consentType {
	case ConsentTypeExpression:
		return ConsentActionExpression
	case ConsentTypeMatch:
		return ConsentActionMatch
	default:
		return ""
	}
}

// ConsentType 把库内动作映射回对外类型。
func ConsentType(action string) string {
	switch action {
	case ConsentActionExpression:
		return ConsentTypeExpression
	case ConsentActionMatch:
		return ConsentTypeMatch
	default:
		return ""
	}
}

// ListConsents 返回本人的许可卡，含已撤回与已到期（用户需要看见发生过什么）。
func (s *Store) ListConsents(ctx context.Context, subjectID string) ([]Consent, error) {
	rows, err := s.pool.Query(ctx, `
		select `+consentColumns+`
		from app.authorization_grants
		where subject_id = $1
		  and action in ('`+ConsentActionExpression+`', '`+ConsentActionMatch+`')
		  and purpose_version is not null
		order by granted_at, object_id`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]Consent, 0)
	for rows.Next() {
		c, err := scanConsent(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *c)
	}
	return out, rows.Err()
}

// UpsertConsent 创建或更新一张卡。
//
// expectedVersion > 0 时校验版本，不一致返回 ErrVersionConflict；
// 每次写入都把 purpose_version 推进一格，旧版本因此永远覆盖不了新选择。
func (s *Store) UpsertConsent(ctx context.Context, subjectID, consentType, scope, state string, expiresAt *time.Time, expectedVersion int) (*Consent, error) {
	action := ConsentAction(consentType)
	if action == "" {
		return nil, ErrSubjectNotFound
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := ensureVerified(ctx, tx, subjectID); err != nil {
		return nil, err
	}

	var grantID string
	var currentVersion int
	err = tx.QueryRow(ctx, `
		select grant_id, purpose_version
		from app.authorization_grants
		where subject_id = $1 and action = $2 and object_id = $3 and revoked_at is null
		for update`, subjectID, action, scope).Scan(&grantID, &currentVersion)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		id, err := newID()
		if err != nil {
			return nil, err
		}
		row := tx.QueryRow(ctx, `
			insert into app.authorization_grants
			    (grant_id, subject_id, action, object_type, object_id, scope,
			     state, purpose_version, notice_version, expires_at, source)
			values ($1, $2, $3, $4, $5, $5, $6, 1, $7, $8, 'user')
			returning `+consentColumns,
			id, subjectID, action, consentObjectType, scope, state, ConsentNoticeVersion, expiresAt)
		card, err := scanConsent(row)
		if err != nil {
			return nil, err
		}
		if err := tx.Commit(ctx); err != nil {
			return nil, err
		}
		return card, nil
	case err != nil:
		return nil, err
	}

	if expectedVersion > 0 && expectedVersion != currentVersion {
		return nil, ErrVersionConflict
	}
	row := tx.QueryRow(ctx, `
		update app.authorization_grants
		set state = $4,
		    expires_at = $5,
		    purpose_version = purpose_version + 1,
		    revoked_at = case when $4 = '`+ConsentStateRevoked+`' then coalesce(revoked_at, now()) else revoked_at end
		where grant_id = $1 and subject_id = $2 and action = $3
		returning `+consentColumns, grantID, subjectID, action, state, expiresAt)
	card, err := scanConsent(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return card, nil
}

// ResetConsents 撤回全部许可，返回被撤回的张数。
//
// 只撤回许可，不删除对象本身：删除仍走各自的删除动作。
func (s *Store) ResetConsents(ctx context.Context, subjectID string) (int, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := ensureVerified(ctx, tx, subjectID); err != nil {
		return 0, err
	}
	tag, err := tx.Exec(ctx, `
		update app.authorization_grants
		set revoked_at = coalesce(revoked_at, now()),
		    state = '`+ConsentStateRevoked+`',
		    purpose_version = purpose_version + 1
		where subject_id = $1
		  and action in ('`+ConsentActionExpression+`', '`+ConsentActionMatch+`')
		  and revoked_at is null`, subjectID)
	if err != nil {
		return 0, err
	}
	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// HasActiveConsent 判断某个对象范围当前是否被许可。
//
// 暂停、撤回、到期都不算许可；没有卡就是没有许可，不做默认放行。
func (s *Store) HasActiveConsent(ctx context.Context, subjectID, scope string) (bool, error) {
	var ok bool
	err := s.pool.QueryRow(ctx, `
		select exists(
			select 1 from app.authorization_grants
			where subject_id = $1
			  and action in ('`+ConsentActionExpression+`', '`+ConsentActionMatch+`')
			  and object_id = $2
			  and state = '`+ConsentStateGranted+`'
			  and revoked_at is null
			  and (expires_at is null or expires_at > now())
		)`, subjectID, scope).Scan(&ok)
	return ok, err
}

func scanConsent(row pgx.Row) (*Consent, error) {
	var c Consent
	var action string
	var notice *string
	if err := row.Scan(&c.ID, &action, &c.Scope, &c.State, &c.PurposeVersion,
		&notice, &c.GrantedAt, &c.ExpiresAt, &c.RevokedAt); err != nil {
		return nil, err
	}
	c.Type = ConsentType(action)
	if notice != nil {
		c.NoticeVersion = *notice
	}
	return &c, nil
}
