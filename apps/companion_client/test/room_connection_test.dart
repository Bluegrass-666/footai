// CP6b：房间页的同步状态呈现（w6、w8、w10 的界面部分）。
//
// 注入同步器并给固定响应，不走网络、不等计时器。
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
  testWidgets('w6 读不到快照：说暂不可确认，不给 0:0，可重试', (tester) async {
    final store = _store(statusCode: 404);
    await _pumpRoom(tester, store: store);

    expect(find.text('暂不可确认'), findsWidgets,
        reason: '事实头与状态行都说暂不可确认');
    expect(find.text('0 : 0'), findsNothing);
    expect(find.text('重新获取'), findsOneWidget);
    expect(find.textContaining('比分不会用默认值填充'), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets('w10 轮询失败：保留比分并显示最后确认与时间', (tester) async {
    final store = _store(
      initial: const SnapshotInfo(
        state: 'confirmed',
        version: 6,
        completeness: 'confirmed',
        scoreHome: 1,
        scoreAway: 0,
      ),
    );
    await _pumpRoom(tester, store: store);
    expect(find.text('已同步'), findsOneWidget);
    expect(find.text('1 : 0'), findsOneWidget);

    store.applyFailure();
    await tester.pump();

    expect(find.text('最后确认 · 21:05'), findsOneWidget);
    expect(find.text('1 : 0'), findsOneWidget, reason: '最后一份快照仍要看得见');
    expect(find.textContaining('最后一份读到的比赛信息'), findsOneWidget);
    expect(find.text('重新获取'), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets('w8 更正到达：给一行最小说明，可关掉', (tester) async {
    final store = _store(
      initial: const SnapshotInfo(
        state: 'confirmed',
        version: 6,
        completeness: 'confirmed',
        scoreHome: 1,
        scoreAway: 0,
      ),
    );
    await _pumpRoom(tester, store: store);

    store.applySnapshot(const SnapshotInfo(
      state: 'confirmed',
      version: 7,
      completeness: 'corrected',
      scoreHome: 1,
      scoreAway: 1,
    ));
    await tester.pump();

    expect(find.text('1 : 1'), findsOneWidget);
    expect(find.textContaining('比分已更正为'), findsOneWidget);
    // 只有一行说明，且不重放旧内容
    expect(find.textContaining('正在同步'), findsNothing);

    await tester.tap(find.text('知道了'));
    await tester.pump();
    expect(find.textContaining('比分已更正为'), findsNothing);
    expect(find.text('1 : 1'), findsOneWidget, reason: '关掉说明不改事实');

    await _unmount(tester);
  });

  testWidgets('已结束的会话：状态为本场已结束，不给重试也不轮询', (tester) async {
    final store = _store();
    await _pumpRoom(
      tester,
      store: store,
      session: const SessionInfo(
          id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2),
    );

    expect(find.text('本场已结束'), findsOneWidget, reason: '页面终态只说一次');
    expect(find.text('已结束 · 不再更新比赛信息'), findsOneWidget);
    expect(find.text('重新获取'), findsNothing);
    expect(store.isEnded, isTrue);
    expect(store.snapshot, isNull, reason: '结束的会话不再请求快照');

    await _unmount(tester);
  });
}
