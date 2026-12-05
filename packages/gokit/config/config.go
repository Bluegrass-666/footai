// Package config 负责环境变量加载与校验。
//
// 约定（44 号 §5、施工设计 §4.4）：
//   - 服务只读进程环境变量，不内置 dotenv 解析
//   - APP_ENV 缺失或非法 → 拒绝启动
//   - FEATURE_* 未设置视为 false；设置为非布尔值 → 拒绝启动
//   - 非 local 环境出现 .invalid 或 replace-with- 占位值 → 拒绝启动
//   - local 环境出现占位值 → 允许启动，但把对应能力标记为未配置
package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

// 允许的运行环境。
const (
	EnvLocal      = "local"
	EnvStaging    = "staging"
	EnvProduction = "production"
)

// FeatureKeys 把环境变量名映射到 /version 中输出的小写下划线键名。
// 十项在首轮必须保持 false，只有新的决策记录才能打开。
var FeatureKeys = map[string]string{
	"FEATURE_CROSS_MATCH_MEMORY":         "feature_cross_match_memory",
	"FEATURE_POST_MATCH_NOTIFICATIONS":   "feature_post_match_notifications",
	"FEATURE_VOICE_TRANSCRIPT_RETENTION": "feature_voice_transcript_retention",
	"FEATURE_PROACTIVE_COMPANION":        "feature_proactive_companion",
	"FEATURE_LIVE2D_HIGH_INTENSITY":      "feature_live2d_high_intensity",
	"FEATURE_RESEARCH_RECRUITMENT":       "feature_research_recruitment",
	"FEATURE_STABLE_IDENTITY":            "feature_stable_identity",
	"FEATURE_IDENTITY_RECOVERY":          "feature_identity_recovery",
	"FEATURE_RELATIONSHIP_MEMORY":        "feature_relationship_memory",
	"FEATURE_REALTIME":                   "feature_realtime",
}

// defaultPorts 定义每个服务的默认本机端口（施工设计 §6.4）。
var defaultPorts = map[string]int{
	"gateway":   8080,
	"facts":     8081,
	"companion": 8082,
	"realtime":  8083,
	"privacy":   8084,
	"director":  8085,
	"voice":     8086,
	"tts":       8087,
}

// Retention 是保留期限参数的唯一来源（56 号施工设计 §6）。
//
// R1 有默认值，且该默认仍是待验证假设；R4/R5 为 nil 表示"未定"——
// 消费方 MUST 失败关闭，MUST NOT 自行取一个默认数字。
type Retention struct {
	R1RecoveryWindow       time.Duration
	R4ResponsibilityWindow *time.Duration
	R5BackupDays           *int
}

// DefaultR1RecoveryWindow 是 R1 本场恢复窗的候选默认值。
// 改值属于产品决策，需决策记录，不得作为工程配置静默调整。
const DefaultR1RecoveryWindow = 15 * time.Minute

// Config 是服务运行所需的全部配置。
type Config struct {
	Service      string
	Addr         string
	AppEnv       string
	LogLevel     string
	PostgresAddr string // host:port；无法解析时为空，对应检查将失败
	PostgresDSN  string // 完整连接串，仅在进程内存中使用，禁止打印
	RedisAddr    string // host:port
	Features     map[string]bool
	Providers    map[string]bool // 外部能力是否已配置（占位值视为未配置）
	NonLoopback  bool            // 监听地址不是本机回环
	CORSOrigins  []string        // 允许跨域访问本机服务的用户端来源
	// 受控回放：默认关闭；开启时必须给出令牌。
	ReplayAdminEnabled bool
	ReplayAdminToken   string

	// 回放前重置本场（演示专用）：默认关闭。
	ReplayResetBeforeStart bool

	// 回放事件解说：默认关闭；与 FEATURE_* 无关。
	ReplayCommentary bool

	// 终场结语预热：默认关闭。
	ReplayClosingPrewarm bool
	// 终场结语固定文案：match_id → 文案；设置后该场不再走模型生成。
	ReplayClosingCopy map[string]string
	Retention         Retention // 保留期限参数；R4/R5 未设置为"未定"
}

