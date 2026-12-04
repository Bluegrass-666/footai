// CP5a：舞台控制器。
//
// 约束（52 §5.5，CP5a 施工设计 D3/D4）：
//   · 只暴露 configureStage / hideStage / disposeSession；
//   · 切换本地先生效，不等待网络往返；上报失败保持更保守的本地状态；
//   · 每次调用返回 applied / ignored_stale / cancelled / degraded / failed 之一。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'stage_models.dart';

/// 舞台控制器。房间页只通过它改可见性，不直接拼接请求。
class StageController extends ChangeNotifier {
  StageController({
    required this.sessionId,
    required this.baseUrl,
    http.Client? client,
    StageConfig? initial,
  })  : _client = client ?? http.Client(),
        _config = initial ?? StageConfig.fallback(sessionId);

  final String sessionId;
  final String baseUrl;
  final http.Client _client;

  StageConfig _config;
  final Set<String> _cancelled = <String>{};
  StageVisibility? _localOverride;

  /// 端侧核对所需的当前条件：由房间页在每次控制变化后同步进来。
  int controlVersion = 0;
  bool lowMotion = false;

  /// 当前正在呈现的计划标识；没有则为空。
  String? _activePresentation;

  /// 当前应呈现的可见性：本地覆盖优先于服务端返回值。
  StageVisibility get visibility => _localOverride ?? _config.visibility;

  StageConfig get config => _config;

  /// 角色组件是否应当存在。
  bool get showsCharacter =>
      visibility == StageVisibility.static_ || visibility == StageVisibility.compact;

