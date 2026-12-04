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
    this.onLoadFailed,
  });

  final String modelPath;

  /// 模型加载失败或超时；由调用方决定回退到哪个画面。
  final VoidCallback? onLoadFailed;

  @override
  State<Live2DPortrait> createState() => _Live2DPortraitState();
}

class _Live2DPortraitState extends State<Live2DPortrait> {
  @override
  void initState() {
    super.initState();
    impl.setLive2DStatusHandler(_onStatus);
    impl.registerLive2DView(modelPath: widget.modelPath);
    ttsSpeaking.addListener(_onSpeaking);
    _onSpeaking();
  }

  @override
  void didUpdateWidget(Live2DPortrait oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.modelPath != widget.modelPath) {
      impl.setLive2DModel(widget.modelPath);
    }
  }

  void _onStatus(String status, String? message) {
    if (status != 'error' || !mounted) return;
    widget.onLoadFailed?.call();
  }

  void _onSpeaking() => impl.setLive2DSpeaking(ttsSpeaking.value);

  @override
  void dispose() {
    impl.setLive2DStatusHandler(null);
    ttsSpeaking.removeListener(_onSpeaking);
    ttsSpeaking.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 底色兜底：背景图未加载完成时仍是安静的浅色，不闪黑。
        const ColoredBox(color: Color(0xFFF3F7F1)),
        Image.asset(
          'assets/stage/skyline_pitch.jpg',
          fit: BoxFit.cover,
          // 画面下方是草地：优先露草皮，人物脚下有落点。
          alignment: const Alignment(0, 0.35),
          excludeFromSemantics: true,
        ),
        impl.buildLive2DView(),
      ],
    );
  }
}
