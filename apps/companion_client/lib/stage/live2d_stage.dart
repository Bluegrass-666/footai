// Live2D 画面：可选的角色呈现，作为 StagePlaceholder 的插槽。
//
// 约束（52 号 §3、CP5a/CP6c）：
//   · 只在 static / compact 且未降级到 D2/D3 时出现；
//   · 画面是装饰，文字状态与控制始终在 Flutter 层；
//   · 用户安静、结束、隐藏时立即停止口型并收起画面。

import 'package:material_ui/material_ui.dart';

import 'live2d_state.dart';
import 'live2d_view.dart' as impl;

class Live2DPortrait extends StatefulWidget {
  const Live2DPortrait({
    super.key,
    required this.modelPath,
  });

  final String modelPath;

  @override
  State<Live2DPortrait> createState() => _Live2DPortraitState();
}

class _Live2DPortraitState extends State<Live2DPortrait> {
  @override
  void initState() {
    super.initState();
    impl.registerLive2DView(modelPath: widget.modelPath);
    ttsSpeaking.addListener(_onSpeaking);
    _onSpeaking();
  }

  void _onSpeaking() => impl.setLive2DSpeaking(ttsSpeaking.value);

  @override
  void dispose() {
    ttsSpeaking.removeListener(_onSpeaking);
    ttsSpeaking.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF3F7F1),
      child: impl.buildLive2DView(),
    );
  }
}
