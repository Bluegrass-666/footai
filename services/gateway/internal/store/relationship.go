package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/gateway/internal/relationship"
)

// RelationshipState 派生当前状态。
//
// 每次读取都重新计算，不缓存、不落库：撤回许可后状态必须立刻下降，
// 而不是等某个异步任务把一张表改过来。
func (s *Store) RelationshipState(ctx context.Context, subjectID string) (relationship.Result, error) {
	cards, err := s.ListConsents(ctx, subjectID)
	if err != nil {
		return relationship.Result{}, err
	}
	in := make([]relationship.Card, 0, len(cards))
	for _, c := range cards {
		in = append(in, relationship.Card{
			Type:      c.Type,
			Scope:     c.Scope,
			Active:    c.State == ConsentStateGranted,
			ExpiresAt: c.ExpiresAt,
		})
	}
	return relationship.Derive(in, time.Now()), nil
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
