package main

import (
	"testing"

	"example.com/football-companion/services/director/internal/source"
)

func intPtr(v int) *int { return &v }

func TestParseFactVersion(t *testing.T) {
	v, err := parseFactVersion("fact-v9")
	if err != nil || v != 9 {
		t.Fatalf("解析失败: %v %v", v, err)
	}
	if _, err := parseFactVersion("fact-vx"); err == nil {
		t.Fatal("非法版本应报错")
	}
}

func TestScoreIncreased(t *testing.T) {
	if !scoreIncreased(intPtr(1), intPtr(0), intPtr(2), intPtr(0)) {
		t.Fatal("主队进球应识别为比分增加")
	}
	if !scoreIncreased(intPtr(1), intPtr(0), intPtr(1), intPtr(1)) {
		t.Fatal("客队进球应识别为比分增加")
	}
	if scoreIncreased(intPtr(2), intPtr(1), intPtr(2), intPtr(1)) {
		t.Fatal("比分不变不应触发")
	}
	if scoreIncreased(nil, nil, intPtr(1), intPtr(0)) {
		t.Fatal("缺基线不应触发")
	}
}

func TestProactiveCopy(t *testing.T) {
	goal := source.RecentChange{Slot: "goal_event", Status: "confirmed"}
	if got := proactiveCopyFor(goal, intPtr(2), intPtr(1)); got != "进球确认了，主队 2:1 客队。" {
		t.Fatalf("进球文案不对: %s", got)
	}

	redTeam := "home"
	red := source.RecentChange{Slot: "card_event", Status: "confirmed",
		Team: &redTeam, Detail: &source.EventDetail{Card: "red"}}
	if got := proactiveCopyFor(red, nil, nil); got != "主队吃到红牌。" {
		t.Fatalf("红牌文案不对: %s", got)
	}

	pen := source.RecentChange{Slot: "referee_decision", Status: "confirmed",
		Detail: &source.EventDetail{Decision: "penalty_awarded"}}
	if got := proactiveCopyFor(pen, nil, nil); got != "判了点球，场上。" {
		t.Fatalf("点球文案不对: %s", got)
	}

	corr := source.RecentChange{Slot: "goal_event", Status: "corrected"}
	if got := proactiveCopyFor(corr, intPtr(1), intPtr(1)); got != "此前那条已更正，现比分 1:1。" {
		t.Fatalf("更正文案不对: %s", got)
	}

	ret := source.RecentChange{Slot: "goal_event", Status: "retracted"}
	if got := proactiveCopyFor(ret, nil, nil); got != "此前那条已撤回。" {
		t.Fatalf("撤回文案不对: %s", got)
	}
}

func TestClassifyKeyEvents(t *testing.T) {
	all := map[string]bool{"goal": true, "key_decision": true, "substitution": true, "correction": true}

	goal := source.RecentChange{EventKey: "g", Slot: "goal_event", Status: "confirmed"}
	if c, ok := classify(goal, all); !ok || c.category != "goal" || c.priority != 4 {
		t.Fatalf("进球分类不对: %+v %v", c, ok)
	}

	red := source.RecentChange{EventKey: "r", Slot: "card_event", Status: "confirmed",
		Detail: &source.EventDetail{Card: "red"}}
	if c, ok := classify(red, all); !ok || c.category != "key_decision" {
		t.Fatalf("红牌分类不对: %+v %v", c, ok)
	}

	yellow := source.RecentChange{EventKey: "y", Slot: "card_event", Status: "confirmed",
		Detail: &source.EventDetail{Card: "yellow"}}
	if _, ok := classify(yellow, all); ok {
		t.Fatal("黄牌不应触发")
	}

	pen := source.RecentChange{EventKey: "p", Slot: "referee_decision", Status: "confirmed",
		Detail: &source.EventDetail{Decision: "penalty_awarded"}}
	if c, ok := classify(pen, all); !ok || c.category != "key_decision" {
		t.Fatalf("判罚分类不对: %+v %v", c, ok)
	}

	sub := source.RecentChange{EventKey: "s", Slot: "substitution", Status: "confirmed",
		Detail: &source.EventDetail{PlayerIn: "A", PlayerOut: "B"}}
	if c, ok := classify(sub, all); !ok || c.category != "substitution" || c.priority != 2 {
		t.Fatalf("换人分类不对: %+v %v", c, ok)
	}
	if _, ok := classify(sub, map[string]bool{"goal": true}); ok {
		t.Fatal("未授权 substitution 不应触发")
	}

	corr := source.RecentChange{EventKey: "g", Slot: "goal_event", Status: "corrected"}
	if c, ok := classify(corr, all); !ok || c.category != "correction" {
		t.Fatalf("更正分类不对: %+v %v", c, ok)
	}
	if _, ok := classify(corr, map[string]bool{"goal": true}); ok {
		t.Fatal("未授权 correction 不应触发")
	}
}
