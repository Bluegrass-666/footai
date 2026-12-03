package httpapi

import (
	"testing"
	"time"

	"example.com/football-companion/services/companion/internal/factsclient"
)

func intPtr(v int) *int { return &v }

func TestValidRecapBounds(t *testing.T) {
	if !validRecap("本场结束了。比分 2:1，王五换下赵六。") {
		t.Fatal("合法两句应通过")
	}
	if validRecap("第一句。第二句。第三句。") {
		t.Fatal("超过两句必须拒绝")
	}
	if validRecap("") {
		t.Fatal("空文本必须拒绝")
	}
	long := ""
	for i := 0; i < 81; i++ {
		long += "球"
	}
	if validRecap(long) {
		t.Fatal("超过 80 字必须拒绝")
	}
}

func TestFixedRecap(t *testing.T) {
	empty := factsclient.Snapshot{}
	if got := fixedRecap(empty); got != "本场结束了。本场没有可确认的事件。" {
		t.Fatalf("空场次文案不对: %s", got)
	}

	withScore := factsclient.Snapshot{
		Score:        factsclient.Score{Home: intPtr(2), Away: intPtr(1)},
		RecentEvents: []factsclient.RecentEvent{{EventKey: "a"}, {EventKey: "b"}},
	}
	if got := fixedRecap(withScore); got != "本场结束了。比分 2:1，共 2 个已确认事件。" {
		t.Fatalf("固定收束文案不对: %s", got)
	}

	noScore := factsclient.Snapshot{
		RecentEvents: []factsclient.RecentEvent{{EventKey: "a"}},
	}
	if got := fixedRecap(noScore); got != "本场结束了。比分暂不可确认，共 1 个已确认事件。" {
		t.Fatalf("无比分文案不对: %s", got)
	}
}

func TestRecapCacheExpires(t *testing.T) {
	now := time.Now()
	s := &Server{recaps: map[string]recapEntry{}, now: func() time.Time { return now }}
	s.storeRecap("s1", recapEntry{text: "本场结束了。", expiresAt: now.Add(time.Minute)})

	if _, ok := s.cachedRecap("s1"); !ok {
		t.Fatal("未过期缓存应命中")
	}
	now = now.Add(2 * time.Minute)
	if _, ok := s.cachedRecap("s1"); ok {
		t.Fatal("过期缓存必须失效")
	}
}

func TestStrictRecapText(t *testing.T) {
	h, a := 4, 6
	snap := factsclient.Snapshot{
		Score:        factsclient.Score{Home: &h, Away: &a},
		RecentEvents: make([]factsclient.RecentEvent, 20),
	}
	if !strictRecapText("本场结束，法国 4-6 英格兰，共 20 个已确认事件。", snap) {
		t.Fatal("合法收束应通过")
	}
	if !strictRecapText("本场结束了。比分 4 比 6。", snap) {
		t.Fatal("比分离式写法应通过")
	}
	if strictRecapText("90 分钟双方各入一球，法国 4-6 英格兰。", snap) {
		t.Fatal("过程描述必须拒绝")
	}
	if strictRecapText("本场结束，法国 5-6 英格兰。", snap) {
		t.Fatal("比分不符必须拒绝")
	}
	if strictRecapText("本场结束，共 20 个已确认事件。", snap) {
		t.Fatal("缺比分必须拒绝")
	}
	if strictRecapText("本场结束，法国 4-6 英格兰，共 21 个已确认事件。", snap) {
		t.Fatal("事件数超过快照上限必须拒绝")
	}
}
