// web 目标的采集实现：调用 web/voice_capture.js。
//
// 只做三件事：把 Dart 回调转成 JS 函数、把 JS 帧转成 VoiceFrame、把停止转发下去。
// 采集、重采样、VAD 判定都在 JS 侧完成（见 web/voice_capture.js）。

import 'dart:js_interop';

import 'capture.dart';
import 'voice_turn.dart';

@JS('voiceCapture')
external _VoiceCapture? get _voiceCapture;

extension type _VoiceCapture._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> start(JSObject options);
  external void stop();
  external String getState();
}

extension type _JsFrame._(JSObject _) implements JSObject {
  external int get sequence;
  external int get audioOffsetMs;
  external int get durationMs;
  external String get pcmBase64;
}

/// 创建 web 采集端口。
VoiceCapturePort create() => WebVoiceCapture();

class WebVoiceCapture implements VoiceCapturePort {
  String? _lastErrorCode;
  String? _lastErrorMessage;

  @override
  bool get isSupported => _voiceCapture != null;

  @override
  String get state {
    final capture = _voiceCapture;
    if (capture == null) {
      return 'idle';
    }
    return capture.getState();
  }

  @override
  Future<CaptureStartResult> start({
    required void Function(VoiceFrame frame) onFrame,
    void Function(String captureState)? onCaptureState,
    void Function(String vadState)? onVad,
    void Function(String code, String message)? onError,
    void Function()? onSeal,
  }) async {
    final capture = _voiceCapture;
    if (capture == null) {
      onError?.call('unsupported', '当前平台不支持语音采集，文字路径可用。');
      return CaptureStartResult.unsupported;
    }

    _lastErrorCode = null;
    _lastErrorMessage = null;

    final options = <String, JSFunction>{
      'onFrame': ((JSObject raw) {
        final frame = _JsFrame._(raw);
        onFrame(VoiceFrame(
          sequence: frame.sequence,
          audioOffsetMs: frame.audioOffsetMs,
          durationMs: frame.durationMs,
          pcmBase64: frame.pcmBase64,
        ));
      }).toJS,
      'onState': ((JSString value) {
        onCaptureState?.call(value.toDart);
      }).toJS,
      'onVad': ((JSString value) {
        onVad?.call(value.toDart);
      }).toJS,
      'onError': ((JSString code, JSString message) {
        _lastErrorCode = code.toDart;
        _lastErrorMessage = message.toDart;
        onError?.call(code.toDart, message.toDart);
      }).toJS,
      'onSeal': (() {
        onSeal?.call();
      }).toJS,
    }.jsify()! as JSObject;

    final started = (await capture.start(options).toDart).toDart;
    return CaptureStartResult(
      started: started,
      errorCode: _lastErrorCode,
      errorMessage: _lastErrorMessage,
    );
  }

  @override
  void stop() {
    _voiceCapture?.stop();
  }
}
