// CP6a：切模式的两次写入与回滚（任务 3.1、3.2 的确定性分支）。
import 'package:companion_client/presentation/mode_switch.dart';
import 'package:companion_client/presentation/presentation_mode.dart';
import 'package:companion_client/stage/stage_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const rollbackVisibility = StageVisibility.compact;
  const rollbackControls = {'quiet': false, 'low_motion': false};

  test('两个写入都成功：返回 applied，调用顺序是先舞台后控制', () async {
    final calls = <String>[];
    final stages = <StageVisibility>[];
    final controls = <Map<String, dynamic>>[];

    final report = await switchPresentationMode(
      target: PresentationMode.textFirst,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: (v) async {
        calls.add('stage');
        stages.add(v);
        return StageResult.applied;
      },
      writeControls: (c) async {
        calls.add('controls');
        controls.add(c);
        return true;
      },
    );

    expect(report.applied, isTrue);
    expect(report.message, isNull);
    expect(calls, ['stage', 'controls'], reason: '舞台本地先生效');
    expect(stages, [StageVisibility.hidden]);
    expect(controls.single, {'quiet': true, 'low_motion': true});
  });

  test('控制写失败：回滚舞台到切换前，模式不变', () async {
    final stages = <StageVisibility>[];
    final controls = <Map<String, dynamic>>[];

    final report = await switchPresentationMode(
      target: PresentationMode.compact,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: (v) async {
        stages.add(v);
        return StageResult.applied;
      },
      writeControls: (c) async {
        controls.add(c);
        return false; // 版本冲突或网络失败
      },
    );

    expect(report.applied, isFalse);
    expect(report.message, isNotNull);
    expect(controls, hasLength(1), reason: '控制没写成功，无需回滚控制');
    expect(stages.last, rollbackVisibility, reason: '舞台要回到切换前');
  });

  test('舞台写失败但控制写成功：回滚控制到实际旧值', () async {
    final stages = <StageVisibility>[];
    final controls = <Map<String, dynamic>>[];

    final report = await switchPresentationMode(
      target: PresentationMode.textFirst,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: (_) async => StageResult.failed,
      writeControls: (c) async {
        controls.add(c);
        return true;
      },
    );

    expect(report.applied, isFalse);
    expect(controls, hasLength(2));
    expect(controls.last, rollbackControls, reason: '控制要回到实际旧值');
    expect(stages, isEmpty, reason: '失败的写入不重试；保持本地更保守的选择');
  });

  test('版本冲突（ignoredStale）按失败处理，不强行覆盖服务端', () async {
    final stages = <StageVisibility>[];

    final report = await switchPresentationMode(
      target: PresentationMode.quiet,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: (v) async {
        stages.add(v);
        return StageResult.ignoredStale;
      },
      writeControls: (_) async => true,
    );

    expect(report.applied, isFalse);
    expect(stages, [StageVisibility.static_],
        reason: '冲突时不重复上报，保持本地更保守的选择');
  });

  test('只有控制与舞台两个出口：不触碰权限、音频或事实', () async {
    var stageCalls = 0;
    var controlCalls = 0;

    await switchPresentationMode(
      target: PresentationMode.quiet,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: (_) async {
        stageCalls++;
        return StageResult.applied;
      },
      writeControls: (_) async {
        controlCalls++;
        return true;
      },
    );

    expect(stageCalls, 1);
    expect(controlCalls, 1);
  });
}
