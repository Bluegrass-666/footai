// 绿茵底色：真实草皮照片 + 上下压暗渐变，供列表与进入页共用。
import 'package:material_ui/material_ui.dart';

class PitchBackdrop extends StatelessWidget {
  const PitchBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/stage/pitch_wide.jpg',
          fit: BoxFit.cover,
          alignment: Alignment.bottomCenter,
          excludeFromSemantics: true,
        ),
        // 上下压暗保证文字对比，中段保留草皮质感。
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xE60A1710),
                Color(0x730A1710),
                Color(0xD90A1710),
              ],
              stops: [0, 0.5, 1],
            ),
          ),
        ),
        child,
      ],
    );
  }
}
