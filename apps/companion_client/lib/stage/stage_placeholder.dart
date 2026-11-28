// CP5a：舞台占位组件。
//
// 首轮不接任何渲染 SDK：static 与 compact 都渲染同一个静态标识，
// 差别要等动作目录（CP5b）交付后才成立。界面文案说明这一点，
// 避免用户以为功能缺失。
import 'package:material_ui/material_ui.dart';

import 'stage_models.dart';

/// 静态/紧凑占位。
///
/// 只在 `static` 与 `compact` 下出现；`hidden` 与 `closed` 不渲染任何可见组件。
class StagePlaceholder extends StatelessWidget {
  const StagePlaceholder({
    super.key,
    required this.visibility,
    this.statusLine = '这场我在，按你的节奏看。',
  });

  final StageVisibility visibility;
  final String statusLine;

  @override
  Widget build(BuildContext context) {
    if (visibility == StageVisibility.hidden ||
        visibility == StageVisibility.closed) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Semantics(
      label: '角色画面，${visibility.label}',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primaryContainer,
              ),
              alignment: Alignment.center,
              child: Text('球友', style: theme.textTheme.labelLarge),
            ),
            const SizedBox(height: 12),
            Text(statusLine, style: theme.textTheme.bodyMedium),
            if (visibility == StageVisibility.compact) ...[
              const SizedBox(height: 4),
              Text(
                '更丰富的表现会在后续版本出现，本场两种模式的文字与控制完全一致。',
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 三档切换。隐藏与静态/紧凑之间切换立即生效。
class StageVisibilityPicker extends StatelessWidget {
  const StageVisibilityPicker({
    super.key,
    required this.current,
    required this.onChanged,
    this.disabled = false,
  });

  final StageVisibility current;
  final ValueChanged<StageVisibility> onChanged;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    const options = [
      StageVisibility.hidden,
      StageVisibility.static_,
      StageVisibility.compact,
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final option in options)
          ChoiceChip(
            label: Text(option.label),
            selected: current == option,
            onSelected: disabled ? null : (_) => onChanged(option),
          ),
      ],
    );
  }
}
