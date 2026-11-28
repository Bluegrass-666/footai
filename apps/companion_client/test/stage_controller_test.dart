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

  test('会话结束后本场关闭', () async {
    final c = controllerWith(MockClient((req) async {
      return http.Response('{}', 200);
    }));
    c.disposeSession();
    expect(c.visibility, StageVisibility.closed);
    expect(c.showsCharacter, false);
  });
}
