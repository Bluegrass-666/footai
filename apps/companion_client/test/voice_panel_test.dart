// 语音面板的边界测试：没有用户动作就不该有任何语音请求。
//
// 对应施工设计 §10 的 V1（不点开始无上传）与 V2（许可被拒仍可用文字）。
import 'dart:async';

import 'package:companion_client/voice/mic_glyph.dart';
import 'package:companion_client/voice/capture.dart';
import 'package:companion_client/voice/voice_panel.dart';
import 'package:companion_client/voice/voice_turn.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordingTransport implements VoiceTurnTransport {
  final StreamController<String> partials = StreamController<String>.broadcast();

  int createCalls = 0;
  int startCalls = 0;
  int frameCalls = 0;
  int sealCalls = 0;
  int cancelCalls = 0;

  @override
  Future<String> create({required String operationId, required String sessionId}) async {
    createCalls += 1;
    return 'vt_test';
  }

  @override
  Future<void> start({required String turnId, required String operationId}) async {
    startCalls += 1;
  }

  @override
  Future<void> sendFrame({required String turnId, required VoiceFrame frame}) async {
    frameCalls += 1;
  }

  @override
  Future<VoiceSealResult> seal({
    required String turnId,
    required String operationId,
    required int lastSequence,
  }) async {
    sealCalls += 1;
    return const VoiceSealResult(state: VoiceTurnState.review, text: '刚才那个判罚是怎么回事');
  }

  @override
  Future<void> cancel({required String turnId, required String operationId}) async {
    cancelCalls += 1;
  }

  int adoptCalls = 0;

  @override
  Future<void> adopt({required String turnId, required String operationId}) async {
    adoptCalls += 1;
  }

  @override
  Stream<String> subscribePartials(String turnId) => partials.stream;
}

class _DeniedCapture implements VoiceCapturePort {
  @override
  bool get isSupported => true;

  @override
  String get state => 'failed';

  @override
  Future<CaptureStartResult> start({
    required void Function(VoiceFrame frame) onFrame,
    void Function(String captureState)? onCaptureState,
    void Function(String vadState)? onVad,
    void Function(String code, String message)? onError,
    void Function()? onSeal,
  }) async {
    onError?.call('permission_denied', '没有麦克风许可，仍可完整使用文字。');
    return const CaptureStartResult(started: false, errorCode: 'permission_denied');
  }

  @override
  void stop() {}
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  testWidgets('渲染面板不发起任何语音请求', (tester) async {
    final transport = _RecordingTransport();
    await tester.pumpWidget(_wrap(VoicePanel(
      sessionId: 'ws_test',
      baseUrl: 'http://127.0.0.1:1',
      transport: transport,
      capturePort: _DeniedCapture(),
    )));
    await tester.pumpAndSettle();

    expect(transport.createCalls, 0);
    expect(transport.startCalls, 0);
    expect(transport.frameCalls, 0);
    expect(find.byType(MicGlyph), findsOneWidget);
  });

  testWidgets('许可被拒时给出说明且文字替代仍在', (tester) async {
    final transport = _RecordingTransport();
    await tester.pumpWidget(_wrap(VoicePanel(
      sessionId: 'ws_test',
      baseUrl: 'http://127.0.0.1:1',
      transport: transport,
      capturePort: _DeniedCapture(),
    )));
    await tester.tap(find.byType(MicGlyph));
    await tester.pumpAndSettle();

    expect(transport.createCalls, 1, reason: '回合已创建，但采集失败后应取消');
    expect(transport.frameCalls, 0, reason: '没有任何音频帧被提交');
  });

  testWidgets('松开后直接把文字带到提问框，不再弹采用入口', (tester) async {
    final transport = _RecordingTransport();
    String? adopted;
    await tester.pumpWidget(_wrap(VoicePanel(
      sessionId: 'ws_test',
      baseUrl: 'http://127.0.0.1:1',
      transport: transport,
      capturePort: _GrantingCapture(),
      onAdopted: (text, _) => adopted = text,
    )));

    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(MicGlyph)));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(adopted, '刚才那个判罚是怎么回事');
    expect(find.text('采用这段文字'), findsNothing);
    expect(find.textContaining('已放到提问框'), findsNothing);
  });

  testWidgets('临时文字只用于显示，不触发采用', (tester) async {
    final transport = _RecordingTransport();
    await tester.pumpWidget(_wrap(VoicePanel(
      sessionId: 'ws_test',
      baseUrl: 'http://127.0.0.1:1',
      transport: transport,
      capturePort: _GrantingCapture(),
    )));
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(MicGlyph)));
    await tester.pump();

    transport.partials.add('刚才那个月未');
    await tester.pump();

    // 按住期间只收音，不弹采用入口。
    expect(find.text('采用这段文字'), findsNothing);
    expect(transport.adoptCalls, 0, reason: '临时文字不得触发采用');

    await gesture.up();
    await tester.pumpAndSettle();
  });
}

class _GrantingCapture implements VoiceCapturePort {
  @override
  bool get isSupported => true;

  @override
  String get state => 'capturing';

  @override
  Future<CaptureStartResult> start({
    required void Function(VoiceFrame frame) onFrame,
    void Function(String captureState)? onCaptureState,
    void Function(String vadState)? onVad,
    void Function(String code, String message)? onError,
    void Function()? onSeal,
  }) async {
    onCaptureState?.call('capturing');
    return const CaptureStartResult(started: true);
  }

  @override
  void stop() {}
}
