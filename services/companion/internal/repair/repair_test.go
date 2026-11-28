package repair

import (
	"strings"
	"testing"
)

func TestOrderIsFixed(t *testing.T) {
	want := []Step{Stopped, Acknowledged, Retracted, ControlsOffered, MinimalClue, CapabilityReduced}
	got := Order()
	if len(got) != len(want) {
		t.Fatalf("步数 %d, want %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("第 %d 步 = %s, want %s", i, got[i], want[i])
		}
	}
}

func TestAdvanceThroughAllSteps(t *testing.T) {
	r := New()
	for i := 0; i < len(Order()); i++ {
		r.Advance(true, "")
	}
	if !r.Complete() {
		t.Fatalf("六步全部成功后应完成：%+v", r)
	}
	if len(r.Done) != len(Order()) {
		t.Fatalf("完成步数不符：%+v", r.Done)
	}
}

func TestFailureStopsInPlace(t *testing.T) {
	r := New()
	r.Advance(true, "") // stopped -> acknowledged
	r.Advance(false, "retract_failed")
	if !r.Failed || r.Current != Acknowledged {
		t.Fatalf("失败应停在当前步：%+v", r)
	}
	// 失败后不再推进，也不会跳到完成。
	r.Advance(true, "")
	if r.Complete() {
		t.Fatalf("失败后不得被视为修复完成")
	}
	if got := Copy(r.Current, false); !strings.Contains(got, "停在") {
		t.Fatalf("失败文案应说明停在哪一步：%q", got)
	}
}

func TestCopyDoesNotAskForForgiveness(t *testing.T) {
	text := Copy(Stopped, true)
	for _, banned := range []string{"原谅", "对不起", "太在乎", "别生气", "我很难过"} {
		if strings.Contains(text, banned) {
			t.Fatalf("修复文案不得出现 %q：%s", banned, text)
		}
	}
	if !strings.Contains(text, "结束本场") {
		t.Fatalf("修复文案必须给出控制入口：%s", text)
	}
}
