// 角色画面与失败回退。
//
// 合同（openspec: stage-character）：
//   · 只渲染服务端下发的角色；
//   · 资源加载失败或超时时回退默认角色，并给一句文字说明；
//   · 文字、声音与控制路径不受影响。
import 'package:flutter/widgets.dart';

import 'stage_models.dart';

/// 画出一个模型路径；失败时调用 onFailed。
typedef CharacterPortraitBuilder = Widget Function(
    String modelPath, VoidCallback onFailed);

/// 角色画面：切换失败时回到默认角色，默认也失败时只留文字。
class CharacterStage extends StatefulWidget {
  const CharacterStage({
    super.key,
    required this.characterId,
    required this.characters,
    required this.portraitBuilder,
  });

  final String characterId;
  final List<StageCharacter> characters;
  final CharacterPortraitBuilder portraitBuilder;

  @override
  State<CharacterStage> createState() => _CharacterStageState();
}

class _CharacterStageState extends State<CharacterStage> {
  /// 本场已加载失败的角色；换角色时清空，避免旧失败影响新选择。
  final Set<String> _failed = <String>{};

  @override
  void didUpdateWidget(CharacterStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.characterId != widget.characterId) {
      _failed.clear();
    }
  }

  /// 只在服务端清单里找；找不到返回 null，不回落到硬编码角色。
  StageCharacter? _find(String id) {
    for (final c in widget.characters) {
      if (c.id == id) return c;
    }
    return null;
  }

  void _markFailed(String id) {
    if (!mounted) return;
    setState(() => _failed.add(id));
  }

  @override
  Widget build(BuildContext context) {
    final selected = _find(widget.characterId) ??
        (widget.characters.isNotEmpty
            ? widget.characters.first
            : StageCharacter.fallback);
    // 备用角色是体积最小的兔子；它也不可用时不再重试。
    final backup = _find(StageCharacter.backupId);

    final effective = !_failed.contains(selected.id)
        ? selected
        : (backup != null && !_failed.contains(backup.id) ? backup : null);

    if (effective == null) {
      // 默认角色也加载不出来：不再反复重试，只保留一句说明。
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          '角色画面暂不可用，可以继续用文字。',
          textAlign: TextAlign.center,
        ),
      );
    }

    final fellBack = effective.id != selected.id;
    return Column(
      children: [
        Expanded(
          child: widget.portraitBuilder(
            effective.resource,
            () => _markFailed(effective.id),
          ),
        ),
        if (fellBack)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              '角色画面暂不可用，已切换到备用角色',
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
}