// Load 读取并校验配置。返回错误时调用方应以退出码 2 结束。
func Load(service string) (*Config, error) {
	port, ok := defaultPorts[service]
	if !ok {
		return nil, fmt.Errorf("未知服务名 %q，允许: gateway/facts/companion/realtime/privacy/director/voice/tts", service)
	}

	appEnv := strings.TrimSpace(os.Getenv("APP_ENV"))
	if appEnv == "" {
		return nil, errors.New("APP_ENV 未设置，允许值: local / staging / production")
	}
	switch appEnv {
	case EnvLocal, EnvStaging, EnvProduction:
	default:
		return nil, fmt.Errorf("APP_ENV=%q 非法，允许值: local / staging / production", appEnv)
	}

	cfg := &Config{
		Service:   service,
		AppEnv:    appEnv,
		LogLevel:  defaultString(os.Getenv("LOG_LEVEL"), "info"),
		Features:  map[string]bool{},
		Providers: map[string]bool{},
	}

	addrKey := strings.ToUpper(service) + "_ADDR"
	cfg.Addr = defaultString(os.Getenv(addrKey), fmt.Sprintf("127.0.0.1:%d", port))
	cfg.NonLoopback = !isLoopback(cfg.Addr)

	// 高风险能力开关
	for envKey, outKey := range FeatureKeys {
		raw := strings.TrimSpace(os.Getenv(envKey))
		if raw == "" {
			cfg.Features[outKey] = false
			continue
		}
		v, err := parseBool(raw)
		if err != nil {
			return nil, fmt.Errorf("%s=%q 不是布尔值，允许: true/false/1/0/yes/no", envKey, raw)
		}
		cfg.Features[outKey] = v
	}

	// 外部能力：占位值表示未配置
	providerVars := map[string]string{
		"facts":    "FACTS_PROVIDER_BASE_URL",
		"model":    "MODEL_PROVIDER_BASE_URL",
		"realtime": "REALTIME_PROVIDER_URL",
		"auth":     "AUTH_ISSUER_URL",
	}
	for name, envKey := range providerVars {
		raw := strings.TrimSpace(os.Getenv(envKey))
		placeholder := isPlaceholder(raw)
		cfg.Providers[name] = raw != "" && !placeholder
		if appEnv != EnvLocal && placeholder {
			return nil, fmt.Errorf("%s=%q 是占位值，非 local 环境拒绝启动", envKey, raw)
		}
	}

	// 受控回放开关：未设置视为 false，非布尔值拒绝启动（与 FEATURE_* 规则一致）。
	if raw := strings.TrimSpace(os.Getenv("REPLAY_ADMIN_ENABLED")); raw != "" {
		v, err := parseBool(raw)
		if err != nil {
			return nil, fmt.Errorf("REPLAY_ADMIN_ENABLED=%q 不是布尔值，允许: true/false/1/0/yes/no", raw)
		}
		cfg.ReplayAdminEnabled = v
	}
	cfg.ReplayAdminToken = strings.TrimSpace(os.Getenv("REPLAY_ADMIN_TOKEN"))
	if cfg.ReplayAdminEnabled && cfg.ReplayAdminToken == "" {
		return nil, errors.New("REPLAY_ADMIN_ENABLED=true 需要 REPLAY_ADMIN_TOKEN")
	}
	if raw := strings.TrimSpace(os.Getenv("REPLAY_COMMENTARY")); raw != "" {
		v, err := parseBool(raw)
		if err != nil {
			return nil, fmt.Errorf("REPLAY_COMMENTARY=%q 不是布尔值，允许: true/false/1/0/yes/no", raw)
		}
		cfg.ReplayCommentary = v
	}
	if raw := strings.TrimSpace(os.Getenv("REPLAY_CLOSING_PREWARM")); raw != "" {
		v, err := parseBool(raw)
		if err != nil {
			return nil, fmt.Errorf("REPLAY_CLOSING_PREWARM=%q 不是布尔值，允许: true/false/1/0/yes/no", raw)
		}
		cfg.ReplayClosingPrewarm = v
	}
	if raw := strings.TrimSpace(os.Getenv("REPLAY_CLOSING_COPY")); raw != "" {
		var copyByMatch map[string]string
		if err := json.Unmarshal([]byte(raw), &copyByMatch); err != nil {
			return nil, fmt.Errorf("REPLAY_CLOSING_COPY 不是 JSON 对象（match_id → 文案）: %v", err)
		}
		cfg.ReplayClosingCopy = copyByMatch
	}
	if raw := strings.TrimSpace(os.Getenv("REPLAY_RESET_BEFORE_START")); raw != "" {
		v, err := parseBool(raw)
		if err != nil {
			return nil, fmt.Errorf("REPLAY_RESET_BEFORE_START=%q 不是布尔值，允许: true/false/1/0/yes/no", raw)
		}
		cfg.ReplayResetBeforeStart = v
	}

	cfg.PostgresDSN = strings.TrimSpace(os.Getenv("POSTGRES_DSN"))
	cfg.PostgresAddr = hostPort(cfg.PostgresDSN)
	cfg.RedisAddr = hostPort(os.Getenv("REDIS_URL"))
	cfg.CORSOrigins = splitList(defaultString(os.Getenv("CORS_ALLOWED_ORIGINS"), "http://localhost:3000"))

	retention, err := parseRetention()
	if err != nil {
		return nil, err
	}
	cfg.Retention = retention

	return cfg, nil
}

