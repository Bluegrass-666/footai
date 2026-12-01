// web 目标的能力探测：全部只读。
//
// 约束（design D1）：
//   · 麦克风只读 navigator.permissions，不调用 getUserMedia；
//   · 声音试建一次 AudioContext 读 state，读完立即 close()，不保留引用；
//   · 舞台只看能否拿到 2D 画布，不预载任何资产。
//
// 只用 dart:js_interop 与 js_interop_unsafe：不引入 dart:html，
// 也不把包络 API 绑到某个 SDK 版本上。
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'capability_platform.dart';
import 'capability_probe.dart';

CapabilityPlatform createPlatform() => _WebPlatform();

class _WebPlatform implements CapabilityPlatform {
  @override
  Future<CapabilityState> probeMicrophone() async {
    try {
      final navigator = globalContext.getProperty<JSObject?>('navigator'.toJS);
      if (navigator == null) return CapabilityState.needsUserAction;
      final permissions =
          navigator.getProperty<JSObject?>('permissions'.toJS);
      // 老浏览器没有 Permissions API：只能等用户点了再说。
      if (permissions == null) return CapabilityState.needsUserAction;

      final descriptor = <String, Object?>{'name': 'microphone'}.jsify()!;
      final promise =
          permissions.callMethod<JSPromise<JSAny?>>('query'.toJS, descriptor);
      final status = await promise.toDart;
      final state = (status as JSObject).getProperty<JSString?>('state'.toJS);
      switch (state?.toDart) {
        case 'granted':
          return CapabilityState.available;
        case 'denied':
          // 用户可以改主意（去站点设置里改），所以不是"永远不支持"。
          return CapabilityState.needsUserAction;
        default:
          return CapabilityState.needsUserAction;
      }
    } catch (_) {
      return CapabilityState.needsUserAction;
    }
  }

  @override
  Future<CapabilityState> probeAudioPlayback() async {
    JSObject? context;
    try {
      final ctor = globalContext.getProperty<JSFunction?>('AudioContext'.toJS);
      if (ctor == null) return CapabilityState.notSupported;
      context = ctor.callAsConstructor<JSObject>();
      // running：已经能出声；suspended：等一次手势。两者都不是"不支持"。
      final state = context.getProperty<JSString?>('state'.toJS);
      return state?.toDart == 'running'
          ? CapabilityState.available
          : CapabilityState.needsUserAction;
    } catch (_) {
      return CapabilityState.notSupported;
    } finally {
      if (context != null) {
        try {
          // 不 await：探测结论不依赖关闭是否完成，也不该把页面卡在这里。
          unawaited(context.callMethod<JSPromise<JSAny?>>('close'.toJS).toDart);
        } catch (_) {
          // 关闭失败不影响探测结论
        }
      }
    }
  }

  @override
  Future<CapabilityState> probeStage() async {
    try {
      final document = globalContext.getProperty<JSObject?>('document'.toJS);
      if (document == null) return CapabilityState.notSupported;
      final canvas = document.callMethod<JSObject?>(
          'createElement'.toJS, 'canvas'.toJS);
      final painter = canvas?.callMethod<JSObject?>('getContext'.toJS, '2d'.toJS);
      return painter == null
          ? CapabilityState.notSupported
          : CapabilityState.available;
    } catch (_) {
      return CapabilityState.notSupported;
    }
  }
}
