// CP6d：受控播报的确定性判定（任务 2.1–2.3）。
import 'package:companion_client/accessibility/announcer.dart';
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('白名单与去重', () {
    test('同一句话在窗口内只念一次', () {
      var now = DateTime(2026, 11, 29, 12, 0, 0);
      final announcer = Announcer(sink: (_) {}, clock: () => now);
      expect(announcer.say(AnnouncementKind.factCorrection, '比分已更正'), isTrue);
      expect(announcer.say(AnnouncementKind.factCorrection, '比分已更正'), isFalse);
      expect(announcer.spoken, ['比分已更正']);

      now = now.add(const Duration(seconds: 4));
      expect(announcer.say(AnnouncementKind.factCorrection, '比分已更正'), isTrue);
      expect(announcer.spoken, hasLength(2));
    });

    test('窗口内超过上限的播报被丢弃并留痕', () {
      final now = DateTime(2026, 11, 29, 12, 0, 0);
      final announcer = Announcer(sink: (_) {}, clock: () => now);
      expect(announcer.say(AnnouncementKind.controlApplied, '档位已切换'), isTrue);
      expect(announcer.say(AnnouncementKind.voiceStarted, '正在听'), isTrue);
      expect(announcer.say(AnnouncementKind.factCorrection, '比分已更正'), isFalse,
          reason: '窗口已满，急事也不插队打断');
      expect(announcer.shed, contains('比分已更正'));
    });

    test('空消息不播报', () {
      final announcer = Announcer(sink: (_) {});
      expect(announcer.say(AnnouncementKind.sessionEnded, '   '), isFalse);
      expect(announcer.spoken, isEmpty);
    });

    test('reset 后窗口清空', () {
      final now = DateTime(2026, 11, 29, 12, 0, 0);
      final announcer = Announcer(sink: (_) {}, clock: () => now);
      announcer.say(AnnouncementKind.controlApplied, 'A');
      announcer.say(AnnouncementKind.controlApplied, 'B');
      announcer.reset();
      expect(announcer.say(AnnouncementKind.controlApplied, 'A'), isTrue);
    });
  });

  group('房间页只在五类变化上播报', () {
    testWidgets('轮询不播报，更正只播一次，降级只播一次', (tester) async {
      var now = DateTime(2026, 11, 29, 21, 0, 0);
      final announcer = Announcer(sink: (_) {}, clock: () => now);
      final store = SnapshotStore(
        matchId: 'demo-001',
        baseUrl: 'http://127.0.0.1:1',
        client: MockClient((_) async => http.Response('{}', 200)),
        pollInterval: const Duration(hours: 1),
        initial: const SnapshotInfo(
          state: 'confirmed',
          version: 3,
          completeness: 'confirmed',
          scoreHome: 1,
          scoreAway: 0,
        ),
      );

      await tester.pumpWidget(MaterialApp(
        home: RoomPage(
          match: const MatchInfo(
            id: 'demo-001',
            home: '主队',
            away: '客队',
            status: 'live',
            kickoffAt: '',
          ),
          session: const SessionInfo(
              id: 's1', state: 'active', mode: 'quiet', controlVersion: 1),
          snapshotStore: store,
          capabilityPlatform: _Platform(),
          announcer: announcer,
        ),
      ));
      await tester.pump();
      expect(announcer.spoken, isEmpty, reason: '进房与首次读快照不播报');

      // 同版本重复读：静默
      store.applySnapshot(const SnapshotInfo(
        state: 'confirmed',
        version: 3,
        completeness: 'confirmed',
        scoreHome: 1,
        scoreAway: 0,
      ));
      await tester.pump();
      expect(announcer.spoken, isEmpty, reason: '轮询不打断读屏');

      // 更正到达：播一次
      now = now.add(const Duration(seconds: 10));
      store.applySnapshot(const SnapshotInfo(
        state: 'confirmed',
        version: 4,
        completeness: 'corrected',
        scoreHome: 1,
        scoreAway: 1,
      ));
      await tester.pump();
      expect(announcer.spoken.where((m) => m.contains('更正')), hasLength(1));

      // 同一更正再次到达：不重复
      store.applySnapshot(const SnapshotInfo(
        state: 'confirmed',
        version: 4,
        completeness: 'corrected',
        scoreHome: 1,
        scoreAway: 1,
      ));
      await tester.pump();
      expect(announcer.spoken.where((m) => m.contains('更正')), hasLength(1));

      // 连续失败三次：严重降级播一次
      now = now.add(const Duration(seconds: 10));
      for (var i = 0; i < 3; i++) {
        store.applyFailure();
        await tester.pump();
      }
      expect(announcer.spoken.where((m) => m.contains('网络不稳')), hasLength(1));

      await tester.pumpWidget(const SizedBox());
    });
  });
}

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
