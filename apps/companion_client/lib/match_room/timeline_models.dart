// 公开事件时间线的数据模型与展示规则。
//
// 约束（docs/tasks/2026-12-03-client-timeline-ui.md）：
//   · 只解析接口公开字段，不携带候选、来源或账本条目；
//   · 展示按比赛分钟排序（空分钟最后，同分钟按账本位置）；
//   · 不渲染逐事件比分：旧数据的位置顺序可能让比分显示倒退；
//   · 未知 kind 中性降级为「事件」，不猜测语义。

/// 事件的最小公开详情；只含公开比赛事实。
class TimelineDetail {
  const TimelineDetail({
    this.card,
    this.player,
    this.playerIn,
    this.playerOut,
    this.decision,
    this.phase,
    this.half,
  });

  final String? card;
  final String? player;
  final String? playerIn;
  final String? playerOut;
  final String? decision;
  final String? phase;
  final int? half;

  factory TimelineDetail.fromJson(Map<String, dynamic> json) {
    return TimelineDetail(
      card: json['card'] as String?,
      player: json['player'] as String?,
      playerIn: json['player_in'] as String?,
      playerOut: json['player_out'] as String?,
      decision: json['decision'] as String?,
      phase: json['phase'] as String?,
      half: (json['half'] as num?)?.toInt(),
    );
  }

  /// 牌色文案。
  String? get cardLabel {
    switch (card) {
      case 'yellow':
        return '黄牌';
      case 'second_yellow':
        return '两黄变红';
      case 'red':
        return '红牌';
      default:
        return null;
    }
  }

  /// 判罚类型文案。
  String? get decisionLabel {
    switch (decision) {
      case 'penalty_awarded':
        return '点球判给';
      case 'penalty_retracted':
        return '点球撤销';
      case 'var_review':
        return 'VAR 复核';
      default:
        return null;
    }
  }
}

/// 一条时间线事件。
class TimelineEvent {
  const TimelineEvent({
    required this.eventKey,
    required this.slot,
    required this.kind,
    required this.status,
    required this.position,
    this.minute,
    this.team,
    this.detail,
  });

  final String eventKey;
  final String slot;
  final String kind;
  final String status;
  final int position;
  final int? minute;
  final String? team;
  final TimelineDetail? detail;

