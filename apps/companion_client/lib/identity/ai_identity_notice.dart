// AI 身份说明：进入前与房间内都必须让用户直接看到"这是 AI，不是真人"。
//
// 约束：
//   · 纯文字，读屏可读；不用图标或动画作为唯一表达；
//   · 不承诺能力，明确"不确定会说明、不编造结果"；
//   · 不读任何服务、不写存储。
import 'package:material_ui/material_ui.dart';

class AiIdentityNotice extends StatelessWidget {
  const AiIdentityNotice({super.key, this.compact = false});

  /// 紧凑模式用于列表与房间头部；完整模式用于进入前确认。
  final bool compact;

  static const String title = '球球是 AI 数字球友，不是真人。';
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
        style: theme.textTheme.bodySmall,
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(detail, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
