// 我的主队：进入页送花选择、提交口径与读屏状态。
import 'package:companion_client/main.dart';
import 'package:companion_client/presentation/football_art.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'm1',
  home: '法国',
  away: '英格兰',
  status: 'live',
  kickoffAt: '2026-12-04T17:46:00Z',
);

void main() {
  group('提交口径', () {
    test('未选主队时不提交该字段', () {
      final body = entryControlsBody(
        entryMode: 'compact',
        voiceCapability: 'local',
        expectedVersion: 3,
      );
      expect(body.containsKey('supported_side'), isFalse);
      expect(body['proactive_kinds'],
          containsAll(['goal', 'substitution', 'card', 'stage']));
      expect(body['spoiler_mode'], 'fast');
    });

    test('选了主队时提交 home/away', () {
      final body = entryControlsBody(
        entryMode: 'quiet',
        supportedSide: 'away',
        voiceCapability: 'local',
        expectedVersion: 4,
      );
      expect(body['supported_side'], 'away');
      expect(body['quiet'], isTrue);
      expect(body['proactive_kinds'], isNot(contains('substitution')));
    });
  });

  testWidgets('点玫瑰标定主队，再点取消', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const MaterialApp(home: MatchEntryPage(match: _match)));
    await tester.pump();

    // 界面上不再有「送花 / 我的主队」文字，状态由玫瑰实心/描边与读屏表达。
    expect(find.text('送花'), findsNothing);
    expect(find.text('我的主队'), findsNothing);
    expect(find.bySemanticsLabel('把「法国」设为主队'), findsOneWidget);

    await tester.tap(find.byType(RoseGlyph).first);
    await tester.pump();
    expect(tester.widget<RoseGlyph>(find.byType(RoseGlyph).first).selected,
        isTrue);
    expect(find.bySemanticsLabel('取消「法国」作为我的主队'), findsOneWidget);

    await tester.tap(find.byType(RoseGlyph).first);
    await tester.pump();
    expect(tester.widget<RoseGlyph>(find.byType(RoseGlyph).first).selected,
        isFalse);

    handle.dispose();
  });

  testWidgets('选了客队也能标定', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MatchEntryPage(match: _match)));
    await tester.pump();

    await tester.tap(find.byType(RoseGlyph).last);
    await tester.pump();
    expect(tester.widget<RoseGlyph>(find.byType(RoseGlyph).last).selected,
        isTrue);
    expect(find.bySemanticsLabel('取消「英格兰」作为我的主队'), findsOneWidget);
  });
}
