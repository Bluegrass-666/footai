// CP5a：舞台控制器的三条硬规则。
//   · 版本落后返回 ignored_stale，不覆盖本地更保守的状态；
//   · 隐藏本地先生效，不等网络往返；
//   · 组件/网络失败按 degraded/failed，不改本地已生效的选择。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;

import 'package:companion_client/stage/stage_controller.dart';
import 'package:companion_client/stage/stage_models.dart';

StageController controllerWith(MockClient client, {int initialVersion = 0}) =>
    StageController(
      sessionId: 's-1',
      baseUrl: 'http://director.test',
      client: client,
      initial: StageConfig(
        sessionId: 's-1',
        visibility: StageVisibility.static_,
        version: initialVersion,
      ),
    );

void main() {
  test('读取成功时采用服务端配置', () async {
    final c = controllerWith(MockClient((req) async {
      expect(req.url.path, '/v1/watch-sessions/s-1/stage');
      return http.Response(
          jsonEncode({
            'session_id': 's-1',
            'visibility': 'compact',
            'version': 3,
            'derived_from_session': 'self',
          }),
          200);
    }));
    expect(await c.configureStage(), StageResult.applied);
    expect(c.visibility, StageVisibility.compact);
  });

  test('旧版本回执返回 ignored_stale 且不改本地状态', () async {
    final c = controllerWith(MockClient((req) async {
      return http.Response(
          jsonEncode({
            'session_id': 's-1',
            'visibility': 'compact',
            'version': 1,
            'derived_from_session': 'self',
          }),
          200);
    }), initialVersion: 5);
    expect(await c.configureStage(), StageResult.ignoredStale);
    expect(c.visibility, StageVisibility.static_);
  });

  test('共享显示被拒时按隐藏处理并返回 degraded', () async {
    final c = controllerWith(MockClient((req) async {
      return http.Response(jsonEncode({'code': 'unauthorized_scope'}), 403);
    }));
    expect(await c.configureStage(), StageResult.degraded);
    expect(c.visibility, StageVisibility.hidden);
    expect(c.showsCharacter, false);
  });

  test('断网时隐藏仍在本地生效，返回 failed', () async {
    final c = controllerWith(MockClient((req) async {
      throw http.ClientException('offline');
    }));
    expect(await c.hideStage(), StageResult.failed);
    expect(c.visibility, StageVisibility.hidden);
    expect(c.showsCharacter, false);
  });

  test('closed 不能被用户选择', () async {
    final c = controllerWith(MockClient((req) async {
      fail('不应发出请求');
    }));
    expect(await c.setVisibility(StageVisibility.closed), StageResult.cancelled);
  });

  group('更换角色', characterTests);

  group('表演计划', planTests);

  test('会话结束后本场关闭', () async {
    final c = controllerWith(MockClient((req) async {
      return http.Response('{}', 200);
    }));
    c.disposeSession();
    expect(c.visibility, StageVisibility.closed);
    expect(c.showsCharacter, false);
  });
}

const _characters = [
  StageCharacter(id: 'rabbit', name: '兔子', resource: 'rabbit/r.model3.json'),
  StageCharacter(
      id: 'lixiaozhi', name: '荔小枝', resource: 'lixiaozhi/l.model3.json'),
];

StageController characterController(MockClient client) => StageController(
      sessionId: 's-1',
      baseUrl: 'http://director.test',
      client: client,
      initial: const StageConfig(
        sessionId: 's-1',
        visibility: StageVisibility.static_,
        version: 2,
        characters: _characters,
        characterId: 'rabbit',
      ),
    );

