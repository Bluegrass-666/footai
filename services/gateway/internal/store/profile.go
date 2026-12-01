package store

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// ErrSubjectNotFound 表示主体不存在。
var ErrSubjectNotFound = errors.New("subject not found")

// Preference 是用户明确保存的一项选择。
type Preference struct {
	ID        string          `json:"preference_id"`
	Kind      string          `json:"kind"`
	Value     json.RawMessage `json:"value"`
	Purpose   string          `json:"purpose"`
	Scope     string          `json:"scope"`
	State     string          `json:"state"`
	Version   int             `json:"version"`
	CreatedAt time.Time       `json:"created_at"`
	UpdatedAt time.Time       `json:"updated_at"`
}

const preferenceColumns = `preference_id, kind, value, purpose, scope, state, version,
	created_at, updated_at`

// ensureVerified 确认主体存在且已确认。访客没有持久资料权（DEC-0003）。
func ensureVerified(ctx context.Context, q rowQuerier, subjectID string) error {
	var kind string
	err := q.QueryRow(ctx, `select kind from app.subjects where subject_id = $1`, subjectID).Scan(&kind)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrSubjectNotFound
	}
	if err != nil {
		return err
	}
	if kind != "verified" {
		return ErrIdentityRequired
	}
	return nil
}

// CreatePreference 保存一项偏好，并记录它对应的授权范围。
func (s *Store) CreatePreference(ctx context.Context, subjectID, kind string, value json.RawMessage, purpose string) (*Preference, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := ensureVerified(ctx, tx, subjectID); err != nil {
		return nil, err
	}
	id, err := newID()
	if err != nil {
		return nil, err
	}
	row := tx.QueryRow(ctx, `
		insert into app.preferences
		    (preference_id, subject_id, kind, value, purpose, team_id, explains_terms)
		values ($1, $2, $3, $4, $5,
		        case when $3 = 'team_preference' then ($4::jsonb) ->> 'team_id' end,
		        case when $3 = 'explains_terms' then ($4::jsonb)::boolean end)
		returning `+preferenceColumns, id, subjectID, kind, string(value), purpose)
	pref, err := scanPreference(row)
	if err != nil {
		return nil, err
	}
	grantID, err := newID()
	if err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `
		insert into app.authorization_grants
		    (grant_id, subject_id, action, object_type, object_id, scope)
		values ($1, $2, 'preference.storage', 'preference', $3, 'cross_match')`,
		grantID, subjectID, pref.ID); err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return pref, nil
}

// ListPreferences 返回未删除的偏好；已删除对象不出现在任何入口。
func (s *Store) ListPreferences(ctx context.Context, subjectID string) ([]Preference, error) {
	rows, err := s.pool.Query(ctx, `
		select `+preferenceColumns+`
		from app.preferences
		where subject_id = $1 and state <> 'deleted'
		order by created_at desc`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]Preference, 0)
	for rows.Next() {
		pref, err := scanPreference(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *pref)
	}
	return out, rows.Err()
}

// UpdatePreference 修改内容或暂停/恢复；已删除返回 ErrObjectDeleted。
func (s *Store) UpdatePreference(ctx context.Context, subjectID, prefID string, value *json.RawMessage, state *string) (*Preference, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var owner, currentState string
	err = tx.QueryRow(ctx, `
		select subject_id, state from app.preferences
		where preference_id = $1 for update`, prefID).Scan(&owner, &currentState)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSubjectNotFound
	}
	if err != nil {
		return nil, err
	}
	if owner != subjectID {
		return nil, ErrSubjectNotFound
	}
	if currentState == "deleted" {
		return nil, ErrObjectDeleted
	}

	var valueArg any
	if value != nil {
		valueArg = string(*value)
	}
	row := tx.QueryRow(ctx, `
		update app.preferences
		set value = coalesce($3, value),
		    state = coalesce($4, state),
		    version = version + 1,
		    updated_at = now()
		where preference_id = $1 and subject_id = $2
		returning `+preferenceColumns, prefID, subjectID, valueArg, state)
	pref, err := scanPreference(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return pref, nil
}

