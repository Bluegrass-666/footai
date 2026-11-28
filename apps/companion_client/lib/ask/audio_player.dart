// 单实例播放器：先本地静音，再交给上层上报。
//
// 测试用 AudioPlayer(sink: 假实现) 注入；不带 sink 时按平台选择实现。
import 'audio_sink.dart';
import 'audio_sink_stub.dart' if (dart.library.html) 'audio_sink_web.dart' as impl;

class AudioPlayer {
  AudioPlayer({AudioSink? sink}) : _sink = sink ?? impl.createSink();

  final AudioSink _sink;

  /// 开始播放一段音频。重复调用会先停掉上一段。
  Future<void> play(String url, {void Function()? onEnded}) async {
    _sink.stop();
    await _sink.play(url, onEnded: onEnded);
  }

  /// 立刻静音。幂等，可重复调用。
  void stop() => _sink.stop();
}
