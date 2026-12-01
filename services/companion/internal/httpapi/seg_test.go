package httpapi

import "testing"

func TestIsLastSegment(t *testing.T) {
	if isLastSegment(map[string]any{"segment_index": 0, "segment_count": 2}) {
		t.Fatal("第 0 段不应被判为最后一段")
	}
	if !isLastSegment(map[string]any{"segment_index": 1, "segment_count": 2}) {
		t.Fatal("第 1 段应为最后一段")
	}
	if !isLastSegment(map[string]any{}) {
		t.Fatal("缺字段应按单段处理")
	}
}
