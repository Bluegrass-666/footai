// CP6a：房间三块组件在窄屏、大字号下的可见性（任务 2.1–2.3、4.2 w5）。
import 'package:companion_client/match_room/control_surface.dart';
import 'package:companion_client/match_room/fact_header.dart';
import 'package:companion_client/match_room/presentation_picker.dart';
import 'package:companion_client/match_room/room_shell.dart';
import 'package:companion_client/presentation/presentation_mode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> pumpWidget(WidgetTester tester, Widget child,
    {double textScale = 1.0}) async {
  await tester.binding.setSurfaceSize(const Size(360, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(body: RoomShell(child: child)),
    ),
  ));
}

void main() {
  testWidgets('比分未知时不显示 0:0，而是"暂不可确认"', (tester) async {
    await pumpWidget(
      tester,
      const FactHeader(homeTeam: '主队', awayTeam: '客队', factStatus: 'waiting'),
    );
    expect(find.text('暂不可确认'), findsOneWidget);
    expect(find.text('0 : 0'), findsNothing);
    expect(find.text('比分确认中'), findsOneWidget);
  });

  testWidgets('比分已知时显示比分、状态与更新时间', (tester) async {
    await pumpWidget(
      tester,
      FactHeader(
        homeTeam: '主队',
        awayTeam: '客队',
        scoreHome: 1,
        scoreAway: 0,
        factStatus: 'confirmed',
        updatedAt: DateTime(2026, 11, 28, 21, 5),
      ),
    );
    expect(find.text('1 : 0'), findsOneWidget);
    expect(find.textContaining('已确认'), findsOneWidget);
    expect(find.textContaining('21:05'), findsOneWidget);
    // 双方名字分开显示，不与页面标题拼成第二个 "X vs Y"。
    expect(find.text('主队'), findsOneWidget);
    expect(find.text('客队'), findsOneWidget);
  });

  testWidgets('确认中即使同传 0/0 也不显示比分', (tester) async {
    // facts 的投影在任何状态下都给非空比分，所以 0/0 也会出现；
    // 完整性是 waiting 时必须把这些数字藏起来。
    await pumpWidget(
      tester,
      const FactHeader(
        homeTeam: '主队',
        awayTeam: '客队',
        scoreHome: 0,
        scoreAway: 0,
        completeness: 'waiting',
        factStatus: 'waiting',
      ),
    );
    expect(find.text('0 : 0'), findsNothing);
    expect(find.text('暂不可确认'), findsOneWidget);
    expect(find.text('比分确认中'), findsOneWidget);
  });

  testWidgets('已撤回按完整性显示，不写成已确认', (tester) async {
    await pumpWidget(
      tester,
      const FactHeader(
        homeTeam: '主队',
        awayTeam: '客队',
        scoreHome: 1,
        scoreAway: 0,
        completeness: 'retracted',
        factStatus: 'confirmed',
      ),
    );
    expect(find.text('1 : 0'), findsOneWidget);
    expect(find.text('此前事件已撤回'), findsOneWidget);
    expect(find.textContaining('已确认'), findsNothing);
  });

  testWidgets('控制面三件在 360×640、200% 字号下仍可见', (tester) async {
    await pumpWidget(
      tester,
      ControlSurface(
        spoilerMode: 'strict',
        muted: true,
        onSpoilerChanged: (_) {},
        onMutedChanged: (_) {},
        onEnd: () {},
      ),
      textScale: 2.0,
    );
    expect(find.text('严格保护'), findsOneWidget);
    expect(find.text('平衡陪看'), findsOneWidget);
    expect(find.text('快速资讯'), findsOneWidget);
    // CP6c：声音是显式入口 + 一句状态说明，不再是"静音"开关。
    expect(find.text('声音'), findsOneWidget);
    expect(find.text('开启声音'), findsOneWidget);
    expect(find.textContaining('本场声音已关闭'), findsOneWidget);
    expect(find.text('结束本场'), findsOneWidget);
    expect(tester.getRect(find.text('结束本场')).top, lessThan(640));
  });

  testWidgets('已结束或共享显示时控制仍可见但禁用', (tester) async {
    await pumpWidget(
      tester,
      ControlSurface(
        spoilerMode: 'balanced',
        muted: false,
        disabled: true,
        onSpoilerChanged: (_) {},
        onMutedChanged: (_) {},
        onEnd: () {},
      ),
    );
    final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
    expect(chips.every((c) => c.onSelected == null), isTrue);
    // 这里 muted 为 false，按钮显示"关闭声音"；禁用时仍可见但不可点。
    final sound = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '关闭声音'));
    expect(sound.onPressed, isNull, reason: '禁用时入口仍可见但不可点');
  });

  testWidgets('模式选择器四种模式都在，stage 有说明', (tester) async {
    await pumpWidget(
      tester,
      PresentationPicker(
        mode: PresentationMode.stage,
        onChanged: (_) {},
      ),
      textScale: 2.0,
    );
    for (final mode in PresentationMode.values) {
      expect(find.text(mode.label), findsOneWidget);
    }
    expect(find.textContaining('完整舞台尚未开放'), findsOneWidget);
    // 不并列出现可见性三档与低动态开关。
    expect(find.text('低动态'), findsNothing);
    expect(find.text('隐藏'), findsNothing);
  });
}
