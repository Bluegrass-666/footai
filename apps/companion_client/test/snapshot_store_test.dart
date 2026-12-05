// CP6b：快照同步器的确定性判定（任务 2.2–2.7，w6–w10 的单测部分）。
//
// 用 MockClient 提供固定响应，不联网、不等计时器：版本规则、跳号重取、
// 退避序列与更正提示都可以复跑。
import 'dart:convert';

import 'package:companion_client/match_room/connection_state.dart';
import 'package:companion_client/match_room/snapshot_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SnapshotInfo snap({
  int version = 1,
  String state = 'confirmed',
  String completeness = 'confirmed',
  int? home = 1,
  int? away = 0,
  SafetyState safety = SafetyState.none,
}) =>
    SnapshotInfo(
      state: state,
      version: version,
      completeness: completeness,
      scoreHome: home,
      scoreAway: away,
      safety: safety,
    );

String body(int version, {String completeness = 'confirmed', int home = 1, int away = 0}) =>
    jsonEncode({
      'match_id': 'demo-001',
      'version': version,
      'state': 'confirmed',
      'completeness': completeness,
      'ledger_position': version,
      'updated_at': '2026-11-29T12:00:00Z',
      'score_home': home,
      'score_away': away,
    });

SnapshotStore storeWith(
  Future<http.Response> Function(http.Request) respond, {
  SnapshotInfo? initial,
}) =>
    SnapshotStore(
      matchId: 'demo-001',
      baseUrl: 'http://127.0.0.1:1',
      client: MockClient(respond),
      pollInterval: const Duration(hours: 1),
      clock: () => DateTime(2026, 11, 29, 21, 5),
      initial: initial,
    );

