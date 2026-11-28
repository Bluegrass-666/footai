package stage

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// View 是读取结果。
type View struct {
	SessionID          string  `json:"session_id"`
	Visibility         string  `json:"visibility"`
	State              string  `json:"state"`
	Version            int     `json:"version"`
	DerivedFromSession string  `json:"derived_from_session"`
	DegradedReason     *string `json:"degraded_reason"`
	LastAction         *string `json:"last_action"`
	Degradation        string  `json:"degradation"`
}

// Store 是舞台配置的持久层。
type Store struct {
	pool *pgxpool.Pool
}

// Open 建立连接池。
func Open(ctx context.Context, dsn string) (*Store, error) {
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		return nil, err
	}
	return &Store{pool: pool}, nil
}

// Close 释放连接池。
func (s *Store) Close() { s.pool.Close() }

// Ping 检查数据库可达性。
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

// sessionRow 是派生状态所需的会话字段。
type sessionRow struct {
	ControlVersion    int
	SpoilerMode       string
	State             string
	MatchID           string
	DisplayMode       string
	VisibilityProfile string
	Quiet             bool
	TextOnly          bool
	LowMotion         bool
}

// sessionContext 读取派生所需的会话条件；会话不存在返回 pgx.ErrNoRows。
func (s *Store) sessionContext(ctx context.Context, sessionID string) (sessionRow, error) {
	var row sessionRow
	err := s.pool.QueryRow(ctx, `
		select state, match_id, display_mode, visibility_profile, quiet, text_only, low_motion, control_version, spoiler_mode
		from app.watch_sessions where session_id = $1`, sessionID).
		Scan(&row.State, &row.MatchID, &row.DisplayMode, &row.VisibilityProfile,
			&row.Quiet, &row.TextOnly, &row.LowMotion, &row.ControlVersion, &row.SpoilerMode)
	return row, err
}

// Get 读取当前舞台视图。
//
// 没有行时按默认 static 返回（首次进入即默认最保守的可见形式）。
func (s *Store) Get(ctx context.Context, sessionID string) (*View, Control, string, error) {
	row, err := s.sessionContext(ctx, sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, Control{}, "", pgx.ErrNoRows
	}
	if err != nil {
		return nil, Control{}, "", err
	}

	stored := Static
	var version int
	var reason *string
	err = s.pool.QueryRow(ctx, `
		select visibility, version, degraded_reason
		from app.stage_config where session_id = $1`, sessionID).
		Scan(&stored, &version, &reason)
	if errors.Is(err, pgx.ErrNoRows) {
		version = 0
	} else if err != nil {
		return nil, Control{}, "", err
	}

	vis, from := Derive(stored, row.State, row.DisplayMode, row.VisibilityProfile)
	v := &View{
		SessionID:          sessionID,
		Visibility:         string(vis),
		Version:            version,
		DerivedFromSession: from,
		DegradedReason:     reason,
	}
	ctrl := Control{
		ControlVersion: row.ControlVersion,
		SpoilerStrict:  row.SpoilerMode == "strict",
		Ended:          row.State == "ended" || row.State == "expired" || row.State == "deleted",
		Quiet:          row.Quiet,
		TextOnly:       row.TextOnly,
		LowMotion:      row.LowMotion,
		Visibility:     vis,
	}
	switch from {
	case FromDeleted:
		r := ReasonSessionDeleted
		v.DegradedReason = &r
	case FromEnded:
		r := ReasonSessionEnded
		v.DegradedReason = &r
	case FromSharedDisplay:
		r := ReasonSharedDisplay
		v.DegradedReason = &r
	}
	return v, ctrl, row.MatchID, nil
}

// Set 写入用户选择并推进版本。
//
// expectedVersion > 0 时校验版本；会话已结束或删除时拒绝写入。
func (s *Store) Set(ctx context.Context, sessionID string, want Visibility, expectedVersion int) (*View, error) {
	if !Selectable(want) {
		return nil, ErrInvalidVisibility
	}
	row, err := s.sessionContext(ctx, sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, pgx.ErrNoRows
	}
	if err != nil {
		return nil, err
	}
	if row.State == "deleted" || row.State == "ended" || row.State == "expired" {
		return nil, ErrStageClosed
	}
	if row.DisplayMode == "shared" || row.VisibilityProfile == "shared" {
		return nil, ErrStageClosed
	}

	var current int
	err = s.pool.QueryRow(ctx, `
		select version from app.stage_config where session_id = $1`, sessionID).Scan(&current)
	if errors.Is(err, pgx.ErrNoRows) {
		current = 0
	} else if err != nil {
		return nil, err
	}
	if expectedVersion > 0 && expectedVersion != current {
		return nil, ErrVersionConflict
	}

	var version int
	if err := s.pool.QueryRow(ctx, `
		insert into app.stage_config (session_id, visibility, version)
		values ($1, $2, 1)
		on conflict (session_id) do update
		    set visibility = excluded.visibility,
		        version = app.stage_config.version + 1,
		        updated_at = now()
		returning version`, sessionID, string(want)).Scan(&version); err != nil {
		return nil, err
	}
	return &View{
		SessionID:          sessionID,
		Visibility:         string(want),
		Version:            version,
		DerivedFromSession: FromSelf,
	}, nil
}
