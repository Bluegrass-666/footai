// CP6d：键盘、焦点与字号（任务 3.1–3.4、4.1–4.3）。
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

const _session = SessionInfo(
  id: 's1',
  state: 'active',
  mode: 'quiet',
  controlVersion: 1,
  voiceCapability: 'local',
);

const _snapshot = SnapshotInfo(
  state: 'confirmed',
  version: 3,
  completeness: 'confirmed',
  scoreHome: 1,
  scoreAway: 0,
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

Future<void> _pump(WidgetTester tester, {double textScale = 1.0}) async {
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: RoomPage(
        match: _match,
        session: _session,
        snapshotStore: _store(),
        capabilityPlatform: _Platform(),
      ),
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

void main() {
  group('键盘', () {
    testWidgets('Tab 按语义顺序走：控制 → 对话 → 操作，且焦点环进入键盘模式', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pump(tester);

      // 房间页常驻 AI 身份说明，不能因滚动或舞台出现而消失。
      expect(find.textContaining('AI 数字球友'), findsOneWidget);

      final visited = <double>[];
      // 比赛事实区新增了"查看本场发生了什么"入口，焦点站比原先多一个；
      // 到达操作区即停，避免继续 Tab 绕回开头破坏单调断言。
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final order = _focusOrder();
        if (order != null) {
          visited.add(order);
          if (order >= RoomSection.input.baseOrder) break;
        }
      }

      expect(visited, isNotEmpty, reason: 'Tab 必须能落到控件上');
      // 非递减：Tab 顺序与语义顺序一致
      for (var i = 1; i < visited.length; i++) {
        expect(visited[i], greaterThanOrEqualTo(visited[i - 1]),
            reason: 'Tab 顺序不能回头跳（$visited）');
      }
      expect(
          visited.any((o) => o >= RoomSection.input.baseOrder), isTrue,
          reason: '必须能 Tab 到操作区（结束本场所在）');
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional,
          reason: '键盘操作时焦点要可见');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('舞台更新不抢走焦点', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = _store();
      await tester.pumpWidget(MaterialApp(
        home: RoomPage(
          match: _match,
          session: _session,
          snapshotStore: store,
          capabilityPlatform: _Platform(),
        ),
      ));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final before = FocusManager.instance.primaryFocus;

      store.applySnapshot(const SnapshotInfo(
        state: 'confirmed',
        version: 4,
        completeness: 'confirmed',
        scoreHome: 2,
        scoreAway: 0,
      ));
      await tester.pump();

      expect(FocusManager.instance.primaryFocus, same(before),
          reason: '舞台出现或更新不该改变焦点');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Enter 能触发当前焦点控件', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pump(tester);

      // Tab 到操作区里的结束按钮
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final order = _focusOrder();
        if (order != null && order >= RoomSection.input.baseOrder) break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      // 结束入口被 Enter 触发后会先展示赛后收束；出现对话框即证明控件生效。
      await tester.pumpAndSettle();
      expect(find.text('本场收束'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('字号', () {
    testWidgets('200% 字号、360×640 下关键控制都可到达', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pump(tester, textScale: 2.0);

      // 结束本场在固定底栏：放大后仍要在视口内，不被裁掉
      final end = tester.getRect(find.widgetWithText(FilledButton, '结束本场'));
      expect(end.bottom, lessThanOrEqualTo(640));
      // 文字被裁会以 RenderFlex overflow 报错让整个测试失败，
      // 这里再断言按钮高度容得下放大后的文字。
      final label = tester.getSize(find.text('结束本场'));
      expect(end.height, greaterThanOrEqualTo(label.height),
          reason: '按钮必须容得下放大后的文字');

      // 其余关键控制在滚动区内可达，且不被截断
      for (final label in ['只提醒我已经看到的', '呈现方式', '开启声音']) {
        await tester.scrollUntilVisible(find.text(label), 200,
            scrollable: find.byType(Scrollable).first);
        expect(find.text(label), findsOneWidget, reason: '$label 必须能滚到');
      }

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('没有持续动画在跑（减少动效的默认形态）', (tester) async {
      await _pump(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.transientCallbackCount, 0,
          reason: '本场默认不跑持续动画；动效不得成为唯一状态表达');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('降级用文字表达，不只靠颜色', (tester) async {
      final store = _store();
      await tester.pumpWidget(MaterialApp(
        home: RoomPage(
          match: _match,
          session: _session,
          snapshotStore: store,
          capabilityPlatform: _Platform(),
        ),
      ));
      await tester.pump();

      for (var i = 0; i < 3; i++) {
        store.applyFailure();
        await tester.pump();
      }
      expect(find.textContaining('网络不稳'), findsOneWidget,
          reason: '降级必须有文字说明');

      await tester.pumpWidget(const SizedBox());
    });
  });
}
