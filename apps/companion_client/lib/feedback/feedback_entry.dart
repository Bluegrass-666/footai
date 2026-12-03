// 反馈与举报入口：两步提交，只选类别，不收集自由文本。
//
// 约束（openspec: user-feedback）：
//   · 游客可用，不要求身份升级；
//   · 不保存用户内容；结果给事件编号与人工可用性；
//   · 失败明确说明，不假装受理。
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

class FeedbackEntry extends StatelessWidget {
  const FeedbackEntry({
    super.key,
    required this.sessionId,
    required this.baseUrl,
  });

  final String sessionId;
  final String baseUrl;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        title: const Text('反馈与举报'),
        subtitle: const Text('选择类别即可提交；不保存你写的文字。'),
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) =>
              _FeedbackDialog(sessionId: sessionId, baseUrl: baseUrl),
        ),
      ),
    );
  }
}

class _Category {
  const _Category(this.key, this.label, this.kind);

  final String key;
  final String label;
  final String kind;
}

const _categories = [
  _Category('fact_error', '事实错误（比分或事件不对）', 'feedback'),
  _Category('expression', '表达不当（举报这一句）', 'report'),
  _Category('experience', '体验问题', 'feedback'),
  _Category('other', '其他', 'feedback'),
];

class _FeedbackResult {
  const _FeedbackResult({
    required this.eventId,
    required this.humanSupport,
    required this.message,
  });

  final String eventId;
  final String humanSupport;
  final String message;
}

class _FeedbackDialog extends StatefulWidget {
  const _FeedbackDialog({required this.sessionId, required this.baseUrl});

  final String sessionId;
  final String baseUrl;

  @override
  State<_FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<_FeedbackDialog> {
  String? _selected;
  bool _sending = false;
  String? _error;
  _FeedbackResult? _result;

  String _key() =>
      'fb-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(10000)}';

  Future<void> _submit() async {
    final category = _categories.firstWhere((c) => c.key == _selected);
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('${widget.baseUrl}/v1/feedback'),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': widget.sessionId,
              'Idempotency-Key': _key(),
            },
            body: jsonEncode({'kind': category.kind, 'category': category.key}),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 201) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        if (!mounted) return;
        setState(() {
          _sending = false;
          _result = _FeedbackResult(
            eventId: (body['event_id'] as String?) ?? '',
            humanSupport: (body['human_support'] as String?) ?? 'unavailable',
            message: (body['message'] as String?) ?? '已记录这次反馈。',
          );
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '暂时无法提交，请稍后再试。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '暂时无法提交，请稍后再试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_result != null) {
      return AlertDialog(
        title: const Text('已收到'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_result!.message),
            const SizedBox(height: 8),
            Text('事件编号：${_result!.eventId}',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(
              _result!.humanSupport == 'available'
                  ? '需要时可以转人工复核。'
                  : '目前不能提供人工即时响应；你可以结束本场、改用文字或关闭表达。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Text('反馈与举报'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('选择一类即可提交。不会保存你写的文字。'),
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: _selected,
            onChanged: (v) {
              if (!_sending) setState(() => _selected = v);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final c in _categories)
                  RadioListTile<String>(
                    value: c.key,
                    title: Text(c.label),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                  ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _selected == null || _sending ? null : _submit,
          child: Text(_sending ? '正在提交…' : '提交'),
        ),
      ],
    );
  }
}
