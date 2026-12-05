// 房间顶部回放按钮：点击经 gateway 启动回放，状态跟着结果走。
//
// 场景对应 openspec/changes/add-replay-admin/ 的 4.1。
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '主队',
  away: '客队',
  status: 'live',
  kickoffAt: '',
);

const _snapshot = SnapshotInfo(
  state: 'confirming',
  version: 3,
  completeness: 'confirming',
);

class _Platform implements CapabilityPlatform {
  @override
  Future<CapabilityState> probeMicrophone() async =>
      CapabilityState.needsUserAction;
  @override
  Future<CapabilityState> probeAudioPlayback() async =>
      CapabilityState.needsUserAction;
  @override
  Future<CapabilityState> probeStage() async => CapabilityState.available;
}

SnapshotStore _store() => SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient((_) async => http.Response('{}', 200)),
      pollInterval: const Duration(hours: 1),
      initial: _snapshot,
    );

Future<void> _pump(WidgetTester tester, http.Client replayClient) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: SessionInfo(
        id: 's-1',
        state: 'active',
        mode: 'quiet',
        controlVersion: 1,
      ),
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
      replayClient: replayClient,
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('默认是「点击回放」，200 后变「进行中」', (tester) async {
    final client = MockClient((req) async {
      expect(req.url.path, '/v1/watch-sessions/s-1/replay');
      expect(req.headers['X-Watch-Session'], 's-1');
      return http.Response(
          '{"replay_id":"rp-1","match_id":"demo-001"}', 200);
    });

    await _pump(tester, client);
    expect(find.textContaining('点击回放'), findsOneWidget);

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining('进行中'), findsOneWidget);
    expect(find.textContaining('点击回放'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('409 已经在跑，同样进入「进行中」', (tester) async {
    final client = MockClient((_) async => http.Response(
        '{"code":"replay_in_progress","replay_id":"rp-1"}', 409));

    await _pump(tester, client);
    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining('进行中'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('启动失败回到「点击回放」并提示', (tester) async {
    final client = MockClient((_) async => http.Response('{}', 500));

    await _pump(tester, client);
    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining('点击回放'), findsOneWidget);
    expect(find.textContaining('回放暂时无法启动'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('读屏语义随状态变化：可点时是按钮', (tester) async {
    final handle = tester.ensureSemantics();
    final client = MockClient((_) async => http.Response('{}', 200));

    await _pump(tester, client);
    final idle = tester.getSemantics(find.bySemanticsLabel(RegExp('点击回放本场')));
    expect(idle.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    final playing = tester.getSemantics(find.bySemanticsLabel(RegExp('本场进行中')));
    expect(playing.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);

    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets('网络异常也回退', (tester) async {
    final client = MockClient((_) async => throw http.ClientException('offline'));

    await _pump(tester, client);
    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining('点击回放'), findsOneWidget);
    expect(find.textContaining('回放暂时无法启动'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
