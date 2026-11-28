// CP6a：切模式的两次写入与回滚。
//
// 约束（design D4）：
//   · 同时写本场控制（quiet / low_motion）与舞台可见性；
//   · 舞台本地先生效：StageController 在 await 之前就更新本地覆盖，
//     因此角色画面不等待网络往返就收缩；
//   · 任一失败回滚到切换前的实际值，并给一句中性说明；
//   · 这里只有两个写入出口——切模式不碰权限、音频、事实或会话边界。
import '../stage/stage_models.dart';
import 'presentation_mode.dart';

/// 写本场控制；返回是否成功（409 / 网络失败都为 false）。
typedef ControlWriter = Future<bool> Function(Map<String, dynamic> changes);

/// 写舞台可见性。
typedef StageWriter = Future<StageResult> Function(StageVisibility visibility);

/// 切换结果。失败时界面显示 [message]，并回到原模式。
class ModeSwitchReport {
  const ModeSwitchReport({required this.applied, this.message});

  final bool applied;
  final String? message;
}

/// 失败时给用户看的一句话：中性、不指责、不承诺"已生效"。
const String kModeSwitchFailureMessage = '呈现方式暂时没能更改，已保持原来的设置。';

/// 执行一次模式切换。
///
/// [rollbackVisibility] 与 [rollbackControls] 是切换前的**实际值**
/// （不是上一个模式的派生值）——否则回滚会把用户的低动态设置改坏。
Future<ModeSwitchReport> switchPresentationMode({
  required PresentationMode target,
  required StageVisibility rollbackVisibility,
  required Map<String, dynamic> rollbackControls,
  required StageWriter writeStage,
  required ControlWriter writeControls,
}) async {
  final derivation = derivePresentation(target);

  // 先发起舞台写入：本地覆盖同步生效，界面不必等任何一个往返。
  final stageFuture = writeStage(derivation.visibility)
      .catchError((Object _) => StageResult.failed);
  final controlsFuture = writeControls(derivation.controlChanges)
      .catchError((Object _) => false);

  final stage = await stageFuture;
  final controlsOk = await controlsFuture;

  if (stage == StageResult.applied && controlsOk) {
    return const ModeSwitchReport(applied: true);
  }

  // 回滚到切换前的实际状态。回滚失败不改写结论：下一次读取会收敛。
  if (controlsOk) {
    try {
      await writeControls(rollbackControls);
    } catch (_) {
      // 保持原样，交给下一次读写。
    }
  }
  if (stage == StageResult.applied) {
    try {
      await writeStage(rollbackVisibility);
    } catch (_) {
      // 同上。
    }
  }
  return const ModeSwitchReport(
    applied: false,
    message: kModeSwitchFailureMessage,
  );
}
