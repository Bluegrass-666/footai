// 赛后收束对话框：展示正文，允许明示保存或直接离开。
//
// 约束：
//   · 不自动保存；
//   · 游客保存失败时明确说明，不假装成功；
//   · 关闭即离开，不追问原因。
import 'package:material_ui/material_ui.dart';

import '../presentation/football_art.dart';
import 'recap_api.dart';

class RecapDialog extends StatefulWidget {
  const RecapDialog({
    super.key,
    required this.text,
    required this.onSave,
  });

  final String text;
  final Future<RecapSaveResult> Function() onSave;

  @override
  State<RecapDialog> createState() => _RecapDialogState();
}

class _RecapDialogState extends State<RecapDialog> {
  bool _saving = false;
  RecapSaveResult? _result;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final result = await widget.onSave();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _result = result;
    });
  }

  String? get _message {
    switch (_result) {
      case RecapSaveResult.saved:
        return '已保存到共同记录，可随时删除。';
      case RecapSaveResult.guest:
        return '游客本场不保存共同记录。';
      case RecapSaveResult.unavailable:
        return '本场当前不提供保存共同记录。';
      case RecapSaveResult.failed:
        return '暂时无法保存；你可以直接离开。';
      default:
        return null;
    }
  }

  bool get _canSave => _result != RecapSaveResult.saved &&
      _result != RecapSaveResult.guest &&
      _result != RecapSaveResult.unavailable;

  @override
  Widget build(BuildContext context) {
    final canSave = _canSave;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF12301F), Color(0xFF08130C)],
            ),
            border: Border.all(color: const Color(0x2EFFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: PitchLinesPainter()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // 足球徽标：收束卡的足球元素。
                        Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E2A1B),
                            border: Border.all(
                              color: const Color(0xFF3F7A57),
                              width: 1.4,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x40000000),
                                blurRadius: 10,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.sports_soccer,
                            size: 30,
                            color: Color(0xFFE9F5ED),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '本场收束',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 6,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 16),
                        // 正文：一眼能读完的收束结论。
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          decoration: BoxDecoration(
                            color: const Color(0x59000000),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: const Color(0x1FFFFFFF),
                            ),
                          ),
                          child: Text(
                            widget.text,
                            style: const TextStyle(
                              color: Color(0xF2FFFFFF),
                              fontSize: 15,
                              height: 1.6,
                            ),
                          ),
                        ),
                        if (_message != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _message!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xB3FFFFFF),
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            if (canSave)
                              Expanded(
                                child: FilledButton(
                                  onPressed: _saving ? null : _save,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFE9F5ED),
                                    foregroundColor: const Color(0xFF0B1F14),
                                    disabledBackgroundColor:
                                        const Color(0x33FFFFFF),
                                    disabledForegroundColor:
                                        const Color(0x66FFFFFF),
                                    minimumSize: const Size.fromHeight(48),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  child: Text(
                                    _saving ? '正在保存…' : '保存这一句',
                                  ),
                                ),
                              ),
                            if (canSave) const SizedBox(width: 10),
                            Expanded(
                              child: TextButton(
                                onPressed: () =>
                                    Navigator.of(context).pop(),
                                style: TextButton.styleFrom(
                                  foregroundColor: const Color(0xCCFFFFFF),
                                  minimumSize: const Size.fromHeight(48),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: const BorderSide(
                                      color: Color(0x33FFFFFF),
                                    ),
                                  ),
                                  textStyle: const TextStyle(fontSize: 15),
                                ),
                                child: Text(
                                  _result == RecapSaveResult.saved
                                      ? '离开'
                                      : '不保存，离开',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
