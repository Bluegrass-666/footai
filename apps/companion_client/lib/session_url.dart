// 会话标识与地址栏的交互，按平台条件导入。
//
// 浏览器：写进 URL 查询参数，刷新后可续接，关闭标签页即失效。
// 测试/VM：退化为进程内变量，不产生任何持久化副作用。
export 'session_url_stub.dart'
    if (dart.library.js_interop) 'session_url_web.dart';
