// 回到房间接着看：在跑时显示当前比分与「继续回看」，不在跑时 0:0 与「点击回放」。
//
// 场景对应 openspec/changes/add-room-resume/ 的 2.1–2.2。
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

const _snapshot = SnapshotInfo(
  state: 'confirmed',
  version: 6,
  completeness: 'confirmed',
  scoreHome: 2,
  scoreAway: 0,
);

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

Future<void> _pump(WidgetTester tester, String statusBody) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final client = MockClient((req) async {
    if (req.method == 'GET') return http.Response(statusBody, 200);
    return http.Response('{"speed":0.15,"duration_minutes":90}', 200);
  });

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
      replayClient: client,
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('有回放在跑：显示当前比分与「继续回看」', (tester) async {
    await _pump(tester, '{"match_id":"demo-001","running":true,"elapsed_minutes":33.5,"speed":0.15,"duration_minutes":90}');

    expect(find.textContaining('继续回看'), findsOneWidget);
    // 上方比分框与左侧栏都显示 2—0。
    expect(find.textContaining('2—0'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('没有回放在跑：0:0 与「点击回放」', (tester) async {
    await _pump(tester, '{"match_id":"demo-001","running":false}');

    expect(find.textContaining('点击回放'), findsOneWidget);
    expect(find.textContaining('0—0'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
  });
}
