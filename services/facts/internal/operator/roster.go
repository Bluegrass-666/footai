// Package operator 实现 54 号导播台的运营名册与授权校验。
//
// 边界：
//   - 名册只保存操作者、角色、场次范围、有效期与 token 哈希
//   - 不含用户资料，不建立员工画像
//   - 名册未配置时运营面整体不注册；配置非法时服务拒绝启动
package operator

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
)

// Role 是运营角色。首轮只有三个；其余岗位等对应能力落地后再加入。
type Role string

const (
	RoleMatchLead       Role = "match_lead"
	RoleFactEditor      Role = "fact_editor"
	RolePublishReviewer Role = "publish_reviewer"
	RoleSafetyObserver  Role = "safety_observer"
)

// GlobalScope 是名册中表示全局授权的场次范围值。
const GlobalScope = "*"

var validRoles = map[Role]struct{}{
	RoleMatchLead:       {},
	RoleFactEditor:      {},
	RolePublishReviewer: {},
	RoleSafetyObserver:  {},
}

// Entry 是名册文件中的一条操作者记录。
type Entry struct {
	OperatorID  string   `json:"operator_id"`
	Roles       []string `json:"roles"`
	MatchScope  []string `json:"match_scope"`
	ValidUntil  string   `json:"valid_until"`
	TokenSHA256 string   `json:"token_sha256"`
}

type rosterFile struct {
	Operators []Entry `json:"operators"`
}

// Operator 是校验后的只读操作者。
type Operator struct {
	id         string
	roles      map[Role]struct{}
	scope      map[string]struct{}
	validUntil time.Time
	tokenHash  string
}

// ID 返回操作者标识。
func (o *Operator) ID() string { return o.id }

// HasRole 判断操作者是否具备该角色。
func (o *Operator) HasRole(role Role) bool {
	_, ok := o.roles[role]
	return ok
}

// InScope 判断场次是否在授权范围内；`*` 表示任意场次。
func (o *Operator) InScope(matchID string) bool {
	if o.Global() {
		return true
	}
	_, ok := o.scope[matchID]
	return ok
}

// Global 判断操作者是否具备全局授权（`*`），全局暂停与恢复确认需要它。
func (o *Operator) Global() bool {
	_, ok := o.scope[GlobalScope]
	return ok
}

// Active 判断授权是否仍在有效期内。
func (o *Operator) Active(now time.Time) bool { return now.Before(o.validUntil) }

// ValidUntil 返回授权到期时间。
func (o *Operator) ValidUntil() time.Time { return o.validUntil }

// Roles 返回角色名列表，用于回执与审计。
func (o *Operator) Roles() []string {
	out := make([]string, 0, len(o.roles))
	for r := range o.roles {
		out = append(out, string(r))
	}
	return out
}

// Roster 是加载后的名册。
type Roster struct {
	operators []*Operator
}

// Enabled 表示名册是否存在；nil 名册代表未配置运营模式。
func (r *Roster) Enabled() bool { return r != nil }

// Count 返回名册中的操作者数量，供启动日志使用。
func (r *Roster) Count() int {
	if r == nil {
		return 0
	}
	return len(r.operators)
}

// LoadFile 读取名册文件。path 为空时返回 (nil, nil)，表示未配置运营模式。
func LoadFile(path string) (*Roster, error) {
	path = strings.TrimSpace(path)
	if path == "" {
		return nil, nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("运营名册无法读取: %w", err)
	}
	return Parse(data)
}

// Parse 解析并校验名册内容。
func Parse(data []byte) (*Roster, error) {
	var f rosterFile
	if err := json.Unmarshal(data, &f); err != nil {
		return nil, fmt.Errorf("运营名册不是合法 JSON: %w", err)
	}
	if len(f.Operators) == 0 {
		return nil, errors.New("运营名册为空")
	}

	seenID := map[string]struct{}{}
	seenToken := map[string]struct{}{}
	out := &Roster{operators: make([]*Operator, 0, len(f.Operators))}

	for i, e := range f.Operators {
		op, err := buildOperator(e)
		if err != nil {
			return nil, fmt.Errorf("运营名册第 %d 条无效: %w", i+1, err)
		}
		if _, dup := seenID[op.id]; dup {
			return nil, fmt.Errorf("操作者 %q 重复", op.id)
		}
		if _, dup := seenToken[op.tokenHash]; dup {
			return nil, fmt.Errorf("操作者 %q 的 token 哈希与其他条目重复", op.id)
		}
		seenID[op.id] = struct{}{}
		seenToken[op.tokenHash] = struct{}{}
		out.operators = append(out.operators, op)
	}
	return out, nil
}

func buildOperator(e Entry) (*Operator, error) {
	id := strings.TrimSpace(e.OperatorID)
	if id == "" {
		return nil, errors.New("缺少 operator_id")
	}
	if len(e.Roles) == 0 {
		return nil, fmt.Errorf("操作者 %q 未授予任何角色", id)
	}
	roles := make(map[Role]struct{}, len(e.Roles))
	for _, raw := range e.Roles {
		r := Role(strings.TrimSpace(raw))
		if _, ok := validRoles[r]; !ok {
			return nil, fmt.Errorf("操作者 %q 含未知角色 %q", id, raw)
		}
		roles[r] = struct{}{}
	}
	if len(e.MatchScope) == 0 {
		return nil, fmt.Errorf("操作者 %q 未指定场次范围", id)
	}
	scope := make(map[string]struct{}, len(e.MatchScope))
	for _, raw := range e.MatchScope {
		m := strings.TrimSpace(raw)
		if m == "" {
			return nil, fmt.Errorf("操作者 %q 的场次范围含空值", id)
		}
		scope[m] = struct{}{}
	}
	until, err := time.Parse(time.RFC3339, strings.TrimSpace(e.ValidUntil))
	if err != nil {
		return nil, fmt.Errorf("操作者 %q 的 valid_until 不是 RFC3339 时间", id)
	}
	hash := strings.ToLower(strings.TrimSpace(e.TokenSHA256))
	if len(hash) != sha256.Size*2 {
		return nil, fmt.Errorf("操作者 %q 的 token_sha256 必须是 64 位十六进制", id)
	}
	if _, err := hex.DecodeString(hash); err != nil {
		return nil, fmt.Errorf("操作者 %q 的 token_sha256 不是十六进制", id)
	}

	return &Operator{
		id:         id,
		roles:      roles,
		scope:      scope,
		validUntil: until,
		tokenHash:  hash,
	}, nil
}

// Authenticate 用请求携带的明文 token 查找操作者。
//
// 只做身份匹配，不判断有效期；有效期由调用方按 54 号 §5.3 的顺序单独检查。
func (r *Roster) Authenticate(token string) (*Operator, bool) {
	if r == nil || token == "" {
		return nil, false
	}
	sum := sha256.Sum256([]byte(token))
	got := hex.EncodeToString(sum[:])
	var found *Operator
	for _, op := range r.operators {
		if subtle.ConstantTimeCompare([]byte(got), []byte(op.tokenHash)) == 1 {
			found = op
		}
	}
	return found, found != nil
}

// HashToken 返回 token 的 SHA-256 十六进制表示，供示例与测试使用。
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}
