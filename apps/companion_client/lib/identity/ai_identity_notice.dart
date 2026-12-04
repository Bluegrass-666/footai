// AI 身份说明：进入前与房间内都必须让用户直接看到"这是 AI，不是真人"。
//
// 约束：
//   · 纯文字，读屏可读；不用图标或动画作为唯一表达；
//   · 不承诺能力，明确"不确定会说明、不编造结果"；
//   · 不读任何服务、不写存储。
import 'package:material_ui/material_ui.dart';

class AiIdentityNotice extends StatelessWidget {
  const AiIdentityNotice({
    super.key,
    this.compact = false,
    this.name = defaultName,
    this.color,
    this.onDark = false,
  });

  /// 深色页面上的完整样式。
  final bool onDark;

  /// 紧凑模式用于列表与房间头部；完整模式用于进入前确认。
  final bool compact;

  /// 紧凑文案的颜色；深色背景上传入浅色。
  final Color? color;

  /// 当前角色名；默认与舞台默认角色一致，切换角色后可传入。
  final String name;

  static const String defaultName = '荔小枝';
  static const String title = '荔小枝是 AI 数字球友，不是真人。';

  static String titleFor(String name) => '$name是 AI 数字球友，不是真人。';
  static const String detail =
      '它只按已确认的比赛事实回答；不确定时会直接说明，不编造比赛结果。';
  static const String compactText =
      'AI 数字球友 · 不是真人 · 只按已确认事实回答';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (compact) {
      return Text(
        compactText,
        style: theme.textTheme.bodySmall?.copyWith(color: color),
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: onDark
            ? const Color(0x1AFFFFFF)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: onDark ? Border.all(color: const Color(0x1FFFFFFF)) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titleFor(name),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: onDark ? const Color(0xDEFFFFFF) : null,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            style: theme.textTheme.bodySmall?.copyWith(
              color: onDark ? const Color(0xA6FFFFFF) : null,
            ),
          ),
        ],
      ),
    );
  }
}
