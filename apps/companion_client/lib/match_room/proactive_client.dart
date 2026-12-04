// 主动提醒的投递轮询与送达核对。
//
// 约束：
//   · 只读列表 + 送达核对；不生成内容；
//   · 只展示服务端下发的模板文案，不触发声音；
//   · 失败静默，不影响事实与对话路径。
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ProactiveAction {
  const ProactiveAction({
    required this.actionId,
    required this.state,
    required this.intent,
    required this.controlVersion,
    required this.factVersion,
    required this.createdAt,
    this.copy,
  });

  final String actionId;
  final String state;
  final String intent;
  final int controlVersion;
  final int factVersion;
  final DateTime createdAt;
  final String? copy;

  factory ProactiveAction.fromJson(Map<String, dynamic> json) {
    return ProactiveAction(
      actionId: (json['action_id'] as String?) ?? '',
      state: (json['state'] as String?) ?? '',
      intent: (json['intent'] as String?) ?? '',
      controlVersion: (json['control_version'] as num?)?.toInt() ?? 0,
      factVersion: (json['fact_version'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse((json['created_at'] as String?) ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
      copy: json['copy'] as String?,
    );
  }
}

Future<List<ProactiveAction>> fetchDeliveries(
  String sessionId, {
  required String baseUrl,
  http.Client? client,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient.get(
      Uri.parse('$baseUrl/v1/watch-sessions/$sessionId/deliveries'),
      headers: {'X-Watch-Session': sessionId},
    ).timeout(timeout);
    if (response.statusCode != 200) return const [];
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final list = (body['actions'] as List<dynamic>?) ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(ProactiveAction.fromJson)
        .toList(growable: false);
  } catch (_) {
    return const [];
  } finally {
    if (ownsClient) httpClient.close();
  }
}

/// 送达核对。成功返回 true；版本变化或过期由服务端收敛为 cancelled/expired。
Future<bool> deliverAction(
  String sessionId,
  ProactiveAction action, {
  required String baseUrl,
  http.Client? client,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient.post(
      Uri.parse(
          '$baseUrl/v1/watch-sessions/$sessionId/deliveries/${action.actionId}/deliver'),
      headers: {
        'Content-Type': 'application/json',
        'X-Watch-Session': sessionId,
      },
      body: jsonEncode({
        'control_version': action.controlVersion,
        'fact_version': action.factVersion,
      }),
    ).timeout(timeout);
    if (response.statusCode != 200) return false;
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return (body['state'] as String?) == 'delivered';
  } catch (_) {
    return false;
  } finally {
    if (ownsClient) httpClient.close();
  }
}
