// 赛后收束对话框：展示正文，允许明示保存或直接离开。
//
// 约束：
//   · 不自动保存；
//   · 游客保存失败时明确说明，不假装成功；
//   · 关闭即离开，不追问原因。
import 'package:material_ui/material_ui.dart';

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
    return AlertDialog(
      title: const Text('本场收束'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.text),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
      actions: [
        if (_canSave)
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '正在保存…' : '保存这一句'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_result == RecapSaveResult.saved ? '离开' : '不保存，离开'),
        ),
      ],
    );
  }
}
