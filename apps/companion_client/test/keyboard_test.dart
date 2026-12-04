// CP6d：键盘、焦点与字号（任务 3.1–3.4、4.1–4.3）。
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

const _session = SessionInfo(
  id: 's1',
  state: 'active',
  mode: 'quiet',
  controlVersion: 1,
  voiceCapability: 'local',
);

const _snapshot = SnapshotInfo(
  state: 'confirmed',
  version: 3,
  completeness: 'confirmed',
  scoreHome: 1,
  scoreAway: 0,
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

Future<void> _pump(WidgetTester tester, {double textScale = 1.0}) async {
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: RoomPage(
        match: _match,
        session: _session,
        snapshotStore: _store(),
        capabilityPlatform: _Platform(),
      ),
    ),
  ));
  await tester.pump();
}


void main() {
  testWidgets('200% 字号、360×640 下不溢出且结束可达', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester, textScale: 2.0);

    expect(tester.takeException(), isNull, reason: '放大后不应溢出');
    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.text('结束本场'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
