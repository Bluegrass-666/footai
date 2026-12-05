package main

import "testing"

func intPtr(v int) *int    { return &v }
func boolPtr(v bool) *bool { return &v }

func TestJudgeReplyTextAssertions(t *testing.T) {
	c := Case{Expected: Expect{
		ReplyMinChars:    intPtr(15),
		ReplyMaxChars:    intPtr(22),
		ReplyNotContains: []string{"这条信息还在核对"},
	}}
	steps := []StepResult{{Body: map[string]any{"reply_text": "这场我们慢慢看，别急着下结论。"}}}
	if failures := judge(c, steps); len(failures) != 0 {
		t.Fatalf("合格短回应不应失败: %v", failures)
	}

	steps[0].Body["reply_text"] = "这条信息还在核对"
	if failures := judge(c, steps); len(failures) == 0 {
		t.Fatal("固定文案应被拦截")
	}

	steps[0].Body["reply_text"] = "太短"
	if failures := judge(c, steps); len(failures) == 0 {
		t.Fatal("少于 15 字应被拦截")
	}

	steps[0].Body["reply_text"] = "这句话明显超过了二十二个汉字的上限所以应该被长度断言拦下来"
	if failures := judge(c, steps); len(failures) == 0 {
		t.Fatal("超过 22 字应被拦截")
	}
}

func TestJudgeReplyDifferentFromPrevious(t *testing.T) {
	c := Case{Expected: Expect{ReplyDifferentFromPrevious: boolPtr(true)}}
	steps := []StepResult{
		{Body: map[string]any{"reply_text": "第一句回应"}},
		{Body: map[string]any{"reply_text": "第二句回应"}},
	}
	if failures := judge(c, steps); len(failures) != 0 {
		t.Fatalf("相邻不同回应不应失败: %v", failures)
	}

	steps[1].Body["reply_text"] = "第一句回应"
	if failures := judge(c, steps); len(failures) == 0 {
		t.Fatal("相邻完全相同应被拦截")
	}
}
