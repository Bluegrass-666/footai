// 回放解说：点回放后自动接收投递，并显示在左上角黑框里。
//
// 场景对应 openspec/changes/add-replay-commentary/ 的 4.1、4.2。
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/proactive_client.dart';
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

ProactiveAction _action() => ProactiveAction(
      actionId: 'a-1',
      state: 'queued',
      intent: 'key_fact',
      controlVersion: 1,
      factVersion: 3,
      createdAt: DateTime(2026, 12, 5, 12, 0),
      copy: '梅西这脚真漂亮，1:0。',
    );

Future<void> _pump(WidgetTester tester, {
  required Future<List<ProactiveAction>> Function(String) fetcher,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      // 仅文字：解说只显示，不合成语音。
      session: const SessionInfo(
        id: 's-1',
        state: 'active',
        mode: 'quiet',
        controlVersion: 1,
        textOnly: true,
      ),
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
      replayClient: MockClient((_) async => http.Response('{}', 200)),
      deliveryFetcher: fetcher,
      deliveryAck: (_, _) async => true,
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('点回放后自动显示解说，无需再次操作', (tester) async {
    await _pump(tester, fetcher: (_) async => [_action()]);

    // 进房时还没点回放：不轮询，界面没有解说。
    expect(find.textContaining('梅西这脚真漂亮'), findsNothing);

    await tester.tap(find.byKey(const Key('room-replay-pill')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(find.textContaining('梅西这脚真漂亮'), findsAtLeastNWidgets(1));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('没点回放时不接收解说投递', (tester) async {
    var calls = 0;
    await _pump(tester, fetcher: (_) async {
      calls++;
      return [_action()];
    });

    await tester.pump(const Duration(seconds: 12));
    expect(calls, 0);
    expect(find.textContaining('梅西这脚真漂亮'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}
