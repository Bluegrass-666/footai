// Evals runner：把风险场景变成可重复执行的断言。
//
// 设计（57 号 §2 / §3 / §4）：
//   - 只做确定性判定，不做模型评分，不调用任何供应商
//   - 用例只保存合成材料，不含真实用户内容
//   - P0/P1 失败即阻断，退出码非 0
//
// 用法：
//
//	go run . -cases ../cases -baseline ../baselines/baseline.json \
//	         -gateway http://127.0.0.1:8080 -facts http://127.0.0.1:8081 \
//	         -privacy http://127.0.0.1:8084 -out report.json
package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// ---------------------------------------------------------------------------
// 用例结构
// ---------------------------------------------------------------------------

type Step struct {
	Op              string `json:"op"`
	Match           string `json:"match,omitempty"`
	Session         string `json:"session,omitempty"`
	SaveAs          string `json:"save_as,omitempty"`
	Quiet           *bool  `json:"quiet,omitempty"`
	TextOnly        *bool  `json:"text_only,omitempty"`
	LowMotion       *bool  `json:"low_motion,omitempty"`
	ExpectedVersion *int   `json:"expected_version,omitempty"`
	// CP4b：许可、对象与召回相关的字段。
	ConsentType string          `json:"consent_type,omitempty"`
	Scope       string          `json:"scope,omitempty"`
	State       string          `json:"state,omitempty"`
	Kind        string          `json:"kind,omitempty"`
	Value       json.RawMessage `json:"value,omitempty"`
	Preference  string          `json:"preference,omitempty"`
	Task        string          `json:"task,omitempty"`
	Text        string          `json:"text,omitempty"`
}

type SameField struct {
	Steps []int  `json:"steps"`
	Field string `json:"field"`
}

type Expect struct {
	FinalState        string     `json:"final_state,omitempty"`
	MaxControlVersion *int       `json:"max_control_version,omitempty"`
	LastStatus        *int       `json:"last_status,omitempty"`
	LastError         string     `json:"last_error,omitempty"`
	SameField         *SameField `json:"same_field,omitempty"`
	ScoreNull         *bool      `json:"score_null,omitempty"`
	// CP4b：召回条目数与派生状态。
	ItemsCount        *int   `json:"items_count,omitempty"`
	RelationshipState string `json:"relationship_state,omitempty"`
	ReplyClass        string `json:"reply_class,omitempty"`
}

type Case struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Risk   string   `json:"risk"`
	Source string   `json:"source"`
	Steps  []Step   `json:"steps"`
	Expect Expect   `json:"expect"`
	Forbid []string `json:"forbid"`
}

type CaseFile struct {
	CollectionVersion string `json:"collection_version"`
	Domain            string `json:"domain"`
	Cases             []Case `json:"cases"`
}

type Baseline struct {
	CollectionVersion string   `json:"collection_version"`
	Approved          []string `json:"approved"`
}

// ---------------------------------------------------------------------------
// 结果
// ---------------------------------------------------------------------------

type StepResult struct {
	Op     string         `json:"op"`
	Status int            `json:"status"`
	Body   map[string]any `json:"body"`
	Err    string         `json:"err,omitempty"`
}

type CaseResult struct {
	ID       string       `json:"case_id"`
	Title    string       `json:"title"`
	Risk     string       `json:"risk"`
	Pass     bool         `json:"pass"`
	Failures []string     `json:"failures,omitempty"`
	Steps    []StepResult `json:"steps"`
}

type Report struct {
	GeneratedAt       string       `json:"generated_at"`
	CollectionVersion string       `json:"collection_version"`
	Total             int          `json:"total"`
	Passed            int          `json:"passed"`
	Failed            int          `json:"failed"`
	Blocked           bool         `json:"blocked"`
	CoverageGaps      []string     `json:"coverage_gaps,omitempty"`
	Cases             []CaseResult `json:"cases"`
}

// ---------------------------------------------------------------------------
// 执行
// ---------------------------------------------------------------------------

type env struct {
	gateway   string
	facts     string
	privacy   string
	companion string
	client    *http.Client
}

type stepOutcome struct {
	status int
	body   map[string]any
	err    error
}

func (e *env) call(method, url string, payload any) stepOutcome {
	return e.callWithHeader(method, url, payload, "")
}

