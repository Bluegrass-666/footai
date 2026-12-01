// macOS 两格回填暴露的首屏与焦点顺序问题（CP6d 之后）。
//
// 来源：docs/acceptance/CP6-web-macos-chrome-20261129.md、-safari-20261129.md
// 场景对应 openspec/changes/fix-room-first-screen-and-focus/ 的 1.1–1.3。
import 'package:companion_client/accessibility/semantic_order.dart';
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '主队',
  away: '客队',
  status: 'live',
  kickoffAt: '',
);

const _snapshot = SnapshotInfo(
  state: 'confirming',
  version: 3,
  completeness: 'confirming',
);

class _Platform implements CapabilityPlatform {
  @override
  Future<CapabilityState> probeMicrophone() async =>
      CapabilityState.needsUserAction;
  @override
  Future<CapabilityState> probeAudioPlayback() async =>
      CapabilityState.needsUserAction;
  @override
  Future<CapabilityState> probeStage() async => CapabilityState.available;
}

SnapshotStore _store() => SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient((_) async => http.Response('{}', 200)),
      pollInterval: const Duration(hours: 1),
      initial: _snapshot,
    );

Future<void> _pump(
  WidgetTester tester, {
  String voiceCapability = 'local',
  Size size = const Size(1280, 745),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: SessionInfo(
        id: 's1',
        state: 'active',
        mode: 'quiet',
        controlVersion: 1,
        voiceCapability: voiceCapability,
      ),
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
    ),
  ));
  await tester.pump();
}

/// 当前焦点所在的分区序（最近一个 FocusTraversalOrder）。
double? _focusOrder() {
  final focus = FocusManager.instance.primaryFocus;
  final ctx = focus?.context;
  if (ctx == null) return null;
  double? found;
  ctx.visitAncestorElements((element) {
    final w = element.widget;
    if (w is FocusTraversalOrder && w.order is NumericFocusOrder) {
      found = (w.order as NumericFocusOrder).order;
      return false;
    }
    return true;
  });
  return found;
}

/// 当前焦点控件在屏幕上的位置；没有几何信息时为 null。
Rect? _focusRect() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final box = ctx?.findRenderObject();
  if (box is RenderBox && box.hasSize) {
    return box.localToGlobal(Offset.zero) & box.size;
  }
  return null;
}

