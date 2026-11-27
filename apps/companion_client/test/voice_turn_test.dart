// 语音回合状态机的确定性测试：不连网、不碰麦克风。
//
// 重点证明（施工设计 §6.5）：
//   · 取消之后不再发帧，也不再封口
//   · 只有 capturing 状态的帧会被提交
//   · 重复序号不重发，上传按顺序
import 'package:companion_client/voice/voice_turn.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记录调用的传输桩。`delay` 用来模拟在途请求。
class FakeTransport implements VoiceTurnTransport {
  FakeTransport({this.delay = Duration.zero});

  final Duration delay;
  final List<int> sentSequences = <int>[];
  int createCalls = 0;
  int startCalls = 0;
  int sealCalls = 0;
  int cancelCalls = 0;
  VoiceTurnState sealState = VoiceTurnState.review;

  @override
  Future<String> create({required String operationId, required String sessionId}) async {
    createCalls += 1;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    return 'vt_test';
  }

  @override
  Future<void> start({required String turnId, required String operationId}) async {
    startCalls += 1;
  }

  @override
  Future<void> sendFrame({required String turnId, required VoiceFrame frame}) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    sentSequences.add(frame.sequence);
  }

  @override
  Future<VoiceSealResult> seal({
    required String turnId,
    required String operationId,
    required int lastSequence,
  }) async {
    sealCalls += 1;
    return VoiceSealResult(state: sealState, text: '刚才那个判罚是怎么回事');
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
  Stream<String> subscribePartials(String turnId) => const Stream<String>.empty();

}

VoiceFrame frame(int sequence) => VoiceFrame(
      sequence: sequence,
      audioOffsetMs: (sequence - 1) * 20,
      durationMs: 20,
      pcmBase64: 'AAAA',
    );

void main() {
  late FakeTransport transport;
  late VoiceTurnController controller;
  var counter = 0;

  setUp(() {
    transport = FakeTransport();
    counter = 0;
    controller = VoiceTurnController(
      sessionId: 'ws_test',
      transport: transport,
      operationIdFactory: () => 'op_${counter++}',
    );
  });

  test('未开始时收到的帧不上传', () {
    controller.onFrame(frame(1));
    expect(transport.sentSequences, isEmpty);
  });

  test('开始后按顺序上传', () async {
    expect(await controller.begin(), isTrue);
    controller.onFrame(frame(1));
    controller.onFrame(frame(2));
    controller.onFrame(frame(3));
    await pumpEventQueue();
    expect(transport.sentSequences, <int>[1, 2, 3]);
    expect(controller.lastSentSequence, 3);
  });

  test('重复序号不重发', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    controller.onFrame(frame(1));
    await pumpEventQueue();
    expect(transport.sentSequences, <int>[1]);
  });

  test('取消后不再发帧', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    await pumpEventQueue();
    await controller.cancel();

    controller.onFrame(frame(2));
    controller.onFrame(frame(3));
    await pumpEventQueue();

    expect(transport.sentSequences, <int>[1]);
    expect(transport.cancelCalls, 1);
    expect(controller.state, VoiceTurnState.cancelled);
  });

  test('取消后封口不发出', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    await controller.cancel();
    final result = await controller.finish();
    expect(result, isNull);
    expect(transport.sealCalls, 0);
  });

  test('排队中的帧在取消后被丢弃', () async {
    transport = FakeTransport(delay: const Duration(milliseconds: 5));
    controller = VoiceTurnController(
      sessionId: 'ws_test',
      transport: transport,
      operationIdFactory: () => 'op_slow_${counter++}',
    );
    await controller.begin();
    controller.onFrame(frame(1));
    controller.onFrame(frame(2));
    controller.onFrame(frame(3));
    await controller.cancel();
    await pumpEventQueue();

    expect(transport.sentSequences.length, lessThanOrEqualTo(1));
    expect(controller.lastSentSequence, lessThanOrEqualTo(1));
  });

  test('封口返回候选文字并进入 review', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    final result = await controller.finish();
    expect(result, isNotNull);
    expect(result!.text, '刚才那个判罚是怎么回事');
    expect(controller.state, VoiceTurnState.review);
    expect(transport.sealCalls, 1);
  });

  test('不确定结果不产生可发送文字', () async {
    transport = FakeTransport()..sealState = VoiceTurnState.uncertain;
    controller = VoiceTurnController(
      sessionId: 'ws_test',
      transport: transport,
      operationIdFactory: () => 'op_u_${counter++}',
    );
    await controller.begin();
    final result = await controller.finish();
    expect(result!.state, VoiceTurnState.uncertain);
    expect(controller.state, VoiceTurnState.uncertain);
  });

  test('采用记录编辑后的文字', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    await controller.finish();
    final ok = await controller.adopt(editedText: '刚才那个球越位了吗');
    expect(ok, isTrue);
    expect(controller.adopted, isTrue);
    expect(controller.editedTextUsed, '刚才那个球越位了吗');
    expect(transport.adoptCalls, 1);
  });

  test('采用把编辑后的文字交给调用方', () async {
    await controller.begin();
    controller.onFrame(frame(1));
    await controller.finish();
    String? delivered;
    final ok = await controller.adopt(
      editedText: '刚才那个球越位了吗',
      onAdopted: (text) => delivered = text,
    );
    expect(ok, isTrue);
    expect(delivered, '刚才那个球越位了吗');

    // 空白文字不触发交接，避免把空串送进提问框。
    delivered = null;
    final again = await controller.adopt(
      editedText: '   ',
      onAdopted: (text) => delivered = text,
    );
    expect(again, isTrue);
    expect(delivered, isNull);
  });

  test('未到终稿不能采用', () async {
    await controller.begin();
    final ok = await controller.adopt(editedText: 'x');
    expect(ok, isFalse);
    expect(transport.adoptCalls, 0);
  });
}
