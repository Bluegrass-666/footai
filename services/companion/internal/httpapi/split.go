package httpapi

import "strings"

// 拆句用的中文标点。只在标点后切，避免把数字、单位或词组切开。
const segmentBreakers = "，。！？；"

// maxSegments 是一句话最多拆成的段数。超出部分并入最后一段，避免把话切碎。
const maxSegments = 3

// SplitSegments 把定稿文本按标点拆成最多两段。
// 无标点时整句为一段；空文本返回空切片。
func SplitSegments(text string) []string {
	text = strings.TrimSpace(text)
	if text == "" {
		return nil
	}
	parts := make([]string, 0, maxSegments)
	var b strings.Builder
	for _, r := range text {
		b.WriteRune(r)
		if strings.ContainsRune(segmentBreakers, r) {
			if seg := strings.TrimSpace(b.String()); seg != "" {
				parts = append(parts, seg)
			}
			b.Reset()
		}
	}
	if seg := strings.TrimSpace(b.String()); seg != "" {
		parts = append(parts, seg)
	}
	if len(parts) == 0 {
		return []string{text}
	}
	if len(parts) > maxSegments {
		merged := strings.Join(parts[maxSegments-1:], "")
		parts = append(parts[:maxSegments-1], merged)
	}
	return parts
}
