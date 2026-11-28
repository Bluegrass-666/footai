// CP6d：房间页的语义阅读顺序（53 §8.2）。
//
// 约束：
//   · 顺序固定为 比赛与事实 → 本场控制 → 当前状态 → 对话 → 舞台 → 输入；
//   · 顺序用语义 sortKey 与焦点遍历序表达，不改视觉布局（design D1）；
//   · 分区容器不合并子节点标签，读屏仍能逐项浏览；
//   · 装饰节点用 ExcludeSemantics 排除，读屏不出现"图片/容器"。
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

/// 房间页的六个语义分区，值越小越靠前。
enum RoomSection { matchFacts, controls, status, conversation, stage, input }

extension RoomSectionOrder on RoomSection {
  /// 分区的基准序号；同一分区内的先后用 0.1 递增。
  double get baseOrder {
    switch (this) {
      case RoomSection.matchFacts:
        return 1.0;
      case RoomSection.controls:
        return 2.0;
      case RoomSection.status:
        return 3.0;
      case RoomSection.conversation:
        return 4.0;
      case RoomSection.stage:
        return 5.0;
      case RoomSection.input:
        return 6.0;
    }
  }

  String get label {
    switch (this) {
      case RoomSection.matchFacts:
        return '比赛与事实';
      case RoomSection.controls:
        return '本场控制';
      case RoomSection.status:
        return '当前状态';
      case RoomSection.conversation:
        return '对话';
      case RoomSection.stage:
        return '角色画面';
      case RoomSection.input:
        return '操作';
    }
  }
}

/// 一个语义分区：同时给出读屏顺序（sortKey）与 Tab 顺序（FocusTraversalOrder）。
///
/// 两者用同一个 [order]，避免"读屏读到 A、Tab 跳到 B"这种两套顺序。
class SemanticSection extends StatelessWidget {
  const SemanticSection({
    super.key,
    required this.section,
    required this.child,
    this.offset = 0,
    this.label,
  });

  final RoomSection section;
  final Widget child;

  /// 同分区内的偏移（0、0.1、0.2…），决定并排控件谁先读。
  final double offset;

  /// 覆盖默认的分区标签；为空时用分区的笼统名称。
  final String? label;

  double get order => section.baseOrder + offset;

  @override
  Widget build(BuildContext context) {
    return FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        sortKey: OrdinalSortKey(order, name: section.name),
        label: label ?? section.label,
        child: child,
      ),
    );
  }
}

/// 装饰性容器的语义排除：只画不说的东西不进语义树。
class Decorative extends StatelessWidget {
  const Decorative({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: child);
}