  /// 读取服务端配置。失败时保持本地状态，不弹错误。
  Future<StageResult> configureStage() async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/v1/watch-sessions/$sessionId/stage'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final next = StageConfig.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
        // 服务端版本更新时才采用，避免旧回执覆盖本地更保守的选择。
        if (next.version >= _config.version) {
          _config = next;
          _localOverride = null;
          notifyListeners();
          return StageResult.applied;
        }
        return StageResult.ignoredStale;
      }
      if (response.statusCode == 403) {
        // 共享显示：服务端拒绝私人舞台读取，本地按隐藏处理。
        _localOverride = StageVisibility.hidden;
        notifyListeners();
        return StageResult.degraded;
      }
      return StageResult.failed;
    } catch (_) {
      return StageResult.failed;
    }
  }

  /// 切换可见性：本地先生效，再上报。
  Future<StageResult> setVisibility(StageVisibility want) async {
    if (!want.selectable) return StageResult.cancelled;
    _localOverride = want;
    notifyListeners();
    return _report(want);
  }

  /// 切换本场角色：本地先显示，再按版本上报。
  ///
  /// 只在本场生效；失败保持原角色，不反复重试，等下一次读取收敛。
  Future<StageResult> selectCharacter(String id) async {
    if (id == _config.characterId) return StageResult.applied;
    if (!_config.characters.any((c) => c.id == id)) {
      return StageResult.cancelled;
    }
    final previous = _config;
    _config = _config.copyWith(characterId: id);
    notifyListeners();
    try {
      final response = await _client
          .patch(
            Uri.parse('$baseUrl/v1/watch-sessions/$sessionId/stage'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'character_id': id,
              if (previous.version > 0) 'expected_version': previous.version,
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final next = StageConfig.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
        // 只采用角色相关字段：可见性以本地已生效的选择为准。
        _config = _config.copyWith(
          version: next.version,
          characters: next.characters,
          characterId: next.characterId,
        );
        notifyListeners();
        return StageResult.applied;
      }
      _config = previous;
      notifyListeners();
      return response.statusCode == 409
          ? StageResult.ignoredStale
          : StageResult.failed;
    } catch (_) {
      // 断网：回到原角色，文字与结束不受影响，不重试。
      _config = previous;
      notifyListeners();
      return StageResult.failed;
    }
  }

  /// 隐藏：不再等待任何检查，立即生效。
  Future<StageResult> hideStage() async {
    _localOverride = StageVisibility.hidden;
    notifyListeners();
    return _report(StageVisibility.hidden);
  }

  /// 提交一份服务端签发的表演计划。
  ///
  /// 取到计划不等于可以播：先逐条核对八项资格，再决定是否呈现。
  /// 已取消、已过期或版本不一致的计划一律不播放，并按原因回执。
  Future<StageResult> submitPlan(Map<String, dynamic> plan) async {
    final pid = (plan['presentation_id'] as String?) ?? '';
    if (pid.isEmpty) return StageResult.degraded;

    final reason = _ineligible(plan);
    if (reason != null) {
      await _receipt(pid, reason);
      return reason == 'expired' || reason == 'control_version_changed'
          ? StageResult.ignoredStale
          : StageResult.degraded;
    }
    if (_cancelled.contains(pid) || _activePresentation == pid) {
      // 已取消或不重复播放。
      return StageResult.ignoredStale;
    }
    _activePresentation = pid;
    notifyListeners();
    await _receipt(pid, 'applied');
    return StageResult.applied;
  }

  /// 取消一份计划：本地立即停，再上报；取消永久生效。
  Future<StageResult> cancelPresentation(String presentationId) async {
    final wasActive = _activePresentation == presentationId;
    _activePresentation = null;
    _cancelled.add(presentationId);
    notifyListeners();
    try {
      await _client
          .post(Uri.parse(
              '$baseUrl/v1/watch-sessions/$sessionId/stage/presentations/$presentationId/cancel'))
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 本地已经停了，网络失败不改变结果。
    }
    await _receipt(presentationId, 'cancelled');
    return wasActive ? StageResult.cancelled : StageResult.cancelled;
  }

  /// 端侧八项核对。返回 null 表示可以播放，否则返回原因。
  String? _ineligible(Map<String, dynamic> plan) {
    final control = (plan['control_version'] as num?)?.toInt() ?? 0;
    final factVersion = (plan['fact_snapshot_version'] as String?) ?? '';
    final expiresRaw = (plan['expires_at'] as String?) ?? '';
    final intensity = (plan['intensity'] as String?) ?? '';
    final pid = (plan['presentation_id'] as String?) ?? '';

    if (pid.isEmpty || control <= 0 || factVersion.isEmpty || expiresRaw.isEmpty) {
      return 'plan_incomplete';
    }
    final exp = DateTime.tryParse(expiresRaw);
    if (exp == null || !exp.isAfter(DateTime.now())) return 'expired';
    if (controlVersion > 0 && controlVersion != control) {
      return 'control_version_changed';
    }
    if (visibility == StageVisibility.hidden ||
        visibility == StageVisibility.closed) {
      return 'visibility_hidden';
    }
    if (lowMotion && intensity != 'L0') return 'low_motion';
    return null;
  }

  Future<void> _receipt(String presentationId, String result) async {
    try {
      await _client
          .post(
            Uri.parse(
                '$baseUrl/v1/watch-sessions/$sessionId/stage/presentations/$presentationId/receipt'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'result': result}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 回执失败不影响本地结果。
    }
  }

  /// 本场结束或删除：停止呈现且不再上报。
  void disposeSession() {
    _localOverride = StageVisibility.closed;
    notifyListeners();
  }

  Future<StageResult> _report(StageVisibility want) async {
    try {
      final response = await _client
          .patch(
            Uri.parse('$baseUrl/v1/watch-sessions/$sessionId/stage'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'visibility': want.wire,
              if (_config.version > 0) 'expected_version': _config.version,
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final next = StageConfig.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>);
        _config = next;
        // 服务端派生的更保守结果优先：例如会话刚结束。
        if (!next.visibility.selectable ||
            next.visibility.index <= want.index ||
            next.derived) {
          _localOverride = next.visibility.selectable ? null : next.visibility;
        }
        notifyListeners();
        return StageResult.applied;
      }
      if (response.statusCode == 409) {
        // 版本冲突：保持本地更保守的选择，不回退到旧值。
        return StageResult.ignoredStale;
      }
      return StageResult.failed;
    } catch (_) {
      // 断网时本地已经生效，这里如实返回 failed，但不改本地状态。
      return StageResult.failed;
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }
}
