// 票据消费：一次性读取并删除。
package conn

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/redis/go-redis/v9"
)

// ErrTicketInvalid 表示票据不存在、已使用或已过期。
var ErrTicketInvalid = errors.New("ticket invalid")

// TicketRecord 是 gateway 写入 Redis 的最小内容。
type TicketRecord struct {
	WatchSessionID string    `json:"watch_session_id"`
	Topics         []string  `json:"topics"`
	ExpiresAt      time.Time `json:"expires_at"`
}

// TicketStore 用 GETDEL 保证单次使用。
type TicketStore struct {
	rdb *redis.Client
}

// NewTicketStore 包装一个有连接的 Redis 客户端。
func NewTicketStore(rdb *redis.Client) *TicketStore { return &TicketStore{rdb: rdb} }

// Consume 取走票据；不存在或内容不合法一律视为无效。
func (s *TicketStore) Consume(ctx context.Context, ticket string) (*TicketRecord, error) {
	raw, err := s.rdb.GetDel(ctx, "rt:ticket:"+ticket).Result()
	if errors.Is(err, redis.Nil) {
		return nil, ErrTicketInvalid
	}
	if err != nil {
		return nil, err
	}
	var rec TicketRecord
	if err := json.Unmarshal([]byte(raw), &rec); err != nil {
		return nil, ErrTicketInvalid
	}
	if rec.WatchSessionID == "" || len(rec.Topics) == 0 {
		return nil, ErrTicketInvalid
	}
	if time.Now().UTC().After(rec.ExpiresAt) {
		return nil, ErrTicketInvalid
	}
	return &rec, nil
}
