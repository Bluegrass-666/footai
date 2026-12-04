// CP6a：呈现模式——界面上唯一的模式词。
//
// 约束（53 号施工设计 §3，变更 add-presentation-mode-and-room-shell）：
//   · 四种模式：text_first / quiet / compact / stage，默认 quiet；
//   · 模式派生舞台可见性、quiet、low_motion 三个既有控制字段；
//   · text_only 不参与派生——声音是独立选择，由控制面的静音开关负责；
//   · 模式只是客户端概念，不进接口合同，也不跨设备同步（design D1）。
import '../stage/stage_models.dart';

/// 呈现模式。
enum PresentationMode {
  textFirst('text_first', '文字优先', '只保留事实、文字与控制；不显示角色'),
  quiet('quiet', '安静陪看', '不主动聊天、不出声；只提醒进球、判罚和比赛阶段'),
  compact('compact', '紧凑陪看', '安静的全部提醒，再加换人和比赛阶段'),
  stage('stage', '舞台陪看', '本版等同紧凑；更丰富的表现后续版本出现');

  const PresentationMode(this.wire, this.label, this.description);

  /// 界面与测试使用的取值；不发给服务端。
  final String wire;

  /// 界面文案。
  final String label;

  /// 选中后显示的一句话说明。
  final String description;

  /// 默认模式与现有会话默认（quiet=true）一致，不改变任何既有默认值。
  static const PresentationMode defaultMode = PresentationMode.quiet;

  /// 解析一个取值。四种之外的值（含 null）回落最保守的 `text_first`，
  /// 由界面说明当前为文字优先（见 [textFirst] 的 description）。
  static PresentationMode fromWire(String? raw) {
    for (final mode in values) {
      if (mode.wire == raw) return mode;
    }
    return PresentationMode.textFirst;
  }
}

/// 一次派生结果。
///
/// [lowMotion] 为 null 表示"不改用户当前值"：`quiet` 不应该擅自打开或关闭
/// 用户已经选择过的低动态设置（design D2）。
class PresentationDerivation {
  const PresentationDerivation({
    required this.visibility,
    required this.quiet,
    this.lowMotion,
  });

  final StageVisibility visibility;
  final bool quiet;
  final bool? lowMotion;

  /// 要发给 `PATCH /controls` 的字段；`lowMotion` 为 null 时不发。
  Map<String, dynamic> get controlChanges => {
        'quiet': quiet,
        if (lowMotion != null) 'low_motion': lowMotion,
      };
}

/// 把模式映射到既有控制字段（spec `presentation-mode` 的派生表）。
PresentationDerivation derivePresentation(PresentationMode mode) {
  switch (mode) {
    case PresentationMode.textFirst:
      return const PresentationDerivation(
        visibility: StageVisibility.hidden,
        quiet: true,
        lowMotion: true,
      );
    case PresentationMode.quiet:
      return const PresentationDerivation(
        visibility: StageVisibility.static_,
        quiet: true,
      );
    case PresentationMode.compact:
      return const PresentationDerivation(
        visibility: StageVisibility.compact,
        quiet: false,
        lowMotion: false,
      );
    case PresentationMode.stage:
      // 完整舞台在 52 号附录 A 中未开放，本版等同紧凑。
      return const PresentationDerivation(
        visibility: StageVisibility.compact,
        quiet: false,
        lowMotion: false,
      );
  }
}

/// 从会话当前状态推断一个起始模式（用于进入房间时）。
///
/// 只区分"安静"与"不安静"两档：`text_first` 是用户主动选的弱化模式，
/// 不能由状态反推出来。
PresentationMode inferPresentationMode({required bool quiet}) =>
    quiet ? PresentationMode.quiet : PresentationMode.compact;

/// 从已加载的舞台可见性还原模式，用于重进房间时与持久化状态对齐。
///
/// `closed` 由会话边界派生，不对应任何用户模式，返回 null。
PresentationMode? presentationModeForVisibility(StageVisibility visibility) {
  switch (visibility) {
    case StageVisibility.hidden:
      return PresentationMode.textFirst;
    case StageVisibility.compact:
      return PresentationMode.compact;
    case StageVisibility.static_:
      return PresentationMode.quiet;
    case StageVisibility.closed:
      return null;
  }
}
