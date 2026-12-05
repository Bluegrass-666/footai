// 舞台右上角比赛时钟：倍速来自服务端，未点回放不显示，缺字段隐藏。
//
// 场景对应 openspec/changes/add-replay-clock/ 的 2.1–2.3。
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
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

const _snapshot = SnapshotInfo(state: 'confirmed', version: 3, completeness: 'confirmed');

class _Platform implements CapabilityPlatform {
  @override
  Future<CapabilityState> probeMicrophone() async => CapabilityState.needsUserAction;
  @override
  Future<CapabilityState> probeAudioPlayback() async => CapabilityState.needsUserAction;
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

Future<void> _pump(WidgetTester tester, String replayBody) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: const SessionInfo(
        id: 's-1',
        state: 'active',
        mode: 'quiet',
        controlVersion: 1,
        textOnly: true,
      ),
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
      replayClient: MockClient((_) async => http.Response(replayBody, 200)),
    ),
  ));
  await tester.pump();
}

final _clockPattern = RegExp(r'^\d{2}:\d{2}$');

void main() {
  testWidgets('未点回放不显示时钟，点了才出现', (tester) async {
    await _pump(tester, '{"replay_id":"rp-1","speed":0.15,"duration_minutes":90}');

    expect(find.textContaining(_clockPattern), findsNothing);

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining(_clockPattern), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('缺 speed 时隐藏时钟，不猜倍速', (tester) async {
    await _pump(tester, '{"replay_id":"rp-1"}');

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.textContaining(_clockPattern), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('读屏读到比赛第几分钟', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, '{"replay_id":"rp-1","speed":0.15,"duration_minutes":90}');

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp('比赛第')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });
}
