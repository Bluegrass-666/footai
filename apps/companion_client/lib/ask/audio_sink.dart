// 音频输出的最小接口。
//
// 播放器只做两件事：给一个地址开始播、立刻停。平台差异在实现里，
// 上层（面板）不关心是 web 的 Audio 元素还是别的。
abstract class AudioSink {
  Future<void> play(String url, {void Function()? onEnded});
  void stop();
}

/// 空实现：测试与不支持音频的平台用。
class NoopSink implements AudioSink {
  @override
  Future<void> play(String url, {void Function()? onEnded}) async {}

  @override
  void stop() {}
}
