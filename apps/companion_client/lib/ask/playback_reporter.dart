// 播放状态上报。director 是播放状态的单一持有者；这里只做传输，不保存状态。
//
// 约束（CP3 施工设计 §6、§7）：
//   · 开始播放前先读 director：不可达、blocked 或控制版本落后时不出声；
//   · 停止类上报失败不改变本地已静音的结果；
//   · director 的 409 表示版本落后或非法迁移，调用方按"不能播"处理。
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// 播放状态上报接口。测试用假实现；不支持播放的平台用 Noop。
abstract class PlaybackReporter {
  /// 播放前复核并上报 armed。返回 false 表示不能播放。
  Future<bool> beforePlay({
    required String sessionId,
    required String turnId,
    required int controlVersion,
  });

  /// 上报 playing / ended / stopped。失败只记日志，不影响本地状态。
  Future<void> report({
    required String sessionId,
    required String turnId,
    required int controlVersion,
    required String state,
    String reason = '',
  });
}

/// 空实现：没有 director 地址或仅文字会话时使用。
class NoopPlaybackReporter implements PlaybackReporter {
  @override
  Future<bool> beforePlay({
    required String sessionId,
    required String turnId,
    required int controlVersion,
  }) async => true;

  @override
  Future<void> report({
    required String sessionId,
    required String turnId,
    required int controlVersion,
    required String state,
    String reason = '',
  }) async {}
}

/// HTTP 实现：直连 director 的既有播放状态端点。
class HttpPlaybackReporter implements PlaybackReporter {
  HttpPlaybackReporter({required this.baseUrl, http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 1);

  Uri _uri(String sessionId) =>
      Uri.parse('$baseUrl/v1/playback/${Uri.encodeComponent(sessionId)}');

  @override
  Future<bool> beforePlay({
    required String sessionId,
    required String turnId,
    required int controlVersion,
  }) async {
    if (controlVersion <= 0) return true;
    try {
      final current = await _client.get(_uri(sessionId)).timeout(_timeout);
      if (current.statusCode != 200) return false;
      final state =
          (jsonDecode(current.body) as Map<String, dynamic>)['state'] as String? ??
              'idle';
      if (state == 'blocked') return false;

      // 上一轮残留的状态先归位：ended 只能回 idle；playing/armed 只能先 stopped。
      if (state == 'ended') {
        await _post(sessionId, turnId, controlVersion, 'idle', 'natural_end');
      } else if (state == 'playing' || state == 'armed') {
        await _post(sessionId, turnId, controlVersion, 'stopped', 'stale');
      }

      final arm = await _post(
          sessionId, turnId, controlVersion, 'armed', 'eligible');
      return arm == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> report({
    required String sessionId,
    required String turnId,
    required int controlVersion,
    required String state,
    String reason = '',
  }) async {
    if (controlVersion <= 0) return;
    try {
      await _post(sessionId, turnId, controlVersion, state, reason);
    } catch (_) {
      // 本地已经静音或播完；上报失败不改变用户看到的结果。
    }
  }

  Future<int> _post(
    String sessionId,
    String turnId,
    int controlVersion,
    String state,
    String reason,
  ) async {
    final response = await _client
        .post(
          _uri(sessionId),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'turn_id': turnId,
            'state': state,
            'reason': reason,
            'control_version': controlVersion,
          }),
        )
        .timeout(_timeout);
    return response.statusCode;
  }
}
