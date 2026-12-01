package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/gateway/internal/recall"
)

// RecallObject 是召回候选在库内的事实。
type RecallObject struct {
	ObjectID  string
	Kind      string
	Value     json.RawMessage
	Purpose   string
	Active    bool
	ExpiresAt *time.Time
	Version   int
	// Tombstoned 表示该对象已有撤回屏障：即使 state 还没改，也不得被提起。
	Tombstoned bool
}

// RecallObjects 返回本人可参与召回的候选（偏好与共同记录）。
//
// 已暂停与已删除的对象也一并返回，由上层按资格过滤——这样才能区分
// "从来没有过"与"被用户关掉了"，前者沉默、后者要给关闭入口。
func (s *Store) RecallObjects(ctx context.Context, subjectID string) ([]RecallObject, error) {
	out := make([]RecallObject, 0)

	rows, err := s.pool.Query(ctx, `
		select p.preference_id, p.kind, p.value, p.purpose, p.state, p.version, p.expires_at,
		       exists(select 1 from app.privacy_tombstones t
		              where t.object_type = 'preference' and t.object_id = p.preference_id)
		from app.preferences p
		where p.subject_id = $1`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var o RecallObject
		var state string
		var raw []byte
		if err := rows.Scan(&o.ObjectID, &o.Kind, &raw, &o.Purpose, &state, &o.Version,
			&o.ExpiresAt, &o.Tombstoned); err != nil {
			return nil, err
		}
		o.Value = json.RawMessage(raw)
		o.Active = state == "active"
		out = append(out, o)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	recs, err := s.pool.Query(ctx, `
		select r.record_id, r.summary, r.purpose, r.state,
		       exists(select 1 from app.privacy_tombstones t
		              where t.object_type = 'shared_record' and t.object_id = r.record_id)
		from app.shared_records r
		where r.subject_id = $1`, subjectID)
	if err != nil {
		return nil, err
	}
	defer recs.Close()
	for recs.Next() {
		var o RecallObject
		var summary, state string
		if err := recs.Scan(&o.ObjectID, &summary, &o.Purpose, &state, &o.Tombstoned); err != nil {
			return nil, err
		}
		// 共同记录只给摘要，不给其它会话内容。
		o.Kind = recall.KindSharedRecord
		o.Value = json.RawMessage(mustJSON(summary))
		o.Active = state == "active"
		o.Version = 1
		out = append(out, o)
	}
	return out, recs.Err()
}

// RecallBarrierCount 统计本人对象上的撤回屏障数量，参与召回版本。
func (s *Store) RecallBarrierCount(ctx context.Context, subjectID string) (int, error) {
	var n int
	err := s.pool.QueryRow(ctx, `
		select count(*) from app.privacy_tombstones t
		where (t.object_type = 'preference'
		       and exists(select 1 from app.preferences p
		                  where p.preference_id = t.object_id and p.subject_id = $1))
		   or (t.object_type = 'shared_record'
		       and exists(select 1 from app.shared_records r
		                  where r.record_id = t.object_id and r.subject_id = $1))`, subjectID).Scan(&n)
	return n, err
}

// DeletionInProgress 判断本会话是否有未完成的删除请求。
//
// 删除期间整体关闭召回：其余对象也不能用。
func (s *Store) DeletionInProgress(ctx context.Context, sessionID string) (bool, error) {
	var ok bool
	err := s.pool.QueryRow(ctx, `
		select exists(
			select 1 from app.privacy_requests
			where session_id = $1 and state <> 'completed'
		)`, sessionID).Scan(&ok)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return ok, err
}

// RecallVersion 把对象版本、撤回屏障与许可状态合成一个稳定的字符串。
//
// 不能只取最大版本：暂停一个非最大版本的对象不会改变最大值，已生成的
// 回复就会继续引用它。版本求和对任意对象的变化都敏感；许可签名覆盖
// "对象没动但资格变了"（撤回、到期）的情况。
func RecallVersion(objects []RecallObject, barriers int, consentSignature string) string {
	maxVersion, sum := 0, 0
	for _, o := range objects {
		sum += o.Version
		if o.Version > maxVersion {
			maxVersion = o.Version
		}
	}
	if consentSignature == "" {
		consentSignature = "-"
	}
	return fmt.Sprintf("%d.%d.%d.%s", maxVersion, sum, barriers, consentSignature)
}

func mustJSON(s string) []byte {
	b, err := json.Marshal(s)
	if err != nil {
		return []byte(`""`)
	}
	return b
}
