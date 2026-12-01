// 计时探针：把标记推进页面的 window.__ttsMarks，供门禁脚本读取。
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:convert';
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:js' as js;

void pushMark(String name, Map<String, Object?> extra) {
  final perf = js.context['performance'];
  final now = perf != null
      ? perf.callMethod('now') as num
      : DateTime.now().millisecondsSinceEpoch;
  final entry = <String, Object?>{'name': name, 't': now}..addAll(extra);
  final code = 'window.__ttsMarks = window.__ttsMarks || []; '
      'window.__ttsMarks.push(${jsonEncode(entry)});';
  js.context.callMethod('eval', [code]);
}
