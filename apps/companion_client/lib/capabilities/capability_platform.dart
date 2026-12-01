// CP6c：能力探测的平台入口，按平台条件导入。
//
// web：读 navigator.permissions 与试一次静音 AudioContext；
// 其它目标：给一个"点了才请求"的保守桩，不假装可用也不假装不可用。
import 'capability_platform_stub.dart'
    if (dart.library.js_interop) 'capability_platform_web.dart' as impl;
import 'capability_probe.dart';

/// 平台探测端口。只读：实现 MUST NOT 申请权限或播放声音。
abstract class CapabilityPlatform {
  Future<CapabilityState> probeMicrophone();
  Future<CapabilityState> probeAudioPlayback();
  Future<CapabilityState> probeStage();
}

/// 当前平台的探测实现。
CapabilityPlatform createCapabilityPlatform() => impl.createPlatform();
