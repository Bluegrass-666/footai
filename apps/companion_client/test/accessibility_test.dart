// CP6d：语义结构、顺序与标签的确定性判定（任务 1.1–1.4）。
import 'package:companion_client/accessibility/semantic_order.dart';
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _match = MatchInfo(
  id: 'demo-001',
  home: '测试主队',
  away: '测试客队',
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

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: _session,
      snapshotStore: _store(),
      capabilityPlatform: _Platform(),
    ),
  ));
  await tester.pump();
}

/// 树里所有焦点遍历序，按 widget 顺序收集。
List<double> _orders(WidgetTester tester) => tester
    .widgetList<FocusTraversalOrder>(find.byType(FocusTraversalOrder))
    .map((w) => (w.order as NumericFocusOrder).order)
    .toList();

void main() {
  group('分区顺序表', () {
    test('六段基准序与 53 §8.2 一致：事实 → 控制 → 状态 → 对话 → 舞台 → 输入', () {
      final bases = RoomSection.values.map((s) => s.baseOrder).toList();
      expect(bases, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
      expect(RoomSection.matchFacts.baseOrder < RoomSection.controls.baseOrder,
          isTrue);
      expect(RoomSection.conversation.baseOrder < RoomSection.stage.baseOrder,
          isTrue, reason: '舞台排在对话之后');
      expect(RoomSection.stage.baseOrder < RoomSection.input.baseOrder, isTrue);
    });

    test('每个分区都有可读名称', () {
      for (final s in RoomSection.values) {
        expect(s.label.trim(), isNotEmpty);
      }
    });
  });

  group('房间页接线', () {
    testWidgets('六个分区都在页面上，且舞台序在对话之后', (tester) async {
      await _pump(tester);
      final orders = _orders(tester);
      expect(orders, isNotEmpty);

      bool hasSection(RoomSection s) =>
          orders.any((o) => o >= s.baseOrder && o < s.baseOrder + 1);
      for (final s in RoomSection.values) {
        expect(hasSection(s), isTrue, reason: '缺少分区 ${s.label}');
      }
      double inBand(RoomSection s) =>
          orders.firstWhere((o) => o >= s.baseOrder && o < s.baseOrder + 1);
      expect(inBand(RoomSection.stage),
          greaterThan(inBand(RoomSection.conversation)),
          reason: '舞台不抢在对话前');
      expect(inBand(RoomSection.controls),
          lessThan(inBand(RoomSection.status)),
          reason: '控制排在状态说明之前');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('防剧透档位读出名称与选中态', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      expect(find.bySemanticsLabel('防剧透档位 严格保护'), findsOneWidget);
      expect(find.bySemanticsLabel('防剧透档位 平衡陪看'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });

    testWidgets('呈现方式读出名称与当前选中', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      expect(find.bySemanticsLabel('呈现方式 文字优先'), findsOneWidget);
      expect(find.bySemanticsLabel('呈现方式 安静陪看'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });

    testWidgets('声音入口读出当前状态，不只念按钮名', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      final node = tester.getSemantics(find.bySemanticsLabel('开启声音'));
      expect(node.value, '本场声音已关闭');
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });

    testWidgets('装饰的圆形图标不进语义树', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      // 视觉上还在，读屏里不该出现
      expect(find.text('球友'), findsOneWidget);
      expect(find.bySemanticsLabel('球友'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });
}
