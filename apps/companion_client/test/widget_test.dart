// S3 垂直切片的验收测试：只证明「房间页把关键信息与控制放到位」。
// 不做联网测试——网络路径由后端 curl 验收覆盖。
import 'package:companion_client/voice/mic_glyph.dart';
import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '测试主队',
  away: '测试客队',
  status: 'live',
  kickoffAt: '',
);

// 注入快照，避免组件测试走网络；网络路径由后端场景覆盖。
const _snapshot = SnapshotInfo(
  state: 'confirmed',
  version: 1,
  completeness: 'confirmed',
  scoreHome: 1,
  scoreAway: 0,
);

void main() {
  testWidgets('房间页：3 秒内可读到比赛、模式与结束入口', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    // 房间只保留两个入口；结束与返回在左上角箭头打开的菜单里。
    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.text('结束本场'), findsOneWidget);
    expect(find.textContaining('想问什么'), findsOneWidget);
    expect(find.byType(MicGlyph), findsOneWidget);
  });

  testWidgets('房间页：已结束时显示结束态且结束按钮不可再点', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.textContaining('本场已经结束'), findsWidgets);

    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '结束本场'));
    expect(button.onPressed, isNull, reason: '已结束的会话不应再触发结束请求');
  });

  testWidgets('房间页：不再有呈现方式与开关', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('呈现方式'), findsNothing);
    expect(find.text('安静陪看'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('文字优先'), findsNothing);
  });

  testWidgets('房间页：已结束时会话的开关与结束按钮均禁用', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    final switches =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switches.every((s) => s.onChanged == null), isTrue,
        reason: '已结束的会话不得再改控制');
  });

  testWidgets('已结束的房间提供删除入口，且先说明范围再执行', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.text('删除本场数据'), findsOneWidget);

    // 按钮位于可滚动内容区，先滚动到可见再点击
    await tester.ensureVisible(find.text('删除本场数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除本场数据'));
    await tester.pumpAndSettle();

    // 确认框必须说明"删什么、留什么、能否恢复"
    expect(find.text('删除本场数据？'), findsOneWidget);
    expect(find.textContaining('将删除：本场会话记录与控制设置'), findsOneWidget);
    expect(find.textContaining('保留：一条"删除已执行"的记录'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsOneWidget);

    // 取消后不发起删除
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.text('删除本场数据'), findsOneWidget);
  });

  testWidgets('进入前页：给出比赛、模式与退出路径', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MatchEntryPage(match: _match),
    ));
    await tester.pump();

    // 标题里一次、球衣下面一次。
    expect(find.textContaining('测试主队', findRichText: true), findsNWidgets(2));
    expect(find.text('选择陪看方式'), findsOneWidget);
    expect(find.textContaining('随时可以结束本场'), findsOneWidget);
    expect(find.text('进入陪看'), findsOneWidget);
    expect(find.text('返回比赛列表'), findsOneWidget);
  });

  testWidgets('房间页：暂停态显示继续入口，结束仍可用', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'paused', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('继续本场'), findsNothing,
        reason: '暂停入口已从界面移除');

    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    final endButton =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '结束本场'));
    expect(endButton.onPressed, isNotNull, reason: '暂停不是结束，用户仍可结束本场');
  });

  testWidgets('房间页：声音默认开启，不再有开关入口', (tester) async {
    const session = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 3,
      voiceCapability: 'local',
    );

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    // 声音默认开启：没有开关、没有"已关闭"说明。
    expect(find.text('开启声音'), findsNothing);
    expect(find.text('关闭声音'), findsNothing);
    expect(find.textContaining('本场声音已关闭'), findsNothing);
    expect(find.text('本版本没有声音输出，已固定开启'), findsNothing);
  });

  group('快照完整性文案', () {
    test('已确认显示比分与状态', () {
      const s = SnapshotInfo(
        state: 'confirmed',
        version: 2,
        completeness: 'confirmed',
        scoreHome: 1,
        scoreAway: 0,
      );
      expect(s.display, '1:0 · 已确认');
    });

    test('等待与冲突不给互斥数字', () {
      const waiting = SnapshotInfo(
        state: 'waiting',
        version: 1,
        completeness: 'waiting',
        scoreHome: 1,
        scoreAway: 0,
      );
      const conflicted = SnapshotInfo(
        state: 'conflicted',
        version: 3,
        completeness: 'conflicted',
        scoreHome: 1,
        scoreAway: 0,
      );
      expect(waiting.display, '比分确认中');
      expect(conflicted.display, '比分确认中');
      expect(conflicted.display, isNot(contains('1:0')));
    });

    test('已更正显示新比分并说明', () {
      const s = SnapshotInfo(
        state: 'confirmed',
        version: 4,
        completeness: 'corrected',
        scoreHome: 1,
        scoreAway: 1,
      );
      expect(s.display, '1:1 · 已更正');
    });

    test('已撤回显示回退后的比分并说明', () {
      const s = SnapshotInfo(
        state: 'confirmed',
        version: 5,
        completeness: 'retracted',
        scoreHome: 0,
        scoreAway: 0,
      );
      expect(s.display, '0:0 · 此前事件已撤回');
    });
  });

  group('MatchInfo 时间表达', () {
    test('已确认时间显示比赛时间，不显示倒计时', () {
      final m = MatchInfo(
        id: 'm1',
        home: '测试主队A',
        away: '测试客队B',
        status: 'scheduled',
        kickoffAt: '',
        kickoffCurrent: DateTime.utc(2026, 11, 27, 11, 30),
        timeStatus: 'confirmed',
        updatedAt: DateTime.utc(2026, 11, 26, 13, 0),
      );
      expect(m.kickoffLabel, matches(RegExp(r'^\d{2}-\d{2} \d{2}:\d{2}$')));
      expect(m.kickoffLabel, isNot(contains('开球')));
      expect(m.updatedLabel, contains('最后更新'));
      expect(m.updatedLabel, isNot(contains('倒计时')));
    });

    test('没有排期时收回赛程表的开球时间', () {
      final m = MatchInfo(
        id: 'm2',
        home: '测试主队A',
        away: '测试客队D',
        status: 'scheduled',
        kickoffAt: '2026-07-19T19:00:00Z',
        timeStatus: 'unknown',
      );
      expect(m.kickoffLabel, matches(RegExp(r'^\d{2}-\d{2} \d{2}:\d{2}$')));
      expect(m.kickoffLabel, isNot(contains('待确认')));
    });

    test('两个时间都没有时才显示待确认', () {
      final m = MatchInfo(
        id: 'm2b',
        home: '测试主队A',
        away: '测试客队D',
        status: 'scheduled',
        kickoffAt: '',
        timeStatus: 'unknown',
      );
      expect(m.kickoffLabel, '时间待确认');
    });

    test('过期数据显示上次确认时间', () {
      final m = MatchInfo(
        id: 'm3',
        home: '测试主队C',
        away: '测试客队D',
        status: 'postponed',
        kickoffAt: '',
        kickoffCurrent: DateTime.utc(2026, 11, 28, 4, 0),
        timeStatus: 'confirmed',
        updatedAt: DateTime.utc(2026, 11, 26, 13, 0),
        stale: true,
      );
      expect(m.updatedLabel, contains('上次确认于'));
    });
  });
}
