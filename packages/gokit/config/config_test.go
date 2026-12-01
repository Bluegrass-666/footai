package config

import (
	"testing"
	"time"
)

// 保留参数的默认与"未定"语义（openspec retention-policy）。
// R1 未设置取候选默认；R4/R5 未设置必须是 nil，而不是某个默认天数。

func TestRetentionDefaultsWhenUnset(t *testing.T) {
	t.Setenv("APP_ENV", "local")
	t.Setenv("RETENTION_R1_RECOVERY_WINDOW", "")
	t.Setenv("RETENTION_R4_RESPONSIBILITY_WINDOW", "")
	t.Setenv("RETENTION_R5_BACKUP_DAYS", "")

	cfg, err := Load("gateway")
	if err != nil {
		t.Fatalf("默认配置应可加载: %v", err)
	}
	if cfg.Retention.R1RecoveryWindow != DefaultR1RecoveryWindow {
		t.Fatalf("R1 默认应为 %v，实际 %v", DefaultR1RecoveryWindow, cfg.Retention.R1RecoveryWindow)
	}
	if cfg.Retention.R4ResponsibilityWindow != nil {
		t.Fatalf("R4 未设置时必须为未定（nil），实际 %v", *cfg.Retention.R4ResponsibilityWindow)
	}
	if cfg.Retention.R5BackupDays != nil {
		t.Fatalf("R5 未设置时必须为未定（nil），实际 %d", *cfg.Retention.R5BackupDays)
	}
}

func TestRetentionExplicitValues(t *testing.T) {
	t.Setenv("APP_ENV", "local")
	t.Setenv("RETENTION_R1_RECOVERY_WINDOW", "20m")
	t.Setenv("RETENTION_R4_RESPONSIBILITY_WINDOW", "2160h")
	t.Setenv("RETENTION_R5_BACKUP_DAYS", "7")

	cfg, err := Load("gateway")
	if err != nil {
		t.Fatalf("合法参数应可加载: %v", err)
	}
	if cfg.Retention.R1RecoveryWindow != 20*time.Minute {
		t.Fatalf("R1 应为 20m，实际 %v", cfg.Retention.R1RecoveryWindow)
	}
	if cfg.Retention.R4ResponsibilityWindow == nil || *cfg.Retention.R4ResponsibilityWindow != 2160*time.Hour {
		t.Fatalf("R4 应为 2160h")
	}
	if cfg.Retention.R5BackupDays == nil || *cfg.Retention.R5BackupDays != 7 {
		t.Fatalf("R5 应为 7 天")
	}
}

func TestRetentionInvalidRejects(t *testing.T) {
	cases := []struct {
		key   string
		value string
	}{
		{"RETENTION_R1_RECOVERY_WINDOW", "soon"},
		{"RETENTION_R1_RECOVERY_WINDOW", "0s"},
		{"RETENTION_R4_RESPONSIBILITY_WINDOW", "-1h"},
		{"RETENTION_R5_BACKUP_DAYS", "seven"},
		{"RETENTION_R5_BACKUP_DAYS", "0"},
	}

	for _, c := range cases {
		t.Run(c.key+"="+c.value, func(t *testing.T) {
			t.Setenv("APP_ENV", "local")
			t.Setenv(c.key, c.value)
			if _, err := Load("gateway"); err == nil {
				t.Fatalf("%s=%q 应拒绝启动", c.key, c.value)
			}
		})
	}
}
