// 单实例播放器：先本地静音，再交给上层上报。
//
// 测试用 AudioPlayer(sink: 假实现) 注入；不带 sink 时按平台选择实现。
import 'audio_sink.dart';
import 'audio_sink_stub.dart' if (dart.library.html) 'audio_sink_web.dart' as impl;

class AudioPlayer {
  AudioPlayer({AudioSink? sink}) : _sink = sink ?? impl.createSink();

  final AudioSink _sink;

  /// 用户手势内调用，解锁移动端浏览器的音频播放。
  Future<void> unlock() => _sink.unlock();

  /// 开始播放一段音频。重复调用会先停掉上一段。
  ///
  /// `onPlaying` 在真正出声时回调；`onHidden` 只在页面不可见导致
  /// 播放器自行停止时回调，调用 stop() 不触发。
  Future<void> play(
    String url, {
    void Function()? onEnded,
    void Function()? onPlaying,
    void Function()? onHidden,
    void Function()? onError,
  }) async {
    _sink.stop();
    await _sink.play(url,
        onEnded: onEnded,
        onPlaying: onPlaying,
        onHidden: onHidden,
        onError: onError);
  }

  /// 立刻静音。幂等，可重复调用。
  void stop() => _sink.stop();
}
