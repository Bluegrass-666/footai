// 麦克风按钮外观：红色圆底 + 白色复古麦克风，使用产品提供的美术图。
//
// 图源：assets/voice/mic_button.png（从提供图中裁出圆形区域，水印在圆外已裁掉）。
// 约束：纯装饰，点击与语义由外层 Semantics / GestureDetector 提供。

import 'package:material_ui/material_ui.dart';

class MicGlyph extends StatelessWidget {
  const MicGlyph({
    super.key,
    this.size = 64,
    this.dimmed = false,
  });

  /// 圆的直径。
  final double size;

  /// 录音中：压暗一档，提示当前正在接收声音。
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final face = ClipOval(
      child: Image.asset(
        'assets/voice/mic_button.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      ),
    );
    if (!dimmed) return face;
    return Stack(
      alignment: Alignment.center,
      children: [
        face,
        ClipOval(
          child: Container(
            width: size,
            height: size,
            color: const Color(0x4D000000),
          ),
        ),
      ],
    );
  }
}
