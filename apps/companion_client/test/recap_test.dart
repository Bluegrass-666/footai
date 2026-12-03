import 'package:companion_client/match_room/recap_api.dart';
import 'package:companion_client/match_room/recap_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('收束请求成功与失败', () async {
    late Uri seen;
    final ok = MockClient((req) async {
      seen = req.url;
      return http.Response(
        '{"session_id":"s1","text":"本场结束了。比分 2:1。","degraded":false}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final recap = await fetchRecap('s1', baseUrl: 'http://x', client: ok);
    expect(seen.path, '/v1/session-recaps');
    expect(recap.text, contains('2:1'));
    expect(recap.degraded, isFalse);

    final bad = MockClient((_) async => http.Response('{}', 503));
    await expectLater(
      fetchRecap('s1', baseUrl: 'http://x', client: bad),
      throwsA(isA<RecapException>()),
    );
  });

  test('游客保存返回 guest，不重试', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls += 1;
      return http.Response('{"code":"identity_required"}', 403);
    });
    final result = await saveRecap(
      'demo-001',
      sessionId: 's1',
      text: '本场结束了。',
      gatewayBase: 'http://x',
      client: client,
    );
    expect(result, RecapSaveResult.guest);
    expect(calls, 1);
  });

  test('共同记录能力关闭时返回 unavailable', () async {
    final client = MockClient((_) async => http.Response('{}', 404));
    final result = await saveRecap(
      'demo-001',
      sessionId: 's1',
      text: '本场结束了。',
      gatewayBase: 'http://x',
      client: client,
    );
    expect(result, RecapSaveResult.unavailable);
  });

  testWidgets('对话框展示正文、保存与离开', (tester) async {
    var saved = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => RecapDialog(
              text: '本场结束了。比分 2:1。',
              onSave: () async {
                saved += 1;
                return RecapSaveResult.guest;
              },
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('本场结束了。比分 2:1。'), findsOneWidget);

    await tester.tap(find.text('保存这一句'));
    await tester.pumpAndSettle();
    expect(find.text('游客本场不保存共同记录。'), findsOneWidget);
    expect(saved, 1);

    await tester.tap(find.text('不保存，离开'));
    await tester.pumpAndSettle();
    expect(find.text('本场收束'), findsNothing);
  });
}
