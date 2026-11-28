// 音频输出的最小接口。
//
// 播放器只做两件事：给一个地址开始播、立刻停。平台差异在实现里，
// 上层（面板）不关心是 web 的 Audio 元素还是别的。
abstract class AudioSink {
  /// 开始播放。`onPlaying` 在真正出声时回调；`onHidden` 只在页面不可见
  /// 导致播放器自行停止时回调，显式 stop() 不触发。
  Future<void> play(
    String url, {
    void Function()? onEnded,
    void Function()? onPlaying,
    void Function()? onHidden,
  });

  void stop();
}

/// 空实现：测试与不支持音频的平台用。
class NoopSink implements AudioSink {
  @override
  Future<void> play(
    String url, {
    void Function()? onEnded,
    void Function()? onPlaying,
    void Function()? onHidden,
  }) async {}

  @override
  void stop() {}
}
