package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// Observation 是用户在本场说出的一条内容。
type Observation struct {
	ID            string    `json:"observation_id"`
	SessionID     string    `json:"session_id"`
	MatchID       string    `json:"match_id"`
	Content       string    `json:"content"`
	HandlingState string    `json:"handling_state"`
	CreatedAt     time.Time `json:"created_at"`
	ExpiresAt     time.Time `json:"expires_at"`
}

const observationColumns = `observation_id, session_id, match_id, content, handling_state,
	created_at, expires_at`

// CreateObservation 只在本场 active/paused 时接受输入。
// 观察不写公共事实、不关联主体、不跨场保存。
func (s *Store) CreateObservation(ctx context.Context, sessionID, content string) (*Observation, error) {
	var state, matchID string
	var expiresAt time.Time
	err := s.pool.QueryRow(ctx, `
		select state, match_id, expires_at from app.watch_sessions where session_id = $1`,
		sessionID).Scan(&state, &matchID, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, s.pool, sessionID)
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
	if state != "active" && state != "paused" {
		return nil, ErrSessionEnded
	}

	id, err := newID()
	if err != nil {
		return nil, err
	}
	row := s.pool.QueryRow(ctx, `
		insert into app.user_observations
		    (observation_id, session_id, match_id, content, expires_at)
		values ($1, $2, $3, $4, $5)
		returning `+observationColumns, id, sessionID, matchID, content, expiresAt)
	return scanObservation(row)
}

// ListObservations 返回同一会话内的观察；已结束时仍可由本人回看，已删除则拒绝。
func (s *Store) ListObservations(ctx context.Context, sessionID string) ([]Observation, error) {
	var state string
	err := s.pool.QueryRow(ctx,
		`select state from app.watch_sessions where session_id = $1`, sessionID).Scan(&state)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, s.diagnoseMissing(ctx, s.pool, sessionID)
	}
	if err != nil {
		return nil, err
	}
	if state == "deleted" {
		return nil, ErrSessionDeleted
	}

	rows, err := s.pool.Query(ctx, `
		select `+observationColumns+` from app.user_observations
		where session_id = $1 and expires_at > now()
		order by created_at desc`, sessionID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]Observation, 0)
	for rows.Next() {
		o, err := scanObservation(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *o)
	}
	return out, rows.Err()
}

func scanObservation(row pgx.Row) (*Observation, error) {
	var o Observation
	if err := row.Scan(&o.ID, &o.SessionID, &o.MatchID, &o.Content,
		&o.HandlingState, &o.CreatedAt, &o.ExpiresAt); err != nil {
		return nil, err
	}
	return &o, nil
}
