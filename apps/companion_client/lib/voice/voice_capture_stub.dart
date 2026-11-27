// 非 web 目标的采集桩：明确"不支持"，而不是假装可用。
import 'capture.dart';
import 'voice_turn.dart';

/// 创建不可用的采集端口。
VoiceCapturePort create() => _UnsupportedCapture();

class _UnsupportedCapture implements VoiceCapturePort {
  @override
  bool get isSupported => false;

  @override
  String get state => 'idle';

  @override
  Future<CaptureStartResult> start({
    required void Function(VoiceFrame frame) onFrame,
    void Function(String captureState)? onCaptureState,
    void Function(String vadState)? onVad,
    void Function(String code, String message)? onError,
    void Function()? onSeal,
  }) async {
    onError?.call('unsupported', '当前平台不支持语音采集，文字路径可用。');
    return CaptureStartResult.unsupported;
  }

  @override
  void stop() {}
}
