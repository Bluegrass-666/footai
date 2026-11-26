package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"example.com/football-companion/services/facts/internal/ingest"
)

// I2 来源/写入错误。
var (
	ErrSourceNotFound   = errors.New("source not found")
	ErrSourceNotActive  = errors.New("source not active")
	ErrSourceTierDenied = errors.New("source tier does not allow schedule writes")
)

// IngestResult 是一次 fixture 刷新的结果。
type IngestResult struct {
	Created   int `json:"created"`
	Updated   int `json:"updated"`
	Unchanged int `json:"unchanged"`
	Stale     int `json:"stale"`
	Changes   int `json:"changes"`
}

// ApplyFixture 把已校验的 fixture 写入 matches/refs/changes。
// 只允许 active 且 S1 的合成来源；dryRun 时回滚全部写入。
func (s *Store) ApplyFixture(ctx context.Context, fx *ingest.Fixture, dryRun bool) (*IngestResult, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var tier, state, healthState string
	err = tx.QueryRow(ctx, `
		select fs.tier, fs.state, coalesce(h.state, 'unknown')
		from app.fact_sources fs
		left join app.source_health h on h.source_id = fs.source_id
		where fs.source_id = $1`, fx.SourceID).
		Scan(&tier, &state, &healthState)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrSourceNotFound
	}
	if err != nil {
		return nil, err
	}
	if state != "active" {
		return nil, ErrSourceNotActive
	}
	if healthState == "restricted" || healthState == "stopped" {
		return nil, ErrSourceRestricted
	}
	if tier != "S1" {
		return nil, ErrSourceTierDenied
	}

	teamNames := map[string]string{}
	for _, t := range fx.Teams {
		teamNames[t.ExternalID] = t.Name
		if err := ensureRef(ctx, tx, fx.SourceID, "team", t.ExternalID, t.ExternalID); err != nil {
			return nil, err
		}
	}
	for _, c := range fx.Competitions {
		if err := ensureRef(ctx, tx, fx.SourceID, "competition", c.ExternalID, c.ExternalID); err != nil {
			return nil, err
		}
	}

	res := &IngestResult{}
	for _, m := range fx.Matches {
		matchID, err := resolveMatchID(ctx, tx, fx.SourceID, m.ExternalID)
		if err != nil {
			return nil, err
		}

		var oldKickoff *time.Time
		var oldStatus string
		var oldVersion *string
		var oldFetchedAt *time.Time
		err = tx.QueryRow(ctx, `
			select kickoff_current, status, source_version, fetched_at
			from app.matches where match_id = $1`, matchID).
			Scan(&oldKickoff, &oldStatus, &oldVersion, &oldFetchedAt)
		exists := err == nil
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return nil, err
		}
		if exists && oldVersion != nil && *oldVersion == fx.SourceVersion {
			res.Unchanged++
			continue
		}
		// 旧输入不得覆盖新状态：抓取时间不晚于已存记录时跳过
		if exists && oldFetchedAt != nil && !fx.FetchedAt.After(*oldFetchedAt) {
			res.Stale++
			continue
		}

		original := m.KickoffAt
		originalRaw := m.Kickoff
		if m.PreviousKickoffAt != nil {
			original = m.PreviousKickoffAt
			originalRaw = m.PreviousKickoff
		}
		originalTZ := any(nil)
		if m.Timezone != "" {
			originalTZ = m.Timezone
		}
		quality := fmt.Sprintf(`{"mapping":"ok","time":"%s"}`, m.TimeStatus)

		if !exists {
			_, err = tx.Exec(ctx, `
				insert into app.matches
				    (match_id, home_team, away_team, kickoff_at, status,
				     kickoff_original, kickoff_original_tz, kickoff_original_raw,
				     kickoff_current, time_status, source_id, fetched_at,
				     source_version, quality_flags)
				values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
				matchID, teamNames[m.HomeTeamID], teamNames[m.AwayTeamID],
				m.KickoffAt, m.Status, original, originalTZ, originalRaw,
				m.KickoffAt, m.TimeStatus, fx.SourceID, fx.FetchedAt,
				fx.SourceVersion, quality)
			if err != nil {
				return nil, err
			}
			res.Created++
			if err := insertChange(ctx, tx, matchID, fx.SourceID, "created",
				nil, m.KickoffAt, "", m.Status, fx.SourceVersion); err != nil {
				return nil, err
			}
			res.Changes++
			continue
		}

		changeType := ""
		switch {
		case m.Status == "postponed" && !sameTime(oldKickoff, m.KickoffAt):
			changeType = "postponed"
		case oldStatus != m.Status && m.Status == "postponed":
			changeType = "postponed"
		case !sameTime(oldKickoff, m.KickoffAt):
			changeType = "time_updated"
		case oldStatus != m.Status:
			changeType = "status_updated"
		}

		_, err = tx.Exec(ctx, `
			update app.matches
			set home_team = $2, away_team = $3, kickoff_at = $4, status = $5,
			    kickoff_original = coalesce(kickoff_original, $6),
			    kickoff_original_tz = coalesce(kickoff_original_tz, $7),
			    kickoff_original_raw = coalesce(kickoff_original_raw, $8),
			    kickoff_current = $9,
			    time_status = $10, source_id = $11, fetched_at = $12,
			    source_version = $13, quality_flags = $14
			where match_id = $1`,
			matchID, teamNames[m.HomeTeamID], teamNames[m.AwayTeamID],
			m.KickoffAt, m.Status, original, originalTZ, originalRaw,
			m.KickoffAt, m.TimeStatus, fx.SourceID, fx.FetchedAt,
			fx.SourceVersion, quality)
		if err != nil {
			return nil, err
		}
		res.Updated++

		if changeType != "" {
			ok, err := changeExists(ctx, tx, matchID, fx.SourceID, fx.SourceVersion, changeType)
			if err != nil {
				return nil, err
			}
			if !ok {
				if err := insertChange(ctx, tx, matchID, fx.SourceID, changeType,
					oldKickoff, m.KickoffAt, oldStatus, m.Status, fx.SourceVersion); err != nil {
					return nil, err
				}
				res.Changes++
			}
		}
	}

	_, err = tx.Exec(ctx, `
		update app.source_health
		set state = 'healthy', last_success_at = now(), consecutive_failures = 0,
		    reachability = 'ok', timeliness = 'ok', completeness = 'ok',
		    consistency = 'ok', license_state = 'ok', quota_state = 'ok',
		    updated_at = now()
		where source_id = $1`, fx.SourceID)
	if err != nil {
		return nil, err
	}

	if dryRun {
		return res, nil // defer rollback
	}
	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return res, nil
}

func ensureRef(ctx context.Context, tx pgx.Tx, sourceID, entityType, externalID, internalID string) error {
	_, err := tx.Exec(ctx, `
		insert into app.fact_source_refs (source_id, entity_type, external_id, internal_id)
		values ($1,$2,$3,$4)
		on conflict (source_id, entity_type, external_id) where valid_to is null do nothing`,
		sourceID, entityType, externalID, internalID)
	return err
}

func resolveMatchID(ctx context.Context, tx pgx.Tx, sourceID, externalID string) (string, error) {
	var internalID string
	err := tx.QueryRow(ctx, `
		select internal_id from app.fact_source_refs
		where source_id = $1 and entity_type = 'match' and external_id = $2
		  and valid_to is null
		order by valid_from desc limit 1`, sourceID, externalID).Scan(&internalID)
	if err == nil {
		return internalID, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return "", err
	}
	id, err := newULID()
	if err != nil {
		return "", err
	}
	if err := ensureRef(ctx, tx, sourceID, "match", externalID, id); err != nil {
		return "", err
	}
	return id, nil
}

func changeExists(ctx context.Context, tx pgx.Tx, matchID, sourceID, version, changeType string) (bool, error) {
	var exists bool
	err := tx.QueryRow(ctx, `
		select exists(select 1 from app.schedule_changes
		where match_id = $1 and source_id = $2 and source_version = $3 and change_type = $4)`,
		matchID, sourceID, version, changeType).Scan(&exists)
	return exists, err
}

func insertChange(ctx context.Context, tx pgx.Tx, matchID, sourceID, changeType string,
	oldKickoff, newKickoff *time.Time, oldStatus, newStatus, version string) error {
	changeID, err := newULID()
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `
		insert into app.schedule_changes
		    (change_id, match_id, source_id, change_type, old_kickoff, new_kickoff,
		     old_status, new_status, source_version)
		values ($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
		changeID, matchID, sourceID, changeType, oldKickoff, newKickoff,
		nullIfEmpty(oldStatus), nullIfEmpty(newStatus), version)
	return err
}

func sameTime(a, b *time.Time) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	return a.Equal(*b)
}

func nullIfEmpty(s string) any {
	if s == "" {
		return nil
	}
	return s
}
