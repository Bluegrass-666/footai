import 'dart:async';
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

import 'audio_sink.dart';

/// 浏览器实现：单实例 Audio 元素，页面不可见时立刻停。
AudioSink createSink() => WebAudioSink();

class WebAudioSink implements AudioSink {
  html.AudioElement? _el;
  StreamSubscription<html.Event>? _visibility;

  @override
  Future<void> play(String url) async {
    stop();
    _visibility ??= html.document.onVisibilityChange.listen((_) {
      if (html.document.hidden == true) stop();
    });
    final el = html.AudioElement(url);
    _el = el;
    try {
      await el.play();
    } catch (_) {
      // 浏览器拦截自动播放时静默放弃：文字已经在屏上，不提示、不重试。
      stop();
    }
  }

  @override
  void stop() {
    final el = _el;
    _el = null;
    if (el == null) return;
    el.pause();
    el.src = '';
  }
}
