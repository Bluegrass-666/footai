// Live2D 舞台的 Web 实现：用 iframe 承载独立舞台页，避免与 Flutter 的
// CanvasKit 渲染层抢占 WebGL。
//
// 约束：iframe 只做装饰画面，aria-hidden；文字状态与控制仍在 Flutter 层。

import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

bool _registered = false;
web.HTMLIFrameElement? _iframe;

void registerLive2DView({String modelPath = 'rabbit/rabbit_768_16step.model3.json'}) {
  if (_registered) {
    return;
  }
  _registered = true;
  final src = '/live2d/stage.html?model=${Uri.encodeQueryComponent(modelPath)}';
  ui_web.platformViewRegistry.registerViewFactory('fc-live2d', (int viewId) {
    final iframe = web.HTMLIFrameElement()
      ..src = src
      ..title = '角色画面';
    iframe.style.border = 'none';
    iframe.style.width = '100%';
    iframe.style.height = '100%';
    iframe.style.backgroundColor = 'transparent';
    iframe.setAttribute('aria-hidden', 'true');
    iframe.setAttribute('tabindex', '-1');
    iframe.setAttribute('data-fc-live2d', '1');
    _iframe = iframe;
    return iframe;
  });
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
