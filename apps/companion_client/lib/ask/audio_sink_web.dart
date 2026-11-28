import 'dart:async';
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

import 'audio_sink.dart';
import 'measure.dart';

/// 浏览器实现：单实例 Audio 元素，页面不可见时立刻停。
AudioSink createSink() => WebAudioSink();

class WebAudioSink implements AudioSink {
  html.AudioElement? _el;
  StreamSubscription<html.Event>? _visibility;
  void Function()? _onHidden;

  @override
  Future<void> play(
    String url, {
    void Function()? onEnded,
    void Function()? onPlaying,
    void Function()? onHidden,
    void Function()? onError,
  }) async {
    stop();
    _onHidden = onHidden;
    _visibility ??= html.document.onVisibilityChange.listen((_) {
      if (html.document.hidden == true && _el != null) {
        _stopElement();
        final hidden = _onHidden;
        _onHidden = null;
        hidden?.call();
      }
    });
    final el = html.AudioElement(url);
    _el = el;
    el.onPlaying.listen((_) {
      mark('playing');
      onPlaying?.call();
    });
    el.onEnded.listen((_) {
      mark('audio_ended');
      onEnded?.call();
    });
    try {
      await el.play();
    } catch (_) {
      // 段已失效（例如 410）或被浏览器拦截自动播放：文字已经在屏上，
      // 本地静音并通知面板结束本轮，不重试。
      stop();
      onError?.call();
    }
  }

  void _stopElement() {
    final el = _el;
    _el = null;
    if (el == null) return;
    el.pause();
    el.src = '';
  }

  @override
  void stop() {
    _onHidden = null;
    _stopElement();
  }
}
