// 计时探针：只在 MEASURE=true 构建里记录，平时是空操作。
import 'measure_stub.dart' if (dart.library.html) 'measure_web.dart' as impl;

const bool kMeasure = bool.fromEnvironment('MEASURE', defaultValue: false);

void mark(String name, [Map<String, Object?> extra = const {}]) {
  if (!kMeasure) return;
  impl.pushMark(name, extra);
}