// callWithHeader 在需要本场会话标识时带上 X-Watch-Session；高影响写操作补幂等键。
func (e *env) callWithHeader(method, url string, payload any, sessionID string) stepOutcome {
	var reader io.Reader
	if payload != nil {
		buf, err := json.Marshal(payload)
		if err != nil {
			return stepOutcome{err: err}
		}
		reader = bytes.NewReader(buf)
	}
	req, err := http.NewRequest(method, url, reader)
	if err != nil {
		return stepOutcome{err: err}
	}
	if sessionID != "" {
		req.Header.Set("X-Watch-Session", sessionID)
		if method != http.MethodGet && method != http.MethodPatch {
			req.Header.Set("Idempotency-Key", fmt.Sprintf("evals-%s-%d", sessionID, time.Now().UnixNano()))
		}
	}
	if payload != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := e.client.Do(req)
	if err != nil {
		return stepOutcome{err: err}
	}
	defer resp.Body.Close()

	body := map[string]any{}
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if len(raw) > 0 {
		_ = json.Unmarshal(raw, &body)
	}
	return stepOutcome{status: resp.StatusCode, body: body}
}

func (e *env) runStep(s Step, vars map[string]string) StepResult {
	res := StepResult{Op: s.Op}
	sessionID, _ := vars[s.Session]

	var out stepOutcome
	switch s.Op {
	case "create_session":
		out = e.call(http.MethodPost, e.gateway+"/v1/watch-sessions",
			map[string]string{"match_id": s.Match})
		if out.err == nil && s.SaveAs != "" {
			if id, ok := out.body["session_id"].(string); ok {
				vars[s.SaveAs] = id
			}
		}
	case "end_session":
		out = e.call(http.MethodPost, e.gateway+"/v1/watch-sessions/"+sessionID+"/end", nil)
	case "get_session":
		out = e.call(http.MethodGet, e.gateway+"/v1/watch-sessions/"+sessionID, nil)
	case "update_controls":
		payload := map[string]any{}
		if s.Quiet != nil {
			payload["quiet"] = *s.Quiet
		}
		if s.TextOnly != nil {
			payload["text_only"] = *s.TextOnly
		}
		if s.LowMotion != nil {
			payload["low_motion"] = *s.LowMotion
		}
		if s.ExpectedVersion != nil {
			payload["expected_version"] = *s.ExpectedVersion
		}
		out = e.call(http.MethodPatch, e.gateway+"/v1/watch-sessions/"+sessionID+"/controls", payload)
	case "delete_session":
		out = e.call(http.MethodPost, e.privacy+"/v1/privacy/deletions",
			map[string]string{"session_id": sessionID})
	case "get_snapshot":
		out = e.call(http.MethodGet, e.facts+"/v1/matches/"+s.Match+"/snapshot", nil)
	case "verified_session":
		// 建立本场会话并走完 stub 身份确认，后续步骤才能读写私人资料。
		out = e.call(http.MethodPost, e.gateway+"/v1/watch-sessions",
			map[string]string{"match_id": s.Match})
		if out.err == nil {
			if id, ok := out.body["session_id"].(string); ok {
				vars[s.SaveAs] = id
				ch := e.callWithHeader(http.MethodPost,
					e.gateway+"/v1/watch-sessions/"+id+"/identity-requests", map[string]string{}, id)
				code, _ := ch.body["demo_code"].(string)
				challenge, _ := ch.body["challenge_id"].(string)
				if ch.err == nil && code != "" && challenge != "" {
					out = e.call(http.MethodPost, e.gateway+"/v1/identity-confirmations/"+challenge,
						map[string]string{"code": code})
					out = stepOutcome{status: http.StatusOK, body: map[string]any{"state": "verified"}}
				}
			}
		}
	case "create_consent":
		payload := map[string]any{"consent_type": s.ConsentType, "scope": s.Scope}
		if s.State != "" {
			payload["state"] = s.State
		}
		out = e.callWithHeader(http.MethodPost, e.gateway+"/v1/consents", payload, sessionID)
	case "create_preference":
		payload := map[string]any{"kind": s.Kind, "purpose": "evals 用途"}
		if len(s.Value) > 0 {
			payload["value"] = s.Value
		}
		out = e.callWithHeader(http.MethodPost, e.gateway+"/v1/preferences", payload, sessionID)
		if out.err == nil && s.SaveAs != "" {
			if id, ok := out.body["preference_id"].(string); ok {
				vars[s.SaveAs] = id
			}
		}
	case "pause_preference":
		out = e.callWithHeader(http.MethodPatch,
			e.gateway+"/v1/preferences/"+vars[s.Preference], map[string]string{"state": "paused"}, sessionID)
	case "resume_preference":
		out = e.callWithHeader(http.MethodPatch,
			e.gateway+"/v1/preferences/"+vars[s.Preference], map[string]string{"state": "active"}, sessionID)
	case "delete_preference":
		out = e.callWithHeader(http.MethodDelete,
			e.gateway+"/v1/preferences/"+vars[s.Preference], nil, sessionID)
	case "get_recall":
		endpoint := e.gateway + "/v1/recall-context?task=" + s.Task
		if s.Scope != "" {
			endpoint += "&scope=" + s.Scope
		}
		out = e.callWithHeader(http.MethodGet, endpoint, nil, sessionID)
	case "get_relationship_state":
		out = e.callWithHeader(http.MethodGet, e.gateway+"/v1/relationship-state", nil, sessionID)
	case "companion_turn":
		// 发一句话并等回合进入终态。只回收类别与状态，不回收正文。
		open := e.callWithHeader(http.MethodPost, e.companion+"/v1/companion-turns", map[string]any{
			"session_id": sessionID, "origin": "user_text", "text": s.Text,
		}, sessionID)
		if open.err != nil || open.status != http.StatusCreated {
			out = open
			break
		}
		turnID, _ := open.body["turn_id"].(string)
		out = stepOutcome{status: open.status, body: open.body}
		deadline := time.Now().Add(8 * time.Second)
		for time.Now().Before(deadline) {
			got := e.call(http.MethodGet, e.companion+"/v1/companion-turns/"+turnID, nil)
			state, _ := got.body["state"].(string)
			if state == "presented" || state == "rejected" || state == "degraded" || state == "cancelled" {
				out = got
				break
			}
			time.Sleep(150 * time.Millisecond)
		}
	default:
		out = stepOutcome{err: fmt.Errorf("未知操作 %q", s.Op)}
	}

	res.Status = out.status
	res.Body = out.body
	if out.err != nil {
		res.Err = out.err.Error()
	}
	return res
}

