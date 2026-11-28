// CP6a：本场控制面——防剧透档位、静音、结束。
//
// 约束（53 §3.1、§3.3）：
//   · 三件控制常驻可见，不藏进菜单；
//   · 防剧透档位是第一次出现在界面上，默认 strict；
//   · 共享显示或已结束时整体禁用，但仍可见（用户要看得到当前状态）；
//   · 安静与低动态不再出现在这里：它们由呈现模式派生。
import 'package:material_ui/material_ui.dart';

/// 防剧透三档的界面文案。取值与 `PATCH /controls` 的 `spoiler_mode` 一致。
const Map<String, String> kSpoilerLabels = {
  'strict': '严格保护',
  'balanced': '平衡陪看',
  'fast': '快速资讯',
};

class ControlSurface extends StatelessWidget {
  const ControlSurface({
    super.key,
    required this.spoilerMode,
    required this.muted,
    required this.onSpoilerChanged,
    required this.onMutedChanged,
    required this.onEnd,
    this.disabled = false,
    this.voiceAvailable = true,
    this.showEnd = true,
  });

  final String spoilerMode;

  /// 静音 = 本场仅文字（`text_only`）。
  final bool muted;
  final ValueChanged<String> onSpoilerChanged;
  final ValueChanged<bool> onMutedChanged;
  final VoidCallback onEnd;
  final bool disabled;

  /// 本部署 / 当前显示方式是否允许声音。为 false 时不出现静音开关。
  final bool voiceAvailable;

  /// 页面底部已有结束入口时置 false，避免重复入口。
  final bool showEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('本场控制', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final entry in kSpoilerLabels.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: spoilerMode == entry.key,
                onSelected:
                    disabled ? null : (_) => onSpoilerChanged(entry.key),
              ),
          ],
        ),
        if (voiceAvailable)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: muted,
            onChanged: disabled ? null : (v) => onMutedChanged(v),
            title: const Text('静音'),
            subtitle: const Text('关闭本场声音；文字与状态保留'),
          ),
        if (showEnd)
          TextButton(
            onPressed: disabled ? null : onEnd,
            child: const Text('结束本场'),
          ),
      ],
    );
  }
}