void main() {
  // 两个视口高度都来自 Mac 上真实执行的两格：Chrome 745、Safari 898。
  for (final height in [745.0, 898.0]) {
    group('首屏 ${height.toInt()}', () {
      testWidgets('进入本场不滚动就能看到三档与结束', (tester) async {
        final size = Size(1280, height);
        await _pump(tester, size: size);

        // 事实先出现：首屏第一块仍是比赛与状态，不是控制。
        final facts = tester.getRect(find.text('主队'));
        expect(facts.top, greaterThanOrEqualTo(0));
        expect(facts.bottom, lessThanOrEqualTo(height),
            reason: '事实必须在首屏内');

        for (final label in ['严格保护', '平衡陪看', '快速资讯']) {
          final rect = tester.getRect(find.text(label));
          expect(rect.top, greaterThanOrEqualTo(0), reason: '$label 不能在视口上方');
          expect(rect.bottom, lessThanOrEqualTo(height),
              reason: '$label 必须在首屏内，不靠滚动（$label 底部 ${rect.bottom}）');
        }

        final end = tester.getRect(find.widgetWithText(FilledButton, '结束本场'));
        expect(end.bottom, lessThanOrEqualTo(height), reason: '结束必须在可视区');

        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('档位排在事实之后、呈现方式之前', (tester) async {
        await _pump(tester, size: Size(1280, height));

        final spoiler = tester.getRect(find.text('严格保护'));
        final presentation =
            tester.getRect(find.widgetWithText(ChoiceChip, '文字优先').first);
        expect(spoiler.top, lessThan(presentation.top),
            reason: '本场控制必须排在呈现方式之前');

        await tester.pumpWidget(const SizedBox());
      });
    });
  }

  // SC1（59 号 §5）：首次进入、不开任何许可时，五项在同一页可用。
  // 事实/保护/静音/结束必须在首屏内；文字提问在会话区，同一页可用即可（首屏不要求滚动到它）。
  group('SC1 首次进入（59 号）', () {
    for (final height in [745.0, 898.0]) {
      testWidgets(
          'SC1 五项同屏：事实、保护、静音、结束在首屏，文字入口同页可用（${height.toInt()}）',
          (tester) async {
        await _pump(tester, size: Size(1280, height));

        // 1 事实：比赛与状态以文字呈现，且在首屏。
        expect(find.text('主队'), findsOneWidget, reason: '事实必须在页面上');
        expect(tester.getRect(find.text('主队')).bottom,
            lessThanOrEqualTo(height),
            reason: '事实必须在首屏内');

        // 2 保护：三档可见且在首屏。
        for (final label in ['严格保护', '平衡陪看', '快速资讯']) {
          final rect = tester.getRect(find.text(label));
          expect(rect.bottom, lessThanOrEqualTo(height),
              reason: '$label 必须在首屏内（底部 ${rect.bottom}）');
        }

        // 3 静音：不开声音时也要看得见声音开关。
        expect(find.text('开启声音'), findsOneWidget, reason: '静音入口必须在页面上');
        expect(tester.getRect(find.text('开启声音')).bottom,
            lessThanOrEqualTo(height),
            reason: '静音入口必须在首屏内');

        // 4 结束：不滚动就能执行结束。
        final end = tester.getRect(find.widgetWithText(FilledButton, '结束本场'));
        expect(end.bottom, lessThanOrEqualTo(height), reason: '结束必须在首屏内');

        // 5 文字：文字提问入口同一页可用，不依赖任何许可。
        expect(find.text('想问什么'), findsOneWidget, reason: '文字入口必须在同一页');
        final field = tester.widget<TextField>(find.byType(TextField).first);
        expect(field.enabled, isTrue, reason: '文字入口默认可用');

        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('焦点顺序', () {
    testWidgets('Tab 先到档位，再到呈现方式，且不回头', (tester) async {
      await _pump(tester);

      final visited = <double>[];
      for (var i = 0; i < 18; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final order = _focusOrder();
        if (order != null) visited.add(order);
      }

      final controlsAt =
          visited.indexWhere((o) => o == RoomSection.controls.baseOrder);
      expect(controlsAt, isNot(-1), reason: 'Tab 必须落到本场控制（$visited）');
      final presentationAt = visited.indexWhere(
          (o) => o > RoomSection.controls.baseOrder &&
              o < RoomSection.controls.baseOrder + 0.25,
          controlsAt);
      expect(presentationAt, isNot(-1), reason: '档位之后要到呈现方式（$visited）');
      // 只看走到底之前的序列：最后回到开头是浏览器正常的 Tab 循环。
      final firstInputAt = visited.indexWhere(
          (o) => o >= RoomSection.input.baseOrder,
          presentationAt);
      final untilEnd =
          firstInputAt == -1 ? visited.sublist(presentationAt + 1) : visited.sublist(presentationAt + 1, firstInputAt);
      expect(untilEnd,
          everyElement(greaterThanOrEqualTo(RoomSection.controls.baseOrder + 0.1)),
          reason: '到了呈现方式之后不能回头跳到档位或更前（$visited）');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Enter 生效后 Tab 继续前进到下一个控件', (tester) async {
      await _pump(tester);

      // Tab 到档位所在的第一个控件
      Rect? before;
      for (var i = 0; i < 16; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (_focusOrder() == RoomSection.controls.baseOrder) {
          before = _focusRect();
          break;
        }
      }
      expect(before, isNotNull, reason: '必须能 Tab 到档位');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final after = _focusRect();
      expect(after, isNotNull, reason: 'Enter 之后 Tab 不能丢焦点');
      expect(after, isNot(before), reason: 'Enter 之后 Tab 必须换一个控件');
      expect(after!.left, greaterThan(before!.left),
          reason: '档位横排：Enter 之后 Tab 应向右前进（'
              '${before.left} → ${after.left}）');

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('声音能力关闭时', () {
    testWidgets('不出现开启声音入口，按仅文字呈现', (tester) async {
      await _pump(tester, voiceCapability: 'off');

      expect(find.text('开启声音'), findsNothing,
          reason: '能力关闭时不该有声音入口（voice-capability 规格）');
      expect(find.textContaining('本版本没有声音输出'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
