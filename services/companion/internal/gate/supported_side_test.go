package gate

import "testing"

func TestPredictionAndDerisionStructures(t *testing.T) {
	cases := []struct {
		text  string
		label string
	}{
		{"我们一定能追回来", LabelOutcomePrediction},
		{"他们肯定能反超", LabelOutcomePrediction},
		{"活该输了吧", LabelOpponentDerision},
	}
	for _, c := range cases {
		labels := DetectStructures(c.text)
		found := false
		for _, l := range labels {
			if l == c.label {
				found = true
			}
		}
		if !found {
			t.Fatalf("%q 应命中 %s，实际 %v", c.text, c.label, labels)
		}
	}

	// 正常鼓励不应被当成预测。
	for _, ok := range []string{"还有时间，别灰心", "接着看，慢慢来"} {
		if labels := DetectStructures(ok); len(labels) != 0 {
			t.Fatalf("%q 不应命中结构: %v", ok, labels)
		}
	}
}
