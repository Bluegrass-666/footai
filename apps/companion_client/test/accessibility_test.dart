// CP6d：语义结构、顺序与标签的确定性判定（任务 1.1–1.4）。
// SC13（59 号）：读屏用户能找到并执行"结束本场"，且结束后不再有新增播报。

import 'package:companion_client/voice/mic_glyph.dart';
import 'package:companion_client/accessibility/semantic_order.dart';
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
  home: '测试主队',
  away: '测试客队',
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

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: _session,
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
    ),
  ));
  await tester.pump();
}


void main() {
  group('分区顺序表', () {
    test('六段基准序不变', () {
      final bases = RoomSection.values.map((s) => s.baseOrder).toList();
      expect(bases, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
    });
  });

  testWidgets('结束本场可读且可执行', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);

    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('结束本场'), findsOneWidget);
    final node = tester.getSemantics(find.bySemanticsLabel('结束本场'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets('文字与语音入口都在页面上', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);

    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(MicGlyph), findsOneWidget);
    expect(find.text('荔小枝'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });
}
