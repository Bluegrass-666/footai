// 实时通道客户端：申请票据、建立连接、接收快照基线。
//
// RT1 只做到「连上并拿到一次快照」；增量、序号与续接在后续阶段。
// 任何失败都回落到既有轮询路径，不在后台无限重试。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../match_room/snapshot_store.dart';

const String kRealtimeBase = String.fromEnvironment(
  'REALTIME_BASE_URL',
  defaultValue: 'ws://127.0.0.1:8083',
);

/// 实时连接状态。只表达传输，不改变事实与控制。
/// disabled 表示服务端没有开启实时能力，界面不提示失败。
enum RealtimeStatus { connecting, connected, unavailable, disabled }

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

/// 最小实时客户端。
class RealtimeClient extends ChangeNotifier {
  RealtimeClient({
    required this.sessionId,
    required this.gatewayBase,
    this.connectionBase = kRealtimeBase,
    http.Client? client,
    RealtimeLink Function(Uri uri)? connector,
    this.onSnapshot,
    this.onStatusChanged,
  })  : _client = client ?? http.Client(),
        _connector = connector ?? _connectWebSocket;

  final String sessionId;
  final String gatewayBase;
  final String connectionBase;
  final void Function(SnapshotInfo snapshot)? onSnapshot;
  final void Function(RealtimeStatus status)? onStatusChanged;

  final http.Client _client;
  final RealtimeLink Function(Uri uri) _connector;

  RealtimeStatus _status = RealtimeStatus.connecting;
  RealtimeStatus get status => _status;

  RealtimeLink? _link;
  StreamSubscription<dynamic>? _sub;
  bool _stopped = false;

  /// 申请票据并连接。重复调用无副作用。
  Future<void> start() async {
    if (_stopped || _link != null) return;
    _set(RealtimeStatus.connecting);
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
        // 能力未开启：静默使用轮询，不把“没有实时”说成故障。
        _set(RealtimeStatus.disabled);
        return;
      }
      if (response.statusCode != 201) {
        _set(RealtimeStatus.unavailable);
        return;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final ticket = body['ticket'] as String?;
      final url = body['connection_url'] as String?;
      if (ticket == null || ticket.isEmpty || url == null || url.isEmpty) {
        _set(RealtimeStatus.unavailable);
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
    switch (message['type']) {
      case 'connection_ready':
        _set(RealtimeStatus.connected);
        _subscribe();
      case 'snapshot':
        final snapshot = message['snapshot'];
        if (snapshot is Map<String, dynamic>) {
          onSnapshot?.call(SnapshotInfo.fromSessionSnapshot(snapshot));
        }
      case 'error':
        _fail();
    }
  }

  void _subscribe() {
    _link?.send(jsonEncode({
      'type': 'subscribe',
      'request_id': 'sub-${DateTime.now().microsecondsSinceEpoch}',
      'watch_session_id': sessionId,
      'topic': 'watch_session.snapshot_changed',
    }));
  }

  void _fail() {
    if (_stopped) return;
    _link?.close();
    _link = null;
    _sub?.cancel();
    _sub = null;
    _set(RealtimeStatus.unavailable);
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
    _sub?.cancel();
    _sub = null;
    _link?.close();
    _link = null;
    _client.close();
    super.dispose();
  }
}
