// RT1：实时客户端的连接状态与回落。
//
// 不联网：票据请求用 MockClient，链路用假实现。
import 'dart:async';
import 'dart:convert';

import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:companion_client/realtime/realtime_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeLink implements RealtimeLink {
  final _controller = StreamController<dynamic>();
  final sent = <String>[];
  bool closed = false;

  @override
  Stream<dynamic> get messages => _controller.stream;

  @override
  void send(String text) => sent.add(text);

  @override
  void close() {
    closed = true;
    _controller.close();
  }

  void push(Map<String, dynamic> message) => _controller.add(jsonEncode(message));
}

RealtimeClient _client({
  required int ticketStatus,
  _FakeLink? link,
  void Function(Uri uri)? onUri,
  void Function(SnapshotInfo snapshot)? onSnapshot,
}) {
  final client = MockClient((request) async {
    if (ticketStatus != 201) return http.Response('{}', ticketStatus);
    return http.Response(
      jsonEncode({
        'ticket': 't-123',
        'watch_session_id': 's1',
        'connection_url': 'ws://127.0.0.1:8083/v1/connect',
        'expires_at': '2026-12-01T00:01:00Z',
        'allowed_topics': ['watch_session.snapshot_changed'],
        'resume_policy': 'snapshot_then_incremental',
      }),
      201,
      headers: {'content-type': 'application/json'},
    );
  });
  return RealtimeClient(
    sessionId: 's1',
    gatewayBase: 'http://127.0.0.1:8080',
    client: client,
    connector: (uri) {
      onUri?.call(uri);
      return link ?? _FakeLink();
    },
    onSnapshot: onSnapshot,
  );
}

void main() {
  test('能力未开启（404）时静默使用轮询', () async {
    final realtime = _client(ticketStatus: 404);
    await realtime.start();

    expect(realtime.status, RealtimeStatus.disabled);
    realtime.dispose();
  });

  test('票据失败进入不可用，供房间页恢复轮询', () async {
    final realtime = _client(ticketStatus: 500);
    await realtime.start();

    expect(realtime.status, RealtimeStatus.unavailable);
    realtime.dispose();
  });

  test('握手完成后进入已连接并订阅快照主题', () async {
    final link = _FakeLink();
    Uri? used;
    final realtime = _client(ticketStatus: 201, link: link, onUri: (uri) => used = uri);
    await realtime.start();

    expect(used!.queryParameters['ticket'], 't-123', reason: '票据通过查询参数传递');

    link.push({
      'type': 'connection_ready',
      'connection_id': 'rc_1',
      'watch_session_id': 's1',
      'allowed_topics': ['watch_session.snapshot_changed'],
      'server_time': '2026-12-01T00:00:00Z',
    });
    await Future<void>.delayed(Duration.zero);

    expect(realtime.status, RealtimeStatus.connected);
    expect(link.sent, hasLength(1));
    expect(link.sent.single, contains('watch_session.snapshot_changed'));

    realtime.dispose();
  });

  test('快照基线交给同步器', () async {
    final link = _FakeLink();
    SnapshotInfo? applied;
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      onSnapshot: (snapshot) => applied = snapshot,
    );
    await realtime.start();
    link.push({
      'type': 'connection_ready',
      'connection_id': 'rc_1',
      'watch_session_id': 's1',
      'allowed_topics': ['watch_session.snapshot_changed'],
      'server_time': '2026-12-01T00:00:00Z',
    });
    link.push({
      'type': 'snapshot',
      'subscription_id': 'sub_1',
      'sequence': 0,
      'snapshot': {
        'session_id': 's1',
        'state': 'active',
        'fact_status': 'confirmed',
        'snapshot_version': 5,
        'score': {'home': 1, 'away': 0},
        'delivery_policy': 'deliver_confirmed_only',
        'notice': '已确认的更新会尽快告诉你。',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(applied?.version, 5);
    expect(applied?.scoreHome, 1);

    realtime.dispose();
  });

  test('服务端错误进入不可用', () async {
    final link = _FakeLink();
    final realtime = _client(ticketStatus: 201, link: link);
    await realtime.start();
    link.push({'type': 'error', 'code': 'SESSION_ENDED', 'message': '本场已结束。'});
    await Future<void>.delayed(Duration.zero);

    expect(realtime.status, RealtimeStatus.unavailable);
    realtime.dispose();
  });
}
