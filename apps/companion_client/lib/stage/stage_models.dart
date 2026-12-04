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

/// 一个可切换的舞台角色。
///
/// 清单由服务端下发，客户端不硬编码可选角色；这里的 fallback 只用于
/// 服务端不可达时先画出默认角色，不进入可选清单。
@immutable
class StageCharacter {
  const StageCharacter({
    required this.id,
    required this.name,
    required this.resource,
  });

  final String id;
  final String name;
  final String resource;

  /// 服务端不可达或未下发清单时先画出的默认角色；不加入可选清单。
  static const StageCharacter fallback = StageCharacter(
    id: 'lixiaozhi',
    name: '荔小枝',
    resource: 'lixiaozhi/cheer3_final_16.model3.json',
  );

  /// 加载失败时的备用角色：体积最小，作为最后的可渲染画面。
  static const String backupId = 'rabbit';

  factory StageCharacter.fromJson(Map<String, dynamic> json) => StageCharacter(
        id: (json['character_id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        resource: (json['resource'] as String?) ?? '',
      );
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
    this.characters = const [StageCharacter.fallback],
    this.characterId = 'lixiaozhi',
  });

  final String sessionId;
  final StageVisibility visibility;
  final int version;

  /// 服务端下发的可选角色清单。
  final List<StageCharacter> characters;

  /// 本场当前角色 id。
  final String characterId;

  /// 当前应渲染的角色；清单里没有时回到第一个可渲染项。
  StageCharacter get currentCharacter {
    for (final c in characters) {
      if (c.id == characterId) return c;
    }
    return characters.isNotEmpty ? characters.first : StageCharacter.fallback;
  }

  StageConfig copyWith({
    StageVisibility? visibility,
    int? version,
    List<StageCharacter>? characters,
    String? characterId,
  }) =>
      StageConfig(
        sessionId: sessionId,
        visibility: visibility ?? this.visibility,
        version: version ?? this.version,
        state: state,
        degradation: degradation,
        derivedFromSession: derivedFromSession,
        degradedReason: degradedReason,
        characters: characters ?? this.characters,
        characterId: characterId ?? this.characterId,
      );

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

  factory StageConfig.fromJson(Map<String, dynamic> json) {
    final rawCharacters = json['characters'];
    final parsed = rawCharacters is List
        ? rawCharacters
            .whereType<Map<String, dynamic>>()
            .map(StageCharacter.fromJson)
            .where((c) => c.id.isNotEmpty && c.resource.isNotEmpty)
            .toList()
        : const <StageCharacter>[];
    return StageConfig(
      sessionId: (json['session_id'] as String?) ?? '',
      visibility: StageVisibility.fromWire(json['visibility'] as String?),
      version: (json['version'] as num?)?.toInt() ?? 0,
      state: (json['state'] as String?) ?? 'baseline',
      degradation: (json['degradation'] as String?) ?? 'D0',
      derivedFromSession: (json['derived_from_session'] as String?) ?? 'self',
      degradedReason: json['degraded_reason'] as String?,
      characters:
          parsed.isEmpty ? const [StageCharacter.fallback] : parsed,
      characterId: (json['character_id'] as String?) ?? 'lixiaozhi',
    );
  }
}

/// 舞台接口的返回值，与 52 §5.5 的约定一致。
enum StageResult {
  applied,
  ignoredStale,
  cancelled,
  degraded,
  failed,
}
