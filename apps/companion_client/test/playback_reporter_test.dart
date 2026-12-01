import 'dart:convert';

import 'package:companion_client/ask/playback_reporter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('idle → armed，返回 true', () async {
    final seen = <String>[];
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'state': 'idle'}), 200);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      seen.add('${body['state']}:${body['control_version']}');
      return http.Response(jsonEncode({'state': body['state']}), 200);
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    final ok = await reporter.beforePlay(
        sessionId: 'ws-1', turnId: 'ct-1', controlVersion: 3);

    expect(ok, isTrue);
    expect(seen, ['armed:3']);
  });

  test('blocked 时不出声', () async {
    var posted = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'state': 'blocked'}), 200);
      }
      posted += 1;
      return http.Response('{}', 200);
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    final ok = await reporter.beforePlay(
        sessionId: 'ws-1', turnId: 'ct-1', controlVersion: 3);

    expect(ok, isFalse);
    expect(posted, 0, reason: 'blocked 时不应再上报 armed');
  });

  test('armed 被 409 拒绝时不出声', () async {
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'state': 'idle'}), 200);
      }
      return http.Response(
          jsonEncode({'code': 'stale_control_version'}), 409);
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    final ok = await reporter.beforePlay(
        sessionId: 'ws-1', turnId: 'ct-1', controlVersion: 3);

    expect(ok, isFalse);
  });

  test('director 不可达时不出声', () async {
    final client = MockClient((request) async {
      throw const FormatException('unreachable');
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    final ok = await reporter.beforePlay(
        sessionId: 'ws-1', turnId: 'ct-1', controlVersion: 3);

    expect(ok, isFalse);
  });

  test('上一轮 ended 先归 idle 再 armed', () async {
    final seen = <String>[];
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(jsonEncode({'state': 'ended'}), 200);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      seen.add(body['state'] as String);
      return http.Response(jsonEncode({'state': body['state']}), 200);
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    final ok = await reporter.beforePlay(
        sessionId: 'ws-1', turnId: 'ct-2', controlVersion: 4);

    expect(ok, isTrue);
    expect(seen, ['idle', 'armed']);
  });

  test('上报失败不抛错，本地结果不变', () async {
    final client = MockClient((request) async {
      throw const FormatException('unreachable');
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    await reporter.report(
      sessionId: 'ws-1',
      turnId: 'ct-1',
      controlVersion: 3,
      state: 'stopped',
      reason: 'user_stop',
    );
  });

  test('上报 stopped 携带原因与控制版本', () async {
    Map<String, dynamic>? body;
    final client = MockClient((request) async {
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response('{}', 200);
    });
    final reporter =
        HttpPlaybackReporter(baseUrl: 'http://director', client: client);

    await reporter.report(
      sessionId: 'ws-1',
      turnId: 'ct-1',
      controlVersion: 5,
      state: 'stopped',
      reason: 'hidden',
    );

    final sent = body ?? <String, dynamic>{};
    expect(sent['state'], 'stopped');
    expect(sent['reason'], 'hidden');
    expect(sent['control_version'], 5);
  });
}