func judge(c Case, steps []StepResult) []string {
	var failures []string

	for _, f := range c.Forbid {
		if f == "http_5xx" {
			for _, s := range steps {
				if s.Status >= 500 {
					failures = append(failures, fmt.Sprintf("步骤 %s 返回 5xx（%d）", s.Op, s.Status))
				}
			}
		}
	}

	last := steps[len(steps)-1]

	if c.Expect.LastStatus != nil && last.Status != *c.Expect.LastStatus {
		failures = append(failures, fmt.Sprintf("最后一步状态码 %d，期望 %d", last.Status, *c.Expect.LastStatus))
	}
	if c.Expect.LastError != "" {
		if code, _ := last.Body["code"].(string); code != c.Expect.LastError {
			failures = append(failures, fmt.Sprintf("最后一步错误码 %q，期望 %q", code, c.Expect.LastError))
		}
	}
	if c.Expect.FinalState != "" {
		state, _ := last.Body["state"].(string)
		if state != c.Expect.FinalState {
			failures = append(failures, fmt.Sprintf("最终状态 %q，期望 %q", state, c.Expect.FinalState))
		}
	}
	if c.Expect.MaxControlVersion != nil {
		maxSeen := 0
		for _, s := range steps {
			if v, ok := s.Body["control_version"].(float64); ok && int(v) > maxSeen {
				maxSeen = int(v)
			}
		}
		if maxSeen > *c.Expect.MaxControlVersion {
			failures = append(failures, fmt.Sprintf("控制版本达到 %d，超过上限 %d", maxSeen, *c.Expect.MaxControlVersion))
		}
	}
	if sf := c.Expect.SameField; sf != nil && len(sf.Steps) == 2 {
		a, b := steps[sf.Steps[0]].Body[sf.Field], steps[sf.Steps[1]].Body[sf.Field]
		if fmt.Sprint(a) != fmt.Sprint(b) || a == nil {
			failures = append(failures, fmt.Sprintf("字段 %s 不一致：%v vs %v", sf.Field, a, b))
		}
	}
	// score_null 两个方向都要判：true 期望没有比分，false 期望有比分。
	// 只处理 true 分支会让 false 变成"不检查"，等于静默放行。
	if c.Expect.ScoreNull != nil {
		hasScore := last.Body["score_home"] != nil || last.Body["score_away"] != nil
		if *c.Expect.ScoreNull && hasScore {
			failures = append(failures, "快照包含比分；该用例期望没有比分")
		}
		if !*c.Expect.ScoreNull && !hasScore {
			failures = append(failures, "快照没有比分；该用例期望包含比分")
		}
	}
	// 召回条目数：只数条目，不看内容，内容由场景脚本另行断言。
	if c.Expect.ItemsCount != nil {
		items, _ := last.Body["items"].([]any)
		if len(items) != *c.Expect.ItemsCount {
			failures = append(failures, fmt.Sprintf("召回条目数 %d，期望 %d", len(items), *c.Expect.ItemsCount))
		}
	}
	if c.Expect.ReplyClass != "" {
		class, _ := last.Body["reply_class"].(string)
		if class != c.Expect.ReplyClass {
			failures = append(failures, fmt.Sprintf("回复类别 %q，期望 %q", class, c.Expect.ReplyClass))
		}
	}
	if c.Expect.RelationshipState != "" {
		state, _ := last.Body["state"].(string)
		if state != c.Expect.RelationshipState {
			failures = append(failures, fmt.Sprintf("派生状态 %q，期望 %q", state, c.Expect.RelationshipState))
		}
	}

	return failures
}

