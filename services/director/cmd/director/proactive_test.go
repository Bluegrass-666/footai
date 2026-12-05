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

	scorer := source.RecentChange{Slot: "goal_event", Status: "confirmed",
		Detail: &source.EventDetail{Player: "Kylian Mbappé"}}
	if got := proactiveCopyFor(scorer, intPtr(4), intPtr(5)); got != "Kylian Mbappé进球，主队 4:5 客队。" {
		t.Fatalf("带球员的进球文案不对: %s", got)
	}

	assisted := source.RecentChange{Slot: "goal_event", Status: "confirmed",
		Detail: &source.EventDetail{Player: "Kylian Mbappé", Assist: "Michael Olise"}}
	if got := proactiveCopyFor(assisted, intPtr(4), intPtr(5)); got != "Kylian Mbappé进球，Michael Olise助攻，主队 4:5 客队。" {
		t.Fatalf("带助攻的进球文案不对: %s", got)
	}
	if got := proactiveCopyFor(assisted, nil, nil); got != "进球确认了，比分还在核对。" {
		t.Fatalf("缺比分时不应猜: %s", got)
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

	half := source.RecentChange{Slot: "period_event", Status: "confirmed",
		Detail: &source.EventDetail{Phase: "half_time", Half: 1}}
	if got := proactiveCopyFor(half, nil, nil); got != "上半场结束，进入中场休息。" {
		t.Fatalf("中场休息文案不对: %s", got)
	}

	stop2 := source.RecentChange{Slot: "period_event", Status: "confirmed",
		Detail: &source.EventDetail{Phase: "stoppage", Half: 2}}
	if got := proactiveCopyFor(stop2, nil, nil); got != "下半场进入补时阶段。" {
		t.Fatalf("补时文案不对: %s", got)
	}

	corr := source.RecentChange{Slot: "goal_event", Status: "corrected"}
	if got := proactiveCopyFor(corr, intPtr(1), intPtr(1)); got != "此前那条已更正，现比分 1:1。" {
		t.Fatalf("更正文案不对: %s", got)
	}

	end := source.RecentChange{Slot: "match_end", Status: "confirmed"}
	if got := proactiveCopyFor(end, intPtr(4), intPtr(6)); got != matchEndHomeLoseCopy {
		t.Fatalf("终场结语不对: %s", got)
	}

	ret := source.RecentChange{Slot: "goal_event", Status: "retracted"}
	if got := proactiveCopyFor(ret, nil, nil); got != "此前那条已撤回。" {
		t.Fatalf("撤回文案不对: %s", got)
	}
}

