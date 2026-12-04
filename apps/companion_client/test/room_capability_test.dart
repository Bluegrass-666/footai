// CP6c：分步入口与降级的界面判定（w11–w15 的界面部分）。
//
// 注入假能力平台与假同步器：不联网、不等计时器、不发权限请求。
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

class _FakePlatform implements CapabilityPlatform {
  _FakePlatform({this.mic = CapabilityState.needsUserAction});

  final CapabilityState mic;
  CapabilityState stage = CapabilityState.available;
  int micCalls = 0;
  int audioCalls = 0;
  int stageCalls = 0;

  @override
  Future<CapabilityState> probeMicrophone() async {
    micCalls += 1;
    return mic;
  }

  @override
  Future<CapabilityState> probeAudioPlayback() async {
    audioCalls += 1;
    return CapabilityState.available;
  }

  @override
  Future<CapabilityState> probeStage() async {
    stageCalls += 1;
    return stage;
  }
}

SnapshotStore _store() => SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient((_) async => http.Response('{}', 200)),
      pollInterval: const Duration(hours: 1),
      initial: _snapshot,
    );

Future<void> _pumpRoom(
  WidgetTester tester, {
  required SnapshotStore store,
  required _FakePlatform platform,
  SessionInfo session = _session,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: session,
      snapshotStore: store,
      capabilityPlatform: platform,
    ),
  ));
  await tester.pump();
}


Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('w12 进房不探测麦克风', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(tester, store: store, platform: platform);

    expect(platform.micCalls, 0, reason: '进房不请求麦克风许可');

    await _unmount(tester);
  });

  testWidgets('w13 麦克风不支持时点一次就说明', (tester) async {
    final store = _store();
    final platform = _FakePlatform(mic: CapabilityState.notSupported);
    await _pumpRoom(tester, store: store, platform: platform);

    await tester.ensureVisible(find.byType(MicGlyph));
    await tester.tap(find.byType(MicGlyph));
    await tester.pump();
    await tester.pump();

    expect(platform.micCalls, 1, reason: '点一次探测到不支持');

    await _unmount(tester);
  });
}
