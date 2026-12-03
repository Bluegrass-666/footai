// Live2D 舞台的非 Web 桩：测试与其它平台不渲染角色画面。
//
// 约束（52 号 §3、CP5a）：舞台只是可选呈现；不可用时文字与控制保持完整。

import 'package:flutter/widgets.dart';

void registerLive2DView({String modelPath = ''}) {}

Widget buildLive2DView() => const SizedBox.shrink();

void setLive2DSpeaking(bool value) {}

void playLive2DMotion(String name) {}

void setLive2DExpression(String name) {}
