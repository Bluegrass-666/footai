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
    this.state = 'baseline',
    this.degradation = 'D0',
    this.statusLine = '这场我在，按你的节奏看。',
    this.portrait,
  });

  final StageVisibility visibility;

  /// 可选的实时画面（当前由 Web 端的 Live2D 提供）。
  /// 为空或降级时保留静态标识；画面本身不进入语义树。
  final Widget? portrait;

  /// 表演状态：只影响一句状态文字，不引入任何动画。
  final String state;

  /// 降级层级：D1/D2 各给一句中性说明，D3 不渲染角色。
  final String degradation;
  final String statusLine;

  /// 状态文字：说明"此刻服务在做什么"，不描述角色感受。
  /// 降级说明：服务口径，不描述角色情绪。
  String get _degradeLine {
    switch (degradation) {
      case 'D1':
        return '本场已使用低动态呈现，文字与控制不受影响。';
      case 'D2':
        return '角色画面暂不可用，本场使用静态呈现。';
      default:
        return '';
    }
  }

  String get _line {
    switch (state) {
      case 'awaiting':
        return '正在核对，先等一等。';
      case 'quiet':
        return '安静看球中。';
      case 'closing':
        return '本场已经结束。';
      case 'user_turn':
        return '在听你说。';
      case 'degraded':
        return '本场使用简化呈现。';
      default:
        return statusLine;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (visibility == StageVisibility.hidden ||
        visibility == StageVisibility.closed ||
        degradation == 'D3') {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final portraitWidget = degradation == 'D3' ? null : portrait;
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
            // CP6d：纯视觉元素，不进入语义树。
            if (portraitWidget != null) ...[
              ExcludeSemantics(
                child: Text('球友', style: theme.textTheme.labelLarge),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 260,
                  width: double.infinity,
                  child: portraitWidget,
                ),
              ),
            ] else
              ExcludeSemantics(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.colorScheme.primaryContainer,
                  ),
                  alignment: Alignment.center,
                  child: Text('球友', style: theme.textTheme.labelLarge),
                ),
              ),
            const SizedBox(height: 12),
            Text(_line, style: theme.textTheme.bodyMedium),
            if (_degradeLine.isNotEmpty &&
                (portraitWidget == null || degradation != 'D2')) ...[
              const SizedBox(height: 4),
              Text(_degradeLine,
                  style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            ],
            if (visibility == StageVisibility.compact) ...[
              const SizedBox(height: 4),
              Text(
                '紧凑档可以有一次很轻的动作；文字与控制两种模式始终一致。',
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
