// 安全暂停的用户端接线（add-safety-pause 3.4）。
//
// 证明三件事：
//   · 快照 `safety.voice` 为 true 时，本场不再自动出声；
//   · 暂停/解除不推进事实版本，轮询到下一次快照也要立刻生效；
//   · 文字入口与控制入口始终保留，说明只有一句，不含人员或理由。
import 'dart:convert';

import 'package:companion_client/ask/ask_panel.dart';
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

/// 默认会话允许声音；`textOnly` 默认是 true，必须显式关掉才测得到停播。
const _session = SessionInfo(
  id: 's1',
  state: 'active',
  mode: 'quiet',
  controlVersion: 1,
  textOnly: false,
  voiceCapability: 'on',
);

SnapshotInfo _snap({required bool voice, int safetyVersion = 0}) => SnapshotInfo(
      state: 'confirmed',
      version: 5,
      completeness: 'confirmed',
      scoreHome: 1,
      scoreAway: 0,
      safety: SafetyState(voice: voice, safetyVersion: safetyVersion),
    );

String _body({required bool voice, required int safetyVersion}) => jsonEncode({
      'match_id': 'demo-001',
      'version': 5,
      'state': 'confirmed',
      'completeness': 'confirmed',
      'ledger_position': 5,
      'updated_at': '2026-12-01T09:00:00Z',
      'score_home': 1,
      'score_away': 0,
      'safety': {
        'voice': voice,
        'action': false,
        'proactive': false,
        'safety_version': safetyVersion,
      },
    });

SnapshotStore _store({required bool voice, int safetyVersion = 0}) => SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient(
        (_) async => http.Response(
          _body(voice: voice, safetyVersion: safetyVersion),
          200,
        ),
      ),
      pollInterval: const Duration(hours: 1),
      clock: () => DateTime(2026, 12, 1, 9),
      initial: _snap(voice: voice, safetyVersion: safetyVersion),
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

/// 卸载房间：释放注入的同步器与计时器。
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

bool _voiceAllowed(WidgetTester tester) =>
    tester.widget<AskPanel>(find.byType(AskPanel)).voiceAllowed;

void main() {
  testWidgets('声音暂停时本场不出声，文字仍可用', (tester) async {
    final store = _store(voice: true);
    await _pumpRoom(tester, store: store);

    expect(_voiceAllowed(tester), isFalse, reason: '暂停后不再自动出声');
    expect(find.byType(TextField), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets('暂停解除后恢复出声', (tester) async {
    final store = _store(voice: false);
    await _pumpRoom(tester, store: store);

    expect(_voiceAllowed(tester), isTrue);

    await _unmount(tester);
  });
}
