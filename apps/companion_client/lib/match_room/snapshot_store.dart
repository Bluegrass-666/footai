// CP6b：本场快照同步器——用版本而不是到达顺序驱动事实呈现。
//
// 约束（53 §4.2，本文 design D1–D5）：
//   · 版本低：丢弃（迟到回执不能让页面闪回旧比分）；
//   · 版本相同：事实内容不变，只维持"已同步"；但安全开关变化例外，
//     因为暂停/解除只推进 safety_version，不推进事实版本；
//   · 版本跳号：先回到"正在同步"，立即重取一次，不猜缺失的中间值；
//   · 读失败：保留最后一份快照并记下本地时间，说"最后确认 · 时间"；
//   · 更正：只在版本推进且完整性转入已更正/已撤回时提示一次；
//   · 结束：停止轮询，不再请求快照。
//
// 只有快照读取走这里；它不写任何事实，也不暴露候选与来源。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'connection_state.dart';

/// 公开最小状态。只由 facts 的已确认投影产生。
/// 安全暂停开关：运营收缩自动呈现，不改变事实与控制。
class SafetyState {
  const SafetyState({
    this.voice = false,
    this.action = false,
    this.proactive = false,
    this.safetyVersion = 0,
  });

  static const none = SafetyState();

  final bool voice;
  final bool action;
  final bool proactive;
  final int safetyVersion;

  bool get any => voice || action || proactive;

