// 实时通道客户端：票据、连接、快照基线、增量、续接与退避。
//
// 任何失败都回落到既有轮询路径；会话结束或删除后不再自动重连。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../match_room/snapshot_store.dart';

const String kRealtimeBase = String.fromEnvironment(
  'REALTIME_BASE_URL',
  defaultValue: 'ws://127.0.0.1:8083',
);

/// 实时连接状态。只表达传输，不改变事实与控制。
/// disabled 表示服务端没有开启实时能力；closed 表示本场已结束或删除。
enum RealtimeStatus { connecting, connected, unavailable, disabled, closed }

/// 一条实时链路的最小接口；生产用 WebSocket，测试可注入假实现。
abstract class RealtimeLink {
  Stream<dynamic> get messages;
  void send(String text);
  void close();
}

class _WebSocketLink implements RealtimeLink {
  _WebSocketLink(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<dynamic> get messages => _channel.stream;

  @override
  void send(String text) => _channel.sink.add(text);

  @override
  void close() => _channel.sink.close();
}

RealtimeLink _connectWebSocket(Uri uri) =>
    _WebSocketLink(WebSocketChannel.connect(uri));

/// 有上限、带抖动的重连间隔：1/2/4/8/16 秒，±20%。
Duration backoffFor(int attempt, {Random? random}) {
  final seconds = min(16, 1 << (attempt.clamp(1, 5) - 1));
  final rng = random ?? Random();
  final factor = 0.8 + rng.nextDouble() * 0.4; // 0.8–1.2
  return Duration(milliseconds: (seconds * 1000 * factor).round());
}

class RealtimeClient extends ChangeNotifier {
  RealtimeClient({
    required this.sessionId,
    required this.gatewayBase,
    this.connectionBase = kRealtimeBase,
    http.Client? client,
    RealtimeLink Function(Uri uri)? connector,
    this.onSnapshot,
    this.onStatusChanged,
    this.onGap,
    this.maxAttempts = 6,
    Duration Function(int attempt)? backoff,
  })  : _client = client ?? http.Client(),
        _connector = connector ?? _connectWebSocket,
        _backoff = backoff ?? backoffFor;

  final String sessionId;
  final String gatewayBase;
  final String connectionBase;
  final void Function(SnapshotInfo snapshot)? onSnapshot;
  final void Function(RealtimeStatus status)? onStatusChanged;

  /// 序号缺口：调用方应重取快照，而不是猜测缺失内容。
  final void Function()? onGap;

  final int maxAttempts;
  final Duration Function(int attempt) _backoff;

  final http.Client _client;
  final RealtimeLink Function(Uri uri) _connector;

  RealtimeStatus _status = RealtimeStatus.connecting;
  RealtimeStatus get status => _status;

  RealtimeLink? _link;
  StreamSubscription<dynamic>? _sub;
  Timer? _retryTimer;
  bool _stopped = false;
  bool _closed = false;
  int _attempt = 0;

  String? _subscriptionId;
  int _lastSequence = 0;
  int _lastSnapshotVersion = 0;
  int _lastControlVersion = 0;
  final LinkedHashSet<String> _seen = LinkedHashSet<String>();

  /// 申请票据并连接。重复调用无副作用；恢复用 [retry]。
  Future<void> start() async {
    if (_stopped || _link != null) return;
    _attempt = 0;
    await _connect();
  }

  /// 用户手动重试：清掉退避并立刻再试一次。
  Future<void> retry() async {
    if (_stopped || _closed || _link != null) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _attempt = 0;
    _set(RealtimeStatus.connecting);
    await _connect();
  }

  Future<void> _connect() async {
    if (_stopped) return;
    try {
      final response = await _client
          .post(
            Uri.parse('$gatewayBase/v1/realtime/tickets'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'watch_session_id': sessionId}),
          )
          .timeout(const Duration(seconds: 5));
      if (_stopped) return;
      if (response.statusCode == 404) {
        _closed = true;
        _set(RealtimeStatus.disabled);
        return;
      }
      if (response.statusCode != 201) {
        _fail();
        return;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final ticket = body['ticket'] as String?;
      final url = body['connection_url'] as String?;
      if (ticket == null || ticket.isEmpty || url == null || url.isEmpty) {
        _fail();
        return;
      }
      // 票据放在查询参数里：Web 端无法给 WebSocket 握手附加自定义头。
      final uri = Uri.parse(url).replace(queryParameters: {'ticket': ticket});
      _link = _connector(uri);
      _sub = _link!.messages.listen(
        _onMessage,
        onError: (_) => _fail(),
        onDone: _fail,
        cancelOnError: true,
      );
    } catch (_) {
      _fail();
    }
  }

