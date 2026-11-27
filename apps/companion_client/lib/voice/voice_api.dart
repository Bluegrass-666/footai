// 语音回合的 HTTP 传输实现。
//
// 约束（施工设计 §8）：
//   · 每个写操作带 operation_id 去重
//   · 错误按服务端 code 映射，不把内部信息展示给用户
//   · 取消不等待在途请求：服务端以取消为准

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'voice_turn.dart';

/// 服务端返回的错误。
class VoiceTransportException implements Exception {
  VoiceTransportException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'VoiceTransportException($code: $message)';

  /// 把服务端 code 翻译成用户能读的话（施工设计 §4.3）。
  String get userMessage {
    switch (code) {
      case 'session_not_found':
        return '没有找到这个本场会话。';
      case 'session_not_active':
        return '本场已经结束，语音已停止。';
      case 'VOICE_TURN_CANCELLED':
        return '这一轮已取消。';
      case 'VOICE_TURN_EXPIRED':
        return '这一轮已过期，可以重新开始。';
      case 'VOICE_TURN_NOT_ACTIVE':
        return '这一轮当前不接收音频。';
      case 'SEGMENT_OUT_OF_ORDER':
        return '这段语音没有完整送达。';
      case 'AUDIO_FORMAT_UNSUPPORTED':
        return '音频格式不符合协商结果。';
      case 'VOICE_RATE_LIMITED':
        return '这段语音无法继续处理，可以用文字或稍后再试。';
      case 'turn_not_found':
        return '没有找到这一轮语音。';
      case 'dependency_unavailable':
        return '语音暂时不可用，可以用文字继续。';
      default:
        return '语音暂时不可用，可以用文字继续。';
    }
  }
}

/// 通过 HTTP 调用 services/voice。
class HttpVoiceTransport implements VoiceTurnTransport {
  HttpVoiceTransport({required this.baseUrl, http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  static const Map<String, String> _jsonHeaders = {
    'Content-Type': 'application/json',
  };

  static const Duration _timeout = Duration(seconds: 10);

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    Map<String, dynamic> body = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      try {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {
        body = <String, dynamic>{};
      }
    }
    if (response.statusCode >= 400) {
      throw VoiceTransportException(
        (body['code'] as String?) ?? 'unknown_${response.statusCode}',
        (body['message'] as String?) ?? '语音请求失败',
      );
    }
    return body;
  }

  @override
  Future<String> create({required String operationId, required String sessionId}) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{
            'operation_id': operationId,
            'session_id': sessionId,
            'mode': 'push_to_talk',
            'retain_transcript': false,
          }),
        )
        .timeout(_timeout);
    final body = await _decode(response);
    final turnId = body['turn_id'] as String?;
    if (turnId == null) {
      throw VoiceTransportException('missing_turn_id', '创建回合失败');
    }
    return turnId;
  }

  @override
  Future<void> start({required String turnId, required String operationId}) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns/$turnId/start'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{'operation_id': operationId}),
        )
        .timeout(_timeout);
    await _decode(response);
  }

  @override
  Future<void> sendFrame({required String turnId, required VoiceFrame frame}) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns/$turnId/frames'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{
            'segment_id': 'seg_${frame.sequence.toString().padLeft(4, '0')}',
            'sequence': frame.sequence,
            'audio_offset_ms': frame.audioOffsetMs,
            'duration_ms': frame.durationMs,
            'format_version': 'v1',
            'capture_state': 'speech_active',
            'audio_b64': frame.pcmBase64,
          }),
        )
        .timeout(_timeout);
    await _decode(response);
  }

  @override
  Future<VoiceSealResult> seal({
    required String turnId,
    required String operationId,
    required int lastSequence,
  }) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns/$turnId/seal'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{
            'operation_id': operationId,
            'last_segment_id': 'seg_${lastSequence.toString().padLeft(4, '0')}',
            'last_sequence': lastSequence,
          }),
        )
        .timeout(_timeout);
    final body = await _decode(response);
    final state = _stateFromServer(body['state'] as String?);
    final transcript = body['transcript'];
    String? text;
    String? reason;
    if (transcript is Map<String, dynamic>) {
      text = transcript['text'] as String?;
      reason = transcript['reason'] as String?;
    }
    return VoiceSealResult(state: state, text: text, reason: reason);
  }

  @override
  Future<void> cancel({required String turnId, required String operationId}) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns/$turnId/cancel'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{
            'operation_id': operationId,
            'reason': 'user_cancelled',
          }),
        )
        .timeout(_timeout);
    await _decode(response);
  }

  @override
  Future<void> adopt({required String turnId, required String operationId}) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/v1/voice-turns/$turnId/adopt'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{'operation_id': operationId}),
        )
        .timeout(_timeout);
    await _decode(response);
  }

  /// 订阅临时文字（SSE）。只转发 `voice.transcript_partial`，其它事件一律忽略。
  @override
  Stream<String> subscribePartials(String turnId) async* {
    final request = http.Request('GET', Uri.parse('$baseUrl/v1/voice-turns/$turnId/events'));
    final http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } catch (_) {
      return;
    }
    if (response.statusCode != 200) {
      return;
    }

    var buffer = '';
    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (buffer.contains('\n\n')) {
        final end = buffer.indexOf('\n\n');
        final frame = buffer.substring(0, end);
        buffer = buffer.substring(end + 2);

        final dataLines = frame
            .split('\n')
            .where((line) => line.startsWith('data:'))
            .map((line) => line.substring(5).trim())
            .toList();
        if (dataLines.isEmpty) {
          continue;
        }
        try {
          final decoded = jsonDecode(dataLines.join('\n'));
          if (decoded is Map<String, dynamic> &&
              decoded['state'] == 'partial' &&
              decoded['text'] is String) {
            yield decoded['text'] as String;
          }
        } catch (_) {
          // 帧不合法就跳过，不打断整个订阅
        }
      }
    }
  }

  static VoiceTurnState _stateFromServer(String? state) {
    switch (state) {
      case 'review':
        return VoiceTurnState.review;
      case 'uncertain':
        return VoiceTurnState.uncertain;
      case 'cancelled':
        return VoiceTurnState.cancelled;
      case 'failed':
        return VoiceTurnState.failed;
      case 'sealing':
        return VoiceTurnState.sealing;
      case 'capturing':
      case 'active':
        return VoiceTurnState.capturing;
      default:
        return VoiceTurnState.failed;
    }
  }
}
