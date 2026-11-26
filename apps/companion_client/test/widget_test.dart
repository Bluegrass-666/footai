// S3 垂直切片的验收测试：只证明「房间页把关键信息与控制放到位」。
// 不做联网测试——网络路径由后端 curl 验收覆盖。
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

void main() {
  testWidgets('房间页：3 秒内可读到比赛、模式与结束入口', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
    ));

    expect(find.text('测试主队 vs 测试客队'), findsOneWidget);
    expect(find.text('本场模式：安静看球'), findsOneWidget);
    expect(find.text('结束本场'), findsOneWidget);

    // 进入后立刻告知"结束会发生什么"，不靠用户猜
    expect(find.textContaining('不会继续主动回应'), findsOneWidget);
  });

  testWidgets('房间页：已结束时显示结束态且结束按钮不可再点', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
    ));

    expect(find.text('本场已结束'), findsOneWidget);

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull, reason: '已结束的会话不应再触发结束请求');
  });

  testWidgets('房间页：安静与低动态可切换，仅文字为只读说明', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
    ));

    expect(find.text('安静看球'), findsOneWidget);
    expect(find.text('低动态'), findsOneWidget);

    final switches =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switches.length, 2, reason: '安静与低动态各一个开关，仅文字用只读行');
    expect(switches[0].onChanged, isNotNull, reason: '安静应可切换');
    expect(switches[1].onChanged, isNotNull, reason: '低动态应可切换');

    // 仅文字是只读事实说明，不提供可点击控件，避免"看起来能打开"
    expect(find.text('仅文字'), findsOneWidget);
    expect(find.text('本版本没有声音输出，已固定开启'), findsOneWidget);
  });

  testWidgets('房间页：已结束时会话的开关与结束按钮均禁用', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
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
      home: RoomPage(match: _match, session: session, resumed: true),
    ));

    expect(find.textContaining('已恢复本场'), findsOneWidget);
    expect(find.textContaining('不会重放之前的内容'), findsOneWidget);
    expect(find.text('控制版本：v4'), findsOneWidget);
  });

  testWidgets('已结束的房间提供删除入口，且先说明范围再执行', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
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
    expect(find.text('本场模式：安静看球'), findsOneWidget);
    expect(find.textContaining('随时可以结束本场'), findsOneWidget);
    expect(find.text('进入陪看'), findsOneWidget);
    expect(find.text('返回比赛列表'), findsOneWidget);
  });
}
