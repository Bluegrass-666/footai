// 文字提问面板的边界测试：不连网，用假客户端驱动等待、回复与错误。
//
// 对应需求：
//   · 空输入不发请求，只提示先写一句
//   · 等待显示"正在整理"，reply.ready 后显示服务端正文
//   · 本场已结束时按 code 显示固定说明
//   · 本场结束后整块面板不可用
import 'dart:async';

import 'package:companion_client/ask/ask_api.dart';
import 'package:companion_client/ask/ask_panel.dart';
import 'package:companion_client/ask/audio_player.dart';
import 'package:companion_client/ask/audio_sink.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 可注入的假客户端。事件流由测试手动推送。
class _FakeAskApi implements AskApi {
  final StreamController<AskEvent> _events =
      StreamController<AskEvent>.broadcast();

  int openCalls = 0;
  int cancelCalls = 0;
  Object? openError;
  final List<String?> sourceVoiceTurnIds = <String?>[];

  void close() => _events.close();

  void emit(String name, Map<String, dynamic> data) {
    _events.add(AskEvent(name, data));
  }

  @override
  Future<CompanionTurn> openTurn({
    required String sessionId,
    required String text,
    String? sourceVoiceTurnId,
  }) async {
    openCalls += 1;
    sourceVoiceTurnIds.add(sourceVoiceTurnId);
    final error = openError;
    if (error != null) throw error;
    return const CompanionTurn(turnId: 'ct_test', state: 'received');
  }

  @override
  Future<void> cancel(String turnId) async {
    cancelCalls += 1;
  }

  @override
  Future<CompanionTurn> fetch(String turnId) async {
    return const CompanionTurn(turnId: 'ct_test', state: 'presented');
  }

  @override
  Stream<AskEvent> events(String turnId) => _events.stream;
}

Widget _wrap(Widget child) {
  return MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

AskPanel _panel(
  _FakeAskApi api, {
  Key? key,
  bool sessionEnded = false,
  bool voiceAllowed = false,
  AudioPlayer? player,
}) {
  return AskPanel(
    key: key,
    sessionId: 'ws_test',
    baseUrl: 'http://127.0.0.1:1',
    api: api,
    sessionEnded: sessionEnded,
    voiceAllowed: voiceAllowed,
    player: player,
  );
}

class _FakeSink implements AudioSink {
  final List<String> played = <String>[];
  int stops = 0;
  void Function()? lastEnded;

  @override
  Future<void> play(String url, {void Function()? onEnded}) async {
    played.add(url);
    lastEnded = onEnded;
  }

  /// 模拟当前这段播完。
  void endCurrent() {
    final f = lastEnded;
    lastEnded = null;
    f?.call();
  }

  @override
  void stop() => stops += 1;
}

void main() {
  testWidgets('空输入不发请求，提示先写一句', (tester) async {
    final api = _FakeAskApi();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api)));

    await tester.tap(find.text('发送'));
    await tester.pump();

    expect(find.text('先写一句再发。'), findsOneWidget);
    expect(api.openCalls, 0, reason: '没有文字就不该建立回合');
  });

  testWidgets('等待时显示正在整理，reply.ready 后显示正文', (tester) async {
    final api = _FakeAskApi();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api)));

    await tester.enterText(find.byType(TextField), '刚才那个球越位了吗');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();

    expect(find.text('正在整理'), findsOneWidget);
    expect(api.openCalls, 1);

    api.emit('reply.ready', <String, dynamic>{
      'turn_id': 'ct_test',
      'state': 'presented',
      'class': 'fact_query',
      'text': '没有越位，进球有效。',
    });
    await tester.pump();
    await tester.pump();

    expect(find.text('正在整理'), findsNothing);
    expect(find.text('没有越位，进球有效。'), findsOneWidget);
  });

  testWidgets('本场已结束时显示固定说明', (tester) async {
    final api = _FakeAskApi()
      ..openError = AskApiException(
        'COMPANION_SESSION_NOT_ACTIVE',
        '本场已经结束，问答已停止',
      );
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api)));

    await tester.enterText(find.byType(TextField), '还能问吗');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();

    expect(find.text('本场已经结束，问答已停止。'), findsOneWidget);
    expect(find.text('正在整理'), findsNothing);
  });

  testWidgets('本场结束后整块面板不可用', (tester) async {
    final api = _FakeAskApi();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api, sessionEnded: true)));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);

    // 结束后不再提供发送/停止动作，整块面板只剩说明文字。
    expect(find.text('发送'), findsNothing);
    expect(find.text('停止'), findsNothing);
    expect(find.text('本场已经结束，问答已停止。'), findsOneWidget);
    expect(api.openCalls, 0);
  });

  testWidgets('语音采用后预填文字并带上来源回合', (tester) async {
    final api = _FakeAskApi();
    addTearDown(api.close);
    final key = GlobalKey<AskPanelState>();
    await tester.pumpWidget(_wrap(_panel(api, key: key)));

    key.currentState!.prefillFromVoice(
      text: '刚才那个球越位了吗',
      voiceTurnId: 'vt_adopted',
    );
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '刚才那个球越位了吗');

    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();
    expect(api.sourceVoiceTurnIds, <String?>['vt_adopted']);

    // 收尾这一轮，避免留下等待中的计时器。
    api.emit('reply.cancelled', <String, dynamic>{
      'turn_id': 'ct_test',
      'state': 'cancelled',
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('这一轮已停止。'), findsOneWidget);
  });

  _audioTests();
  _queueTests();
  _voiceOffTests();
}

