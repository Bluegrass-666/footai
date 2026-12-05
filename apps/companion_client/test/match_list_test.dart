// 比赛列表：绿茵背景上的卡片仍要能读出比赛与状态。
import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _matches = [
  MatchInfo(
    id: 'a',
    home: '法国',
    away: '英格兰',
    status: 'finished',
    kickoffAt: '2026-07-18T19:00:00Z',
  ),
  MatchInfo(
    id: 'b',
    home: '测试主队',
    away: '测试客队',
    status: 'scheduled',
    kickoffAt: '2026-12-05T18:29:00Z',
  ),
  MatchInfo(
    id: 'c',
    home: '法国',
    away: '英格兰',
    status: 'live',
    kickoffAt: '2026-12-04T17:46:00Z',
  ),
];

void main() {
  testWidgets('列表显示比赛、状态与进入入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: MatchListPage(loader: () async => _matches)),
    );
    await tester.pumpAndSettle();

    expect(find.text('选择一场比赛'), findsOneWidget);
    expect(find.textContaining('法国', findRichText: true), findsNWidgets(2));
    expect(find.textContaining('测试主队', findRichText: true), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);
    expect(find.text('已结束'), findsOneWidget);
    expect(find.text('未开始'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(3));
  });

  testWidgets('载入失败时可以重新载入', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MatchListPage(
          loader: () async {
            calls++;
            if (calls == 1) throw Exception('offline');
            return _matches;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法载入比赛'), findsOneWidget);

    await tester.tap(find.text('重新载入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('法国', findRichText: true), findsNWidgets(2));
  });
}
