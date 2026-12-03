package main

import "testing"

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
	if got := proactiveCopy(intPtr(2), intPtr(1)); got != "进球确认了，主队 2:1 客队。" {
		t.Fatalf("文案不对: %s", got)
	}
	if got := proactiveCopy(nil, nil); got != "进球确认了，比分还在核对。" {
		t.Fatalf("无比分文案不对: %s", got)
	}
}
