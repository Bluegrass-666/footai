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

// 受控回放开关：默认关闭；非布尔值拒绝启动；开启但缺令牌拒绝启动。

func TestReplayAdminDefaultsOff(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_ADMIN_ENABLED", "")
	t.Setenv("REPLAY_ADMIN_TOKEN", "")

	cfg, err := Load("facts")
	if err != nil {
		t.Fatalf("未设置开关时应可加载: %v", err)
	}
	if cfg.ReplayAdminEnabled {
		t.Fatal("REPLAY_ADMIN_ENABLED 未设置时必须为 false")
	}
}

func TestReplayAdminInvalidBoolRejects(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_ADMIN_ENABLED", "maybe")

	if _, err := Load("facts"); err == nil {
		t.Fatal("非布尔值必须拒绝启动")
	}
}

func TestReplayAdminEnabledRequiresToken(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_ADMIN_ENABLED", "true")
	t.Setenv("REPLAY_ADMIN_TOKEN", "")

	if _, err := Load("facts"); err == nil {
		t.Fatal("开启开关但缺令牌必须拒绝启动")
	}

	t.Setenv("REPLAY_ADMIN_TOKEN", "demo-token")
	cfg, err := Load("facts")
	if err != nil {
		t.Fatalf("令牌齐备时应可加载: %v", err)
	}
	if !cfg.ReplayAdminEnabled || cfg.ReplayAdminToken != "demo-token" {
		t.Fatalf("配置读取不正确: %+v", cfg)
	}
}

// 回放前重置：默认关闭；非布尔值拒绝启动；可与回放开关一起开启。

func TestReplayResetDefaultsOff(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_RESET_BEFORE_START", "")

	cfg, err := Load("facts")
	if err != nil {
		t.Fatalf("未设置时应可加载: %v", err)
	}
	if cfg.ReplayResetBeforeStart {
		t.Fatal("REPLAY_RESET_BEFORE_START 未设置时必须为 false")
	}
}

func TestReplayResetInvalidBoolRejects(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_RESET_BEFORE_START", "on-and-off")

	if _, err := Load("facts"); err == nil {
		t.Fatal("非布尔值必须拒绝启动")
	}
}

func TestReplayResetWithAdminEnabled(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_ADMIN_ENABLED", "true")
	t.Setenv("REPLAY_ADMIN_TOKEN", "demo-token")
	t.Setenv("REPLAY_RESET_BEFORE_START", "true")

	cfg, err := Load("facts")
	if err != nil {
		t.Fatalf("应可加载: %v", err)
	}
	if !cfg.ReplayAdminEnabled || !cfg.ReplayResetBeforeStart {
		t.Fatalf("两个开关都应为真: %+v", cfg)
	}
}

// 回放解说开关：默认关闭；与 FEATURE_PROACTIVE_COMPANION 无关。

func TestReplayCommentaryDefaultsOffAndIndependent(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_COMMENTARY", "")
	t.Setenv("FEATURE_PROACTIVE_COMPANION", "false")

	cfg, err := Load("director")
	if err != nil {
		t.Fatalf("应可加载: %v", err)
	}
	if cfg.ReplayCommentary {
		t.Fatal("REPLAY_COMMENTARY 未设置时必须为 false")
	}

	t.Setenv("REPLAY_COMMENTARY", "true")
	cfg, err = Load("director")
	if err != nil {
		t.Fatalf("应可加载: %v", err)
	}
	if !cfg.ReplayCommentary {
		t.Fatal("REPLAY_COMMENTARY=true 时应为真")
	}
	if cfg.Features["feature_proactive_companion"] {
		t.Fatal("回放解说不得改动 FEATURE_PROACTIVE_COMPANION")
	}
}

// 终场预热开关：默认关闭。

func TestReplayClosingPrewarmDefaultsOff(t *testing.T) {
	t.Setenv("APP_ENV", "staging")
	t.Setenv("REPLAY_CLOSING_PREWARM", "")

	cfg, err := Load("director")
	if err != nil {
		t.Fatalf("应可加载: %v", err)
	}
	if cfg.ReplayClosingPrewarm {
		t.Fatal("REPLAY_CLOSING_PREWARM 未设置时必须为 false")
	}

	t.Setenv("REPLAY_CLOSING_PREWARM", "true")
	cfg, err = Load("director")
	if err != nil || !cfg.ReplayClosingPrewarm {
		t.Fatalf("开启后应为真: %v %+v", err, cfg)
	}
}

func TestReplayClosingCopyParsed(t *testing.T) {
	t.Setenv("APP_ENV", "local")
	t.Setenv("REPLAY_CLOSING_COPY", `{"m-1":"终场哨响，巴黎取胜。"}`)

	cfg, err := Load("director")
	if err != nil {
		t.Fatalf("合法 JSON 应可加载: %v", err)
	}
	if got := cfg.ReplayClosingCopy["m-1"]; got != "终场哨响，巴黎取胜。" {
		t.Fatalf("固定结语解析不对: %q", got)
	}
}

func TestReplayClosingCopyInvalid(t *testing.T) {
	t.Setenv("APP_ENV", "local")
	t.Setenv("REPLAY_CLOSING_COPY", "not-json")

	if _, err := Load("director"); err == nil {
		t.Fatal("非法 JSON 应拒绝启动")
	}
}