void _audioTests() {
  testWidgets('允许声音时按 audio.ready 播放，停止先本地静音', (tester) async {
    final api = _FakeAskApi();
    final sink = _FakeSink();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api,
        voiceAllowed: true, player: AudioPlayer(sink: sink))));

    await tester.enterText(find.byType(TextField), '现在比分多少');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();

    api.emit('reply.ready', <String, dynamic>{
      'turn_id': 'ct_test',
      'state': 'presented',
      'class': 'fact_answer',
      'text': '目前一比零。',
    });
    await tester.pump();
    await tester.pump();
    api.emit('audio.ready', <String, dynamic>{
      'turn_id': 'ct_test',
      'speech_id': 'sp-1',
      'duration_ms': 3080,
      'mode': 'stub',
    });
    await tester.pump();
    await tester.pump();

    expect(sink.played.length, 1);
    expect(sink.played.first, contains('/v1/speech/sp-1/audio'));
    expect(find.text('正在说话'), findsOneWidget);

    final before = sink.stops;
    await tester.tap(find.text('停止'));
    await tester.pump();
    expect(sink.stops, greaterThan(before), reason: '停止应先本地静音');
  });

  testWidgets('仅文字会话忽略 audio.ready', (tester) async {
    final api = _FakeAskApi();
    final sink = _FakeSink();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api, player: AudioPlayer(sink: sink))));

    await tester.enterText(find.byType(TextField), '现在比分多少');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();

    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-1'});
    await tester.pump();

    expect(sink.played, isEmpty);
    expect(find.text('正在说话'), findsNothing);
  });
}

void _queueTests() {
  testWidgets('两段按序播放，最后一段播完才复位', (tester) async {
    final api = _FakeAskApi();
    final sink = _FakeSink();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api,
        voiceAllowed: true, player: AudioPlayer(sink: sink))));

    await tester.enterText(find.byType(TextField), '现在比分多少');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();

    api.emit('reply.ready', <String, dynamic>{'text': '这场一比零，主队领先。', 'class': 'fact_answer'});
    await tester.pump();
    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-0', 'segment_index': 0, 'segment_count': 2});
    await tester.pump();
    await tester.pump();
    expect(sink.played.length, 1, reason: '首段先播');

    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-1', 'segment_index': 1, 'segment_count': 2});
    await tester.pump();
    expect(sink.played.length, 1, reason: '第二段应排队，不并发');

    sink.endCurrent();
    await tester.pump();
    await tester.pump();
    expect(sink.played.length, 2, reason: '首段播完接第二段');
    expect(find.text('正在说话'), findsOneWidget);

    sink.endCurrent();
    await tester.pump();
    expect(find.text('正在说话'), findsNothing, reason: '最后一段播完才复位');
  });

  testWidgets('停止清空队列，第二段不再播', (tester) async {
    final api = _FakeAskApi();
    final sink = _FakeSink();
    addTearDown(api.close);
    await tester.pumpWidget(_wrap(_panel(api,
        voiceAllowed: true, player: AudioPlayer(sink: sink))));

    await tester.enterText(find.byType(TextField), '现在比分多少');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();
    api.emit('reply.ready', <String, dynamic>{'text': '这场一比零，主队领先。'});
    await tester.pump();
    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-0', 'segment_index': 0, 'segment_count': 2});
    await tester.pump();
    await tester.pump();
    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-1', 'segment_index': 1, 'segment_count': 2});
    await tester.pump();

    await tester.tap(find.text('停止'));
    await tester.pump();
    expect(sink.played.length, 1, reason: '停止后队列应清空');
  });
}


void _voiceOffTests() {
  testWidgets('关回仅文字后立刻静音且不再播下一段', (tester) async {
    final api = _FakeAskApi();
    final sink = _FakeSink();
    addTearDown(api.close);
    final player = AudioPlayer(sink: sink);
    await tester.pumpWidget(_wrap(_panel(api, voiceAllowed: true, player: player)));

    await tester.enterText(find.byType(TextField), '现在比分多少');
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.pump();
    api.emit('reply.ready', <String, dynamic>{'text': '这场一比零，主队领先。'});
    await tester.pump();
    api.emit('audio.ready', <String, dynamic>{'speech_id': 'sp-0', 'segment_index': 0, 'segment_count': 2});
    await tester.pump();
    await tester.pump();
    final stopsBefore = sink.stops;

    await tester.pumpWidget(_wrap(_panel(api, voiceAllowed: false, player: player)));
    await tester.pump();
    expect(sink.stops, greaterThan(stopsBefore), reason: '关回仅文字应立刻静音');

    sink.endCurrent();
    await tester.pump();
    expect(sink.played.length, 1, reason: '队列已清空，不应再播');
  });
}
