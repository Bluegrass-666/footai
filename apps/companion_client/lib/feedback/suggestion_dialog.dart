// 建议入口（MVP 前端演示）。
//
// 约束：
//   · 只在前端演示：不提交到服务端，不保存任何文字，关闭即丢弃；
//   · 提交后只给一句感谢，不承诺处理时限；
//   · 不做两步分类，不做人工响应入口。
import 'package:material_ui/material_ui.dart';

import '../presentation/football_art.dart';

Future<void> showSuggestionDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const SuggestionDialog(),
  );
}

class SuggestionDialog extends StatefulWidget {
  const SuggestionDialog({super.key});

  @override
  State<SuggestionDialog> createState() => _SuggestionDialogState();
}

class _SuggestionDialogState extends State<SuggestionDialog> {
  final TextEditingController _text = TextEditingController();
  bool _submitted = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.trim().isEmpty) return;
    setState(() => _submitted = true);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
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
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _submitted ? _thanks(context) : _form(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _form() {
    return [
      _BallBadge(),
      const SizedBox(height: 12),
      const Text(
        '你想为我们的服务提供什么宝贵建议',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          height: 1.45,
        ),
      ),
      const SizedBox(height: 18),
      // 一行下划线输入：只这一句，不长篇大论。
      Container(
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0x66FFFFFF)),
          ),
        ),
        child: TextField(
          controller: _text,
          autofocus: true,
          maxLines: 1,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          cursorColor: const Color(0xFF7BC47F),
          style: const TextStyle(color: Colors.white, fontSize: 15),
          decoration: const InputDecoration(
            border: InputBorder.none,
            hintText: '写下你的建议…',
            hintStyle: TextStyle(color: Color(0x66FFFFFF), fontSize: 15),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(vertical: 12),
            suffixIcon: Icon(
              Icons.sports_soccer,
              size: 18,
              color: Color(0x66FFFFFF),
            ),
          ),
        ),
      ),
      const SizedBox(height: 18),
      Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xCCFFFFFF),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('取消'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: _submit,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0B1F14),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('提交建议'),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _thanks(BuildContext context) {
    return [
      _BallBadge(),
      const SizedBox(height: 14),
      const Text(
        '感谢您宝贵的建议。',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 6),
      const Text(
        '本次演示不会保存你输入的文字。',
        textAlign: TextAlign.center,
        style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 12),
      ),
      const SizedBox(height: 18),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF0B1F14),
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        child: const Text('关闭'),
      ),
    ];
  }
}

/// 顶部圆形足球徽标：与其它弹窗保持同一套足球元素。
class _BallBadge extends StatelessWidget {
  const _BallBadge();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 56,
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF0E2A1B),
          border: Border.all(color: const Color(0xFF3F7A57), width: 1.4),
        ),
        child: const Icon(
          Icons.sports_soccer,
          size: 28,
          color: Colors.white,
        ),
      ),
    );
  }
}
