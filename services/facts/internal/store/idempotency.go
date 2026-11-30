package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// IdempotencyRecord 是一次操作键的首次结果。
type IdempotencyRecord struct {
	OperationKey string
	Scope        string
	OperatorID   string
	Digest       string
	Status       int
	Body         []byte
	CreatedAt    time.Time
}

// LookupIdempotency 返回 7 天窗口内的首次结果；没有则返回 (nil, nil)。
func (s *Store) LookupIdempotency(ctx context.Context, key string) (*IdempotencyRecord, error) {
	var rec IdempotencyRecord
	err := s.pool.QueryRow(ctx, `
		select operation_key, scope, operator_id, request_digest, status_code,
		       response_body::text, created_at
		from app.operator_idempotency
		where operation_key = $1 and created_at > now() - interval '7 days'`, key).
		Scan(&rec.OperationKey, &rec.Scope, &rec.OperatorID, &rec.Digest,
			&rec.Status, &rec.Body, &rec.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &rec, nil
}

// SaveIdempotency 记录首次结果；同键已存在时不覆盖。
func (s *Store) SaveIdempotency(ctx context.Context, rec IdempotencyRecord) error {
	_, err := s.pool.Exec(ctx, `
		insert into app.operator_idempotency
		    (operation_key, scope, operator_id, request_digest, status_code, response_body)
		values ($1,$2,$3,$4,$5,$6)
		on conflict (operation_key) do nothing`,
		rec.OperationKey, rec.Scope, rec.OperatorID, rec.Digest, rec.Status, string(rec.Body))
	return err
}
