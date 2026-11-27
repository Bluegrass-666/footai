// Package store 是 voice 服务的持久层。
//
// 顺序不可颠倒（施工设计 §7.3、§7.5）：
//  1. 创建回合前先确认本场会话活着，且 state = active；
//  2. 分段先校验顺序再入库，跳号不拼成完整回合；
//  3. 取消立即生效，之后同回合的帧一律拒绝；
//  4. 不存音频字节，不存转写文本。
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"example.com/football-companion/services/voice/internal/segment"
	"example.com/football-companion/services/voice/internal/turn"
)

// 访问层错误。
var (
	ErrSessionNotFound  = errors.New("session not found")
	ErrSessionNotActive = errors.New("session not active")
	ErrTurnNotFound     = errors.New("turn not found")
	ErrTurnNotActive    = errors.New("turn not active")
	ErrTurnCancelled    = errors.New("turn cancelled")
	ErrTurnExpired      = errors.New("turn expired")
	ErrOutOfOrder       = errors.New("segment out of order")
	ErrTooManyFrames    = errors.New("too many frames")
	ErrNotFinal         = errors.New("transcript not final")
)

const turnColumns = `turn_id, session_id, state, capture_state, last_sequence,
	created_at, expires_at, sealed_at, cancelled_at, adopted_at, vocabulary_version`

// Turn 是对外可见的回合状态，不含音频与文本。
type Turn struct {
	TurnID       string     `json:"turn_id"`
	SessionID    string     `json:"session_id"`
	State        string     `json:"state"`
	CaptureState string     `json:"capture_state"`
	LastSequence int        `json:"last_sequence"`
	CreatedAt    time.Time  `json:"created_at"`
	ExpiresAt    time.Time  `json:"expires_at"`
	SealedAt     *time.Time `json:"sealed_at,omitempty"`
	CancelledAt  *time.Time `json:"cancelled_at,omitempty"`
	// AdoptedAt 是用户采用终稿的时刻。采用只记时间，不保存文字。
	AdoptedAt *time.Time `json:"adopted_at,omitempty"`
	// VocabularyVersion 是本回合使用的术语表版本，便于复测对比。
	VocabularyVersion *string `json:"vocabulary_version,omitempty"`
}

// Store 持有连接池。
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

func scanTurn(row pgx.Row) (*Turn, error) {
	var t Turn
	err := row.Scan(&t.TurnID, &t.SessionID, &t.State, &t.CaptureState, &t.LastSequence,
		&t.CreatedAt, &t.ExpiresAt, &t.SealedAt, &t.CancelledAt, &t.AdoptedAt, &t.VocabularyVersion)
	if err != nil {
		return nil, err
	}
	return &t, nil
}

// Create 创建回合。同一会话同一 operation_id 重复创建返回同一回合。
func (s *Store) Create(ctx context.Context, sessionID, operationID, asrMode, formatVersion, contractVersion, vocabularyVersion string, ttl time.Duration) (*Turn, error) {
	if sessionID == "" || operationID == "" {
		return nil, errors.New("session_id 与 operation_id 必填")
	}

	var sessionState string
	err := s.pool.QueryRow(ctx, `SELECT state FROM app.watch_sessions WHERE session_id = $1`, sessionID).Scan(&sessionState)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSessionNotFound
	}
	if err != nil {
		return nil, err
	}
	if sessionState != "active" {
		return nil, ErrSessionNotActive
	}

	turnID, err := newTurnID()
	if err != nil {
		return nil, err
	}

	row := s.pool.QueryRow(ctx, `
		INSERT INTO app.voice_turns
			(turn_id, session_id, state, capture_state, format_version, contract_version,
			 asr_mode, operation_id, vocabulary_version, expires_at)
		VALUES ($1, $2, 'created', 'requesting', $3, $4, $5, $6, NULLIF($7, ''), now() + make_interval(secs => $8))
		ON CONFLICT (session_id, operation_id) DO UPDATE SET session_id = EXCLUDED.session_id
		RETURNING `+turnColumns,
		turnID, sessionID, formatVersion, contractVersion, asrMode, operationID, vocabularyVersion, ttl.Seconds())
	return scanTurn(row)
}

