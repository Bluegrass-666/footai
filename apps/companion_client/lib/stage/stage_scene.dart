// 舞台背景：角色身后的画面。
//
// 约束：
//   · 只是呈现选择，不进偏好、许可、关系或事实；
//   · 只在用户主动选择时切换，不写本地存储，刷新回到默认；
//   · 不改变舞台可见性——能不能出现画面仍由呈现方式与降级决定。

import 'package:flutter/widgets.dart';

enum StageScene {
  pitch(
    label: '深大足球场',
    asset: 'assets/stage/skyline_pitch.jpg',
    alignment: Alignment(0, 0.35),
  ),
  studio(
    label: '演播室',
    asset: 'assets/stage/studio.jpg',
    alignment: Alignment(0, 0.1),
  );

  const StageScene({
    required this.label,
    required this.asset,
    required this.alignment,
  });

  /// 界面文案。
  final String label;

  /// 随包分发的背景图。
  final String asset;

  /// 铺满时的对齐：草皮优先露地面，演播室取中景。
  final Alignment alignment;

  static const StageScene defaultScene = StageScene.pitch;
}
