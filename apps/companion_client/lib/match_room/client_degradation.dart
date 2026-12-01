// CP6c：客户端降级——一套 D0–D3，由模式、连接、事实与资源共同派生。
//
// 约束（53 施工设计 §9，本文 design D4/D5/D6）：
//   · 只有一套级别；舞台级别是它的子集，不另立一套判定；
//   · 只向更保守方向自动前进，恢复必须由用户主动触发；
//   · 自动降级只停能力（舞台、自动声音、语音入口），不改写用户选过的模式。
import 'connection_state.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/presentation/presentation_mode.dart';

/// 客户端整体降级级别。
enum ClientLevel { d0, d1, d2, d3 }

extension ClientLevelText on ClientLevel {
  /// 对用户说的话：说明发生了什么，不描述角色情绪。
  String get note {
    switch (this) {
      case ClientLevel.d0:
        return '';
      case ClientLevel.d1:
        return '本场使用简化呈现，事实、文字与控制不受影响。';
      case ClientLevel.d2:
        return '网络不稳，已收起角色画面与自动声音；事实与文字照常更新。';
      case ClientLevel.d3:
        return '本场只保留事实、文字与控制。';
    }
  }

  /// 是否允许舞台出现。
  bool get showsStage => this == ClientLevel.d0 || this == ClientLevel.d1;

  /// 是否允许自动播放声音。
  bool get allowsAutoAudio => this == ClientLevel.d0;

  /// 是否允许语音入口。
  bool get allowsVoice => this == ClientLevel.d0 || this == ClientLevel.d1;

  bool get isAtLeastD2 => index >= ClientLevel.d2.index;
}

/// 由当前输入派生级别（纯函数，同一输入必得同一结果）。
///
/// 输入只有四类：呈现模式、连接状态、连续失败次数、舞台资源能力。
ClientLevel deriveClientLevel({
  required PresentationMode mode,
  required SyncState syncState,
  required int consecutiveFailures,
  CapabilityState? stageCapability,
  bool deleted = false,
}) {
  if (deleted || syncState == SyncState.ended) return ClientLevel.d3;
  if (mode == PresentationMode.textFirst) return ClientLevel.d2;
  if (consecutiveFailures >= 3) return ClientLevel.d2;
  if (syncState == SyncState.unavailable) return ClientLevel.d2;
  // 舞台资源本身不可用：不是"忙"，也不该让角色画面撑着。
  if (stageCapability == CapabilityState.notSupported ||
      stageCapability == CapabilityState.temporarilyUnavailable) {
    return ClientLevel.d2;
  }
  // 读到过内容但在失败重试中：降低动态，保留静态与文字。
  if (syncState == SyncState.lastConfirmed || consecutiveFailures > 0) {
    return ClientLevel.d1;
  }
  return ClientLevel.d0;
}

/// 只向更保守方向前进：新派生的级别不会把已知的更保守级别升回去。
ClientLevel moreConservative(ClientLevel current, ClientLevel derived) =>
    derived.index > current.index ? derived : current;

/// 舞台可见性的子集映射：级别决定"能不能出现"，模式决定"出现成什么样"。
bool stageVisibleFor(ClientLevel level) => level.showsStage;

/// 降级后的呈现模式（design D5）。
///
/// 用户手动选过模式时 MUST NOT 被覆盖；只有从未选过的人，才在 D2 及以下
/// 自动收敛到文字优先。收敛只发生在本地呈现层（模式不进合同），
/// 不写控制、不改用户偏好。
PresentationMode modeAfterDegradation({
  required PresentationMode current,
  required bool chosenByUser,
  required ClientLevel level,
}) {
  if (chosenByUser) return current;
  if (!level.isAtLeastD2) return current;
  return PresentationMode.textFirst;
}