// parseRetention 读取保留期限参数。
// 未设置 R4/R5 是合法的"未定"；格式非法则拒绝启动（与既有配置约定一致）。
func parseRetention() (Retention, error) {
	r := Retention{R1RecoveryWindow: DefaultR1RecoveryWindow}

	if raw := strings.TrimSpace(os.Getenv("RETENTION_R1_RECOVERY_WINDOW")); raw != "" {
		d, err := time.ParseDuration(raw)
		if err != nil || d <= 0 {
			return r, fmt.Errorf("RETENTION_R1_RECOVERY_WINDOW=%q 不是合法正时长（如 15m）", raw)
		}
		r.R1RecoveryWindow = d
	}

	if raw := strings.TrimSpace(os.Getenv("RETENTION_R4_RESPONSIBILITY_WINDOW")); raw != "" {
		d, err := time.ParseDuration(raw)
		if err != nil || d <= 0 {
			return r, fmt.Errorf("RETENTION_R4_RESPONSIBILITY_WINDOW=%q 不是合法正时长（如 90d 需写成 2160h）", raw)
		}
		r.R4ResponsibilityWindow = &d
	}

	if raw := strings.TrimSpace(os.Getenv("RETENTION_R5_BACKUP_DAYS")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n <= 0 {
			return r, fmt.Errorf("RETENTION_R5_BACKUP_DAYS=%q 不是合法正整数", raw)
		}
		r.R5BackupDays = &n
	}

	return r, nil
}

// splitList 把逗号分隔的配置拆成切片。
func splitList(raw string) []string {
	parts := strings.Split(raw, ",")
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

func defaultString(v, fallback string) string {
	if strings.TrimSpace(v) == "" {
		return fallback
	}
	return strings.TrimSpace(v)
}

func parseBool(raw string) (bool, error) {
	switch strings.ToLower(raw) {
	case "true", "1", "yes":
		return true, nil
	case "false", "0", "no":
		return false, nil
	}
	return false, fmt.Errorf("非法布尔值")
}

// isPlaceholder 判断某个值是否是示例占位，而非真实配置。
func isPlaceholder(raw string) bool {
	l := strings.ToLower(raw)
	return strings.Contains(l, ".invalid") || strings.Contains(l, "replace-with-")
}

// hostPort 从 URL 或 DSN 中提取 host:port，失败时返回空串。
func hostPort(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	u, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	if u.Host == "" {
		return ""
	}
	if u.Port() == "" {
		switch u.Scheme {
		case "postgres", "postgresql":
			return u.Hostname() + ":5432"
		case "redis":
			return u.Hostname() + ":6379"
		}
		return u.Hostname()
	}
	return u.Host
}

func isLoopback(addr string) bool {
	host := addr
	if i := strings.LastIndex(addr, ":"); i > 0 {
		host = addr[:i]
	}
	host = strings.Trim(host, "[]")
	return host == "127.0.0.1" || host == "localhost" || host == "::1"
}
