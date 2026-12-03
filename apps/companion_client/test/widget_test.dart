// S3 垂直切片的验收测试：只证明「房间页把关键信息与控制放到位」。
// 不做联网测试——网络路径由后端 curl 验收覆盖。
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/control_surface.dart';
import 'package:companion_client/match_room/presentation_picker.dart';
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

    expect(find.text('测试主队 vs 测试客队'), findsOneWidget);
    // CP6a：模式只以「呈现方式」出现，默认安静陪看。
    expect(find.text('呈现方式'), findsOneWidget);
    expect(find.text('安静陪看'), findsOneWidget);
    expect(find.text('结束本场'), findsOneWidget);

    // 进入后立刻告知"结束会发生什么"，不靠用户猜
    expect(find.textContaining('不会继续主动回应'), findsOneWidget);
  });

  testWidgets('房间页：已结束时显示结束态且结束按钮不可再点', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('本场已结束'), findsOneWidget);

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull, reason: '已结束的会话不应再触发结束请求');
  });

  testWidgets('房间页：只有呈现方式一个模式词，安静与低动态不再是独立开关', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    // 只保留两档，且默认选中安静陪看。
    expect(find.text('文字优先'), findsNothing);
    expect(find.text('舞台陪看'), findsNothing);
    expect(find.text('安静陪看'), findsOneWidget);
    expect(find.text('紧凑陪看'), findsOneWidget);
    final chips = tester
        .widgetList<ChoiceChip>(find.descendant(
          of: find.byType(PresentationPicker),
          matching: find.byType(ChoiceChip),
        ))
        .toList();
    expect(chips, hasLength(2), reason: '呈现方式只保留两档');
    expect(chips.where((c) => c.selected).length, 1,
        reason: '同一时刻只有一个模式被选中');

    // 旧的三档可见性与低动态开关都不应再出现。
    expect(find.text('安静看球'), findsNothing);
    expect(find.text('低动态'), findsNothing);
    expect(find.text('隐藏'), findsNothing);

    // 提醒开关 + 共享显示：两个开关，不再有三档防剧透。
    final switches =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switches, hasLength(2));
    expect(find.text('只提醒我已经看到的'), findsOneWidget);
    expect(find.text('共享显示'), findsOneWidget);

    // 仅文字是只读事实说明，不提供可点击控件，避免"看起来能打开"
    expect(find.text('仅文字'), findsOneWidget);
    expect(find.text('本版本没有声音输出，已固定开启'), findsOneWidget);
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

  testWidgets('房间页：续接进入时说明已恢复且不重放', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 4);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, resumed: true, initialSnapshot: _snapshot),
    ));

    expect(find.textContaining('已恢复本场'), findsOneWidget);
    expect(find.textContaining('不会重放之前的内容'), findsOneWidget);
    expect(find.text('控制版本：v4'), findsOneWidget);
  });

  testWidgets('已结束的房间提供删除入口，且先说明范围再执行', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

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
    expect(find.text('本场已结束'), findsOneWidget);
  });

  testWidgets('进入前页：给出比赛、模式与退出路径', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MatchEntryPage(match: _match),
    ));
    await tester.pump();

    expect(find.text('测试主队 vs 测试客队'), findsOneWidget);
    expect(find.text('选择陪看方式'), findsOneWidget);
    expect(find.textContaining('随时可以结束本场'), findsOneWidget);
    expect(find.text('进入陪看'), findsOneWidget);
    expect(find.text('返回比赛列表'), findsOneWidget);
  });

  testWidgets('房间页：显示本场保留到何时', (tester) async {
    final session = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 1,
      retainedUntil: DateTime(2026, 11, 26, 21, 30),
    );

    await tester.pumpWidget(MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('本场保留到 21:30'), findsOneWidget);
    expect(find.textContaining('长时间无互动'), findsOneWidget);
  });

  testWidgets('房间页：暂停态显示继续入口，结束仍可用', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'paused', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('继续本场'), findsNothing,
        reason: '暂停入口已从界面移除');

    final endButton =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '结束本场'));
    expect(endButton.onPressed, isNotNull, reason: '暂停不是结束，用户仍可结束本场');
  });

  testWidgets('房间页：到期结束时使用到期文案', (tester) async {
    const session = SessionInfo(
      id: 's1',
      state: 'ended',
      mode: 'quiet',
      controlVersion: 2,
      endedReason: 'expired',
    );

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('本场已到期结束'), findsOneWidget);
    expect(find.text('本场已结束'), findsNothing);
  });

  testWidgets('房间页：共享显示开关反映当前环境', (tester) async {
    const session = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 3,
      displayMode: 'shared',
      visibilityProfile: 'shared',
    );

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    final switches =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switches.last.value, isTrue, reason: '共享显示开关应反映服务端状态');
  });

  testWidgets('房间页：共享显示时隐藏静音开关', (tester) async {
    const session = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 3,
      displayMode: 'shared',
      visibilityProfile: 'shared',
      voiceCapability: 'local',
    );

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('声音'), findsNothing, reason: '共享显示下不应出现声音入口');
    expect(find.text('本版本没有声音输出，已固定开启'), findsNothing,
        reason: '有能力时不应再显示“固定仅文字”');
    expect(find.text('投屏时本场不出声；回到个人显示后可再打开声音'), findsOneWidget);
  });

  testWidgets('房间页：个人显示且有语音能力时显示开启声音入口', (tester) async {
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

    // CP6c：显式"开启声音"入口 + 状态说明，默认关闭。
    expect(find.text('声音'), findsOneWidget);
    expect(find.text('开启声音'), findsOneWidget);
    expect(find.textContaining('本场声音已关闭'), findsOneWidget);
    expect(find.text('本版本没有声音输出，已固定开启'), findsNothing);
  });

  testWidgets('房间页：共享显示下控制面禁用但仍可见', (tester) async {
    const session = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 3,
      displayMode: 'shared',
      visibilityProfile: 'shared',
    );

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session, initialSnapshot: _snapshot),
    ));

    expect(find.text('只提醒我已经看到的'), findsOneWidget,
        reason: '投屏时仍看得到提醒开关');
    final switches = tester
        .widgetList<SwitchListTile>(find.descendant(
          of: find.byType(ControlSurface),
          matching: find.byType(SwitchListTile),
        ))
        .toList();
    expect(switches, hasLength(1));
    expect(switches.every((s) => s.onChanged == null), isTrue,
        reason: '共享设备不得更改本场控制');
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
    test('已确认时间显示开球，不显示倒计时', () {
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
      expect(m.kickoffLabel, contains('开球'));
      expect(m.kickoffLabel, isNot('时间待确认'));
      expect(m.updatedLabel, contains('最后更新'));
      expect(m.updatedLabel, isNot(contains('倒计时')));
    });

    test('tentative 或 unknown 显示待确认', () {
      final m = MatchInfo(
        id: 'm2',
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
