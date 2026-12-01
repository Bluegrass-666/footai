package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/gateway/internal/relationship"
)

// objectState 描述某个对象类别在库内的情况。
//
// Exists 与 Usable 分开：从来没有过的对象不算"不能用的对象"，
// 只有"存在但已经暂停/删除/到期"才把能力从状态里拿掉。
type objectState struct {
	Exists bool
	Usable bool
}

// RelationshipState 派生当前状态。
//
// 每次读取都重新计算，不缓存、不落库：撤回许可后状态必须立刻下降，
// 而不是等某个异步任务把一张表改过来。
func (s *Store) RelationshipState(ctx context.Context, subjectID string) (relationship.Result, error) {
	cards, err := s.ListConsents(ctx, subjectID)
	if err != nil {
		return relationship.Result{}, err
	}
	states, err := s.objectStates(ctx, subjectID)
	if err != nil {
		return relationship.Result{}, err
	}
	in := make([]relationship.Card, 0, len(cards))
	for _, c := range cards {
		active := c.State == ConsentStateGranted
		// 有卡但对象已被暂停、删除或到期：这一项不再计入能力集。
		if os, ok := states[c.Scope]; ok && os.Exists && !os.Usable {
			active = false
		}
		in = append(in, relationship.Card{
			Type:      c.Type,
			Scope:     c.Scope,
			Active:    active,
			ExpiresAt: c.ExpiresAt,
		})
	}
	return relationship.Derive(in, time.Now()), nil
}

// GrantedScopes 返回当前生效（未撤回、未暂停、未到期）的许可范围集合。
//
// 召回与派生都只认这个集合：许可一撤，读取路径当场失效。
func (s *Store) GrantedScopes(ctx context.Context, subjectID string) (map[string]bool, error) {
	rows, err := s.pool.Query(ctx, `
		select object_id
		from app.authorization_grants
		where subject_id = $1
		  and action in ('`+ConsentActionExpression+`', '`+ConsentActionMatch+`')
		  and purpose_version is not null
		  and revoked_at is null
		  and state = '`+ConsentStateGranted+`'
		  and (expires_at is null or expires_at > now())`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make(map[string]bool, 8)
	for rows.Next() {
		var scope string
		if err := rows.Scan(&scope); err != nil {
			return nil, err
		}
		out[scope] = true
	}
	return out, rows.Err()
}

// objectStates 统计每个对象类别的"是否存在"与"是否可用"。
func (s *Store) objectStates(ctx context.Context, subjectID string) (map[string]objectState, error) {
	rows, err := s.pool.Query(ctx, `
		select kind,
		       true as exists,
		       bool_or(
		           state = 'active'
		           and (expires_at is null or expires_at > now())
		           and not exists(select 1 from app.privacy_tombstones t
		                          where t.object_type = 'preference'
		                            and t.object_id = p.preference_id)
		       ) as usable
		from app.preferences p
		where subject_id = $1
		group by kind`, subjectID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make(map[string]objectState, 8)
	for rows.Next() {
		var kind string
		var exists, usable bool
		if err := rows.Scan(&kind, &exists, &usable); err != nil {
			return nil, err
		}
		out[kind] = objectState{Exists: exists, Usable: usable}
	}
	return out, rows.Err()
}

// ConsentStateFor 返回某个范围最新一张卡的状态。
//
// 没有卡时 exists=false——那不是"默认允许"，而是"没有许可"。
func (s *Store) ConsentStateFor(ctx context.Context, subjectID, scope string) (string, bool, error) {
	row := s.pool.QueryRow(ctx, `
		select `+consentColumns+`
		from app.authorization_grants
		where subject_id = $1
		  and action in ('`+ConsentActionExpression+`', '`+ConsentActionMatch+`')
		  and object_id = $2
		  and purpose_version is not null
		order by granted_at desc, purpose_version desc
		limit 1`, subjectID, scope)
	card, err := scanConsent(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return card.State, true, nil
}