// Start 把回合置为可接收。重复 start 返回当前状态。
func (s *Store) Start(ctx context.Context, turnID, operationID string) (*Turn, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state string
	var expiresAt time.Time
	err = tx.QueryRow(ctx, `SELECT state, expires_at FROM app.voice_turns WHERE turn_id = $1 FOR UPDATE`, turnID).
		Scan(&state, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}

	switch state {
	case turn.StateCancelled:
		return nil, ErrTurnCancelled
	case turn.StateExpired:
		return nil, ErrTurnExpired
	case turn.StateCreated:
		if time.Now().After(expiresAt) {
			if _, err := tx.Exec(ctx, `UPDATE app.voice_turns SET state = 'expired' WHERE turn_id = $1`, turnID); err != nil {
				return nil, err
			}
			if err := tx.Commit(ctx); err != nil {
				return nil, err
			}
			return nil, ErrTurnExpired
		}
		if _, err := tx.Exec(ctx, `
			UPDATE app.voice_turns
			SET state = 'active', capture_state = 'capturing', started_at = now(), start_operation_id = $2
			WHERE turn_id = $1`, turnID, operationID); err != nil {
			return nil, err
		}
	case turn.StateActive:
		// 幂等：重复 start 不改变已有时间戳。
	default:
		return nil, ErrTurnNotActive
	}

	t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
	if err != nil {
		return nil, err
	}
	return t, tx.Commit(ctx)
}

