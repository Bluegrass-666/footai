// Live2D 舞台的 Web 实现：用 iframe 承载独立舞台页，避免与 Flutter 的
// CanvasKit 渲染层抢占 WebGL。
//
// 约束：iframe 只做装饰画面，aria-hidden；文字状态与控制仍在 Flutter 层。
// 切换角色时重载 iframe；加载失败或 10 秒无就绪信号时向上报告，由调用方回退。

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

bool _registered = false;
web.HTMLIFrameElement? _iframe;
void Function(String status, String? message)? _statusHandler;
bool _ready = false;
int _generation = 0;

/// 加载超时：超过这个时间没有收到 ready，就按失败处理。
const Duration _loadTimeout = Duration(seconds: 10);

String _stageUrl(String modelPath) =>
    '/live2d/stage.html?model=${Uri.encodeQueryComponent(modelPath)}';

void setLive2DStatusHandler(
    void Function(String status, String? message)? handler) {
  _statusHandler = handler;
}

void registerLive2DView(
    {String modelPath = 'rabbit/rabbit_768_16step.model3.json'}) {
  if (_registered) {
    return;
  }
  _registered = true;
  web.window.addEventListener('message', _onMessage.toJS);
  ui_web.platformViewRegistry.registerViewFactory('fc-live2d', (int viewId) {
    final iframe = web.HTMLIFrameElement()
      ..title = '角色画面'
      ..src = _stageUrl(modelPath);
    iframe.style.border = 'none';
    iframe.style.width = '100%';
    iframe.style.height = '100%';
    iframe.style.backgroundColor = 'transparent';
    iframe.setAttribute('aria-hidden', 'true');
    iframe.setAttribute('tabindex', '-1');
    iframe.setAttribute('data-fc-live2d', '1');
    _iframe = iframe;
    _watchLoad(modelPath);
    return iframe;
  });
}

/// 切换模型：重载 iframe，并重新计时等待就绪信号。
void setLive2DModel(String modelPath) {
  final iframe = _iframe;
  if (iframe == null) {
    return;
  }
  iframe.src = _stageUrl(modelPath);
  _watchLoad(modelPath);
}

void _watchLoad(String modelPath) {
  final gen = ++_generation;
  _ready = false;
  unawaited(Future<void>.delayed(_loadTimeout, () {
    if (gen != _generation || _ready) return;
    _statusHandler?.call('error', 'load timeout');
  }));
}

void _onMessage(web.MessageEvent event) {
  final data = event.data;
  if (data == null || !data.isA<JSObject>()) return;
  final obj = data as JSObject;
  final type = obj.getProperty<JSString?>('type'.toJS)?.toDart;
  switch (type) {
    case 'fc-live2d-ready':
      _ready = true;
      _statusHandler?.call('ready', null);
    case 'fc-live2d-error':
      _ready = false;
      final message = obj.getProperty<JSString?>('message'.toJS)?.toDart;
      _statusHandler?.call('error', message);
  }
}

Widget buildLive2DView() => const HtmlElementView(viewType: 'fc-live2d');

void setLive2DSpeaking(bool value) =>
    _post({'type': 'fc-speaking', 'value': value});

void playLive2DMotion(String name) => _post({'type': 'fc-motion', 'name': name});

void setLive2DExpression(String name) =>
    _post({'type': 'fc-expression', 'name': name});

void _post(Map<String, Object?> message) {
  final win = _iframe?.contentWindow;
  if (win == null) {
    return;
  }
  win.postMessage(message.jsify(), '*'.toJS);
}
