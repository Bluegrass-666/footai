package recall

import (
	"encoding/json"
	"testing"
	"time"
)

func TestEligible(t *testing.T) {
	now := time.Date(2026, 11, 28, 20, 0, 0, 0, time.UTC)
	future := now.Add(time.Hour)
	past := now.Add(-time.Hour)

	cases := []struct {
		name string
		obj  Object
		task Task
		want bool
	}{
		{"有效表达偏好", Object{Kind: KindInfoDensity, Active: true, Consented: true}, TaskGeneral, true},
		{"已暂停", Object{Kind: KindInfoDensity, Active: false, Consented: true}, TaskGeneral, false},
		{"有屏障", Object{Kind: KindInfoDensity, Active: true, Tombstoned: true, Consented: true}, TaskGeneral, false},
		{"未到期", Object{Kind: KindInfoDensity, Active: true, Consented: true, ExpiresAt: &future}, TaskGeneral, true},
		{"已到期", Object{Kind: KindInfoDensity, Active: true, Consented: true, ExpiresAt: &past}, TaskGeneral, false},
		{"主队偏好用于查事实", Object{Kind: KindTeamPreference, Active: true, Consented: true}, TaskFactLookup, true},
		{"主队偏好用于偏好任务", Object{Kind: KindTeamPreference, Active: true, Consented: true}, TaskPreferenceUse, false},
		{"共同记录不能断言事实", Object{Kind: KindSharedRecord, Active: true, Consented: true}, TaskFactLookup, false},
		{"共同记录可用于一般任务", Object{Kind: KindSharedRecord, Active: true, Consented: true}, TaskGeneral, true},
		{"未知类别不召回", Object{Kind: "unknown", Active: true, Consented: true}, TaskGeneral, false},
		{"许可已撤回", Object{Kind: KindInfoDensity, Active: true, Consented: false}, TaskGeneral, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := Eligible(tc.obj, tc.task, now); got != tc.want {
				t.Fatalf("Eligible = %v, want %v", got, tc.want)
			}
		})
	}
}

func TestValidTaskFallsBackToGeneral(t *testing.T) {
	for _, in := range []string{"", "unknown", "FACT_LOOKUP"} {
		if got := ValidTask(in); got != TaskGeneral {
			t.Fatalf("ValidTask(%q) = %q, want general", in, got)
		}
	}
	if got := ValidTask("fact_lookup"); got != TaskFactLookup {
		t.Fatalf("ValidTask 未保持已知任务：%q", got)
	}
}

func TestBuildFiltersAndSorts(t *testing.T) {
	now := time.Now()
	objs := []Object{
		{Kind: KindSoundMode, Value: json.RawMessage(`{"mode":"text_only"}`), Purpose: "保持文字", Active: true, Consented: true},
		{Kind: KindInfoDensity, Value: json.RawMessage(`{"level":"low"}`), Purpose: "信息密度", Active: true, Consented: true},
		{Kind: KindTeamPreference, Value: json.RawMessage(`{"team_id":"t"}`), Purpose: "主队", Active: false, Consented: true},
	}
	items := Build(objs, TaskGeneral, now)
	if len(items) != 2 {
		t.Fatalf("召回条目数 = %d, want 2", len(items))
	}
	if items[0].Kind != KindInfoDensity || items[1].Kind != KindSoundMode {
		t.Fatalf("排序不稳定：%v, %v", items[0].Kind, items[1].Kind)
	}
	for _, it := range items {
		if it.RecalledBecause == "" {
			t.Fatalf("%s 缺少来源说明", it.Kind)
		}
		if !it.NeedsReview {
			t.Fatalf("%s 未设置到期时应标记需复核", it.Kind)
		}
	}
}

// 召回条目不得带对话原文，字段集合必须等于白名单。
func TestItemJSONKeysAreWhitelisted(t *testing.T) {
	now := time.Now()
	items := Build([]Object{
		{Kind: KindInfoDensity, Value: json.RawMessage(`{"level":"low"}`), Purpose: "信息密度", Active: true, Consented: true},
	}, TaskGeneral, now)
	raw, err := json.Marshal(items[0])
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	want := map[string]bool{
		"kind": true, "value": true, "purpose": true,
		"recalled_because": true, "expires_at": true, "needs_review": true,
	}
	for k := range decoded {
		if !want[k] {
			t.Fatalf("召回条目出现白名单外字段 %q", k)
		}
	}
	for _, banned := range []string{"text", "conversation", "transcript", "prompt"} {
		if _, ok := decoded[banned]; ok {
			t.Fatalf("召回条目出现禁止字段 %q", banned)
		}
	}
}