  void _onMessage(dynamic raw) {
    if (_stopped) return;
    Map<String, dynamic> message;
    try {
      message = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (_) {
      _fail();
      return;
    }
    if (message['message_id'] != null) {
      _onEnvelope(message);
      return;
    }
    switch (message['type']) {
      case 'connection_ready':
        _attempt = 0;
        _set(RealtimeStatus.connected);
        if (_subscriptionId == null) {
          _subscribe();
        } else {
          _sendResume();
        }
      case 'snapshot':
        _subscriptionId = message['subscription_id'] as String?;
        _lastSequence = 0;
        final snapshot = message['snapshot'];
        if (snapshot is Map<String, dynamic>) {
          onSnapshot?.call(SnapshotInfo.fromSessionSnapshot(snapshot));
          _lastSnapshotVersion =
              (snapshot['snapshot_version'] as num?)?.toInt() ?? 0;
          _ack(_lastSnapshotVersion, _lastControlVersion);
        }
      case 'resume_ok':
        _set(RealtimeStatus.connected);
      case 'error':
        _onError(message['code'] as String? ?? '');
    }
  }

  void _onError(String code) {
    switch (code) {
      case 'SESSION_ENDED':
        _closed = true;
        _fail(status: RealtimeStatus.closed);
      case 'RESUME_SNAPSHOT_REQUIRED':
        // 续接不可用：丢掉旧订阅，回到订阅重取基线。
        _subscriptionId = null;
        _lastSequence = 0;
        _subscribe();
        onGap?.call();
      case 'TOPIC_NOT_ALLOWED':
      case 'PROTOCOL_INVALID':
        _fail();
      default:
        _fail();
    }
  }

  void _onEnvelope(Map<String, dynamic> message) {
    final id = message['message_id'] as String? ?? '';
    final snapshotVersion = (message['snapshot_version'] as num?)?.toInt() ?? 0;
    final controlVersion = (message['control_version'] as num?)?.toInt() ?? 0;
    _lastSnapshotVersion = snapshotVersion;
    _lastControlVersion = controlVersion;
    if (id.isNotEmpty && _seen.contains(id)) {
      _ack(snapshotVersion, controlVersion); // 重复：确认但不重复呈现
      return;
    }
    final seq = (message['sequence'] as num?)?.toInt() ?? 0;
    if (seq <= _lastSequence) {
      _ack(snapshotVersion, controlVersion);
      return;
    }
    if (seq > _lastSequence + 1) {
      // 缺口：不猜缺失内容，交给快照重取。
      _lastSequence = seq;
      onGap?.call();
      return;
    }
    if (id.isNotEmpty) {
      _seen.add(id);
      if (_seen.length > 64) _seen.remove(_seen.first);
    }
    final payload = message['payload'];
    if (payload is Map<String, dynamic> && payload['snapshot_version'] != null) {
      onSnapshot?.call(SnapshotInfo.fromSessionSnapshot(payload));
    }
    _lastSequence = seq;
    _ack(snapshotVersion, controlVersion);
  }

  void _subscribe() {
    _link?.send(jsonEncode({
      'type': 'subscribe',
      'request_id': 'sub-${DateTime.now().microsecondsSinceEpoch}',
      'watch_session_id': sessionId,
      'topic': 'watch_session.snapshot_changed',
    }));
  }

  void _sendResume() {
    final sub = _subscriptionId;
    if (sub == null) return;
    _link?.send(jsonEncode({
      'type': 'resume',
      'subscription_id': sub,
      'last_sequence': _lastSequence,
      'last_snapshot_version': _lastSnapshotVersion,
      'control_version': _lastControlVersion,
    }));
  }

  void _ack(int snapshotVersion, int controlVersion) {
    final sub = _subscriptionId;
    if (sub == null) return;
    _link?.send(jsonEncode({
      'type': 'ack',
      'subscription_id': sub,
      'highest_contiguous_sequence': _lastSequence,
      'snapshot_version': snapshotVersion,
      'control_version': controlVersion,
    }));
  }

  void _fail({RealtimeStatus status = RealtimeStatus.unavailable}) {
    if (_stopped) return;
    _link?.close();
    _link = null;
    _sub?.cancel();
    _sub = null;
    if (_closed || status == RealtimeStatus.closed) {
      _set(RealtimeStatus.closed);
      return;
    }
    _set(RealtimeStatus.unavailable);
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_stopped || _closed) return;
    _attempt += 1;
    if (_attempt > maxAttempts) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(_backoff(_attempt), () {
      if (!_stopped && _link == null) unawaited(_connect());
    });
  }

  void _set(RealtimeStatus next) {
    if (_status == next) return;
    _status = next;
    onStatusChanged?.call(next);
    notifyListeners();
  }

  /// 停止连接；不再自动重连。
  @override
  void dispose() {
    _stopped = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _sub?.cancel();
    _sub = null;
    _link?.close();
    _link = null;
    _client.close();
    super.dispose();
  }
}