  factory TimelineEvent.fromJson(Map<String, dynamic> json) {
    final rawDetail = json['detail'];
    return TimelineEvent(
      eventKey: (json['event_key'] as String?) ?? '',
      slot: (json['slot'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? '',
      status: (json['status'] as String?) ?? '',
      position: (json['position'] as num?)?.toInt() ?? 0,
      minute: (json['minute'] as num?)?.toInt(),
      team: json['team'] as String?,
      detail: rawDetail is Map<String, dynamic>
          ? TimelineDetail.fromJson(rawDetail)
          : null,
    );
  }

  /// 类型文案；未知类型保持中性。
  String get kindLabel {
    switch (kind) {
      case 'goal':
        return '进球';
      case 'stage':
        return '比赛阶段';
      case 'end':
        return '终场';
      case 'card':
        return '红黄牌';
      case 'substitution':
        return '换人';
      case 'decision':
        return '判罚';
      case 'period':
        return '比赛进程';
      default:
        return '事件';
    }
  }

  /// 详情文案；没有详情时为空，不补造。
  String get detailLabel {
    final d = detail;
    if (d == null) return '';
    switch (kind) {
      case 'card':
        return [d.cardLabel, d.player]
            .whereType<String>()
            .where((s) => s.isNotEmpty)
            .join(' · ');
      case 'substitution':
        final parts = <String>[];
        if ((d.playerIn ?? '').isNotEmpty) parts.add('上 ${d.playerIn}');
        if ((d.playerOut ?? '').isNotEmpty) parts.add('下 ${d.playerOut}');
        return parts.join(' / ');
      case 'decision':
        return d.decisionLabel ?? '';
      case 'period':
        switch (d.phase) {
          case 'half_time':
            return '进入中场休息';
          case 'stoppage':
            return d.half == 2 ? '下半场进入补时阶段' : '上半场进入补时阶段';
          default:
            return '';
        }
      default:
        return '';
    }
  }

  /// 状态文案，必须用文字表达，不能只靠颜色。
  String get statusLabel {
    switch (status) {
      case 'confirmed':
        return '已确认';
      case 'corrected':
        return '已更正';
      case 'retracted':
        return '已撤回';
      default:
        return '状态未知';
    }
  }

  String get teamLabel {
    switch (team) {
      case 'home':
        return '主队';
      case 'away':
        return '客队';
      default:
        return '';
    }
  }

  /// 分钟文案；空分钟不伪造数字。
  String get minuteLabel => minute == null ? '时间未知' : '第$minute分钟';

  /// 读屏用的一句话描述。
  String get semanticLabel {
    final parts = <String>[minuteLabel, kindLabel];
    if (teamLabel.isNotEmpty) parts.add(teamLabel);
    if (detailLabel.isNotEmpty) parts.add(detailLabel);
    parts.add(statusLabel);
    return parts.join('，');
  }
}

/// 待确认槽位：只有槽位名与原因。
class TimelinePending {
  const TimelinePending({
    required this.slot,
    required this.reason,
    required this.position,
  });

  final String slot;
  final String reason;
  final int position;

  factory TimelinePending.fromJson(Map<String, dynamic> json) {
    return TimelinePending(
      slot: (json['slot'] as String?) ?? '',
      reason: (json['reason'] as String?) ?? '',
      position: (json['position'] as num?)?.toInt() ?? 0,
    );
  }

  String get slotLabel {
    switch (slot) {
      case 'goal_event':
        return '进球';
      case 'match_stage':
        return '比赛阶段';
      case 'match_end':
        return '终场';
      default:
        return '比赛事件';
    }
  }

  String get reasonLabel {
    switch (reason) {
      case 'conflict':
        return '来源不一致，正在确认';
      case 'pending':
        return '等待确认';
      default:
        return '正在确认';
    }
  }
}

/// 一次时间线响应。
class MatchTimeline {
  const MatchTimeline({
    required this.matchId,
    required this.snapshotVersion,
    required this.state,
    required this.completeness,
    required this.events,
    required this.pending,
  });

  final String matchId;
  final String snapshotVersion;
  final String state;
  final String completeness;
  final List<TimelineEvent> events;
  final List<TimelinePending> pending;

  factory MatchTimeline.fromJson(Map<String, dynamic> json) {
    final rawEvents = (json['events'] as List<dynamic>?) ?? const [];
    final rawPending = (json['pending'] as List<dynamic>?) ?? const [];
    return MatchTimeline(
      matchId: (json['match_id'] as String?) ?? '',
      snapshotVersion: (json['snapshot_version'] as String?) ?? '',
      state: (json['state'] as String?) ?? '',
      completeness: (json['completeness'] as String?) ?? '',
      events: rawEvents
          .whereType<Map<String, dynamic>>()
          .map(TimelineEvent.fromJson)
          .toList(growable: false),
      pending: rawPending
          .whereType<Map<String, dynamic>>()
          .map(TimelinePending.fromJson)
          .toList(growable: false),
    );
  }

  /// 按比赛分钟升序；空分钟排最后；同分钟按账本位置。
  List<TimelineEvent> sortedEvents() {
    final sorted = [...events];
    sorted.sort((a, b) {
      final am = a.minute;
      final bm = b.minute;
      if (am == null && bm == null) return a.position.compareTo(b.position);
      if (am == null) return 1;
      if (bm == null) return -1;
      final byMinute = am.compareTo(bm);
      return byMinute != 0 ? byMinute : a.position.compareTo(b.position);
    });
    return sorted;
  }
}
