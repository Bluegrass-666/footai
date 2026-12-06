// 建议弹窗（MVP 前端演示）：输入后提交显示感谢，空输入不进入感谢页。
import 'package:companion_client/feedback/suggestion_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('输入建议后提交显示感谢', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SuggestionDialog())),
    );
    expect(find.text('你想为我们的服务提供什么宝贵建议'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '希望增加赛后数据导出');
    await tester.tap(find.widgetWithText(FilledButton, '提交建议'));
    await tester.pumpAndSettle();

    expect(find.text('感谢您宝贵的建议。'), findsOneWidget);
  });

  testWidgets('空输入不进入感谢页', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SuggestionDialog())),
    );
    await tester.tap(find.widgetWithText(FilledButton, '提交建议'));
    await tester.pumpAndSettle();

    expect(find.text('感谢您宝贵的建议。'), findsNothing);
  });
}
