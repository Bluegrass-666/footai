import 'package:companion_client/match_room/timeline_models.dart';
import 'package:flutter_test/flutter_test.dart';

MatchTimeline _timeline(List<Map<String, dynamic>> events,
    [List<Map<String, dynamic>> pending = const []]) {
  return MatchTimeline.fromJson({
    'match_id': 'demo-001',
    'snapshot_version': 'fact-v5',
    'state': 'confirmed',
    'completeness': 'confirmed',
    'events': events,
    'pending': pending,
  });
}

Map<String, dynamic> _event(int position, int? minute, String kind,
    {String status = 'confirmed', String? team = 'home'}) {
  return {
    'event_key': 'k$position',
    'slot': kind == 'goal' ? 'goal_event' : 'match_stage',
    'kind': kind,
    'status': status,
    'minute': minute,
    'team': team,
    'position': position,
  };
}

void main() {
  test('按比赛分钟排序，空分钟最后，同分钟按位置', () {
    final tl = _timeline([
      _event(1, 63, 'goal'),
      _event(3, 12, 'goal'),
      _event(5, 60, 'goal', team: 'away'),
      _event(7, null, 'stage', team: null),
    ]);
    final minutes = tl.sortedEvents().map((e) => e.minute).toList();
    expect(minutes, [12, 60, 63, null]);
  });

  test('未知类型中性降级，不猜测语义', () {
    final ev = TimelineEvent.fromJson(_event(1, 10, 'card', team: 'away'));
    expect(ev.kindLabel, '事件');
    expect(ev.statusLabel, '已确认');
    expect(ev.teamLabel, '客队');
  });

  test('状态与分钟文案', () {
    final retracted = TimelineEvent.fromJson(
        _event(1, 12, 'goal', status: 'retracted'));
    expect(retracted.statusLabel, '已撤回');
    expect(retracted.minuteLabel, '第12分钟');
    expect(retracted.semanticLabel, '第12分钟，进球，主队，已撤回');

    final noMinute = TimelineEvent.fromJson(
        _event(1, null, 'stage', team: null));
    expect(noMinute.minuteLabel, '时间未知');
  });

  test('待确认只有槽位与原因文案', () {
    final tl = _timeline(const [], [
      {'slot': 'match_stage', 'reason': 'conflict', 'position': 9},
    ]);
    expect(tl.pending.single.slotLabel, '比赛阶段');
    expect(tl.pending.single.reasonLabel, '来源不一致，正在确认');
  });
}