void main() {
  group('版本采用规则', () {
    test('更高版本被采用', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 5, home: 1));
      store.applySnapshot(snap(version: 6, home: 2));

      expect(store.snapshot!.version, 6);
      expect(store.snapshot!.scoreHome, 2);
      expect(store.state, SyncState.live);
    });

    test('迟到的旧版本被丢弃，不闪回旧比分', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 5, home: 1));
      store.applySnapshot(snap(version: 4, home: 0));

      expect(store.snapshot!.version, 5);
      expect(store.snapshot!.scoreHome, 1, reason: '旧回执不能覆盖新内容');
      expect(store.state, SyncState.live, reason: '连接是通的');
    });

    test('连续两次更旧视为场次被重置并采用新状态', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 10, home: 4, away: 6));
      // 第一次更旧：仍按迟到回执丢弃。
      store.applySnapshot(snap(version: 2, home: 0, away: 0));
      expect(store.snapshot!.version, 10);
      // 第二次更旧：认定为重置，改用新版本。
      store.applySnapshot(snap(version: 3, home: 1, away: 0));
      expect(store.snapshot!.version, 3);
      expect(store.snapshot!.scoreHome, 1);
    });

    test('同一版本不改内容', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 5, home: 1));
      final before = store.snapshot;
      store.applySnapshot(snap(version: 5, home: 9));

      expect(identical(store.snapshot, before), isTrue);
      expect(store.state, SyncState.live);
    });
  });

  group('安全暂停', () {
    // 暂停与解除只推进 safety_version，不推进事实版本。若这里按"同一版本
    // 不改内容"丢弃，界面要等到下一次进球才会停声音。
    test('同一事实版本下声音暂停被采用并通知', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 5));
      var notified = 0;
      store.addListener(() => notified += 1);

      store.applySnapshot(snap(
        version: 5,
        safety: const SafetyState(voice: true, safetyVersion: 1),
      ));

      expect(store.snapshot!.version, 5, reason: '事实版本没变');
      expect(store.snapshot!.safety.voice, isTrue);
      expect(notified, 1, reason: '停声音必须让界面收到通知');
    });

    test('同一版本且安全状态不变时不重复通知', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      const paused = SafetyState(voice: true, safetyVersion: 1);
      store.applySnapshot(snap(version: 5, safety: paused));
      var notified = 0;
      store.addListener(() => notified += 1);

      store.applySnapshot(snap(version: 5, safety: paused));

      expect(notified, 0);
      expect(store.state, SyncState.live);
    });

    test('同一事实版本下解除暂停同样被采用', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(
        version: 5,
        safety: const SafetyState(voice: true, safetyVersion: 1),
      ));

      store.applySnapshot(snap(
        version: 5,
        safety: const SafetyState(voice: false, safetyVersion: 2),
      ));

      expect(store.snapshot!.safety.voice, isFalse);
      expect(store.snapshot!.safety.safetyVersion, 2);
    });
  });

  group('实时快照', () {
    test('实时增量复用同一套版本规则', () {
      final store = storeWith((_) async => http.Response('{}', 500));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 5, home: 1));

      store.applyRealtime(snap(version: 4, home: 0));
      expect(store.snapshot!.scoreHome, 1, reason: '旧版本不闪回');

      store.applyRealtime(snap(version: 6, home: 2));
      expect(store.snapshot!.version, 6);
      expect(store.snapshot!.scoreHome, 2);
    });

    test('暂停后恢复会立刻再读一次', () async {
      var calls = 0;
      final store = SnapshotStore(
        matchId: 'demo-001',
        baseUrl: 'http://127.0.0.1:1',
        client: MockClient((_) async {
          calls += 1;
          return http.Response(body(5), 200);
        }),
        pollInterval: const Duration(hours: 1),
        clock: () => DateTime(2026, 12, 1, 12),
      );
      addTearDown(store.dispose);

      store.start();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);

      store.pausePolling();
      store.resumePolling();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2, reason: '实时失败后恢复轮询要立刻补一次');
    });
  });

  group('跳号与重取', () {
    test('跳号先回到正在同步，重取成功后采用', () async {
      var call = 0;
      final store = storeWith((request) async {
        call += 1;
        // 第一次读到版本 5（相对 2 跳号），重取再返回 5 即采用。
        return http.Response(body(5, home: 3), 200);
      });
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 2, home: 1));
      expect(store.snapshot!.version, 2);

      await store.refresh();
      expect(call, 2, reason: '跳号必须多读一次');
      expect(store.snapshot!.version, 5);
      expect(store.state, SyncState.live);
    });

    test('跳号时先显示正在同步再重取', () async {
      final seen = <SyncState>[];
      final store = storeWith((_) async => http.Response(body(5), 200));
      addTearDown(store.dispose);
      store.addListener(() => seen.add(store.state));
      store.applySnapshot(snap(version: 2));

      await store.refresh();
      expect(seen, contains(SyncState.syncing), reason: '跳号必须可见地被说明');
      expect(store.snapshot!.version, 5);
      expect(store.state, SyncState.live);
    });

    test('重取失败保留最后确认，不显示跳号数值', () async {
      var call = 0;
      final store = storeWith((_) async {
        call += 1;
        // 第一次给跳号版本，重取失败（503）。
        return call == 1
            ? http.Response(body(5), 200)
            : http.Response('{}', 503);
      }, initial: snap(version: 2, home: 1));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 2, home: 1));

      await store.refresh();
      expect(store.snapshot!.version, 2, reason: '不显示未经读取的中间值');
      expect(store.state, SyncState.lastConfirmed);
    });
  });

  group('失败与退避', () {
    test('从未读到过快照时是暂不可确认', () {
      final store = storeWith((_) async => http.Response('{}', 404));
      addTearDown(store.dispose);
      store.applyFailure();

      expect(store.snapshot, isNull);
      expect(store.state, SyncState.unavailable);
      expect(store.state.describe(), '暂不可确认');
    });

    test('读到过之后失败是最后确认，并记录本地时间', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 3));
      store.applyFailure();

      expect(store.snapshot!.version, 3, reason: '保留最后一份快照');
      expect(store.state, SyncState.lastConfirmed);
      expect(store.lastConfirmedAt, isNotNull);
      expect(store.state.describe(lastConfirmedAt: store.lastConfirmedAt),
          '最后确认 · 21:05');
    });

    test('退避序列 5 → 10 → 20 → 30 秒封顶', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      expect(store.nextInterval, store.pollInterval, reason: '成功时按固定间隔');

      final seen = <Duration>[];
      for (var i = 0; i < 5; i++) {
        store.applyFailure();
        seen.add(store.nextInterval);
      }
      expect(seen, const [
        Duration(seconds: 10),
        Duration(seconds: 20),
        Duration(seconds: 30),
        Duration(seconds: 30),
        Duration(seconds: 30),
      ]);
    });
  });

  group('更正说明', () {
    test('版本推进且转入已更正时给一行说明', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 6, home: 1, away: 0));
      store.applySnapshot(
          snap(version: 7, completeness: 'corrected', home: 1, away: 1));

      expect(store.correctionNotice, isNotNull);
      expect(store.correctionNotice, contains('更正'));
      expect(store.snapshot!.display, '1:1 · 已更正');
    });

    test('同一更正版本再次读到不重复提示', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 6));
      store.applySnapshot(snap(version: 7, completeness: 'corrected'));
      store.dismissCorrection();
      store.applySnapshot(snap(version: 7, completeness: 'corrected'));

      expect(store.correctionNotice, isNull);
    });

    test('进房首读就是已更正时不给到达提示', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 7, completeness: 'corrected'));

      expect(store.correctionNotice, isNull, reason: '更正不是刚刚发生的');
      expect(store.snapshot!.display, '1:0 · 已更正');
    });

    test('已撤回按撤回文案说明', () {
      final store = storeWith((_) async => http.Response('{}', 503));
      addTearDown(store.dispose);
      store.applySnapshot(snap(version: 6));
      store.applySnapshot(
          snap(version: 7, completeness: 'retracted', home: 0, away: 0));

      expect(store.correctionNotice, contains('撤回'));
    });
  });

  group('生命周期', () {
    test('start 后重复调用不会叠加轮询', () async {
      var calls = 0;
      final store = storeWith((_) async {
        calls += 1;
        return http.Response(body(1), 200);
      });
      addTearDown(store.dispose);

      store.start();
      store.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(calls, 1);
    });

    test('本场结束后不再请求快照', () async {
      var calls = 0;
      final store = storeWith((_) async {
        calls += 1;
        return http.Response(body(1), 200);
      });
      addTearDown(store.dispose);

      store.markEnded();
      await store.refresh();
      expect(calls, 0);
      expect(store.state, SyncState.ended);
      expect(store.state.describe(), '已结束 · 不再更新比赛信息');
    });

    test('dispose 后不再发请求', () async {
      var calls = 0;
      final store = storeWith((_) async {
        calls += 1;
        return http.Response(body(1), 200);
      });
      store.dispose();
      await store.refresh();
      expect(calls, 0);
    });
  });

  group('状态文案', () {
    test('五类各有自己的话，且不互相代替', () {
      expect(SyncState.syncing.describe(), '正在同步当前状态');
      expect(SyncState.live.describe(), '已同步');
      expect(
          SyncState.live.describe(factUpdatedAt: DateTime(2026, 11, 29, 20, 15)),
          '已同步 · 20:15 更新');
      expect(SyncState.lastConfirmed.describe(), '最后确认');
      expect(SyncState.unavailable.describe(), '暂不可确认');
      expect(SyncState.ended.describe(), '已结束 · 不再更新比赛信息');
    });

    test('只有最后确认与暂不可确认给重试入口', () {
      expect(SyncState.syncing.offersRetry, isFalse);
      expect(SyncState.live.offersRetry, isFalse);
      expect(SyncState.lastConfirmed.offersRetry, isTrue);
      expect(SyncState.unavailable.offersRetry, isTrue);
      expect(SyncState.ended.offersRetry, isFalse);
    });
  });
}

// 回放前会重置本场，快照版本从 1 重新开始；连续两次更旧应视为重置后采用。
