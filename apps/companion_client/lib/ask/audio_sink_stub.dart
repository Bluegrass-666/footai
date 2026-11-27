import 'audio_sink.dart';

/// 非 web 平台返回空实现，不假装能出声。
AudioSink createSink() => NoopSink();
