// 焦点环：键盘操作时每个控件都要有可辨识的描边（accessible-room 规格）。
//
// 为什么不用默认焦点高亮：材质组件的默认表现是底色变化，Safari 上回填时
// 被记成「不是独立描边焦点环」。这里统一加一圈描边，底色变化仍保留。
//
// 实现要点：Focus 节点的 canRequestFocus / skipTraversal 都为 false，
// 它只做祖先节点；子控件自己获得焦点时，node.hasFocus 为真（含后代），
// 于是描边跟着出现，但 Tab 不会在这里多停一格。
import 'package:material_ui/material_ui.dart';

class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child, this.radius = 20});

  final Widget child;

  /// 圆角：贴合 chip 与按钮的外形，避免描边切到内容。
  final double radius;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final FocusNode _node = FocusNode(
    debugLabel: 'FocusRing',
    skipTraversal: true,
    canRequestFocus: false,
  );

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color ring = Theme.of(context).colorScheme.primary;
    return Focus(
      focusNode: _node,
      skipTraversal: true,
      canRequestFocus: false,
      includeSemantics: false,
      child: ListenableBuilder(
        listenable: _node,
        builder: (context, child) => Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(
              color: _node.hasFocus ? ring : Colors.transparent,
              width: 2,
            ),
          ),
          padding: const EdgeInsets.all(1),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
