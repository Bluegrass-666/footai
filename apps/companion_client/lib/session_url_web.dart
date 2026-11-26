// 浏览器实现：会话标识写进地址栏查询参数。
//
// 刻意不使用 localStorage：关闭标签页即失效，也不会形成跨场资料。
// 对应 55 号 §5.1：重连先恢复控制与事实，不恢复表现。
import 'package:web/web.dart' as web;

void setSessionParam(String? sessionId) {
  final path = web.window.location.pathname;
  final query =
      (sessionId == null || sessionId.isEmpty) ? '' : '?session=$sessionId';
  web.window.history.replaceState(null, '', '$path$query');
}

String? currentSessionParam() {
  final v = Uri.base.queryParameters['session'];
  if (v == null || v.isEmpty) return null;
  return v;
}
