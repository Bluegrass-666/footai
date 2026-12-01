// CP6d：受控播报（53 §8.2）。
//
// 约束：
//   · 只有五类变化 MAY 主动播报：事实更正、控制生效、语音开始/停止、本场结束、严重降级；
//   · 其余状态更新 MUST 静默，轮询不打断读屏；
//   · 同一条消息短时间内 MUST NOT 重复；短窗口内超过上限的低优先级播报直接丢弃。
//   · 过多播报比没有播报更妨碍观赛，所以默认上限只有 2 条 / 3 秒。

/// 允许主动播报的五类变化。
enum AnnouncementKind {
  factCorrection,
  controlApplied,
  voiceStarted,
  voiceStopped,
  sessionEnded,
  severeDegradation,
}

extension AnnouncementPriority on AnnouncementKind {
  /// 数字越小越重要；队列满时先丢数字大的。
  int get priority {
    switch (this) {
      case AnnouncementKind.factCorrection:
        return 0;
      case AnnouncementKind.sessionEnded:
        return 1;
      case AnnouncementKind.severeDegradation:
        return 2;
      case AnnouncementKind.controlApplied:
        return 3;
      case AnnouncementKind.voiceStarted:
      case AnnouncementKind.voiceStopped:
        return 4;
    }
  }
}

/// 播报器：白名单 + 去重 + 限流。
class Announcer {
  Announcer({
    this.sink,
    DateTime Function()? clock,
    this.dedupeWindow = const Duration(seconds: 3),
    this.maxPerWindow = 2,
  }) : _clock = clock ?? DateTime.now;

  /// 播报出口。页面层注入（拿到 FlutterView 才能发播报）；测试注入假 sink。
  final void Function(String message)? sink;
  final DateTime Function() _clock;

  /// 同一条消息在这个窗口内只念一次。
  final Duration dedupeWindow;

  /// 窗口内最多念几条；超出的丢弃。
  final int maxPerWindow;

  final Map<String, DateTime> _spoken = {};
  final List<DateTime> _recent = [];
  final List<String> shed = [];

  /// 已播报的消息（测试与调试用）。
  final List<String> spoken = [];

  /// 尝试播报。返回是否真的念了。
  bool say(AnnouncementKind kind, String message) {
    final now = _clock();
    final trimmed = message.trim();
    if (trimmed.isEmpty) return false;

    final last = _spoken[trimmed];
    if (last != null && now.difference(last) < dedupeWindow) return false;

    _recent.removeWhere((t) => now.difference(t) >= dedupeWindow);
    if (_recent.length >= maxPerWindow) {
      // 已念满：高优先级也丢，避免"急事插队"变成连续打断。
      shed.add(trimmed);
      return false;
    }

    _recent.add(now);
    _spoken[trimmed] = now;
    spoken.add(trimmed);
    sink?.call(trimmed);
    return true;
  }

  /// 清空限流窗口（离开页面或用户主动恢复时调用）。
  void reset() {
    _spoken.clear();
    _recent.clear();
  }
}

