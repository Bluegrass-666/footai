// 陪看问答回合的 HTTP 客户端（services/companion）。
//
// 约束（施工设计 §8，与 services/companion/internal/httpapi 对齐）：
//   · 建立回合必须带 Idempotency-Key（UUID），同键同请求返回原回合
//   · 回复正文只在 reply.ready 事件里下发一次；GET 状态不带正文
//   · 取消带固定原因 user_stop
//   · 错误按服务端 code 原样上抛，由界面决定怎么翻译
//
// 本文件只做传输，不保存界面状态；流式订阅由 http 的分块响应解析。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

/// 问答服务地址。与 main.dart 里的其它服务常量保持同一写法。
const String kCompanionBaseUrl = String.fromEnvironment(
  'COMPANION_BASE_URL',
  defaultValue: 'http://127.0.0.1:8082',
);

/// 合成服务地址。音频只在合成服务上取，问答服务不转发字节。
const String kTtsBaseUrl = String.fromEnvironment(
  'TTS_BASE_URL',
  defaultValue: 'http://127.0.0.1:8087',
);

/// 一段音频的读取地址。会话参数用于服务端再核对一次资格。
String speechAudioUrl(String speechId, String sessionId) {
  final id = Uri.encodeComponent(speechId);
  final sid = Uri.encodeQueryComponent(sessionId);
  return '$kTtsBaseUrl/v1/speech/$id/audio?session_id=$sid';
}

/// 服务端返回的错误。
class AskApiException implements Exception {
  AskApiException(this.code, this.message, {this.statusCode, this.requestId});

  final String code;
  final String message;
  final int? statusCode;
  final String? requestId;

  @override
  String toString() => 'AskApiException($code: $message)';
}

/// 一次问答回合的公开状态。正文不在这里，只有 reply.ready 才有。
class CompanionTurn {
  const CompanionTurn({
    required this.turnId,
    required this.state,
    this.sessionId,
  });

  final String turnId;
  final String state;
  final String? sessionId;

  factory CompanionTurn.fromJson(Map<String, dynamic> json) {
    final id = json['turn_id'] as String?;
    if (id == null || id.isEmpty) {
      throw AskApiException('missing_turn_id', '建立回合失败');
    }
    return CompanionTurn(
      turnId: id,
      state: (json['state'] as String?) ?? '',
      sessionId: json['session_id'] as String?,
    );
  }
}

/// 一条 SSE 事件。`data` 是解析后的 JSON。
class AskEvent {
  const AskEvent(this.name, this.data);

  final String name;
  final Map<String, dynamic> data;

  /// reply.ready 里的正文。
  String? get text => data['text'] as String?;

  /// 事件里的回合状态。
  String? get state => data['state'] as String?;
}

/// 问答服务的薄客户端。界面测试可 `implements AskApi` 换成假实现。
class AskApi {
  AskApi({String? baseUrl, http.Client? client})
    : _baseUrl = baseUrl ?? kCompanionBaseUrl,
      _client = client ?? http.Client();

  final String _baseUrl;
  final http.Client _client;

  static const Map<String, String> _jsonHeaders = {
    'Content-Type': 'application/json',
  };

  static const Duration _timeout = Duration(seconds: 15);

  /// 建立一次问答回合。总是生成新的 UUID 幂等键。
  Future<CompanionTurn> openTurn({
    required String sessionId,
    required String text,
    String? sourceVoiceTurnId,
  }) async {
    final headers = <String, String>{
      ..._jsonHeaders,
      'Idempotency-Key': _uuidV4(),
    };
    final payload = <String, dynamic>{
      'session_id': sessionId,
      'origin': sourceVoiceTurnId == null ? 'user_text' : 'user_voice',
      'text': text,
      'source_voice_turn_id': ?sourceVoiceTurnId,
    };
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/v1/companion-turns'),
          headers: headers,
          body: jsonEncode(payload),
        )
        .timeout(_timeout);
    return CompanionTurn.fromJson(_decode(response));
  }

  /// 取消一轮。原因固定为用户停止。
  Future<void> cancel(String turnId) async {
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/v1/companion-turns/$turnId/cancel'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{'reason': 'user_stop'}),
        )
        .timeout(_timeout);
    _decode(response);
  }

  /// 读取回合状态（不含正文）。
  Future<CompanionTurn> fetch(String turnId) async {
    final response = await _client
        .get(Uri.parse('$_baseUrl/v1/companion-turns/$turnId'))
        .timeout(_timeout);
    return CompanionTurn.fromJson(_decode(response));
  }

  /// 订阅回合事件。解析 `event:` / `data:` 行，空行分隔一条事件。
  ///
  /// 事件名原样保留（reply.planned / reply.ready / reply.cancelled /
  /// session.degraded），由调用方决定如何处理。
  Stream<AskEvent> events(String turnId) async* {
    final request = http.Request(
      'GET',
      Uri.parse('$_baseUrl/v1/companion-turns/$turnId/events'),
    );
    request.headers['Accept'] = 'text/event-stream';

    final http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } catch (error) {
      throw AskApiException('network_error', '$error');
    }
    if (response.statusCode != 200) {
      var body = <String, dynamic>{};
      try {
        body = _decodeBody(await response.stream.bytesToString());
      } catch (_) {
        body = <String, dynamic>{};
      }
      throw AskApiException(
        (body['code'] as String?) ?? 'events_http_${response.statusCode}',
        (body['message'] as String?) ?? '无法订阅问答事件',
        statusCode: response.statusCode,
        requestId: body['request_id'] as String?,
      );
    }

    var buffer = '';
    String? eventName;
    final dataLines = <String>[];

    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final newline = buffer.indexOf('\n');
        if (newline < 0) break;
        var line = buffer.substring(0, newline);
        buffer = buffer.substring(newline + 1);
        if (line.endsWith('\r')) {
          line = line.substring(0, line.length - 1);
        }

        if (line.isEmpty) {
          // 空行结束一条事件。只有带 data 的事件才下发。
          if (dataLines.isNotEmpty) {
            yield AskEvent(
              eventName ?? 'message',
              _decodeData(dataLines.join('\n')),
            );
          }
          eventName = null;
          dataLines.clear();
          continue;
        }
        if (line.startsWith(':')) {
          // 心跳注释行，跳过。
          continue;
        }
        final colon = line.indexOf(':');
        final field = colon < 0 ? line : line.substring(0, colon);
        var value = colon < 0 ? '' : line.substring(colon + 1);
        if (value.startsWith(' ')) value = value.substring(1);
        if (field == 'event') {
          eventName = value;
        } else if (field == 'data') {
          dataLines.add(value);
        }
      }
    }

    // 流结束时若还有未以空行收尾的事件，也照常下发。
    if (dataLines.isNotEmpty) {
      yield AskEvent(eventName ?? 'message', _decodeData(dataLines.join('\n')));
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    final body = _decodeBody(response.body);
    if (response.statusCode >= 400) {
      throw AskApiException(
        (body['code'] as String?) ?? 'http_${response.statusCode}',
        (body['message'] as String?) ?? '问答请求失败',
        statusCode: response.statusCode,
        requestId: body['request_id'] as String?,
      );
    }
    return body;
  }

  static Map<String, dynamic> _decodeBody(String source) {
    if (source.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // 非 JSON 当作空体，交给调用方按状态码处理。
    }
    return <String, dynamic>{};
  }

  static Map<String, dynamic> _decodeData(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // 事件体不合法时保留原文，界面可选择忽略。
    }
    return <String, dynamic>{'raw': source};
  }

  /// 生成 UUID v4（不引入额外依赖）。
  static String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
