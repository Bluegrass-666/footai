package store

import (
	"context"
	"time"
)

// 风险事件类别。
const (
	RiskKindGuardrail        = "guardrail"
	RiskKindBoundaryFeedback = "boundary_feedback"
	RiskKindHumanEscalation  = "human_escalation"
	RiskKindDeletionAnomaly  = "deletion_anomaly"
	RiskKindUserFeedback     = "user_feedback"
)

// 风险级别。
const (
	RiskG0 = "G0"
	RiskG1 = "G1"
	RiskG2 = "G2"
	RiskG3 = "G3"
	RiskG4 = "G4"
)

// 受影响范围。只记枚举，不记具体会话标识。
const (
	RiskScopeSession    = "session"
	RiskScopeDeployment = "deployment"
)

// 处置记录保留期（R4 受限责任）。到期清理，不转为角色素材。
const RiskEventRetention = 180 * 24 * time.Hour

// CreateRiskEvent 写入一条隔离的处置记录。
//
// 只写枚举、规则版本、范围与结果码：没有对话原文、没有用户标识，
// 因此它既不在记忆表里，也无法被召回路径读到。
func (s *Store) CreateRiskEvent(ctx context.Context, kind, level, scope, ruleVersion, resultCode string) (string, error) {
	id, err := newID()
	if err != nil {
		return "", err
	}
	if _, err := s.pool.Exec(ctx, `
		insert into app.risk_events
		    (event_id, kind, level, rule_version, scope, result_code, expires_at)
		values ($1, $2, $3, $4, $5, $6, now() + $7::interval)`,
		id, kind, level, ruleVersion, scope, resultCode, "180 days"); err != nil {
		return "", err
	}
	return id, nil
}

// CountRiskEvents 返回某类记录的条数，仅用于验收断言。
func (s *Store) CountRiskEvents(ctx context.Context) (int, error) {
	var n int
	err := s.pool.QueryRow(ctx, `select count(*) from app.risk_events`).Scan(&n)
	return n, err
}
