// CP5a：舞台可见性模型。
//
// 约束（52 号 §3，CP5a 施工设计）：
//   · 三档：hidden / static / compact；closed 由会话边界派生，不能由用户选择；
//   · 可见性只是呈现条件，不进偏好、许可或关系状态；
//   · 首次进入默认 static（最保守的可见形式）。
import 'package:flutter/foundation.dart';

/// 舞台可见性。
enum StageVisibility {
  hidden('hidden', '不显示'),
  static_('static', '静态'),
  compact('compact', '紧凑'),
  closed('closed', '已结束');

  const StageVisibility(this.wire, this.label);

  /// 契约取值。
  final String wire;

  /// 界面文案。只描述画面，不描述关系。
  final String label;

  /// 用户能选的只有三档；closed 只能由服务端派生。
  bool get selectable => this != StageVisibility.closed;

  static StageVisibility fromWire(String? raw) {
    switch (raw) {
      case 'hidden':
        return StageVisibility.hidden;
      case 'compact':
        return StageVisibility.compact;
      case 'closed':
        return StageVisibility.closed;
      default:
        return StageVisibility.static_;
    }
  }
}

/// 服务端返回的舞台配置。
@immutable
class StageConfig {
  const StageConfig({
    required this.sessionId,
    required this.visibility,
    required this.version,
    this.state = 'baseline',
    this.degradation = 'D0',
    this.derivedFromSession = 'self',
    this.degradedReason,
  });

  final String sessionId;
  final StageVisibility visibility;
  final int version;

  /// 表演状态。reaction/focus 在动作门放行前不会出现。
  final String state;

  /// 舞台降级层级：D0 正常 → D3 隐藏。
  final String degradation;

  /// self 表示这是用户选择；其它取值表示由会话边界派生。
  final String derivedFromSession;
  final String? degradedReason;

  bool get derived => derivedFromSession != 'self';

  static StageConfig fallback(String sessionId) => StageConfig(
        sessionId: sessionId,
        visibility: StageVisibility.static_,
        version: 0,
      );

  factory StageConfig.fromJson(Map<String, dynamic> json) => StageConfig(
        sessionId: (json['session_id'] as String?) ?? '',
        visibility: StageVisibility.fromWire(json['visibility'] as String?),
        version: (json['version'] as num?)?.toInt() ?? 0,
        state: (json['state'] as String?) ?? 'baseline',
        degradation: (json['degradation'] as String?) ?? 'D0',
        derivedFromSession: (json['derived_from_session'] as String?) ?? 'self',
        degradedReason: json['degraded_reason'] as String?,
      );
}

/// 舞台接口的返回值，与 52 §5.5 的约定一致。
enum StageResult {
  applied,
  ignoredStale,
  cancelled,
  degraded,
  failed,
}
