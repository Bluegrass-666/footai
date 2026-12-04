// CP6b：房间页的同步状态呈现（w6、w8、w10 的界面部分）。
//
// 注入同步器并给固定响应，不走网络、不等计时器。
import 'package:companion_client/voice/mic_glyph.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '测试主队',
  away: '测试客队',
  status: 'live',
  kickoffAt: '',
);

const _session =
    SessionInfo(id: 's1', state: 'active', mode: 'quiet', controlVersion: 1);

SnapshotStore _store({
  SnapshotInfo? initial,
  int statusCode = 200,
}) =>
    SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient((_) async => http.Response('{}', statusCode)),
      pollInterval: const Duration(hours: 1),
      clock: () => DateTime(2026, 11, 29, 21, 5),
      initial: initial,
    );

Future<void> _pumpRoom(
  WidgetTester tester, {
  required SnapshotStore store,
  SessionInfo session = _session,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(match: _match, session: session, snapshotStore: store),
  ));
  await tester.pump();
}

/// 卸载房间页：释放同步器与计时器，避免测试结束时报挂起的计时器。
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('已结束的会话：输入关闭，结束按钮不可再点', (tester) async {
    final store = _store();
    await _pumpRoom(
      tester,
      store: store,
      session: const SessionInfo(
          id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2),
    );

    expect(find.textContaining('本场已经结束'), findsWidgets);
    expect(find.byType(MicGlyph), findsNothing);
    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    final button =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '结束本场'));
    expect(button.onPressed, isNull);
    expect(store.isEnded, isTrue);

    await _unmount(tester);
  });

  testWidgets('进行中的会话：两个入口同页可用', (tester) async {
    final store = _store();
    await _pumpRoom(tester, store: store);

    expect(find.textContaining('想问什么'), findsOneWidget);
    expect(find.byType(MicGlyph), findsOneWidget);

    await _unmount(tester);
  });
}
