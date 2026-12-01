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

/// gateway 地址。许可与召回都在这里，界面只读。
const String kGatewayBaseUrl = String.fromEnvironment(
  'GATEWAY_BASE_URL',
  defaultValue: 'http://127.0.0.1:8080',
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

/// CP4b：一条可以被提起的已保存内容。界面只用来显示"这是什么、为什么"。
class RecallItem {
  const RecallItem({
    required this.kind,
    required this.purpose,
    required this.recalledBecause,
    required this.needsReview,
    this.expiresAt,
  });

  final String kind;
  final String purpose;
  final String recalledBecause;
  final bool needsReview;
  final String? expiresAt;

  /// 到期展示：未设置说"需复核"，不声称永久有效。
  String get expiryLabel {
    final raw = expiresAt;
    if (raw == null) return '还没有设置到期';
    final at = DateTime.tryParse(raw);
    if (at == null) return '到期：$raw';
    return '到期：${at.toLocal().toString().split('.').first}';
  }

  /// 观赛类偏好用 match_preference，其余用 expression_preference。
  String get consentType =>
      (kind == 'team_preference' || kind == 'explains_terms')
      ? 'match_preference'
      : 'expression_preference';

  /// 共同记录没有许可卡，只能删除；这类不在本轮给"关掉"入口。
  bool get canClose => kind != 'shared_record';

  String get label {
    switch (kind) {
      case 'info_density':
        return '信息密度';
      case 'sound_mode':
        return '声音方式';
      case 'low_motion_default':
        return '低动态';
      case 'quiet_default':
        return '默认安静';
      case 'team_preference':
        return '主队偏好';
      case 'explains_terms':
        return '解释术语';
      case 'shared_record':
        return '本场记录';
      default:
        return kind;
    }
  }
}

/// 一次召回查询的结果：条目，或一句需要让用户知道的说明。
class RecallResult {
  const RecallResult({this.items = const [], this.note = ''});
  final List<RecallItem> items;
  final String note;
}

/// 召回上下文客户端（gateway）。查询失败不影响本场问答。
class RecallApi {
  RecallApi({String? baseUrl, http.Client? client})
    : _baseUrl = baseUrl ?? kGatewayBaseUrl,
      _client = client ?? http.Client();

  final String _baseUrl;
  final http.Client _client;

  /// 读取本回合可被提起的已保存内容。
  ///
  /// 404（开关关闭）、403（共享显示）、409（删除处理中）都翻译成一句说明，
  /// 不当作错误弹窗——用户不需要为一次可放弃能力看到报错。
  Future<RecallResult> fetchRecall({
    required String sessionId,
    String task = 'general',
  }) async {
    try {
      final response = await _client
          .get(
            Uri.parse('$_baseUrl/v1/recall-context?task=$task'),
            headers: {'X-Watch-Session': sessionId},
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        final raw = (json['items'] as List<dynamic>? ?? const []);
        final items = raw.map((entry) {
          final m = entry as Map<String, dynamic>;
          return RecallItem(
            kind: (m['kind'] as String?) ?? '',
            purpose: (m['purpose'] as String?) ?? '',
            recalledBecause: (m['recalled_because'] as String?) ?? '',
            needsReview: (m['needs_review'] as bool?) ?? false,
            expiresAt: m['expires_at'] as String?,
          );
        }).toList();
        return RecallResult(items: items);
      }
      if (response.statusCode == 409) {
        return const RecallResult(note: '正在删除，期间不引用任何已保存内容。');
      }
      if (response.statusCode == 403) {
        return const RecallResult(note: '此设备暂不能查看私人资料。');
      }
      return const RecallResult();
    } catch (_) {
      return const RecallResult();
    }
  }

  /// 关掉一项：撤回对应的许可卡。撤回立即生效，不做二次挽留。
  Future<bool> revokeConsent({
    required String sessionId,
    required String consentType,
    required String scope,
  }) async {
    try {
      final response = await _client
          .post(
            Uri.parse('$_baseUrl/v1/consents'),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': sessionId,
              'Idempotency-Key': AskApi._uuidV4(),
            },
            body: jsonEncode({
              'consent_type': consentType,
              'scope': scope,
              'state': 'revoked',
            }),
          )
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }
}
