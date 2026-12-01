// 续接页（直链 / 刷新）必须带会话头。
//
// 回归来源：2026-12-01 读屏人工核查时发现，用 ?session=<id> 直接打开房间会 400——
// 网关的会话端点要求 X-Watch-Session，而 ResumePage 的首次读取漏了这个头。
import 'dart:convert';

import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('续接页读取会话时带上会话头', (tester) async {
    String? seenSessionHeader;
    String? seenPath;

    final client = MockClient((request) async {
      if (request.url.path == '/v1/watch-sessions/s1') {
        seenPath = request.url.path;
        seenSessionHeader = request.headers['X-Watch-Session'] ??
            request.headers['x-watch-session'];
        return http.Response(
          jsonEncode({
            'session_id': 's1',
            'match_id': 'demo-001',
            'state': 'active',
            'mode': 'quiet',
            'control_version': 1,
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'matches': <dynamic>[]}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: ResumePage(sessionId: 's1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }, () => client);

    expect(seenPath, '/v1/watch-sessions/s1');
    expect(seenSessionHeader, 's1',
        reason: '缺这个头，网关会返回 400，直链与刷新都打不开本场');

    await tester.pumpWidget(const SizedBox());
  });
}
