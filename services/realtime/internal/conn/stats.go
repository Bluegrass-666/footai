// 最小观测：只累计元数据，不记录正文、主题名单或用户资料。
package conn

import (
	"sync/atomic"
	"time"
)

// NewStats 创建一组空计数器。
func NewStats() *Stats { return &Stats{} }

// Stats 是进程内计数器，随服务重启清零。
type Stats struct {
	Connections    atomic.Int64
	Active         atomic.Int64
	Rejected       atomic.Int64
	TopicsAllowed  atomic.Int64
	TopicsDenied   atomic.Int64
	ResumeOK       atomic.Int64
	ResumeGap      atomic.Int64
	SessionsClosed atomic.Int64
	RateLimited    atomic.Int64
	VersionRegress atomic.Int64
}

// Snapshot 返回健康摘要字段。
func (s *Stats) Snapshot() map[string]any {
	return map[string]any{
		"connections_total":        s.Connections.Load(),
		"connections_active":       s.Active.Load(),
		"connections_rejected":     s.Rejected.Load(),
		"topics_allowed":           s.TopicsAllowed.Load(),
		"topics_denied":            s.TopicsDenied.Load(),
		"resume_ok":                s.ResumeOK.Load(),
		"resume_snapshot_required": s.ResumeGap.Load(),
		"sessions_closed":          s.SessionsClosed.Load(),
		"rate_limited":             s.RateLimited.Load(),
		"version_regressions":      s.VersionRegress.Load(),
		"generated_at":             time.Now().UTC().Format(time.RFC3339),
	}
}
