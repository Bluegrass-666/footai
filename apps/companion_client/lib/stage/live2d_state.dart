// 语音播放状态：只用于驱动角色口型，不进入任何业务状态或持久化。
import 'package:flutter/foundation.dart';

/// 当前是否有定稿语音正在播放。
final ValueNotifier<bool> ttsSpeaking = ValueNotifier<bool>(false);
