package store

import (
	"context"
	"errors"
)

// ErrSourceRestricted 表示来源健康不允许继续写入。
var ErrSourceRestricted = errors.New("source health does not allow schedule writes")

// RecordSourceFailure 记录一次刷新失败，并按阈值推进健康状态。
// 首轮阈值：连续 3 次失败进入 restricted。
func (s *Store) RecordSourceFailure(ctx context.Context, sourceID string) (state string, failures int, err error) {
	err = s.pool.QueryRow(ctx, `
		update app.source_health
		set consecutive_failures = consecutive_failures + 1,
		    reachability = 'fail',
		    timeliness = 'stale',
		    updated_at = now()
		where source_id = $1
		returning consecutive_failures`, sourceID).Scan(&failures)
	if err != nil {
		return "", 0, err
	}
	state = "observing"
	if failures >= 3 {
		state = "restricted"
	}
	_, err = s.pool.Exec(ctx, `
		update app.source_health set state = $2, updated_at = now()
		where source_id = $1`, sourceID, state)
	return state, failures, err
}

// SetSourceStopped 把来源标记为许可过期并停止消费。
func (s *Store) SetSourceStopped(ctx context.Context, sourceID, reason string) error {
	tag, err := s.pool.Exec(ctx, `
		update app.source_health
		set state = 'stopped', license_state = $2, updated_at = now()
		where source_id = $1`, sourceID, reason)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrSourceNotFound
	}
	return nil
}
