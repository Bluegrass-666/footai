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
  StageVisibility? _localOverride;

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

  /// 隐藏：不再等待任何检查，立即生效。
  Future<StageResult> hideStage() async {
    _localOverride = StageVisibility.hidden;
    notifyListeners();
    return _report(StageVisibility.hidden);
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
