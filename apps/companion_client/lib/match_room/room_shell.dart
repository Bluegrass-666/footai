// CP6a：房间壳——只负责滚动与页边距，不放业务逻辑。
//
// 约束（design D5）：match_room/ 里的组件只接收数据与回调，不自己发请求；
// 请求仍留在 RoomPage 的既有方法上，后续轮次往壳里填能力时改动集中。
import 'package:material_ui/material_ui.dart';

class RoomShell extends StatelessWidget {
  const RoomShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
        child: child,
      );
}
