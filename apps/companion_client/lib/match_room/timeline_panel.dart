// 本场事件时间线（只读）。
//
// 约束（docs/tasks/2026-12-03-client-timeline-ui.md）：
//   · 用户主动展开才请求；收起后忽略迟到响应；
//   · 只展示公共事实与待确认槽位名，不展示候选、来源或账本条目；
//   · 按比赛分钟排序，不渲染逐事件比分；
//   · 状态用文字表达，不只靠颜色；
//   · 共享显示模式不提供入口。

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'timeline_api.dart';
import 'timeline_models.dart';

class TimelinePanel extends StatefulWidget {
  const TimelinePanel({
    super.key,
    required this.matchId,
    required this.baseUrl,
    this.scoreHome,
    this.scoreAway,
    this.enabled = true,
    this.loader,
  });

  final String matchId;
  final String baseUrl;
  final int? scoreHome;
  final int? scoreAway;
  final bool enabled;

  /// 测试注入；为空时走真实接口。
  final Future<MatchTimeline> Function()? loader;

  @override
  State<TimelinePanel> createState() => _TimelinePanelState();
}

class _TimelinePanelState extends State<TimelinePanel> {
  bool _open = false;
  bool _loading = false;
  MatchTimeline? _data;
  String? _error;
  int _seq = 0;

  @override
  void dispose() {
    _seq += 1; // 让迟到的响应失效
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loader = widget.loader ??
          () => fetchTimeline(widget.matchId, baseUrl: widget.baseUrl);
      final data = await loader();
      if (!mounted || seq != _seq) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } on TimelineException catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e.code == 'match_not_found' ? '没有找到这场比赛' : '事件暂时不可用';
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = '事件暂时不可用';
        _loading = false;
      });
    }
  }

  void _toggle() {
    if (_open) {
      _seq += 1; // 收起后忽略进行中的请求
      setState(() => _open = false);
      return;
    }
    setState(() => _open = true);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    final theme = Theme.of(context);

    if (!_open) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: _toggle,
          child: const Text('查看本场发生了什么'),
        ),
      );
    }

    final score = (widget.scoreHome != null && widget.scoreAway != null)
        ? '${widget.scoreHome} : ${widget.scoreAway}'
        : '比分暂不可确认';

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('本场事件', style: theme.textTheme.titleMedium),
              ),
              Text(score, style: theme.textTheme.titleMedium),
              const SizedBox(width: 8),
              TextButton(onPressed: _toggle, child: const Text('收起')),
            ],
          ),
          const SizedBox(height: 4),
          if (_loading)
            Semantics(
              label: '正在读取事件',
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('正在读取事件…'),
              ),
            )
          else if (_error != null) ...[
            Text(_error!),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => unawaited(_load()),
                child: const Text('重试'),
              ),
            ),
          ] else if ((_data?.events.isEmpty ?? true) &&
              (_data?.pending.isEmpty ?? true))
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('本场还没有可确认的事件'),
            )
          else ...[
            ...(_data?.sortedEvents() ?? const <TimelineEvent>[])
                .map((ev) => _EventRow(event: ev)),
            if (_data != null && _data!.pending.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('确认中', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              ..._data!.pending.map(
                (p) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text('${p.slotLabel}：${p.reasonLabel}'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event});

  final TimelineEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final team = event.teamLabel;
    return Semantics(
      container: true,
      label: event.semanticLabel,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                child: Text(event.minuteLabel, style: theme.textTheme.bodyMedium),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      team.isEmpty
                          ? event.kindLabel
                          : '${event.kindLabel} · $team',
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (event.detailLabel.isNotEmpty)
                      Text(
                        event.detailLabel,
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              Text(event.statusLabel, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
