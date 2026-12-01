package httpapi

import (
	"reflect"
	"testing"
)

func TestSplitSegments(t *testing.T) {
	cases := []struct {
		in   string
		want []string
	}{
		{"这场目前一比零，主队领先。", []string{"这场目前一比零，", "主队领先。"}},
		{"没有标点的一句话", []string{"没有标点的一句话"}},
		{"一，二，三。", []string{"一，", "二，", "三。"}},
		{"一，二，三，四。", []string{"一，", "二，", "三，四。"}},
		{"5比0，赢了。", []string{"5比0，", "赢了。"}},
		{"", nil},
	}
	for _, c := range cases {
		got := SplitSegments(c.in)
		if !reflect.DeepEqual(got, c.want) {
			t.Fatalf("SplitSegments(%q) = %#v，期望 %#v", c.in, got, c.want)
		}
	}
}
