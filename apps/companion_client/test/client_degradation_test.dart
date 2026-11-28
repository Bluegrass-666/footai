// CP6c：客户端降级的确定性判定（任务 3.1、3.4、3.6）。
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:companion_client/match_room/client_degradation.dart';
import 'package:companion_client/match_room/connection_state.dart';
import 'package:companion_client/presentation/presentation_mode.dart';
import 'package:flutter_test/flutter_test.dart';

ClientLevel levelFor({
  PresentationMode mode = PresentationMode.quiet,
  SyncState sync = SyncState.live,
  int failures = 0,
  CapabilityState? stage,
  bool deleted = false,
}) =>
    deriveClientLevel(
      mode: mode,
      syncState: sync,
      consecutiveFailures: failures,
      stageCapability: stage,
      deleted: deleted,
    );

void main() {
  group('派生规则', () {
    test('一切正常时是 D0', () {
      expect(levelFor(), ClientLevel.d0);
      expect(levelFor(mode: PresentationMode.compact), ClientLevel.d0);
    });

    test('文字优先至少 D2', () {
      expect(levelFor(mode: PresentationMode.textFirst), ClientLevel.d2);
    });

    test('连续失败三次进 D2，两次只是 D1', () {
      expect(levelFor(failures: 2, sync: SyncState.lastConfirmed),
          ClientLevel.d1);
      expect(levelFor(failures: 3, sync: SyncState.lastConfirmed),
          ClientLevel.d2);
    });

    test('从没读到过快照是 D2，端到端只剩文字与控制', () {
      expect(levelFor(sync: SyncState.unavailable), ClientLevel.d2);
    });

    test('舞台资源不可用也是 D2', () {
      expect(levelFor(stage: CapabilityState.notSupported), ClientLevel.d2);
      expect(levelFor(stage: CapabilityState.temporarilyUnavailable),
          ClientLevel.d2);
      expect(levelFor(stage: CapabilityState.available), ClientLevel.d0);
    });

    test('结束或删除是 D3', () {
      expect(levelFor(sync: SyncState.ended), ClientLevel.d3);
      expect(levelFor(deleted: true), ClientLevel.d3);
    });

    test('同一输入必得同一结果', () {
      for (var i = 0; i < 3; i++) {
        expect(levelFor(failures: 3), levelFor(failures: 3));
      }
    });
  });

  group('只向保守前进', () {
    test('更保守的级别不会被派生值拉回去', () {
      expect(moreConservative(ClientLevel.d2, ClientLevel.d0), ClientLevel.d2);
      expect(moreConservative(ClientLevel.d1, ClientLevel.d2), ClientLevel.d2);
      expect(moreConservative(ClientLevel.d0, ClientLevel.d0), ClientLevel.d0);
    });
  });

  group('级别允许什么', () {
    test('只有 D0 允许自动声音', () {
      expect(ClientLevel.d0.allowsAutoAudio, isTrue);
      for (final l in [ClientLevel.d1, ClientLevel.d2, ClientLevel.d3]) {
        expect(l.allowsAutoAudio, isFalse, reason: '$l 不该自动出声');
      }
    });

    test('D0/D1 允许舞台与语音，D2 起都不允许', () {
      expect(ClientLevel.d0.showsStage, isTrue);
      expect(ClientLevel.d1.showsStage, isTrue);
      expect(ClientLevel.d2.showsStage, isFalse);
      expect(ClientLevel.d3.showsStage, isFalse);
      expect(ClientLevel.d1.allowsVoice, isTrue);
      expect(ClientLevel.d2.allowsVoice, isFalse);
    });

    test('每级都有说明，只有 D0 是空说明', () {
      expect(ClientLevel.d0.note, isEmpty);
      for (final l in [ClientLevel.d1, ClientLevel.d2, ClientLevel.d3]) {
        expect(l.note, isNotEmpty);
        expect(l.note, isNot(contains('抱歉')), reason: '降级文案不道歉');
      }
      expect(ClientLevel.d2.note, contains('网络'));
    });
  });

  group('降级不改用户选过的模式', () {
    test('用户选过：保持原模式', () {
      for (final level in ClientLevel.values) {
        expect(
            modeAfterDegradation(
              current: PresentationMode.compact,
              chosenByUser: true,
              level: level,
            ),
            PresentationMode.compact);
      }
    });

    test('用户没选过：D2 起收敛到文字优先', () {
      expect(
          modeAfterDegradation(
            current: PresentationMode.quiet,
            chosenByUser: false,
            level: ClientLevel.d2,
          ),
          PresentationMode.textFirst);
      expect(
          modeAfterDegradation(
            current: PresentationMode.quiet,
            chosenByUser: false,
            level: ClientLevel.d1,
          ),
          PresentationMode.quiet);
      expect(
          modeAfterDegradation(
            current: PresentationMode.textFirst,
            chosenByUser: false,
            level: ClientLevel.d3,
          ),
          PresentationMode.textFirst);
    });
  });

  group('舞台是级别的子集', () {
    test('D2 及以下舞台不出现，即使模式允许', () {
      expect(stageVisibleFor(ClientLevel.d2), isFalse);
      expect(stageVisibleFor(ClientLevel.d3), isFalse);
      expect(stageVisibleFor(ClientLevel.d1), isTrue);
    });
  });
}
