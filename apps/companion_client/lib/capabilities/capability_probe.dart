// CP6c：能力探测——四态、只读、只在用户想用时发生。
//
// 约束（53 §2.2、§3.3；本文 design D1/D2）：
//   · 四态：可用 / 需用户动作 / 暂时不可用 / 不支持，每态一句可行动的话；
//   · 探测 MUST 只读：不申请权限、不打开麦克风、不播放声音；
//   · MUST NOT 在启动或进房时批量探测，一切由用户的使用意图触发；
//   · 失败码与四态是两套词：旧码保留给服务端与测试，这里只做映射。
import 'capability_platform.dart';

/// 一类可选能力此刻的状态。
enum CapabilityState {
  /// 现在就能用。
  available,

  /// 需要用户做一次动作（点按钮、给许可）才能用。
  needsUserAction,

  /// 暂时用不了（设备被占用、策略暂时拦住），稍后可再试。
  temporarilyUnavailable,

  /// 这个环境永远不会支持。
  notSupported,
}

/// 三类可选能力。文字与事实不是"能力"，永远可用，故不在此列。
enum CapabilityKey { microphone, audioPlayback, stage }

String capabilityTitle(CapabilityKey key) {
  switch (key) {
    case CapabilityKey.microphone:
      return '麦克风';
    case CapabilityKey.audioPlayback:
      return '声音播放';
    case CapabilityKey.stage:
      return '角色画面';
  }
}

/// 每一态在界面上说的那句话：说清"现在能不能用"与"下一步做什么"，
/// 不承诺做不到的事，也不劝用户换设备或装插件。
String capabilityCopy(CapabilityKey key, CapabilityState state) {
  switch (key) {
    case CapabilityKey.microphone:
      switch (state) {
        case CapabilityState.available:
          return '麦克风可用；点"开始说话"后只在这一段内接收声音。';
        case CapabilityState.needsUserAction:
          return '点"开始说话"时才会请求麦克风许可。';
        case CapabilityState.temporarilyUnavailable:
          return '暂时找不到可用麦克风，稍后可以再试；文字照常可用。';
        case CapabilityState.notSupported:
          return '当前环境不支持语音采集；可以继续用文字。';
      }
    case CapabilityKey.audioPlayback:
      switch (state) {
        case CapabilityState.available:
          return '声音可用；回复到达时会朗读。';
        case CapabilityState.needsUserAction:
          return '点"开启声音"后才会播放声音。';
        case CapabilityState.temporarilyUnavailable:
          return '声音暂时无法播放（浏览器限制），文字仍完整。';
        case CapabilityState.notSupported:
          return '当前环境不支持播放声音，文字仍完整。';
      }
    case CapabilityKey.stage:
      switch (state) {
        case CapabilityState.available:
          return '角色画面可用。';
        case CapabilityState.needsUserAction:
          return '角色画面需要选择较动态的呈现方式才会出现。';
        case CapabilityState.temporarilyUnavailable:
          return '角色画面暂时不可用；事实、文字与控制不受影响。';
        case CapabilityState.notSupported:
          return '当前环境不支持角色画面；事实、文字与控制完整。';
      }
  }
}

/// 把语音采集的既有失败码映射到四态（design D2）。
///
/// 拒绝许可算"需用户动作"：用户可以改主意或去站点设置里改，不该被判成永久不支持。
CapabilityState microphoneStateFromFailure(String? code) {
  switch (code) {
    case 'permission_denied':
      return CapabilityState.needsUserAction;
    case 'device_unavailable':
      return CapabilityState.temporarilyUnavailable;
    case 'unsupported':
      return CapabilityState.notSupported;
    default:
      return CapabilityState.temporarilyUnavailable;
  }
}

/// 探测入口。只读：调用它不会触发任何权限请求。
class CapabilityProbe {
  CapabilityProbe({CapabilityPlatform? platform})
      : _platform = platform ?? createCapabilityPlatform();

  final CapabilityPlatform _platform;
  final Map<CapabilityKey, CapabilityState> _cache = {};

  /// 上一次探测到的状态；没探测过为 null。
  CapabilityState? stateOf(CapabilityKey key) => _cache[key];

  /// 探测一类能力。同一页面里重复调用会重新探测（状态会变），但不会申请权限。
  Future<CapabilityState> probe(CapabilityKey key) async {
    final CapabilityState next;
    switch (key) {
      case CapabilityKey.microphone:
        next = await _guard(_platform.probeMicrophone);
      case CapabilityKey.audioPlayback:
        next = await _guard(_platform.probeAudioPlayback);
      case CapabilityKey.stage:
        next = await _guard(_platform.probeStage);
    }
    _cache[key] = next;
    return next;
  }

  /// 探测异常一律落成"暂时不可用"：探测失败不该让入口消失。
  Future<CapabilityState> _guard(
      Future<CapabilityState> Function() run) async {
    try {
      return await run();
    } catch (_) {
      return CapabilityState.temporarilyUnavailable;
    }
  }
}
