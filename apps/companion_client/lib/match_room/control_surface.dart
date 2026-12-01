// CP6a：本场控制面——防剧透档位、声音、结束。
// CP6c：声音从"静音开关"改成显式的"开启声音"入口，并常驻一句状态说明。
//
// 约束（53 §3.1、§3.3；CP6c design D3）：
//   · 控制常驻可见，不藏进菜单；共享显示或已结束时整体禁用但仍可见；
//   · 防剧透档位默认 strict；
//   · 声音默认关闭，用户点"开启声音"才进入可播放状态；
//   · 声音状态 MUST 有文字表达，不以波形或嘴型作为唯一状态；
//   · 安静与低动态不在这里：它们由呈现模式派生。
import 'package:companion_client/accessibility/focus_ring.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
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
    this.audioState,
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

  /// CP6c：声音播放能力的探测结果；没探测过为 null。
  final CapabilityState? audioState;
  final bool disabled;

  /// 本部署 / 当前显示方式是否允许声音。为 false 时不出现声音入口。
  final bool voiceAvailable;

  /// 页面底部已有结束入口时置 false，避免重复入口。
  final bool showEnd;

  bool get _soundBlocked =>
      audioState == CapabilityState.notSupported ||
      audioState == CapabilityState.temporarilyUnavailable;

  /// 声音状态的那句话：关着、开着、还是暂时不能放。
  String get soundStatus {
    // 能力明确不可用时先说原因：否则用户会以为"点一下就能开"。
    switch (audioState) {
      case CapabilityState.notSupported:
        return '当前环境不支持播放声音，文字仍完整。';
      case CapabilityState.temporarilyUnavailable:
        return '声音暂时无法播放（浏览器限制），文字仍完整。';
      default:
        break;
    }
    if (muted) return '本场声音已关闭；文字与状态照常。';
    switch (audioState) {
      case CapabilityState.needsUserAction:
        return '声音已开启；在页面上点一次即可允许播放。';
      default:
        return '声音已开启；回复到达时会播放。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muteColor = const Color(0xFF626A73);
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
              // CP6d：读屏要读出"哪一档"与"是否选中"，不只念一个词。
              // macOS 两格之后：动作必须挂在这一层语义节点上，
              // 否则 excludeSemantics 把子节点的 tap 一起丢掉，
              // 浏览器里这些控件 tabindex 为 null，键盘根本到不了。
              Semantics(
                label: '防剧透档位 ${entry.value}',
                button: true,
                enabled: !disabled,
                selected: spoilerMode == entry.key,
                focusable: !disabled,
                onTap: disabled ? null : () => onSpoilerChanged(entry.key),
                excludeSemantics: true,
                child: FocusRing(
                  child: ChoiceChip(
                    label: Text(entry.value),
                    selected: spoilerMode == entry.key,
                    onSelected:
                        disabled ? null : (_) => onSpoilerChanged(entry.key),
                  ),
                ),
              ),
          ],
        ),
        if (voiceAvailable) ...[
          const SizedBox(height: 8),
          Text('声音', style: theme.textTheme.bodyLarge),
          const SizedBox(height: 2),
          Text(
            soundStatus,
            style: theme.textTheme.bodyMedium?.copyWith(color: muteColor),
          ),
          const SizedBox(height: 4),
          // 只有一个按钮：关着时是"开启声音"，开着时是"关闭声音"。
          // 关掉永远可点；开启在能力明确不可用时置灰并说明原因。
          Semantics(
            button: true,
            enabled: !(disabled || (muted && _soundBlocked)),
            label: muted ? '开启声音' : '关闭声音',
            value: muted ? '本场声音已关闭' : '本场声音已开启',
            hint: soundStatus,
            focusable: !(disabled || (muted && _soundBlocked)),
            onTap: disabled || (muted && _soundBlocked)
                ? null
                : () => onMutedChanged(!muted),
            excludeSemantics: true,
            child: FocusRing(
              child: FilledButton.tonal(
                onPressed: disabled || (muted && _soundBlocked)
                    ? null
                    : () => onMutedChanged(!muted),
                child: Text(muted ? '开启声音' : '关闭声音'),
              ),
            ),
          ),
        ],
        if (showEnd)
          FocusRing(
            radius: 12,
            child: TextButton(
              onPressed: disabled ? null : onEnd,
              child: const Text('结束本场'),
            ),
          ),
      ],
    );
  }
}