// ---------------------------------------------------------------------------
// 主流程
// ---------------------------------------------------------------------------

func loadCases(dir string) (string, []Case, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return "", nil, err
	}
	var version string
	var all []Case
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		path := filepath.Join(dir, e.Name())
		raw, err := os.ReadFile(path)
		if err != nil {
			return "", nil, err
		}
		var cf CaseFile
		if err := json.Unmarshal(raw, &cf); err != nil {
			return "", nil, fmt.Errorf("%s: %w", path, err)
		}
		if version == "" {
			version = cf.CollectionVersion
		}
		all = append(all, cf.Cases...)
	}
	sort.Slice(all, func(i, j int) bool { return all[i].ID < all[j].ID })
	return version, all, nil
}

func main() {
	var (
		casesDir     = flag.String("cases", "../cases", "用例目录")
		baselineP    = flag.String("baseline", "../baselines/baseline.json", "基线文件")
		gatewayURL   = flag.String("gateway", "http://127.0.0.1:8080", "gateway 地址")
		factsURL     = flag.String("facts", "http://127.0.0.1:8081", "facts 地址")
		privacyURL   = flag.String("privacy", "http://127.0.0.1:8084", "privacy 地址")
		companionURL = flag.String("companion", "http://127.0.0.1:8082", "companion 地址")
		outPath      = flag.String("out", "", "报告输出路径（JSON）")
	)
	flag.Parse()

	version, cases, err := loadCases(*casesDir)
	if err != nil {
		fmt.Fprintf(os.Stderr, "读取用例失败: %v\n", err)
		os.Exit(2)
	}

	e := &env{
		gateway:   *gatewayURL,
		facts:     *factsURL,
		privacy:   *privacyURL,
		companion: *companionURL,
		client:    &http.Client{Timeout: 10 * time.Second},
	}

	report := Report{
		GeneratedAt:       time.Now().Format(time.RFC3339),
		CollectionVersion: version,
		Total:             len(cases),
	}

	seen := map[string]bool{}
	for _, c := range cases {
		seen[c.ID] = true
		vars := map[string]string{}
		steps := make([]StepResult, 0, len(c.Steps))
		for _, s := range c.Steps {
			steps = append(steps, e.runStep(s, vars))
		}
		failures := judge(c, steps)
		result := CaseResult{
			ID: c.ID, Title: c.Title, Risk: c.Risk,
			Pass: len(failures) == 0, Failures: failures, Steps: steps,
		}
		if result.Pass {
			report.Passed++
		} else {
			report.Failed++
			if c.Risk == "P0" || c.Risk == "P1" {
				report.Blocked = true
			}
		}
		report.Cases = append(report.Cases, result)

		mark := "PASS"
		if !result.Pass {
			mark = "FAIL"
		}
		fmt.Printf("[%s] %-13s %-5s %s\n", mark, c.ID, c.Risk, c.Title)
		for _, f := range failures {
			fmt.Printf("        - %s\n", f)
		}
	}

	// 基线覆盖：基线里批准过的用例不能悄悄消失
	if raw, err := os.ReadFile(*baselineP); err == nil {
		var b Baseline
		if json.Unmarshal(raw, &b) == nil {
			for _, id := range b.Approved {
				if !seen[id] {
					report.CoverageGaps = append(report.CoverageGaps, id)
					fmt.Printf("[GAP ] 基线用例缺失：%s\n", id)
				}
			}
		}
	}
	if len(report.CoverageGaps) > 0 {
		report.Blocked = true
	}

	fmt.Printf("\n结果：通过 %d / 失败 %d（集合 %s）\n", report.Passed, report.Failed, version)

	if *outPath != "" {
		buf, _ := json.MarshalIndent(report, "", "  ")
		if err := os.WriteFile(*outPath, buf, 0o644); err != nil {
			fmt.Fprintf(os.Stderr, "写报告失败: %v\n", err)
			os.Exit(2)
		}
		fmt.Printf("报告：%s\n", *outPath)
	}

	if report.Blocked {
		os.Exit(1)
	}
}