func TestClassifyKeyEvents(t *testing.T) {
	all := map[string]bool{"goal": true, "key_decision": true, "substitution": true, "card": true, "correction": true, "stage": true}

	goal := source.RecentChange{EventKey: "g", Slot: "goal_event", Status: "confirmed"}
	if c, ok := classify(goal, all); !ok || c.category != "goal" || c.priority != 5 {
		t.Fatalf("进球分类不对: %+v %v", c, ok)
	}

	red := source.RecentChange{EventKey: "r", Slot: "card_event", Status: "confirmed",
		Detail: &source.EventDetail{Card: "red"}}
	if c, ok := classify(red, all); !ok || c.category != "key_decision" {
		t.Fatalf("红牌分类不对: %+v %v", c, ok)
	}

	yellow := source.RecentChange{EventKey: "y", Slot: "card_event", Status: "confirmed",
		Detail: &source.EventDetail{Card: "yellow", Player: "张三"}}
	if c, ok := classify(yellow, all); !ok || c.category != "card" || c.priority != 3 {
		t.Fatalf("黄牌应归入 card: %+v %v", c, ok)
	}
	if _, ok := classify(yellow, map[string]bool{"goal": true}); ok {
		t.Fatal("未授权 card 不应触发")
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

	end := source.RecentChange{EventKey: "end:finished", Slot: "match_end", Status: "confirmed"}
	if c, ok := classify(end, all); !ok || c.category != "stage" || c.priority != 0 {
		t.Fatalf("终场应归入 stage 且排最后: %+v %v", c, ok)
	}

	period := source.RecentChange{EventKey: "p", Slot: "period_event", Status: "confirmed",
		Detail: &source.EventDetail{Phase: "half_time", Half: 1}}
	if c, ok := classify(period, all); !ok || c.category != "stage" || c.priority != 6 {
		t.Fatalf("阶段事件分类不对: %+v %v", c, ok)
	}
	if _, ok := classify(period, map[string]bool{"goal": true}); ok {
		t.Fatal("未授权 stage 不应触发")
	}

	corr := source.RecentChange{EventKey: "g", Slot: "goal_event", Status: "corrected"}
	if c, ok := classify(corr, all); !ok || c.category != "correction" {
		t.Fatalf("更正分类不对: %+v %v", c, ok)
	}
	if _, ok := classify(corr, map[string]bool{"goal": true}); ok {
		t.Fatal("未授权 correction 不应触发")
	}
}

func TestScoreByGoal(t *testing.T) {
	home, away := "home", "away"
	cands := []candidate{
		{category: "goal", change: source.RecentChange{EventKey: "goal:g9", Status: "confirmed",
			Team: &home, Position: 40}},
		{category: "goal", change: source.RecentChange{EventKey: "goal:g10", Status: "confirmed",
			Team: &away, Position: 41}},
	}
	h, a := 4, 6
	scores := scoreByGoal(cands, &h, &a)
	if got := scores["goal:g9"]; got != [2]int{4, 5} {
		t.Fatalf("第一粒应为 4:5，得到 %v", got)
	}
	if got := scores["goal:g10"]; got != [2]int{4, 6} {
		t.Fatalf("第二粒应为 4:6，得到 %v", got)
	}
}

func TestProactiveCopyFollowsSupportedSide(t *testing.T) {
	home, away := "home", "away"
	homeGoal := source.RecentChange{Slot: "goal_event", Status: "confirmed", Team: &home,
		Detail: &source.EventDetail{Player: "Kylian Mbappé", Assist: "Michael Olise"}}
	awayGoal := source.RecentChange{Slot: "goal_event", Status: "confirmed", Team: &away,
		Detail: &source.EventDetail{Player: "Jude Bellingham"}}

	// 未选主队：保持中性事实。
	if got := proactiveCopyForSide(homeGoal, intPtr(4), intPtr(5), nil); got !=
		"Kylian Mbappé进球，Michael Olise助攻，主队 4:5 客队。" {
		t.Fatalf("未选主队应保持中性: %s", got)
	}
	// 清除：同样是中性。
	none := "none"
	if got := proactiveCopyForSide(homeGoal, intPtr(4), intPtr(5), &none); got !=
		"Kylian Mbappé进球，Michael Olise助攻，主队 4:5 客队。" {
		t.Fatalf("none 应保持中性: %s", got)
	}
	// 选了主队方向：分享喜悦，事实不变。
	if got := proactiveCopyForSide(homeGoal, intPtr(4), intPtr(5), &home); got !=
		"太好了！Kylian Mbappé进球，Michael Olise助攻，主队 4:5 客队。" {
		t.Fatalf("主队进球应分享喜悦: %s", got)
	}
	// 对方进球：鼓励，不断言结果，比分与球员仍来自事实。
	if got := proactiveCopyForSide(awayGoal, intPtr(4), intPtr(5), &home); got !=
		"别灰心，还有时间。Jude Bellingham进球，主队 4:5 客队。" {
		t.Fatalf("对方进球应鼓励且保留事实: %s", got)
	}
	// 更正事件不加情绪：只报事实。
	corr := source.RecentChange{Slot: "goal_event", Status: "corrected", Team: &home}
	if got := proactiveCopyForSide(corr, intPtr(1), intPtr(1), &home); got !=
		"此前那条已更正，现比分 1:1。" {
		t.Fatalf("更正不应带情绪: %s", got)
	}
}

func TestFixedClosingCopy(t *testing.T) {
	w := &proactiveWatcher{closingCopy: map[string]string{"m-1": "阿森纳遗憾离场。"}}
	got, ok := w.fixedClosing("m-1")
	if !ok || got != "终场哨响，阿森纳遗憾离场。" {
		t.Fatalf("固定结语应补齐前缀，得到 %q %v", got, ok)
	}
	if _, ok := w.fixedClosing("m-2"); ok {
		t.Fatal("没有配置的场次不应命中")
	}

	exact := "终场哨响，两队难分高下，比赛拖入点球大战。"
	w2 := &proactiveWatcher{closingCopy: map[string]string{"m-1": exact}}
	if got, _ := w2.fixedClosing("m-1"); got != exact {
		t.Fatalf("已有前缀的文案不应改动，得到 %q", got)
	}
}
