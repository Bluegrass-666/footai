// 非浏览器环境的退化实现：只保存在进程内存中。
String? _sessionId;

void setSessionParam(String? sessionId) {
  _sessionId = (sessionId == null || sessionId.isEmpty) ? null : sessionId;
}

String? currentSessionParam() => _sessionId;
