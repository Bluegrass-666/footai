// CP6a：呈现模式的派生表（任务 1.1–1.3）。
import 'package:companion_client/presentation/presentation_mode.dart';
import 'package:companion_client/stage/stage_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('默认模式是 quiet，与现有会话默认一致', () {
    expect(PresentationMode.defaultMode, PresentationMode.quiet);
  });

  // 派生表：四行逐行断言，含 quiet 的"保持原值"分支。
  final table = <PresentationMode, (StageVisibility, bool, bool?)>{
    PresentationMode.textFirst: (StageVisibility.hidden, true, true),
    PresentationMode.quiet: (StageVisibility.static_, true, null),
    PresentationMode.compact: (StageVisibility.compact, false, false),
    PresentationMode.stage: (StageVisibility.compact, false, false),
  };

  for (final entry in table.entries) {
    test('派生：${entry.key.wire}', () {
      final d = derivePresentation(entry.key);
      expect(d.visibility, entry.value.$1);
      expect(d.quiet, entry.value.$2);
      expect(d.lowMotion, entry.value.$3);
    });
  }

  test('text_first 强制低动态；quiet 不改低动态（null 不是 false）', () {
    expect(derivePresentation(PresentationMode.textFirst).lowMotion, isTrue);
    final quiet = derivePresentation(PresentationMode.quiet);
    expect(quiet.lowMotion, isNull);
    // null 表示不发 low_motion 字段，而不是发 false。
    expect(quiet.controlChanges.containsKey('low_motion'), isFalse);
    expect(quiet.controlChanges['quiet'], isTrue);
  });

  test('compact 与 stage 都是紧凑可见性', () {
    expect(derivePresentation(PresentationMode.compact).visibility,
        StageVisibility.compact);
    expect(derivePresentation(PresentationMode.stage).visibility,
        StageVisibility.compact);
  });

  test('非法模式值回落 text_first，并由界面文案说明', () {
    for (final raw in <String?>[null, '', 'nope', 'QUIET', 'text-only']) {
      expect(PresentationMode.fromWire(raw), PresentationMode.textFirst,
          reason: 'raw=$raw');
    }
    // 回落时选择器会显示 text_first 的说明，用户能看懂当前为文字优先。
    expect(PresentationMode.textFirst.description, contains('不显示角色'));
  });

  test('从会话状态推断起始模式', () {
    expect(inferPresentationMode(quiet: true), PresentationMode.quiet);
    expect(inferPresentationMode(quiet: false), PresentationMode.compact);
  });

  test('重进房间时按舞台可见性还原模式', () {
    expect(presentationModeForVisibility(StageVisibility.hidden),
        PresentationMode.textFirst);
    expect(presentationModeForVisibility(StageVisibility.compact),
        PresentationMode.compact);
    expect(presentationModeForVisibility(StageVisibility.static_),
        PresentationMode.quiet);
    // closed 由会话边界派生，不对应任何用户模式。
    expect(presentationModeForVisibility(StageVisibility.closed), isNull);
  });
}
