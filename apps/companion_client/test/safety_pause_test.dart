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

const _notice = '本场声音暂时停止；文字与你的控制仍可用。';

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
  testWidgets('快照声音暂停：自动声音关闭，文字仍可用并给一句说明', (tester) async {
    final store = _store(voice: true, safetyVersion: 1);
    await _pumpRoom(tester, store: store);

    expect(find.text(_notice), findsOneWidget);
    expect(_voiceAllowed(tester), isFalse, reason: '暂停生效时不得自动播放');
    expect(
      tester.widget<TextField>(find.byType(TextField)).enabled,
      isTrue,
      reason: '文字入口必须保留',
    );

    await _unmount(tester);
  });

  testWidgets('轮询读到暂停就停声音；解除后恢复，文字全程不动', (tester) async {
    final store = _store(voice: false);
    await _pumpRoom(tester, store: store);
    expect(_voiceAllowed(tester), isTrue, reason: '未暂停时仍可出声');

    // 同一事实版本，只有 safety 变化：必须被采用。
    store.applySnapshot(_snap(voice: true, safetyVersion: 1));
    await tester.pump();

    expect(find.text(_notice), findsOneWidget);
    expect(_voiceAllowed(tester), isFalse);
    expect(
      tester.widget<TextField>(find.byType(TextField)).enabled,
      isTrue,
    );

    store.applySnapshot(_snap(voice: false, safetyVersion: 2));
    await tester.pump();

    expect(find.text(_notice), findsNothing, reason: '解除后不再保留旧说明');
    expect(_voiceAllowed(tester), isTrue);

    await _unmount(tester);
  });

  testWidgets('用户已选仅文字时，不再追加暂停说明', (tester) async {
    const textOnly = SessionInfo(
      id: 's1',
      state: 'active',
      mode: 'quiet',
      controlVersion: 1,
      textOnly: true,
      voiceCapability: 'on',
    );
    final store = _store(voice: true, safetyVersion: 1);
    await _pumpRoom(tester, store: store, session: textOnly);

    expect(find.text(_notice), findsNothing);
    expect(_voiceAllowed(tester), isFalse);

    await _unmount(tester);
  });
}
