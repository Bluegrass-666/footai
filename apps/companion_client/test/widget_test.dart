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

  testWidgets('房间页：安静可切换，仅文字固定开启不可改', (tester) async {
    const session =
        SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

    await tester.pumpWidget(const MaterialApp(
      home: RoomPage(match: _match, session: session),
    ));

    expect(find.text('安静看球'), findsOneWidget);

    final switches =
        tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(switches.length, 2, reason: '安静与仅文字各一项');

    expect(switches[0].onChanged, isNotNull, reason: '安静应可切换');
    expect(switches[1].onChanged, isNull, reason: '本版本无声音，仅文字不得被关闭');
    expect(switches[1].value, isTrue);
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
