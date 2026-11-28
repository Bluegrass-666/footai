// CP6b：本场同步状态——五类，各有自己的话，不用一个"在线"圆点混过去。
//
// 约束（53 §3.3 / §4.1，本文 design D7）：
//   · 只有五类：正在同步 / 已同步 / 最后确认 / 暂不可确认 / 已结束；
//   · 每类必须有自己的文字说明，状态不能被颜色或图标单独表达；
//   · "最后确认"必须带时间，否则断网就会被显示成实时；
//   · 页面只读状态，不自己拼文案，也不拿布尔值近似。
enum SyncState {
  /// 正在同步当前状态（首次进入，或发现跳号后重取）。
  syncing,

  /// 已同步：读到的最新版本，事实与连接都对得上。
  live,

  /// 最后确认：轮询失败，保留最后一份快照并标出时间。
  lastConfirmed,

  /// 暂不可确认：从未读到过快照（未知场次或 facts 不可达）。
  unavailable,

  /// 已结束：会话终态或已删除，不再轮询。
  ended,
}

extension SyncStateText on SyncState {
  /// 这一状态在界面上说的那一句话。
  ///
  /// - [factUpdatedAt]：快照自带的更新时间（服务端的事实更新时间）；
  /// - [lastConfirmedAt]：本地最后成功读到快照的时刻。
  String describe({DateTime? factUpdatedAt, DateTime? lastConfirmedAt}) {
    switch (this) {
      case SyncState.syncing:
        return '正在同步当前状态';
      case SyncState.live:
        final time = _hhmm(factUpdatedAt);
        return time == null ? '已同步' : '已同步 · $time 更新';
      case SyncState.lastConfirmed:
        final time = _hhmm(lastConfirmedAt);
        return time == null ? '最后确认' : '最后确认 · $time';
      case SyncState.unavailable:
        return '暂不可确认';
      case SyncState.ended:
        // 不与页面上的"本场已结束"重复：这里说的是"事实不再更新"。
        return '已结束 · 不再更新比赛信息';
    }
  }

  /// 是否给出"重新获取"入口。正在同步与已同步不需要，已结束不给。
  bool get offersRetry =>
      this == SyncState.lastConfirmed || this == SyncState.unavailable;

  /// 断网保留旧内容时，额外说明这份信息不是实时值。
  String? get caveat => switch (this) {
        SyncState.lastConfirmed => '网络恢复前，这里显示的是最后一份读到的比赛信息。',
        SyncState.unavailable => '还没有读到这场比赛的信息；比分不会用默认值填充。',
        SyncState.syncing => '正在读取最新状态，缺失的部分不会被猜测补齐。',
        _ => null,
      };
}

String? _hhmm(DateTime? time) {
  if (time == null) return null;
  final local = time.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
