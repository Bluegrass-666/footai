// 赛后收束的只读请求与保存动作。
//
// 约束：
//   · 收束请求发生在会话仍活动时；失败由界面降级为固定文案；
//   · 保存走既有共同记录接口；游客会收到 403，不产生假成功。
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class Recap {
  const Recap({required this.text, required this.degraded});

  final String text;
  final bool degraded;
}

class RecapException implements Exception {
  RecapException(this.code, this.message);

  final String code;
  final String message;
}

/// 请求赛后收束。失败抛出 RecapException，由界面降级。
Future<Recap> fetchRecap(
  String sessionId, {
  required String baseUrl,
  http.Client? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse('$baseUrl/v1/session-recaps'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'session_id': sessionId}),
        )
        .timeout(timeout);
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final text = (body['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) {
        throw RecapException('bad_response', '收束为空');
      }
      return Recap(
        text: text,
        degraded: (body['degraded'] as bool?) ?? false,
      );
    }
    throw RecapException('http_${response.statusCode}', '收束暂时不可用');
  } on RecapException {
    rethrow;
  } on TimeoutException {
    throw RecapException('timeout', '收束读取超时');
  } catch (_) {
    throw RecapException('network', '收束暂时不可用');
  } finally {
    if (ownsClient) httpClient.close();
  }
}

enum RecapSaveResult { saved, guest, unavailable, failed }

/// 保存共同记录。游客返回 [RecapSaveResult.guest]，不重试。
Future<RecapSaveResult> saveRecap(
  String matchId, {
  required String sessionId,
  required String text,
  required String gatewayBase,
  http.Client? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse('$gatewayBase/v1/shared-records'),
          headers: {
            'Content-Type': 'application/json',
            'X-Watch-Session': sessionId,
            'Idempotency-Key':
                'recap-${DateTime.now().microsecondsSinceEpoch}',
          },
          body: jsonEncode({'match_id': matchId, 'summary': text}),
        )
        .timeout(timeout);
    if (response.statusCode == 201) return RecapSaveResult.saved;
    if (response.statusCode == 403) return RecapSaveResult.guest;
    // 共同记录能力关闭时路由不存在；明确说明，不显示为网络失败。
    if (response.statusCode == 404) return RecapSaveResult.unavailable;
    return RecapSaveResult.failed;
  } catch (_) {
    return RecapSaveResult.failed;
  } finally {
    if (ownsClient) httpClient.close();
  }
}
