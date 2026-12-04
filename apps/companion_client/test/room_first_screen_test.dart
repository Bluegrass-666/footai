// macOS 两格回填暴露的首屏与焦点顺序问题（CP6d 之后）。
//
// 来源：docs/acceptance/CP6-web-macos-chrome-20261129.md、-safari-20261129.md
// 场景对应 openspec/changes/fix-room-first-screen-and-focus/ 的 1.1–1.3。
import 'package:companion_client/voice/mic_glyph.dart';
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

Future<void> _pump(
  WidgetTester tester, {
  String voiceCapability = 'local',
  Size size = const Size(1280, 745),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: SessionInfo(
        id: 's1',
        state: 'active',
        mode: 'quiet',
        controlVersion: 1,
        voiceCapability: voiceCapability,
      ),
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
    ),
  ));
  await tester.pump();
}


void main() {
  for (final height in [745.0, 898.0]) {
    testWidgets('首屏 ${height.toInt()}：两个输入与结束都在', (tester) async {
      await _pump(tester, size: Size(1280, height));

      expect(find.textContaining('想问什么'), findsOneWidget);
      expect(find.byType(MicGlyph), findsOneWidget);
    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
      expect(find.text('结束本场'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  }
}
