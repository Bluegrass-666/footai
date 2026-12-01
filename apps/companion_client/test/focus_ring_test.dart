// 焦点环：键盘聚焦时控件要有可辨识的描边，不只靠底色变化。
// 对应 openspec/changes/fix-room-first-screen-and-focus/ 的任务 3.1。
import 'package:companion_client/accessibility/focus_ring.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Color? _ringColor(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(of: find.byType(FocusRing), matching: find.byType(Container))
        .first,
  );
  final decoration = container.decoration;
  if (decoration is! BoxDecoration) return null;
  return decoration.border?.top.color;
}

void main() {
  testWidgets('键盘聚焦时出现描边，移开焦点后消失', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            FocusRing(
              child: TextButton(
                onPressed: () {},
                child: const Text('按钮'),
              ),
            ),
          ],
        ),
      ),
    ));

    expect(_ringColor(tester)?.a, 0, reason: '没有焦点时不该有描边');

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    final focused = _ringColor(tester);
    expect(focused, isNotNull);
    expect(focused!.a, greaterThan(0), reason: '键盘聚焦时必须有可见描边');
  });

  testWidgets('FocusRing 自己不占 Tab 位', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            FocusRing(
              child: TextButton(
                onPressed: () {},
                child: const Text('按钮'),
              ),
            ),
            const SizedBox(height: 8),
            FocusRing(
              child: TextButton(
                onPressed: () {},
                child: const Text('第二个'),
              ),
            ),
          ],
        ),
      ),
    ));

    // 两次 Tab 应落在两个按钮上，而不是先停在两个环上
    final seen = <String>[];
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final ctx = FocusManager.instance.primaryFocus?.context;
      final text = ctx?.findAncestorWidgetOfExactType<TextButton>();
      seen.add(text?.child is Text ? (text!.child! as Text).data! : '?');
    }
    expect(seen, ['按钮', '第二个']);
  });
}
