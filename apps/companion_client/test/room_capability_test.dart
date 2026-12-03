// CP6c：分步入口与降级的界面判定（w11–w15 的界面部分）。
//
// 注入假能力平台与假同步器：不联网、不等计时器、不发权限请求。
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/main.dart';
import 'package:companion_client/match_room/presentation_picker.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:companion_client/stage/stage_models.dart';
import 'package:companion_client/stage/stage_placeholder.dart';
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

class _FakePlatform implements CapabilityPlatform {
  _FakePlatform({
    this.mic = CapabilityState.needsUserAction,
    this.audio = CapabilityState.available,
  });

  final CapabilityState mic;
  final CapabilityState audio;
  CapabilityState stage = CapabilityState.available;
  int micCalls = 0;
  int audioCalls = 0;
  int stageCalls = 0;

  @override
  Future<CapabilityState> probeMicrophone() async {
    micCalls += 1;
    return mic;
  }

  @override
  Future<CapabilityState> probeAudioPlayback() async {
    audioCalls += 1;
    return audio;
  }

  @override
  Future<CapabilityState> probeStage() async {
    stageCalls += 1;
    return stage;
  }
}

SnapshotStore _store() => SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient((_) async => http.Response('{}', 200)),
      pollInterval: const Duration(hours: 1),
      initial: _snapshot,
    );

Future<void> _pumpRoom(
  WidgetTester tester, {
  required SnapshotStore store,
  required _FakePlatform platform,
  SessionInfo session = _session,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: RoomPage(
      match: _match,
      session: session,
      snapshotStore: store,
      capabilityPlatform: platform,
    ),
  ));
  await tester.pump();
}

/// 连续失败三次：触发 D2（design D5、任务 3.2）。
Future<void> _failThrice(WidgetTester tester, SnapshotStore store) async {
  for (var i = 0; i < 3; i++) {
    store.applyFailure();
    await tester.pump();
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('w12 未点"开启声音"时不出声也不探测', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(tester, store: store, platform: platform);

    expect(find.text('本场声音已关闭；文字与状态照常。'), findsOneWidget);
    expect(platform.audioCalls, 0, reason: '进房不预创建音频上下文');
    expect(platform.micCalls, 0, reason: '进房不请求麦克风许可');

    await tester.ensureVisible(find.text('开启声音'));
    await tester.tap(find.text('开启声音'));
    await tester.pump();
    await tester.pump();

    expect(platform.audioCalls, 1, reason: '点了才探测播放能力');

    await _unmount(tester);
  });

  testWidgets('w15 声音能力不支持时说明原因且入口不可点', (tester) async {
    final store = _store();
    final platform = _FakePlatform(audio: CapabilityState.notSupported);
    await _pumpRoom(tester, store: store, platform: platform);

    await tester.ensureVisible(find.text('开启声音'));
    await tester.tap(find.text('开启声音'));
    await tester.pump();
    await tester.pump();

    expect(find.text('当前环境不支持播放声音，文字仍完整。'), findsOneWidget);
    final button =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '开启声音'));
    expect(button.onPressed, isNull, reason: '明确不支持就不再让用户反复点');

    await _unmount(tester);
  });

  testWidgets('w13 麦克风不支持时点一次就说明，不再反复请求', (tester) async {
    final store = _store();
    final platform = _FakePlatform(mic: CapabilityState.notSupported);
    await _pumpRoom(tester, store: store, platform: platform);

    expect(platform.micCalls, 0, reason: '进房不探测麦克风');
    expect(find.text('点"开始说话"时才会请求麦克风许可。'), findsOneWidget);

    await tester.ensureVisible(find.text('开始说话'));
    await tester.tap(find.text('开始说话'));
    await tester.pump();
    await tester.pump();

    expect(platform.micCalls, 1);
    expect(find.text('当前环境不支持语音采集；可以继续用文字。'), findsOneWidget);
    final start =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '开始说话'));
    expect(start.onPressed, isNull);

    await _unmount(tester);
  });

  testWidgets('w11 关闭舞台后六项核心任务仍在', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(tester, store: store, platform: platform);
    expect(
        tester.widget<StagePlaceholder>(find.byType(StagePlaceholder)).visibility,
        isNot(StageVisibility.hidden));

    await _failThrice(tester, store);

    // 舞台收起，文字与服务照旧：看事实、提问、切保护、听/静音、结束、模式选择
    expect(
        tester.widget<StagePlaceholder>(find.byType(StagePlaceholder)).visibility,
        StageVisibility.hidden,
        reason: 'D2 收起角色画面');
    expect(find.text('1 : 0'), findsOneWidget, reason: '事实仍可见');
    expect(find.text('只提醒我已经看到的'), findsOneWidget, reason: '护档仍可切');
    expect(find.text('开启声音'), findsOneWidget, reason: '声音入口仍可见');
    expect(find.text('结束本场'), findsWidgets, reason: '结束仍可用');
    expect(find.byType(PresentationPicker), findsOneWidget);
    expect(find.textContaining('网络不稳，已收起角色画面'), findsOneWidget,
        reason: '自动变化必须有可见说明');

    await _unmount(tester);
  });

  testWidgets('w14 降级后用户没选过模式：收敛到安静陪看', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(tester, store: store, platform: platform);

    await _failThrice(tester, store);

    final chips = tester
        .widgetList<ChoiceChip>(find.descendant(
          of: find.byType(PresentationPicker),
          matching: find.byType(ChoiceChip),
        ))
        .toList();
    final selected = chips.where((c) => c.selected).toList();
    expect(selected, hasLength(1));
    expect((selected.single.label as Text).data, '安静陪看');

    await _unmount(tester);
  });

  testWidgets('w11 舞台资源不可用时，选动态呈现也看不到角色', (tester) async {
    final store = _store();
    final platform = _FakePlatform()..stage = CapabilityState.notSupported;
    await _pumpRoom(tester, store: store, platform: platform);

    await tester.ensureVisible(find.text('紧凑陪看'));
    await tester.tap(find.text('紧凑陪看'));
    await tester.pump();
    await tester.pump();

    expect(platform.stageCalls, 1, reason: '想看见角色时才探测舞台能力');
    expect(
        tester.widget<StagePlaceholder>(find.byType(StagePlaceholder)).visibility,
        StageVisibility.hidden,
        reason: '资源不支持时舞台不出现，而不是显示一个假的静态角色');

    await _unmount(tester);
  });

  testWidgets('降级后仍有恢复入口，且恢复由用户触发', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(tester, store: store, platform: platform);

    // 一次失败：最后确认，可重试
    store.applyFailure();
    await tester.pump();
    expect(find.text('重新获取'), findsOneWidget);

    // 三次失败：D2，说明在，重试入口仍在（用户主动触发）
    await _failThrice(tester, store);
    expect(find.text('重新获取'), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets('已结束的会话：语音入口不再出现', (tester) async {
    final store = _store();
    final platform = _FakePlatform();
    await _pumpRoom(
      tester,
      store: store,
      platform: platform,
      session: const SessionInfo(
          id: 's1', state: 'ended', mode: 'quiet', controlVersion: 2),
    );

    expect(find.text('开始说话'), findsNothing, reason: '结束时不再给语音入口');
    expect(find.text('本场已结束'), findsOneWidget);

    await _unmount(tester);
  });
}