// DeletePreference 先立撤回屏障，再标记删除；重复删除返回同一结果。
func (s *Store) DeletePreference(ctx context.Context, subjectID, prefID string) (*Preference, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var owner string
	err = tx.QueryRow(ctx, `
		select subject_id from app.preferences where preference_id = $1 for update`,
		prefID).Scan(&owner)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSubjectNotFound
	}
	if err != nil {
		return nil, err
	}
	if owner != subjectID {
		return nil, ErrSubjectNotFound
	}

	if _, err := tx.Exec(ctx, `
		insert into app.privacy_tombstones (object_type, object_id, reason)
		values ('preference', $1, 'user_deletion')
		on conflict (object_type, object_id) do nothing`, prefID); err != nil {
		return nil, err
	}

	row := tx.QueryRow(ctx, `
		update app.preferences
		set state = 'deleted', version = version + 1, updated_at = now()
		where preference_id = $1 and subject_id = $2
		returning `+preferenceColumns, prefID, subjectID)
	pref, err := scanPreference(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return pref, nil
}

func scanPreference(row pgx.Row) (*Preference, error) {
	var p Preference
	var raw []byte
	if err := row.Scan(&p.ID, &p.Kind, &raw, &p.Purpose, &p.Scope,
		&p.State, &p.Version, &p.CreatedAt, &p.UpdatedAt); err != nil {
		return nil, err
	}
	p.Value = json.RawMessage(raw)
	return &p, nil
}

// Reminder 是单场提醒。
type Reminder struct {
	ID        string    `json:"reminder_id"`
	MatchID   string    `json:"match_id"`
	Channel   string    `json:"channel"`
	Permitted bool      `json:"permitted"`
	State     string    `json:"state"`
	FiresAt   time.Time `json:"fires_at"`
	CreatedAt time.Time `json:"created_at"`
}

const reminderColumns = `reminder_id, match_id, channel, permitted, state, fires_at, created_at`

// CreateReminder 创建单场提醒；同一主体/场次/渠道只保留一条。
func (s *Store) CreateReminder(ctx context.Context, subjectID, matchID string, firesAt time.Time) (*Reminder, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := ensureVerified(ctx, tx, subjectID); err != nil {
		return nil, err
	}
	var matchExists bool
	if err := tx.QueryRow(ctx,
		`select exists(select 1 from app.matches where match_id = $1)`, matchID).Scan(&matchExists); err != nil {
		return nil, err
	}
	if !matchExists {
		return nil, ErrMatchNotFound
	}

	id, err := newID()
	if err != nil {
		return nil, err
	}
	row := tx.QueryRow(ctx, `
		insert into app.reminders (reminder_id, subject_id, match_id, channel, fires_at)
		values ($1, $2, $3, 'in_app', $4)
		on conflict (subject_id, match_id, channel) do nothing
		returning `+reminderColumns, id, subjectID, matchID, firesAt)
	rem, err := scanReminder(row)
	if errors.Is(err, pgx.ErrNoRows) {
		// 已存在同一提醒：返回现有记录，不产生第二条
		err = tx.QueryRow(ctx, `
			select `+reminderColumns+` from app.reminders
			where subject_id = $1 and match_id = $2 and channel = 'in_app'`,
			subjectID, matchID).Scan(&rem.ID, &rem.MatchID, &rem.Channel,
			&rem.Permitted, &rem.State, &rem.FiresAt, &rem.CreatedAt)
		if err != nil {
			return nil, err
		}
	} else if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return rem, nil
}

// ListReminders 返回未取消的提醒。
func (s *Store) ListReminders(ctx context.Context, subjectID string) ([]Reminder, error) {
	rows, err := s.pool.Query(ctx, `
		select `+reminderColumns+` from app.reminders
		where subject_id = $1 and state <> 'cancelled'
		order by fires_at`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Reminder, 0)
	for rows.Next() {
		rem, err := scanReminder(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *rem)
	}
	return out, rows.Err()
}

// CancelReminder 取消提醒；重复取消幂等。
func (s *Store) CancelReminder(ctx context.Context, subjectID, reminderID string) (*Reminder, error) {
	row := s.pool.QueryRow(ctx, `
		update app.reminders
		set state = 'cancelled', cancelled_at = coalesce(cancelled_at, now())
		where reminder_id = $1 and subject_id = $2 and state <> 'cancelled'
		returning `+reminderColumns, reminderID, subjectID)
	rem, err := scanReminder(row)
	if errors.Is(err, pgx.ErrNoRows) {
		row = s.pool.QueryRow(ctx, `
			select `+reminderColumns+` from app.reminders
			where reminder_id = $1 and subject_id = $2`, reminderID, subjectID)
		return scanReminder(row)
	}
	return rem, err
}

func scanReminder(row pgx.Row) (*Reminder, error) {
	var r Reminder
	if err := row.Scan(&r.ID, &r.MatchID, &r.Channel, &r.Permitted,
		&r.State, &r.FiresAt, &r.CreatedAt); err != nil {
		return nil, err
	}
	return &r, nil
}

