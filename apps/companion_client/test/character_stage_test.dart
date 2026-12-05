// 舞台角色：失败回退与切换入口。
//
// 只证明两件事：所选角色加载失败时回到默认角色并有文字说明；
// 左侧菜单能用文字列出角色并完成切换。
import 'dart:convert';

import 'package:companion_client/main.dart';
import 'package:companion_client/stage/character_stage.dart';
import 'package:companion_client/stage/stage_controller.dart';
import 'package:companion_client/stage/stage_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _characters = [
  StageCharacter(id: 'rabbit', name: '兔子', resource: 'rabbit/r.model3.json'),
  StageCharacter(
      id: 'lixiaozhi', name: '荔小枝', resource: 'lixiaozhi/l.model3.json'),
];

const _match = MatchInfo(
  id: 'demo-001',
  home: '测试主队',
  away: '测试客队',
  status: 'live',
  kickoffAt: '',
);

const _snapshot = SnapshotInfo(
  state: 'confirmed',
  version: 1,
  completeness: 'confirmed',
  scoreHome: 1,
  scoreAway: 0,
);

List<Map<String, dynamic>> _charactersJson() => [
      for (final c in _characters)
        {'character_id': c.id, 'name': c.name, 'resource': c.resource},
    ];

/// 假渲染器：把模型路径画成文字，并提供一个触发失败的按钮。
Widget fakePortrait(String modelPath, VoidCallback onFailed) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(modelPath),
        TextButton(onPressed: onFailed, child: const Text('fail')),
      ],
    );

void main() {
  testWidgets('所选角色加载失败时回退默认角色并说明', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CharacterStage(
          characterId: 'lixiaozhi',
          characters: _characters,
          portraitBuilder: fakePortrait,
        ),
      ),
    ));

    expect(find.text('lixiaozhi/l.model3.json'), findsOneWidget);
    await tester.tap(find.text('fail'));
    await tester.pump();

    expect(find.text('rabbit/r.model3.json'), findsOneWidget);
    expect(find.text('角色画面暂不可用，已切换到备用角色'), findsOneWidget);
  });

  testWidgets('默认角色也加载失败时只留文字，不反复重试', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CharacterStage(
          characterId: 'lixiaozhi',
          characters: _characters,
          portraitBuilder: fakePortrait,
        ),
      ),
    ));

    await tester.tap(find.text('fail'));
    await tester.pump();
    await tester.tap(find.text('fail'));
    await tester.pump();

    expect(find.textContaining('角色画面暂不可用，可以继续用文字'), findsOneWidget);
    expect(find.text('fail'), findsNothing);
  });

  testWidgets('左侧菜单可以更换角色并立即生效', (tester) async {
    Map<String, dynamic>? patchBody;
    final controller = StageController(
      sessionId: 's1',
      baseUrl: 'http://director.test',
      client: MockClient((req) async {
        if (req.method == 'PATCH') {
          patchBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'session_id': 's1',
                'visibility': 'static',
                'version': 2,
                'characters': _charactersJson(),
                'character_id': 'lixiaozhi',
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response(
            jsonEncode({
              'session_id': 's1',
              'visibility': 'static',
              'version': 1,
              'characters': _charactersJson(),
              'character_id': 'rabbit',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
      initial: const StageConfig(
        sessionId: 's1',
        visibility: StageVisibility.static_,
        version: 1,
        characters: _characters,
        characterId: 'rabbit',
      ),
    );

    await tester.pumpWidget(MaterialApp(
      home: RoomPage(
        match: _match,
        session: const SessionInfo(
            id: 's1', state: 'active', mode: 'compact', controlVersion: 1),
        initialSnapshot: _snapshot,
        stageController: controller,
      ),
    ));
    await tester.pump();

    await tester.tap(find.byTooltip('本场操作'));
    await tester.pumpAndSettle();
    expect(find.text('更换角色'), findsOneWidget);

    await tester.tap(find.text('更换角色'));
    await tester.pumpAndSettle();
    // 气泡上方也会显示角色名，所以只在选择列表里找。
    expect(find.widgetWithText(ListTile, '兔子'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '荔小枝'), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, '荔小枝'));
    await tester.pumpAndSettle();

    expect(controller.config.characterId, 'lixiaozhi');
    expect(patchBody?['character_id'], 'lixiaozhi');
  });

  testWidgets('左侧三条横杠可以更换人物与舞台', (tester) async {
    Map<String, dynamic>? patchBody;
    final controller = StageController(
      sessionId: 's1',
      baseUrl: 'http://director.test',
      client: MockClient((req) async {
        if (req.method == 'PATCH') {
          patchBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'session_id': 's1',
                'visibility': patchBody?['visibility'] ?? 'static',
                'version': 2,
                'characters': _charactersJson(),
                'character_id': 'rabbit',
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response(
            jsonEncode({
              'session_id': 's1',
              'visibility': 'static',
              'version': 1,
              'characters': _charactersJson(),
              'character_id': 'rabbit',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }),
      initial: const StageConfig(
        sessionId: 's1',
        visibility: StageVisibility.static_,
        version: 1,
        characters: _characters,
        characterId: 'rabbit',
      ),
    );

    await tester.pumpWidget(MaterialApp(
      home: RoomPage(
        match: _match,
        session: const SessionInfo(
            id: 's1', state: 'active', mode: 'compact', controlVersion: 1),
        initialSnapshot: _snapshot,
        stageController: controller,
      ),
    ));
    await tester.pump();

    await tester.tap(find.byTooltip('更换人物或舞台'));
    await tester.pumpAndSettle();
    expect(find.text('更换人物'), findsOneWidget);
    expect(find.text('更换舞台'), findsOneWidget);

    await tester.tap(find.text('更换舞台'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '紧凑'));
    await tester.pumpAndSettle();
    expect(patchBody?['visibility'], 'compact');
  });
}