  factory SafetyState.fromJson(Map<String, dynamic> json) => SafetyState(
        voice: json['voice'] as bool? ?? false,
        action: json['action'] as bool? ?? false,
        proactive: json['proactive'] as bool? ?? false,
        safetyVersion: (json['safety_version'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is SafetyState &&
      other.voice == voice &&
      other.action == action &&
      other.proactive == proactive &&
      other.safetyVersion == safetyVersion;

  @override
  int get hashCode => Object.hash(voice, action, proactive, safetyVersion);
}

class SnapshotInfo {
  const SnapshotInfo({
    required this.state,
    required this.version,
    this.completeness = '',
    this.scoreHome,
    this.scoreAway,
    this.note,
    this.updatedAt,
    this.ledgerPosition = 0,
    this.safety = SafetyState.none,
  });

  final String state;
  final int version;

  /// 完整性状态：confirmed / waiting / conflicted / corrected / retracted。
  final String completeness;
  final int? scoreHome;
  final int? scoreAway;
  final String? note;

  /// 服务端的事实更新时间（快照自带，不是本地推算）。
  final DateTime? updatedAt;
  final int ledgerPosition;

  /// 运营安全开关；缺省表示三项都未暂停。
  final SafetyState safety;

  /// gateway 会话快照与 facts 快照字段不同：前者用 `snapshot_version`、
  /// `fact_status` 与 `score{home,away}`。实时基线走这一份。
  factory SnapshotInfo.fromSessionSnapshot(Map<String, dynamic> json) {
    final score = json['score'] is Map<String, dynamic>
        ? json['score'] as Map<String, dynamic>
        : null;
    final factStatus = json['fact_status'] as String? ?? 'unavailable';
    return SnapshotInfo(
      state: factStatus,
      version: (json['snapshot_version'] as num?)?.toInt() ?? 0,
      completeness: factStatus,
      scoreHome: (score?['home'] as num?)?.toInt(),
      scoreAway: (score?['away'] as num?)?.toInt(),
      note: json['notice'] as String?,
      safety: json['safety'] is Map<String, dynamic>
          ? SafetyState.fromJson(json['safety'] as Map<String, dynamic>)
          : SafetyState.none,
    );
  }

  factory SnapshotInfo.fromJson(Map<String, dynamic> json) => SnapshotInfo(
        state: json['state'] as String? ?? 'unavailable',
        version: (json['version'] as num?)?.toInt() ?? 0,
        completeness: json['completeness'] as String? ?? '',
        scoreHome: (json['score_home'] as num?)?.toInt(),
        scoreAway: (json['score_away'] as num?)?.toInt(),
        note: json['note'] as String?,
        updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
        ledgerPosition: (json['ledger_position'] as num?)?.toInt() ?? 0,
        safety: json['safety'] is Map<String, dynamic>
            ? SafetyState.fromJson(json['safety'] as Map<String, dynamic>)
            : SafetyState.none,
      );

  bool get _hasScore => scoreHome != null && scoreAway != null;

  String get _score => '${scoreHome ?? 0}:${scoreAway ?? 0}';

  /// 只有已确认、已更正、已撤回才给出数字；确认中一律不显示互斥数字。
  String get label {
    switch (completeness) {
      case 'confirmed':
        return '已确认';
      case 'waiting':
      case 'conflicted':
        return '比分确认中';
      case 'corrected':
        return '已更正';
      case 'retracted':
        return '此前事件已撤回';
    }
    switch (state) {
      case 'waiting':
        return '比分确认中';
      case 'confirmed':
        return '已确认';
      case 'conflicted':
        return '比分确认中';
      default:
        return '暂无可用状态';
    }
  }

  /// 用户端一行文案：比分与状态同传，不让用户只看数字。
  String get display {
    switch (completeness) {
      case 'waiting':
      case 'conflicted':
        return label;
      case 'confirmed':
      case 'corrected':
      case 'retracted':
        return _hasScore ? '$_score · $label' : label;
    }
    return label;
  }

  /// 是否属于"此前说错、现在改了"的两类完整性。
  bool get isCorrection =>
      completeness == 'corrected' || completeness == 'retracted';
}

/// 读取一次公开快照。失败返回 null：不阻止进入，界面会显示"暂不可确认"。
Future<SnapshotInfo?> fetchSnapshot(
  String matchId, {
  required String baseUrl,
  http.Client? client,
}) async {
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .get(Uri.parse('$baseUrl/v1/matches/$matchId/snapshot'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode == 200) {
      return SnapshotInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>);
    }
  } catch (_) {
    // 快照不可用不阻止进入；状态由同步器表达
  } finally {
    if (ownsClient) httpClient.close();
  }
  return null;
}

/// 快照同步器：轮询、版本比对、跳号重取、最后确认与更正提示。
class SnapshotStore extends ChangeNotifier {
  SnapshotStore({
    required this.matchId,
    required this.baseUrl,
    http.Client? client,
    this.pollInterval = const Duration(seconds: 5),
    DateTime Function()? clock,
    SnapshotInfo? initial,
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now,
        _snapshot = initial,
        _state = initial == null ? SyncState.syncing : SyncState.live {
    // 进房时已读到的那一份作为起点：首帧就说"已同步"，不退回去说"暂不可确认"。
    if (initial != null) _lastConfirmedAt = _clock();
  }

  final String matchId;
  final String baseUrl;

  /// 正常轮询间隔。失败时按 [_backoff] 退避。
  final Duration pollInterval;

  /// 连续失败后的退避：10 / 20 / 30 秒，封顶 30 秒。
  static const List<Duration> _backoff = [
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  final http.Client _client;
  final DateTime Function() _clock;

  SnapshotInfo? _snapshot;
  SyncState _state;
  DateTime? _lastConfirmedAt;
  String? _correction;
  Timer? _timer;
  bool _started = false;
  bool _ended = false;
  bool _inFlight = false;
  bool _resyncPending = false;
  bool _disposed = false;
  bool _paused = false;
  int _failures = 0;

  /// 最后一份已采用的快照；从未读到过为 null。
  SnapshotInfo? get snapshot => _snapshot;

  SyncState get state => _state;

  /// 本地最后成功读到快照的时刻（用于"最后确认 · 时间"）。
  DateTime? get lastConfirmedAt => _lastConfirmedAt;

  /// 一行更正说明；没有待说明的更正时为 null。只提示一次。
  String? get correctionNotice => _correction;

  /// 连续失败次数。
  int get consecutiveFailures => _failures;

  /// 下一次请求的间隔；测试据此断言退避序列。
  Duration get nextInterval {
    if (_failures == 0) return pollInterval;
    final index = _failures >= _backoff.length ? _backoff.length - 1 : _failures - 1;
    return _backoff[index];
  }

  bool get isEnded => _ended;

  /// 开始轮询：先立刻读一次，再按间隔继续。重复调用无副作用。
  void start() {
    if (_started || _ended || _disposed) return;
    _started = true;
    unawaited(_fetch());
  }

  /// 手动重试：清掉退避并立刻读一次。用于"最后确认"下的重新获取。
  Future<void> refresh() async {
    if (_ended || _disposed) return;
    _failures = 0;
    _resyncPending = false;
    _timer?.cancel();
    await _fetch();
  }

  /// 会话结束或已删除：停止轮询并置终态，不再请求快照。
  void markEnded() {
    if (_ended) return;
    _ended = true;
    _timer?.cancel();
    _timer = null;
    _state = SyncState.ended;
    _notify();
  }

  /// 关掉更正说明。说明是一次性的，关掉不回看。
  void dismissCorrection() {
    if (_correction == null) return;
    _correction = null;
    _notify();
  }

  /// 处理一份读到的快照（测试入口，生产路径由 [_fetch] 调用）。
  @visibleForTesting
  void applySnapshot(SnapshotInfo incoming) => _apply(incoming);

  /// 实时通道送达的快照：与轮询共用同一套版本规则。
  void applyRealtime(SnapshotInfo incoming) {
    if (_ended || _disposed) return;
    _apply(incoming);
  }

  /// 实时订阅建立后暂停轮询；失败时由调用方恢复。
  void pausePolling() {
    if (_paused) return;
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  /// 恢复轮询并立刻读一次；重复调用无副作用。
  void resumePolling() {
    if (!_paused || _ended || _disposed) return;
    _paused = false;
    _failures = 0;
    unawaited(_fetch());
  }

  /// 处理一次读取失败（测试入口）。
  @visibleForTesting
  void applyFailure() => _onFailure();

  Future<SnapshotInfo?> _request() async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/v1/matches/$matchId/snapshot'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      return SnapshotInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetch() async {
    if (_ended || _disposed || _inFlight) return;
    _inFlight = true;
    try {
      final incoming = await _request();
      if (_disposed || _ended) return;
      if (incoming == null) {
        _onFailure();
      } else {
        _apply(incoming);
        // 跳号：按 design D3 立刻重取一次，重取结果直接采用。
        if (_resyncPending) {
          _resyncPending = false;
          final again = await _request();
          if (_disposed || _ended) return;
          if (again == null) {
            _onFailure();
          } else {
            _adopt(again);
          }
        }
      }
    } finally {
      _inFlight = false;
      _scheduleNext();
    }
  }

  void _apply(SnapshotInfo incoming) {
    final current = _snapshot;

    // 迟到回执：连接是通的，但内容更旧，先丢弃且不闪回。
    //
    // 但回放前会重置本场，快照版本从 1 重新开始；如果每份"更旧"都丢弃，
    // 整场回放会一直停在旧比分上。连续两次更旧视为场次被重置，按新状态采用。
    if (current != null && incoming.version < current.version) {
      _failures = 0;
      _staleDrops += 1;
      if (_staleDrops < 2) {
        _setState(SyncState.live);
        return;
      }
      _staleDrops = 0;
      _adopt(incoming);
      return;
    }
    _staleDrops = 0;
    // 同一版本：事实内容不变，连接仍算同步。
    //
    // 但安全暂停/解除不推进事实版本，只推进 `safety_version`。若在这里
    // 一律丢弃，声音暂停要等到下一次事实变更才会被界面看到，等于没停。
    // 所以同一版本下安全开关有变化时按内容变化采用并通知。
    if (current != null && incoming.version == current.version) {
      if (incoming.safety != current.safety) {
        _adopt(incoming);
        return;
      }
      _failures = 0;
      _setState(SyncState.live);
      return;
    }
    // 版本跳号：先回到"正在同步"，由 _fetch 立刻重取；不猜中间值。
    if (current != null && incoming.version > current.version + 1) {
      _failures = 0;
      _resyncPending = true;
      _setState(SyncState.syncing);
      return;
    }

    _adopt(incoming);
  }

  /// 连续收到更旧版本的次数：两次即视为场次被重置。
  int _staleDrops = 0;

  void _adopt(SnapshotInfo incoming) {
    final previous = _snapshot;
    _snapshot = incoming;
    _lastConfirmedAt = _clock();
    _failures = 0;
    _resyncPending = false;

    if (previous != null &&
        incoming.version > previous.version &&
        incoming.isCorrection &&
        !previous.isCorrection) {
      _correction = incoming.completeness == 'retracted'
          ? '此前事件已撤回，比分已按撤回后的结果更新。'
          : '比分已更正为 ${incoming.display.split(' ').first}。';
    }
    _state = SyncState.live;
    _notify();
  }

  void _onFailure() {
    _failures += 1;
    _resyncPending = false;
    _state = _snapshot == null ? SyncState.unavailable : SyncState.lastConfirmed;
    // 即使状态没变也要通知：连续失败次数是降级判定的输入之一。
    _notify();
  }

  void _scheduleNext() {
    if (_ended || _disposed || _paused) return;
    _timer?.cancel();
    _timer = Timer(nextInterval, () => unawaited(_fetch()));
  }

  void _setState(SyncState next) {
    final changed = next != _state;
    _state = next;
    if (changed) _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _client.close();
    super.dispose();
  }
}
