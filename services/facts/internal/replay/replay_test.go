package replay

import (
	"testing"
)

const validScript = `{
  "match_external_id": "demo-001",
  "source_id": "demo-replay",
  "source_version": "v1",
  "events": [
    {"at_minute": 12, "slot": "goal_event", "payload": {"team": "home", "minute": 12, "event_key": "goal-1"}},
    {"at_minute": 0, "slot": "match_stage", "payload": {"stage": "first_half"}}
  ]
}`

func TestParseSortsAndBuildsStableIDs(t *testing.T) {
	_, ops, err := Parse([]byte(validScript))
	if err != nil {
		t.Fatalf("合法脚本不应失败: %v", err)
	}
	if len(ops) != 2 {
		t.Fatalf("操作数不对: %d", len(ops))
	}
	if ops[0].AtMinute != 0 || ops[1].AtMinute != 12 {
		t.Fatalf("应按分钟排序，得到 %d, %d", ops[0].AtMinute, ops[1].AtMinute)
	}
	if ops[1].OperationID != "demo-replay:v1:upsert:goal:goal-1" {
		t.Fatalf("操作标识不符合约定: %s", ops[1].OperationID)
	}
	if ops[0].OperationID != "demo-replay:v1:upsert:stage:first_half" {
		t.Fatalf("阶段操作标识不符合约定: %s", ops[0].OperationID)
	}
}

func TestParseIDsStableAcrossReordering(t *testing.T) {
	reordered := `{
  "match_external_id": "demo-001",
  "source_id": "demo-replay",
  "source_version": "v1",
  "events": [
    {"at_minute": 0, "slot": "match_stage", "payload": {"stage": "first_half"}},
    {"at_minute": 12, "slot": "goal_event", "payload": {"team": "home", "minute": 12, "event_key": "goal-1"}}
  ]
}`
	_, a, err := Parse([]byte(validScript))
	if err != nil {
		t.Fatal(err)
	}
	_, b, err := Parse([]byte(reordered))
	if err != nil {
		t.Fatal(err)
	}
	for i := range a {
		if a[i].OperationID != b[i].OperationID {
			t.Fatalf("重排后操作标识变了: %s vs %s", a[i].OperationID, b[i].OperationID)
		}
	}
}

func TestParseDuplicateEventsShareID(t *testing.T) {
	dup := `{
  "match_external_id": "demo-001",
  "source_id": "demo-replay",
  "source_version": "v1",
  "events": [
    {"at_minute": 12, "slot": "goal_event", "payload": {"team": "home", "minute": 12, "event_key": "goal-1"}},
    {"at_minute": 12, "slot": "goal_event", "action": "upsert", "payload": {"team": "home", "minute": 12, "event_key": "goal-1"}}
  ]
}`
	_, ops, err := Parse([]byte(dup))
	if err != nil {
		t.Fatal(err)
	}
	if ops[0].OperationID != ops[1].OperationID {
		t.Fatalf("同一事件应有同一操作标识: %s vs %s", ops[0].OperationID, ops[1].OperationID)
	}
}

func TestParseRejectsUnknownSlot(t *testing.T) {
	bad := `{"match_external_id":"demo-001","source_id":"demo-replay","source_version":"v1","events":[{"at_minute":5,"slot":"lineup_event","payload":{}}]}`
	if _, _, err := Parse([]byte(bad)); err == nil {
		t.Fatal("白名单外槽位必须被拒绝")
	}
}

func TestParseRejectsUnknownAction(t *testing.T) {
	bad := `{"match_external_id":"demo-001","source_id":"demo-replay","source_version":"v1","events":[{"at_minute":5,"slot":"goal_event","action":"explode","payload":{"team":"home","minute":5,"event_key":"g"}}]}`
	if _, _, err := Parse([]byte(bad)); err == nil {
		t.Fatal("白名单外动作必须被拒绝")
	}
}

func TestParseRejectsMissingEventKey(t *testing.T) {
	bad := `{"match_external_id":"demo-001","source_id":"demo-replay","source_version":"v1","events":[{"at_minute":5,"slot":"goal_event","payload":{"team":"home","minute":5}}]}`
	if _, _, err := Parse([]byte(bad)); err == nil {
		t.Fatal("进球缺少 event_key 必须被拒绝")
	}
}

func TestParseRejectsMinuteOutOfRange(t *testing.T) {
	bad := `{"match_external_id":"demo-001","source_id":"demo-replay","source_version":"v1","events":[{"at_minute":131,"slot":"match_end","payload":{"result":"finished"}}]}`
	if _, _, err := Parse([]byte(bad)); err == nil {
		t.Fatal("分钟越界必须被拒绝")
	}
}

func TestParseRetractDoesNotValidatePayload(t *testing.T) {
	// 撤回按目标定位，不解释载荷；不得因为载荷缺字段拒绝。
	ok := `{"match_external_id":"demo-001","source_id":"demo-replay","source_version":"v1","events":[{"at_minute":20,"slot":"goal_event","action":"retract","payload":{"event_key":"goal-1"}}]}`
	if _, _, err := Parse([]byte(ok)); err != nil {
		t.Fatalf("合法撤回不应失败: %v", err)
	}
}

func TestParseNewEventSlots(t *testing.T) {
	script := `{
  "match_external_id": "demo-001",
  "source_id": "demo-replay",
  "source_version": "v2",
  "events": [
    {"at_minute": 32, "slot": "card_event", "payload": {"team":"home","minute":32,"player":"张三","card":"yellow","event_key":"card-1"}},
    {"at_minute": 60, "slot": "substitution", "payload": {"team":"home","minute":60,"player_in":"王五","player_out":"赵六","event_key":"sub-1"}},
    {"at_minute": 70, "slot": "referee_decision", "payload": {"team":"away","minute":70,"decision":"penalty_awarded","event_key":"dec-1"}},
    {"at_minute": 75, "slot": "card_event", "action": "retract", "payload": {"event_key":"card-1"}}
  ]
}`
	_, ops, err := Parse([]byte(script))
	if err != nil {
		t.Fatalf("新槽位脚本不应失败: %v", err)
	}
	if len(ops) != 4 {
		t.Fatalf("操作数不对: %d", len(ops))
	}
	if ops[0].OperationID != "demo-replay:v2:upsert:card:card-1" {
		t.Fatalf("牌事件操作标识不对: %s", ops[0].OperationID)
	}
	if ops[1].OperationID != "demo-replay:v2:upsert:substitution:sub-1" {
		t.Fatalf("换人操作标识不对: %s", ops[1].OperationID)
	}
	if ops[3].Action != "retract" || ops[3].TargetKey != "card-1" {
		t.Fatalf("撤回目标键不对: %+v", ops[3])
	}
}

func TestBatchesGroupsByMinute(t *testing.T) {
	script := `{
  "match_external_id": "demo-001",
  "source_id": "demo-replay",
  "source_version": "v1",
  "events": [
    {"at_minute": 0, "slot": "match_stage", "payload": {"stage": "first_half"}},
    {"at_minute": 0, "slot": "match_stage", "payload": {"stage": "first_half"}},
    {"at_minute": 9, "slot": "goal_event", "payload": {"team": "away", "minute": 9, "event_key": "goal-2"}}
  ]
}`
	_, ops, err := Parse([]byte(script))
	if err != nil {
		t.Fatal(err)
	}
	batches := Batches(ops)
	if len(batches) != 2 || len(batches[0]) != 2 || len(batches[1]) != 1 {
		t.Fatalf("分批结果不对: %+v", batches)
	}
}
