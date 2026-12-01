// RT1：实时客户端的连接状态与回落。
//
// 不联网：票据请求用 MockClient，链路用假实现。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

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
  void Function()? onGap,
  RealtimeLink Function(Uri uri)? connector,
  Duration Function(int attempt)? backoff,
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
    connector: connector ??
        (uri) {
          onUri?.call(uri);
          return link ?? _FakeLink();
        },
    onSnapshot: onSnapshot,
    onGap: onGap,
    backoff: backoff,
  );
}

void _pushReady(_FakeLink link) {
  link.push({
    'type': 'connection_ready',
    'connection_id': 'rc_1',
    'watch_session_id': 's1',
    'allowed_topics': ['watch_session.snapshot_changed'],
    'server_time': '2026-12-01T00:00:00Z',
  });
}

void _pushBaseline(_FakeLink link, {int version = 5}) {
  link.push({
    'type': 'snapshot',
    'subscription_id': 'sub_1',
    'sequence': 0,
    'snapshot': {
      'session_id': 's1',
      'fact_status': 'confirmed',
      'snapshot_version': version,
      'score': {'home': 1, 'away': 0},
      'delivery_policy': 'deliver_confirmed_only',
    },
  });
}

Map<String, dynamic> _event({
  required String id,
  required int sequence,
  int version = 6,
  int home = 2,
  String topic = 'watch_session.snapshot_changed',
}) =>
    {
      'message_id': id,
      'topic': topic,
      'watch_session_id': 's1',
      'subscription_id': 'sub_1',
      'sequence': sequence,
      'snapshot_version': version,
      'control_version': 1,
      'issued_at': '2026-12-01T00:00:01Z',
      'expires_at': '2026-12-01T00:00:11Z',
      'payload': {
        'snapshot_version': version,
        'fact_status': 'confirmed',
        'score': {'home': home, 'away': 0},
      },
    };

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
    link.push({'type': 'error', 'code': 'PROTOCOL_INVALID', 'message': '实时更新暂不可用。'});
    await Future<void>.delayed(Duration.zero);

    expect(realtime.status, RealtimeStatus.unavailable);
    realtime.dispose();
  });

  test('重复 message_id 只应用一次但仍确认', () async {
    final link = _FakeLink();
    final applied = <int>[];
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      onSnapshot: (snapshot) => applied.add(snapshot.version),
    );
    await realtime.start();
    _pushReady(link);
    _pushBaseline(link);
    final event = _event(id: 'm1', sequence: 1);
    link.push(event);
    link.push(event);
    await Future<void>.delayed(Duration.zero);

    expect(applied, [5, 6], reason: '同一条消息只呈现一次');
    final acks = link.sent.where((m) => m.contains('"type":"ack"')).length;
    expect(acks, greaterThanOrEqualTo(3), reason: '基线、首次与重复都要确认');
    realtime.dispose();
  });

  test('序号缺口触发重取且不应用缺口内容', () async {
    final link = _FakeLink();
    var gaps = 0;
    final applied = <int>[];
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      onSnapshot: (snapshot) => applied.add(snapshot.version),
      onGap: () => gaps += 1,
    );
    await realtime.start();
    _pushReady(link);
    _pushBaseline(link);
    link.push(_event(id: 'm2', sequence: 3));
    await Future<void>.delayed(Duration.zero);

    expect(gaps, 1);
    expect(applied, [5], reason: '不猜缺失内容');
    realtime.dispose();
  });

  test('旧序号不重复应用', () async {
    final link = _FakeLink();
    final applied = <int>[];
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      onSnapshot: (snapshot) => applied.add(snapshot.version),
    );
    await realtime.start();
    _pushReady(link);
    _pushBaseline(link);
    link.push(_event(id: 'm1', sequence: 1));
    link.push(_event(id: 'm3', sequence: 1, version: 7));
    await Future<void>.delayed(Duration.zero);

    expect(applied, [5, 6]);
    realtime.dispose();
  });

  test('退避基数为 1/2/4/8/16 秒且带抖动', () {
    for (var attempt = 1; attempt <= 5; attempt++) {
      final base = 1 << (attempt - 1);
      final delay = backoffFor(attempt, random: Random(7));
      expect(
        delay.inMilliseconds,
        inInclusiveRange(base * 800, base * 1200),
        reason: '第 $attempt 次退避应在 ${base}s 的 ±20% 内',
      );
    }
  });

  test('连续失败达到上限后停止重试', () async {
    var ticketCalls = 0;
    final client = MockClient((_) async {
      ticketCalls += 1;
      return http.Response('{}', 500);
    });
    final realtime = RealtimeClient(
      sessionId: 's1',
      gatewayBase: 'http://127.0.0.1:8080',
      client: client,
      connector: (_) => _FakeLink(),
      backoff: (_) => Duration.zero,
      maxAttempts: 1,
    );
    await realtime.start();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(ticketCalls, 2, reason: '首次申请加一次重试后停止');
    expect(realtime.status, RealtimeStatus.unavailable);
    realtime.dispose();
  });

  test('重连时用游标续接', () async {
    final link1 = _FakeLink();
    final link2 = _FakeLink();
    var calls = 0;
    final realtime = _client(
      ticketStatus: 201,
      connector: (_) => calls++ == 0 ? link1 : link2,
      backoff: (_) => const Duration(hours: 1),
    );
    await realtime.start();
    _pushReady(link1);
    _pushBaseline(link1);
    await Future<void>.delayed(Duration.zero);
    expect(realtime.status, RealtimeStatus.connected);

    // 模拟断线，再由用户手动重试（避免自动退避的计时器干扰）。
    link1.close();
    await Future<void>.delayed(Duration.zero);
    await realtime.retry();
    _pushReady(link2);
    await Future<void>.delayed(Duration.zero);

    expect(link2.sent.any((m) => m.contains('"type":"resume"')), isTrue);
    expect(link2.sent.any((m) => m.contains('"last_sequence":0')), isTrue);
    realtime.dispose();
  });

  test('会话结束后进入关闭且不再重连', () async {
    final link = _FakeLink();
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      backoff: (_) => Duration.zero,
    );
    await realtime.start();
    _pushReady(link);
    link.push({'type': 'error', 'code': 'SESSION_ENDED', 'message': '本场已结束。'});
    await Future<void>.delayed(Duration.zero);

    expect(realtime.status, RealtimeStatus.closed);
    realtime.dispose();
  });

  test('控制变化不当作快照应用', () async {
    final link = _FakeLink();
    final applied = <int>[];
    final realtime = _client(
      ticketStatus: 201,
      link: link,
      onSnapshot: (snapshot) => applied.add(snapshot.version),
    );
    await realtime.start();
    _pushReady(link);
    _pushBaseline(link);
    link.push({
      'message_id': 'm4',
      'topic': 'watch_session.control_changed',
      'watch_session_id': 's1',
      'subscription_id': 'sub_1',
      'sequence': 1,
      'snapshot_version': 5,
      'control_version': 2,
      'issued_at': '2026-12-01T00:00:01Z',
      'expires_at': '2026-12-01T00:00:11Z',
      'payload': {'state': 'paused', 'control_version': 2},
    });
    await Future<void>.delayed(Duration.zero);

    expect(applied, [5], reason: '控制消息不携带事实');
    realtime.dispose();
  });
}
