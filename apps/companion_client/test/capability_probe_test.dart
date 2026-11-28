// CP6c：能力探测的确定性判定（任务 1.1–1.4）。
//
// 探测是只读的：这里用假平台证明"构造与探测都不发权限请求"，
// 并钉住四态文案表与失败码映射。
import 'package:companion_client/capabilities/capability_platform.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePlatform implements CapabilityPlatform {
  _FakePlatform({
    this.mic = CapabilityState.needsUserAction,
    this.micThrows = false,
  });

  final CapabilityState mic;
  CapabilityState audio = CapabilityState.needsUserAction;
  CapabilityState stage = CapabilityState.available;
  final bool micThrows;
  int micCalls = 0;
  int audioCalls = 0;
  int stageCalls = 0;
  int get total => micCalls + audioCalls + stageCalls;

  @override
  Future<CapabilityState> probeMicrophone() async {
    micCalls += 1;
    if (micThrows) throw StateError('探测炸了');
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

void main() {
  group('探测时机', () {
    test('构造不触发任何探测', () {
      final platform = _FakePlatform();
      CapabilityProbe(platform: platform);
      expect(platform.total, 0, reason: '进房不批量探测，也不申请权限');
    });

    test('只探测被问到的那一类', () async {
      final platform = _FakePlatform(mic: CapabilityState.available);
      final probe = CapabilityProbe(platform: platform);

      final state = await probe.probe(CapabilityKey.microphone);
      expect(state, CapabilityState.available);
      expect(platform.micCalls, 1);
      expect(platform.audioCalls, 0);
      expect(platform.stageCalls, 0);
      expect(probe.stateOf(CapabilityKey.microphone), CapabilityState.available);
      expect(probe.stateOf(CapabilityKey.audioPlayback), isNull);

      expect(await probe.probe(CapabilityKey.stage), CapabilityState.available);
      expect(platform.stageCalls, 1);

      platform.audio = CapabilityState.notSupported;
      expect(await probe.probe(CapabilityKey.audioPlayback),
          CapabilityState.notSupported);
    });

    test('探测抛错落成暂时不可用，入口不因此消失', () async {
      final platform = _FakePlatform(micThrows: true);
      final probe = CapabilityProbe(platform: platform);
      expect(await probe.probe(CapabilityKey.microphone),
          CapabilityState.temporarilyUnavailable);
    });
  });

  group('四态文案', () {
    test('三类能力 × 四态都有话，且同一能力内四态互不相同', () {
      for (final key in CapabilityKey.values) {
        final seen = <String>{};
        for (final state in CapabilityState.values) {
          final copy = capabilityCopy(key, state);
          expect(copy.trim(), isNotEmpty, reason: '$key/$state 必须有文案');
          seen.add(copy);
        }
        expect(seen, hasLength(CapabilityState.values.length),
            reason: '$key 的四态不能共用一句话');
      }
      expect(capabilityTitle(CapabilityKey.microphone), '麦克风');
      expect(capabilityTitle(CapabilityKey.audioPlayback), '声音播放');
      expect(capabilityTitle(CapabilityKey.stage), '角色画面');
    });

    test('不支持与暂时不可用说的是两回事', () {
      expect(capabilityCopy(CapabilityKey.microphone, CapabilityState.notSupported),
          contains('不支持'));
      expect(
          capabilityCopy(CapabilityKey.microphone,
              CapabilityState.temporarilyUnavailable),
          contains('稍后'));
    });

    test('文案不劝换设备也不许装插件', () {
      for (final key in CapabilityKey.values) {
        for (final state in CapabilityState.values) {
          final copy = capabilityCopy(key, state);
          expect(copy, isNot(contains('升级')));
          expect(copy, isNot(contains('更换浏览器')));
          expect(copy, isNot(contains('插件')));
        }
      }
    });
  });

  group('失败码映射', () {
    test('拒绝许可算需用户动作，不算永久不支持', () {
      expect(microphoneStateFromFailure('permission_denied'),
          CapabilityState.needsUserAction);
      expect(microphoneStateFromFailure('device_unavailable'),
          CapabilityState.temporarilyUnavailable);
      expect(microphoneStateFromFailure('unsupported'),
          CapabilityState.notSupported);
      expect(microphoneStateFromFailure(null),
          CapabilityState.temporarilyUnavailable);
    });
  });
}