// AddSegment 入库一段音频。重复 segment_id 视为幂等，不重复写入。
func (s *Store) AddSegment(ctx context.Context, turnID string, env segment.Envelope) (*Turn, error) {
	contract := segment.Default()

	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state string
	var sessionID string
	var lastSequence int
	var expiresAt time.Time
	err = tx.QueryRow(ctx, `SELECT state, session_id, last_sequence, expires_at FROM app.voice_turns WHERE turn_id = $1 FOR UPDATE`, turnID).
		Scan(&state, &sessionID, &lastSequence, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}

	switch state {
	case turn.StateCancelled:
		return nil, ErrTurnCancelled
	case turn.StateExpired:
		return nil, ErrTurnExpired
	case turn.StateActive:
	default:
		return nil, ErrTurnNotActive
	}

	// 本场已结束时，迟到帧不进入任何后续路径：回合直接作废并清理。
	var sessionState string
	if err := tx.QueryRow(ctx, `SELECT state FROM app.watch_sessions WHERE session_id = $1`, sessionID).Scan(&sessionState); err != nil {
		return nil, err
	}
	if sessionState != "active" {
		if _, err := tx.Exec(ctx, `
			UPDATE app.voice_turns
			SET state = 'cancelled', cancelled_at = now()
			WHERE turn_id = $1 AND state = 'active'`, turnID); err != nil {
			return nil, err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM app.voice_segments WHERE turn_id = $1`, turnID); err != nil {
			return nil, err
		}
		if err := tx.Commit(ctx); err != nil {
			return nil, err
		}
		return nil, ErrTurnCancelled
	}

	if time.Now().After(expiresAt) {
		if _, err := tx.Exec(ctx, `UPDATE app.voice_turns SET state = 'expired' WHERE turn_id = $1`, turnID); err != nil {
			return nil, err
		}
		if err := tx.Commit(ctx); err != nil {
			return nil, err
		}
		return nil, ErrTurnExpired
	}

	// 同序号或更早：只有完全是同一段才算幂等，否则是缺失或乱序。
	if env.Sequence <= lastSequence {
		var exists bool
		if err := tx.QueryRow(ctx,
			`SELECT EXISTS (SELECT 1 FROM app.voice_segments WHERE turn_id = $1 AND segment_id = $2)`,
			turnID, env.SegmentID).Scan(&exists); err != nil {
			return nil, err
		}
		t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
		if err != nil {
			return nil, err
		}
		if !exists {
			return nil, ErrOutOfOrder
		}
		return t, tx.Commit(ctx)
	}

	if err := env.Validate(contract, lastSequence); err != nil {
		if errors.Is(err, segment.ErrOutOfOrder) {
			return nil, ErrOutOfOrder
		}
		if errors.Is(err, segment.ErrTooManyFrames) {
			return nil, ErrTooManyFrames
		}
		return nil, err
	}

	ct, err := tx.Exec(ctx, `
		INSERT INTO app.voice_segments
			(turn_id, segment_id, sequence, audio_offset_ms, duration_ms, format_version, capture_state)
		VALUES ($1, $2, $3, $4, $5, $6, $7)
		ON CONFLICT DO NOTHING`,
		turnID, env.SegmentID, env.Sequence, env.AudioOffsetMs, env.DurationMs, env.FormatVersion, env.CaptureState)
	if err != nil {
		return nil, err
	}
	if ct.RowsAffected() == 0 {
		// 并发重复段：返回当前状态，不重复推进序号。
		t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
		if err != nil {
			return nil, err
		}
		return t, tx.Commit(ctx)
	}

	if _, err := tx.Exec(ctx, `UPDATE app.voice_turns SET last_sequence = $2 WHERE turn_id = $1`, turnID, env.Sequence); err != nil {
		return nil, err
	}

	t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
	if err != nil {
		return nil, err
	}
	return t, tx.Commit(ctx)
}

// Seal 封口。重复封口返回同一结论，不重新识别。
func (s *Store) Seal(ctx context.Context, turnID, operationID string, lastSequence int) (*Turn, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state string
	var sessionID string
	err = tx.QueryRow(ctx, `SELECT state, session_id FROM app.voice_turns WHERE turn_id = $1 FOR UPDATE`, turnID).
		Scan(&state, &sessionID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}

	if state == turn.StateActive {
		var sessionState string
		if err := tx.QueryRow(ctx, `SELECT state FROM app.watch_sessions WHERE session_id = $1`, sessionID).Scan(&sessionState); err != nil {
			return nil, err
		}
		if sessionState != "active" {
			if _, err := tx.Exec(ctx, `
				UPDATE app.voice_turns SET state = 'cancelled', cancelled_at = now() WHERE turn_id = $1`, turnID); err != nil {
				return nil, err
			}
			if _, err := tx.Exec(ctx, `DELETE FROM app.voice_segments WHERE turn_id = $1`, turnID); err != nil {
				return nil, err
			}
			if err := tx.Commit(ctx); err != nil {
				return nil, err
			}
			return nil, ErrTurnCancelled
		}
	}

	switch state {
	case turn.StateCancelled:
		return nil, ErrTurnCancelled
	case turn.StateExpired:
		return nil, ErrTurnExpired
	case turn.StateSealing, turn.StateReview, turn.StateUncertain, turn.StateFailed:
		// 幂等：已封口或已出结果。
	case turn.StateActive:
		if _, err := tx.Exec(ctx, `
			UPDATE app.voice_turns
			SET state = 'sealing', capture_state = 'sealing', sealed_at = now(),
			    seal_operation_id = $2, last_sequence = GREATEST(last_sequence, $3)
			WHERE turn_id = $1`, turnID, operationID, lastSequence); err != nil {
			return nil, err
		}
	default:
		return nil, ErrTurnNotActive
	}

	t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
	if err != nil {
		return nil, err
	}
	return t, tx.Commit(ctx)
}

// Complete 写入识别结果。用户在此期间取消时，取消优先，返回 ErrTurnCancelled。
func (s *Store) Complete(ctx context.Context, turnID, state, captureState string) (*Turn, error) {
	t, err := scanTurn(s.pool.QueryRow(ctx, `
		UPDATE app.voice_turns
		SET state = $2, capture_state = $3
		WHERE turn_id = $1 AND state = 'sealing'
		RETURNING `+turnColumns, turnID, state, captureState))
	if err == nil {
		return t, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}

	// 没有更新到，说明回合已被取消或过期：以当前状态为准。
	cur, err := s.Get(ctx, turnID)
	if err != nil {
		return nil, err
	}
	if cur.State == turn.StateCancelled {
		return cur, ErrTurnCancelled
	}
	return cur, nil
}

// Cancel 取消回合并立即清理分段。重复取消返回同一结论。
func (s *Store) Cancel(ctx context.Context, turnID, operationID string) (*Turn, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var state string
	err = tx.QueryRow(ctx, `SELECT state FROM app.voice_turns WHERE turn_id = $1 FOR UPDATE`, turnID).Scan(&state)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}

	if state != turn.StateCancelled {
		if _, err := tx.Exec(ctx, `
			UPDATE app.voice_turns
			SET state = 'cancelled', cancelled_at = now(), cancel_operation_id = $2
			WHERE turn_id = $1`, turnID, operationID); err != nil {
			return nil, err
		}
		if _, err := tx.Exec(ctx, `DELETE FROM app.voice_segments WHERE turn_id = $1`, turnID); err != nil {
			return nil, err
		}
	}

	t, err := scanTurn(tx.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
	if err != nil {
		return nil, err
	}
	return t, tx.Commit(ctx)
}

// MatchTeams 取本场对阵的两支球队名，用于生成本场术语表。
func (s *Store) MatchTeams(ctx context.Context, sessionID string) ([]string, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT m.home_team, m.away_team
		FROM app.watch_sessions s
		JOIN app.matches m ON m.match_id = s.match_id
		WHERE s.session_id = $1`, sessionID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var teams []string
	for rows.Next() {
		var home, away string
		if err := rows.Scan(&home, &away); err != nil {
			return nil, err
		}
		teams = append(teams, home, away)
	}
	return teams, rows.Err()
}

// Adopt 记录用户采用终稿的时刻。只有 review 状态可以采用；重复采用幂等。
// 本轮不把文字提交给任何问答入口，问答入口属 50 号。
func (s *Store) Adopt(ctx context.Context, turnID string) (*Turn, error) {
	t, err := scanTurn(s.pool.QueryRow(ctx, `
		UPDATE app.voice_turns
		SET adopted_at = now()
		WHERE turn_id = $1 AND state = 'review' AND adopted_at IS NULL
		RETURNING `+turnColumns, turnID))
	if err == nil {
		return t, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return nil, err
	}

	cur, err := s.Get(ctx, turnID)
	if err != nil {
		return nil, err
	}
	switch cur.State {
	case turn.StateCancelled:
		return cur, ErrTurnCancelled
	case turn.StateReview:
		return cur, nil // 已经采用过
	}
	return cur, ErrNotFinal
}

// Get 读取回合当前状态。
func (s *Store) Get(ctx context.Context, turnID string) (*Turn, error) {
	t, err := scanTurn(s.pool.QueryRow(ctx, `SELECT `+turnColumns+` FROM app.voice_turns WHERE turn_id = $1`, turnID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrTurnNotFound
	}
	if err != nil {
		return nil, err
	}
	return t, nil
}

// Cleanup 清理分段与过期回合，返回删除行数。由后台任务周期调用。
func (s *Store) Cleanup(ctx context.Context, segmentGrace, turnTTL time.Duration) (int64, int64, error) {
	segTag, err := s.pool.Exec(ctx, `
		DELETE FROM app.voice_segments s
		USING app.voice_turns t
		WHERE s.turn_id = t.turn_id
		  AND t.state IN ('review', 'uncertain', 'cancelled', 'failed', 'expired')
		  AND COALESCE(t.sealed_at, t.cancelled_at, t.created_at) < now() - make_interval(secs => $1)`,
		segmentGrace.Seconds())
	if err != nil {
		return 0, 0, fmt.Errorf("清理分段: %w", err)
	}

	turnTag, err := s.pool.Exec(ctx, `
		DELETE FROM app.voice_turns
		WHERE created_at < now() - make_interval(secs => $1)`, turnTTL.Seconds())
	if err != nil {
		return segTag.RowsAffected(), 0, fmt.Errorf("清理回合: %w", err)
	}
	return segTag.RowsAffected(), turnTag.RowsAffected(), nil
}

func newTurnID() (string, error) {
	buf := make([]byte, 12)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return "vt_" + hex.EncodeToString(buf), nil
}
