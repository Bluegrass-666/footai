// 浏览器采集的入口。
//
// web 目标用 JS 互操作调用 web/voice_capture.js；其余目标给一个"不支持"的桩，
// 让调用方不必写平台判断，也不会在没有麦克风的环境里假装可用。
//
// 约束（49 号方案 §2、§3）：本层只做转发，不做识别、不做网络、不写本地存储。

import 'voice_capture_stub.dart'
    if (dart.library.js_interop) 'voice_capture_web.dart' as impl;
import 'voice_turn.dart';

/// 开始采集的结果。
class CaptureStartResult {
  const CaptureStartResult({required this.started, this.errorCode, this.errorMessage});

  final bool started;
  final String? errorCode;
  final String? errorMessage;

  static const CaptureStartResult unsupported = CaptureStartResult(
    started: false,
    errorCode: 'unsupported',
    errorMessage: '当前平台不支持语音采集',
  );
}

/// 采集端口：浏览器实现或不可用桩。
abstract class VoiceCapturePort {
  /// 当前平台能否采集。
  bool get isSupported;

  /// 请求麦克风并开始出帧。`onFrame` 只在确认起始之后被调用。
  Future<CaptureStartResult> start({
    required void Function(VoiceFrame frame) onFrame,
    void Function(String captureState)? onCaptureState,
    void Function(String vadState)? onVad,
    void Function(String code, String message)? onError,
    void Function()? onSeal,
  });

  /// 立即停止并释放轨道。
  void stop();

  /// 当前采集状态；不可用时返回 `idle`。
  String get state;

  /// 创建设备端口。
  static VoiceCapturePort create() => impl.create();
}
