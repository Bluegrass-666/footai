// 时间线面板的边界测试：不连网，用注入的 loader 驱动成功、空、失败与待确认。
import 'package:companion_client/match_room/timeline_api.dart';
import 'package:companion_client/match_room/timeline_models.dart';
import 'package:companion_client/match_room/timeline_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MatchTimeline _timeline() {
  return MatchTimeline.fromJson({
    'match_id': 'demo-001',
    'snapshot_version': 'fact-v5',
    'state': 'confirmed',
    'completeness': 'confirmed',
    'events': [
      {
        'event_key': 'k1',
        'slot': 'goal_event',
        'kind': 'goal',
        'status': 'confirmed',
        'minute': 63,
        'team': 'home',
        'position': 1,
      },
      {
        'event_key': 'k2',
        'slot': 'card_event',
        'kind': 'card',
        'status': 'confirmed',
        'minute': 32,
        'team': 'home',
        'detail': {'card': 'yellow', 'player': '张三'},
        'position': 2,
      },
      {
        'event_key': 'k3',
        'slot': 'goal_event',
        'kind': 'goal',
        'status': 'confirmed',
        'minute': 12,
        'team': 'home',
        'position': 3,
      },
      {
        'event_key': 'k5',
        'slot': 'goal_event',
        'kind': 'goal',
        'status': 'retracted',
        'minute': 60,
        'team': 'away',
        'position': 5,
      },
    ],
    'pending': [
      {'slot': 'match_stage', 'reason': 'conflict', 'position': 9},
    ],
  });
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('展开后按分钟排序并显示状态与待确认', (tester) async {
    await tester.pumpWidget(_wrap(TimelinePanel(
      matchId: 'demo-001',
      baseUrl: 'http://x',
      scoreHome: 2,
      scoreAway: 1,
      loader: () async => _timeline(),
    )));

    expect(find.text('查看本场发生了什么'), findsOneWidget);
    expect(find.text('本场事件'), findsNothing);

    await tester.tap(find.text('查看本场发生了什么'));
    await tester.pumpAndSettle();

    expect(find.text('2 : 1'), findsOneWidget);
    expect(find.text('第12分钟'), findsOneWidget);
    expect(find.text('第63分钟'), findsOneWidget);
    expect(find.text('已撤回'), findsOneWidget);
    expect(find.text('黄牌 · 张三'), findsOneWidget);
    expect(find.text('确认中'), findsOneWidget);
    expect(find.text('比赛阶段：来源不一致，正在确认'), findsOneWidget);

    // 分钟顺序：12 必须排在 63 之前。
    final y12 = tester.getTopLeft(find.text('第12分钟')).dy;
    final y63 = tester.getTopLeft(find.text('第63分钟')).dy;
    expect(y12, lessThan(y63));
  });

  testWidgets('空时间线给出中性空态', (tester) async {
    await tester.pumpWidget(_wrap(TimelinePanel(
      matchId: 'demo-001',
      baseUrl: 'http://x',
      loader: () async => MatchTimeline.fromJson({
        'match_id': 'demo-001',
        'snapshot_version': 'fact-v1',
        'state': 'confirmed',
        'completeness': 'confirmed',
        'events': [],
        'pending': [],
      }),
    )));
    await tester.tap(find.text('查看本场发生了什么'));
    await tester.pumpAndSettle();
    expect(find.text('本场还没有可确认的事件'), findsOneWidget);
  });

  testWidgets('失败显示不可用与重试，不显示旧数据', (tester) async {
    var calls = 0;
    await tester.pumpWidget(_wrap(TimelinePanel(
      matchId: 'demo-001',
      baseUrl: 'http://x',
      loader: () async {
        calls += 1;
        if (calls == 1) {
          throw TimelineException('network', 'down');
        }
        return _timeline();
      },
    )));
    await tester.tap(find.text('查看本场发生了什么'));
    await tester.pumpAndSettle();

    expect(find.text('事件暂时不可用'), findsOneWidget);
    expect(find.text('第12分钟'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('第12分钟'), findsOneWidget);
  });

  testWidgets('共享显示不提供入口', (tester) async {
    await tester.pumpWidget(_wrap(TimelinePanel(
      matchId: 'demo-001',
      baseUrl: 'http://x',
      enabled: false,
      loader: () async => _timeline(),
    )));
    expect(find.text('查看本场发生了什么'), findsNothing);
  });

  testWidgets('读屏标签包含分钟、类型、队伍与状态', (tester) async {
    await tester.pumpWidget(_wrap(TimelinePanel(
      matchId: 'demo-001',
      baseUrl: 'http://x',
      loader: () async => _timeline(),
    )));
    await tester.tap(find.text('查看本场发生了什么'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('第12分钟，进球，主队，已确认'), findsOneWidget);
  });
}