// SharedRecord 是用户主动保存的单条本场摘要。
type SharedRecord struct {
	ID        string    `json:"record_id"`
	MatchID   string    `json:"match_id"`
	Summary   string    `json:"summary"`
	Purpose   string    `json:"purpose"`
	Visibility string   `json:"visibility"`
	State     string    `json:"state"`
	CreatedAt time.Time `json:"created_at"`
}

const sharedRecordColumns = `record_id, match_id, summary, purpose, visibility, state, created_at`

// CreateSharedRecord 保存一条共同记录。
func (s *Store) CreateSharedRecord(ctx context.Context, subjectID, matchID, summary string) (*SharedRecord, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if err := ensureVerified(ctx, tx, subjectID); err != nil {
		return nil, err
	}
	var matchExists bool
	if err := tx.QueryRow(ctx,
		`select exists(select 1 from app.matches where match_id = $1)`, matchID).Scan(&matchExists); err != nil {
		return nil, err
	}
	if !matchExists {
		return nil, ErrMatchNotFound
	}
	id, err := newID()
	if err != nil {
		return nil, err
	}
	row := tx.QueryRow(ctx, `
		insert into app.shared_records (record_id, subject_id, match_id, summary)
		values ($1, $2, $3, $4)
		returning `+sharedRecordColumns, id, subjectID, matchID, summary)
	rec, err := scanSharedRecord(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return rec, nil
}

// ListSharedRecords 返回未删除的共同记录。
func (s *Store) ListSharedRecords(ctx context.Context, subjectID string) ([]SharedRecord, error) {
	rows, err := s.pool.Query(ctx, `
		select `+sharedRecordColumns+` from app.shared_records
		where subject_id = $1 and state = 'active'
		order by created_at desc`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]SharedRecord, 0)
	for rows.Next() {
		rec, err := scanSharedRecord(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *rec)
	}
	return out, rows.Err()
}

// DeleteSharedRecord 先立墓碑再标记删除；重复删除幂等。
func (s *Store) DeleteSharedRecord(ctx context.Context, subjectID, recordID string) (*SharedRecord, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var owner string
	err = tx.QueryRow(ctx, `
		select subject_id from app.shared_records where record_id = $1 for update`,
		recordID).Scan(&owner)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSubjectNotFound
	}
	if err != nil {
		return nil, err
	}
	if owner != subjectID {
		return nil, ErrSubjectNotFound
	}
	if _, err := tx.Exec(ctx, `
		insert into app.privacy_tombstones (object_type, object_id, reason)
		values ('shared_record', $1, 'user_deletion')
		on conflict (object_type, object_id) do nothing`, recordID); err != nil {
		return nil, err
	}
	row := tx.QueryRow(ctx, `
		update app.shared_records
		set state = 'deleted', deleted_at = coalesce(deleted_at, now())
		where record_id = $1 and subject_id = $2
		returning `+sharedRecordColumns, recordID, subjectID)
	rec, err := scanSharedRecord(row)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return rec, nil
}

func scanSharedRecord(row pgx.Row) (*SharedRecord, error) {
	var r SharedRecord
	if err := row.Scan(&r.ID, &r.MatchID, &r.Summary, &r.Purpose,
		&r.Visibility, &r.State, &r.CreatedAt); err != nil {
		return nil, err
	}
	return &r, nil
}

// IdemRecord 是一次已完成的幂等响应。
type IdemRecord struct {
	Status int
	Body   []byte
}

// GetIdem 查询幂等键；请求体不一致返回 ErrIdempotencyConflict。
func (s *Store) GetIdem(ctx context.Context, scope, key, hash string) (*IdemRecord, error) {
	var storedHash string
	var status *int
	var body []byte
	err := s.pool.QueryRow(ctx, `
		select request_hash, response_status, response_body
		from app.idempotency_keys
		where scope = $1 and idem_key = $2 and expires_at > now()`,
		scope, key).Scan(&storedHash, &status, &body)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if storedHash != hash {
		return nil, ErrIdempotencyConflict
	}
	if status == nil {
		return nil, nil
	}
	return &IdemRecord{Status: *status, Body: body}, nil
}

// PutIdem 记录一次成功的幂等响应；键已存在时不覆盖。
func (s *Store) PutIdem(ctx context.Context, scope, key, hash string, status int, body []byte) error {
	_, err := s.pool.Exec(ctx, `
		insert into app.idempotency_keys
		    (scope, idem_key, request_hash, response_status, response_body, expires_at)
		values ($1, $2, $3, $4, $5, now() + interval '24 hours')
		on conflict (scope, idem_key) do nothing`,
		scope, key, hash, status, string(body))
	return err
}
