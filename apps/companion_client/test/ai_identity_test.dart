import 'package:companion_client/identity/ai_identity_notice.dart';
import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '主队',
  away: '客队',
  status: 'live',
  kickoffAt: '',
);

void main() {
  testWidgets('完整说明包含身份、事实边界与不确定表达', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: AiIdentityNotice()),
    ));
    expect(find.text(AiIdentityNotice.title), findsOneWidget);
    expect(find.text(AiIdentityNotice.detail), findsOneWidget);
    expect(find.textContaining('不是真人'), findsOneWidget);
    expect(find.textContaining('不编造'), findsOneWidget);
  });

  testWidgets('紧凑说明可用于列表与房间', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: AiIdentityNotice(compact: true)),
    ));
    expect(find.text(AiIdentityNotice.compactText), findsOneWidget);
  });

  testWidgets('进入前确认页显示完整说明', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MatchEntryPage(match: _match),
    ));
    await tester.pump();
    expect(find.text(AiIdentityNotice.title), findsOneWidget);
    expect(find.text(AiIdentityNotice.detail), findsOneWidget);
  });
}
