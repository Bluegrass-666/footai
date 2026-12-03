import 'dart:convert';

import 'package:companion_client/feedback/feedback_entry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('选择类别提交后显示事件编号与人工不可用说明', (tester) async {
    late Map<String, dynamic> sent;
    final client = MockClient((request) async {
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'accepted': true,
          'event_id': 'evt-1',
          'human_support': 'unavailable',
          'exits': ['end_session', 'switch_to_text', 'close_expression'],
          'message': '已记录这次反馈。目前不能提供人工即时响应。',
        }),
        201,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FeedbackEntry(sessionId: 's1', baseUrl: 'http://x'),
          ),
        ),
      );
      await tester.tap(find.text('反馈与举报'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('事实错误（比分或事件不对）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('提交'));
      await tester.pumpAndSettle();

      expect(find.text('已收到'), findsOneWidget);
      expect(find.textContaining('evt-1'), findsOneWidget);
      expect(find.textContaining('不能提供人工即时响应'), findsWidgets);
      expect(sent['kind'], 'feedback');
      expect(sent['category'], 'fact_error');
      expect(sent.containsKey('text'), isFalse);
    }, () => client);
  });

  testWidgets('提交失败显示可重试说明，不假装受理', (tester) async {
    final client = MockClient((_) async => http.Response('{}', 503));
    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FeedbackEntry(sessionId: 's1', baseUrl: 'http://x'),
          ),
        ),
      );
      await tester.tap(find.text('反馈与举报'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('表达不当（举报这一句）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('提交'));
      await tester.pumpAndSettle();

      expect(find.text('暂时无法提交，请稍后再试。'), findsOneWidget);
      expect(find.text('已收到'), findsNothing);
    }, () => client);
  });
}
