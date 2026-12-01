// CP6a：事实头——双方、比分或"暂不可确认"、更新时间与事实状态。
//
// 约束（53 §3.1）：
//   · 比分未知时不给数字，更不显示 0 : 0；用"暂不可确认"表达不确定；
//   · 完整性优先于 state：facts 在已更正 / 已撤回时 state 仍是 confirmed，
//     真正的语义在 completeness（与 SnapshotInfo.display 同一规则）；
//   · 这里只呈现，不发请求，也不改写任何事实。
import 'package:material_ui/material_ui.dart';

class FactHeader extends StatelessWidget {
  const FactHeader({
    super.key,
    required this.homeTeam,
    required this.awayTeam,
    required this.factStatus,
    this.completeness = '',
    this.scoreHome,
    this.scoreAway,
    this.updatedAt,
  });

  final String homeTeam;
  final String awayTeam;

  /// 会话/快照的 state 取值：confirmed / waiting / conflicted。
  final String factStatus;

  /// 完整性状态：confirmed / waiting / conflicted / corrected / retracted。
  /// 为空时回落到 [factStatus]。
  final String completeness;
  final int? scoreHome;
  final int? scoreAway;
  final DateTime? updatedAt;

  bool get _hasScore => scoreHome != null && scoreAway != null;

  String get _effectiveState =>
      completeness.isNotEmpty ? completeness : factStatus;

  /// 只有已确认、已更正、已撤回才给出数字；确认中一律不显示互斥数字。
  bool get _scoreKnown =>
      _hasScore &&
      (_effectiveState == 'confirmed' ||
          _effectiveState == 'corrected' ||
          _effectiveState == 'retracted');

  String get scoreLabel =>
      _scoreKnown ? '$scoreHome : $scoreAway' : '暂不可确认';

  String get statusLabel {
    switch (_effectiveState) {
      case 'confirmed':
        return '已确认';
      case 'waiting':
      case 'conflicted':
        return '比分确认中';
      case 'corrected':
        return '已更正';
      case 'retracted':
        return '此前事件已撤回';
      default:
        return '状态暂不可用';
    }
  }

  String? get updatedLabel {
    final time = updatedAt;
    if (time == null) return null;
    final local = time.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '更新于 $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final updated = updatedLabel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                homeTeam,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.start,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(scoreLabel, style: theme.textTheme.headlineSmall),
            ),
            Expanded(
              child: Text(
                awayTeam,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          updated == null ? statusLabel : '$statusLabel · $updated',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
