// CP6a：呈现模式选择——界面上唯一的模式入口。
//
// 约束（53 §3.2）：
//   · 只有四种模式，不并列显示可见性三档与低动态开关；
//   · `stage` 模式本版等同紧凑，必须在界面上说明，不能名不副实；
//   · 这里只呈现与回调，不发请求。
import 'package:material_ui/material_ui.dart';

import '../accessibility/focus_ring.dart';
import '../presentation/presentation_mode.dart';

class PresentationPicker extends StatelessWidget {
  const PresentationPicker({
    super.key,
    required this.mode,
    required this.onChanged,
    this.disabled = false,
  });

  final PresentationMode mode;
  final ValueChanged<PresentationMode> onChanged;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('呈现方式', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            // UX-1：只暴露两档；text_first / stage 保留在内部枚举，不再出现在界面。
            for (final option in [PresentationMode.quiet, PresentationMode.compact])
              // CP6d：读出"哪种呈现方式"与"当前是否选中"。
              // macOS 两格之后：动作挂在本层，否则子节点的 tap 被 excludeSemantics
              // 丢掉，浏览器里没有 tabindex，键盘到不了。
              Semantics(
                label: '呈现方式 ${option.label}',
                button: true,
                enabled: !disabled,
                selected: mode == option,
                focusable: !disabled,
                onTap: disabled ? null : () => onChanged(option),
                excludeSemantics: true,
                child: FocusRing(
                  child: ChoiceChip(
                    label: Text(option.label),
                    selected: mode == option,
                    onSelected: disabled ? null : (_) => onChanged(option),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(mode.description, style: theme.textTheme.bodySmall),
        if (mode == PresentationMode.stage)
          Text(
            '完整舞台尚未开放，本版与「紧凑陪看」相同。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: const Color(0xFF8A5A00),
            ),
          ),
      ],
    );
  }
}