void characterTests() {
  test('切换成功时采用服务端回执并带上版本', () async {
    Map<String, dynamic>? body;
    final c = characterController(MockClient((req) async {
      body = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
          jsonEncode({
            'session_id': 's-1',
            'visibility': 'static',
            'version': 3,
            'characters': [
              {'character_id': 'rabbit', 'name': '兔子', 'resource': 'rabbit/r.model3.json'},
              {'character_id': 'lixiaozhi', 'name': '荔小枝', 'resource': 'lixiaozhi/l.model3.json'},
            ],
            'character_id': 'lixiaozhi',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));
    expect(await c.selectCharacter('lixiaozhi'), StageResult.applied);
    expect(c.config.characterId, 'lixiaozhi');
    expect(c.config.version, 3);
    expect(body?['character_id'], 'lixiaozhi');
    expect(body?['expected_version'], 2);
    expect(body?.containsKey('visibility'), isFalse);
  });

  test('版本冲突时保持原角色并返回 ignoredStale', () async {
    final c = characterController(MockClient((req) async {
      return http.Response('{"code":"version_conflict"}', 409);
    }));
    expect(await c.selectCharacter('lixiaozhi'), StageResult.ignoredStale);
    expect(c.config.characterId, 'rabbit');
  });

  test('断网时回到原角色并返回 failed，不重试', () async {
    var calls = 0;
    final c = characterController(MockClient((req) async {
      calls++;
      throw http.ClientException('offline');
    }));
    expect(await c.selectCharacter('lixiaozhi'), StageResult.failed);
    expect(c.config.characterId, 'rabbit');
    expect(calls, 1);
  });

  test('清单外的角色不发请求', () async {
    final c = characterController(MockClient((req) async {
      fail('不应发出请求');
    }));
    expect(await c.selectCharacter('ghost'), StageResult.cancelled);
    expect(c.config.characterId, 'rabbit');
  });

  test('从服务端配置解析角色清单与当前角色', () {
    final cfg = StageConfig.fromJson({
      'session_id': 's-1',
      'visibility': 'compact',
      'version': 4,
      'characters': [
        {'character_id': 'rabbit', 'name': '兔子', 'resource': 'rabbit/r.model3.json'},
      ],
      'character_id': 'rabbit',
    });
    expect(cfg.characters.single.name, '兔子');
    expect(cfg.currentCharacter.resource, 'rabbit/r.model3.json');
  });
}

// CP5c：取到计划不等于可以播——端侧必须逐条核对。
Map<String, dynamic> planJson({
  String id = 'pres-1',
  int control = 7,
  String fact = 'fact-v1',
  String intensity = 'L1',
  Duration valid = const Duration(seconds: 3),
}) =>
    {
      'presentation_id': id,
      'session_id': 's-1',
      'control_version': control,
      'fact_snapshot_version': fact,
      'stage_state': 'baseline',
      'action_id': 'nod_ack',
      'intensity': intensity,
      'max_duration_ms': 800,
      'expires_at': DateTime.now().toUtc().add(valid).toIso8601String(),
      'fallback': 'static_idle',
    };

void planTests() {
  test('正常计划可提交', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    expect(await c.submitPlan(planJson()), StageResult.applied);
  });

  test('过期计划返回 ignoredStale 且不播放', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    expect(await c.submitPlan(planJson(valid: const Duration(seconds: -5))),
        StageResult.ignoredStale);
  });

  test('控制版本不一致返回 ignoredStale', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 9;
    expect(await c.submitPlan(planJson()), StageResult.ignoredStale);
  });

  test('低动态下拒绝 L1', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    c.lowMotion = true;
    expect(await c.submitPlan(planJson()), StageResult.degraded);
  });

  test('隐藏时拒绝任何计划', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    await c.hideStage();
    expect(await c.submitPlan(planJson()), StageResult.degraded);
  });

  test('取消后同一计划不再播放', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    expect(await c.submitPlan(planJson()), StageResult.applied);
    expect(await c.cancelPresentation('pres-1'), StageResult.cancelled);
    expect(await c.submitPlan(planJson()), StageResult.ignoredStale);
  });

  test('重复提交同一计划只播放一次', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    expect(await c.submitPlan(planJson()), StageResult.applied);
    expect(await c.submitPlan(planJson()), StageResult.ignoredStale);
  });

  test('缺字段计划返回 degraded', () async {
    final c = controllerWith(MockClient((req) async => http.Response('{}', 200)),
        initialVersion: 1);
    c.controlVersion = 7;
    expect(await c.submitPlan({'presentation_id': 'pres-x'}), StageResult.degraded);
  });
}
