// 事件时间线的只读 HTTP 客户端。
//
// 约束：
//   · 只读 GET，不轮询、不订阅、不缓存；
//   · 失败抛出带类别的时间线异常，由界面决定展示，不假装有数据。

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'timeline_models.dart';

/// 时间线读取失败。
class TimelineException implements Exception {
  TimelineException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'TimelineException($code: $message)';
}

/// 读取一次公开时间线。不做磁盘或内存缓存。
Future<MatchTimeline> fetchTimeline(
  String matchId, {
  required String baseUrl,
  http.Client? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .get(Uri.parse('$baseUrl/v1/matches/$matchId/timeline'))
        .timeout(timeout);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw TimelineException('bad_response', '时间线响应格式不正确');
      }
      return MatchTimeline.fromJson(decoded);
    }
    if (response.statusCode == 404) {
      throw TimelineException('match_not_found', '没有找到这场比赛');
    }
    throw TimelineException(
      'http_${response.statusCode}',
      '时间线暂时不可用',
    );
  } on TimelineException {
    rethrow;
  } on TimeoutException {
    throw TimelineException('timeout', '时间线读取超时');
  } catch (_) {
    throw TimelineException('network', '时间线暂时不可用');
  } finally {
    if (ownsClient) httpClient.close();
  }
}
