import 'dart:convert';

import 'package:companion_client/match_room/proactive_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('读取投递列表并解析模板文案', () async {
    final client = MockClient((req) async {
      expect(req.url.path, '/v1/watch-sessions/s1/deliveries');
      expect(req.headers['X-Watch-Session'], 's1');
      return http.Response(
        jsonEncode({
          'session_id': 's1',
          'actions': [
            {
              'action_id': 'a1',
              'state': 'queued',
              'intent': 'key_fact',
              'control_version': 3,
              'fact_version': 9,
              'copy': '进球确认了，主队 2:1 客队。',
            }
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final actions =
        await fetchDeliveries('s1', baseUrl: 'http://x', client: client);
    expect(actions, hasLength(1));
    expect(actions.first.copy, contains('2:1'));
    expect(actions.first.factVersion, 9);
  });

  test('送达核对携带版本并要求 delivered', () async {
    late Map<String, dynamic> sent;
    final client = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, '/v1/watch-sessions/s1/deliveries/a1/deliver');
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'action_id': 'a1', 'state': 'delivered'}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final action = ProactiveAction(
      actionId: 'a1',
      state: 'queued',
      intent: 'key_fact',
      controlVersion: 3,
      factVersion: 9,
      createdAt: DateTime(2026, 12, 3, 16),
      copy: '进球确认了。',
    );
    final ok = await deliverAction('s1', action,
        baseUrl: 'http://x', client: client);
    expect(ok, isTrue);
    expect(sent['control_version'], 3);
    expect(sent['fact_version'], 9);
  });
}
