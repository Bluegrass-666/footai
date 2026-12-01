// 非 web 目标的探测桩：没有 DOM，也没有浏览器权限模型。
//
// 返回 needsUserAction 而不是 notSupported：桌面壳与测试环境里"点了才请求"
// 是真实语义，界面因此保持正常路径，不会出现一整块"不支持"的假象。
import 'capability_platform.dart';
import 'capability_probe.dart';

CapabilityPlatform createPlatform() => _StubPlatform();

class _StubPlatform implements CapabilityPlatform {
  @override
  Future<CapabilityState> probeMicrophone() async =>
      CapabilityState.needsUserAction;

  @override
  Future<CapabilityState> probeAudioPlayback() async =>
      CapabilityState.needsUserAction;

  @override
  Future<CapabilityState> probeStage() async => CapabilityState.available;
}
