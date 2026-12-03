// Live2D 平台入口：Web 用 iframe 舞台，其余平台给空桩。
export 'live2d_view_stub.dart'
    if (dart.library.js_interop) 'live2d_view_web.dart';
