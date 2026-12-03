// 播放器的边界行为：先停后播、停止幂等。
import 'package:companion_client/ask/audio_player.dart';
import 'package:companion_client/ask/audio_sink.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSink implements AudioSink {
  final List<String> played = <String>[];
  int stops = 0;
  int unlocks = 0;

  @override
  Future<void> unlock() async => unlocks += 1;

  @override
  Future<void> play(
    String url, {
    void Function()? onEnded,
    void Function()? onPlaying,
    void Function()? onHidden,
    void Function()? onError,
  }) async =>
      played.add(url);

  @override
  void stop() => stops += 1;
}

void main() {
  test('播放前先停掉上一段', () async {
    final sink = _FakeSink();
    final player = AudioPlayer(sink: sink);

    await player.play('a.wav');
    await player.play('b.wav');

    expect(sink.played, <String>['a.wav', 'b.wav']);
    expect(sink.stops, 2, reason: '每次播放前都先停一次，保证不会叠音');
  });

  test('停止可重复调用', () {
    final sink = _FakeSink();
    final player = AudioPlayer(sink: sink);
    player.stop();
    player.stop();
    expect(sink.stops, 2);
  });
}
