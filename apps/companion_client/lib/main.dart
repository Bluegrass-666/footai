// 本场陪看用户端（S3 垂直切片）：选择比赛 → 进入本场 → 结束。
//
// 设计约束（21 号 §3.3 / §7.1 / §9.3，34 号 §2）：
//   · 从比赛房间到"结束"不超过一次动作
//   · 进入前先确认：哪一场、什么模式、事实可能待确认、随时可结束
//   · 结束不追问原因、不连续确认、不做角色化挽留
//   · 状态用文字表达，不只靠颜色；关闭动效/声音仍可完成全部任务
//   · 不请求通知与定位，不写本地存储；麦克风只在用户点"开始说话"后请求，且只在那一轮内
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/semantics.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'accessibility/announcer.dart';
import 'accessibility/semantic_order.dart';
import 'ask/ask_panel.dart';
import 'capabilities/capability_platform.dart';
import 'capabilities/capability_probe.dart';
import 'match_room/client_degradation.dart';
import 'match_room/room_shell.dart';
import 'identity/ai_identity_notice.dart';
import 'feedback/suggestion_dialog.dart';
import 'honor_cabinet.dart';
import 'match_room/proactive_client.dart';
import 'match_room/recap_api.dart';
import 'match_room/recap_dialog.dart';
import 'match_room/snapshot_store.dart';
import 'presentation/football_art.dart';
import 'presentation/pitch_backdrop.dart';
import 'presentation/presentation_mode.dart';
import 'realtime/realtime_client.dart';
import 'stage/character_stage.dart';
import 'stage/stage_controller.dart';
import 'stage/stage_models.dart';
import 'stage/stage_scene.dart';
import 'stage/live2d_stage.dart';
import 'stage/stage_placeholder.dart';
import 'ask/playback_reporter.dart';
import 'session_url.dart';
import 'voice/voice_panel.dart';

/// CP6b：快照模型随同步器一起移到 `match_room/`；这里重新导出，
/// 让既有引用（测试与页面）不必改导入路径。
export 'match_room/snapshot_store.dart' show SnapshotInfo;

const String kAppVersion = '0.1.0-dev';
const String kContractVersion = '0.1.0';

const String kFactsBase = String.fromEnvironment(
  'FACTS_BASE_URL',
  defaultValue: 'http://127.0.0.1:8081',
);
const String kGatewayBase = String.fromEnvironment(
  'GATEWAY_BASE_URL',
  defaultValue: 'http://127.0.0.1:8080',
);

const String kPrivacyBase = String.fromEnvironment(
  'PRIVACY_BASE_URL',
  defaultValue: 'http://127.0.0.1:8084',
);

const String kVoiceBase = String.fromEnvironment(
  'VOICE_BASE_URL',
  defaultValue: 'http://127.0.0.1:8086',
);

const String kCompanionBase = String.fromEnvironment(
  'COMPANION_BASE_URL',
  defaultValue: 'http://127.0.0.1:8082',
);

/// director 持有播放状态；用户端在播放前后向它上报。
const String kDirectorBase = String.fromEnvironment(
  'DIRECTOR_BASE_URL',
  defaultValue: 'http://127.0.0.1:8085',
);

/// 会话标识的读写见 session_url.dart（浏览器写地址栏，测试环境存内存）。

/// Web 上默认开启语义树。
///
/// Flutter web 不主动生成语义树，只放一个隐藏在 (-1,-1)、键盘 Tab 到不了的
/// 「Enable accessibility」按钮，等读屏用户自己找到它。2026-11-30 用 NVDA
/// 实测：Tab 落在 flutter-view 上，那个按钮既到不了也点不着，读屏进房间后
/// 一片空白。本项目的承诺是"不用角色、不听声音也能把事做完"，不该卡在这一步。
///
/// 这份 handle 要一直活着；dispose 掉语义树会关回去。公开是为了不被
/// 静态分析当成未使用而删掉。
SemanticsHandle? webSemanticsHandle;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    webSemanticsHandle = SemanticsBinding.instance.ensureSemantics();
  }
  runApp(const CompanionApp());
}

// ---------------------------------------------------------------------------
// 模型
// ---------------------------------------------------------------------------

class MatchInfo {
  const MatchInfo({
    required this.id,
    required this.home,
    required this.away,
    required this.status,
    required this.kickoffAt,
    this.kickoffCurrent,
    this.timeStatus = 'unknown',
    this.updatedAt,
    this.stale = false,
  });

  final String id;
  final String home;
  final String away;
  final String status;
  final String kickoffAt;
  final DateTime? kickoffCurrent;
  final String timeStatus;
  final DateTime? updatedAt;
  final bool stale;

  factory MatchInfo.fromJson(Map<String, dynamic> json) => MatchInfo(
    id: json['match_id'] as String,
    home: json['home_team'] as String? ?? '',
    away: json['away_team'] as String? ?? '',
    status: json['status'] as String? ?? 'unknown',
    kickoffAt: json['kickoff_at'] as String? ?? '',
    kickoffCurrent: DateTime.tryParse(json['kickoff_current'] as String? ?? ''),
    timeStatus: json['time_status'] as String? ?? 'unknown',
    updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
    stale: json['stale'] as bool? ?? false,
  );

  String get title => away.isEmpty ? home : '$home vs $away';

  /// 比赛时间：优先用当前确认的排期，没有时退回到赛程表里的开球时间。
  ///
  /// 列表直接给出真实时间，不再显示「时间待确认 · 上次确认于」——
  /// 只有在两个时间都没有时才说未知。
  String get kickoffLabel {
    final t = (kickoffCurrent ?? DateTime.tryParse(kickoffAt))?.toLocal();
    if (t == null) {
      return '时间待确认';
    }
    final mo = t.month.toString().padLeft(2, '0');
    final dd = t.day.toString().padLeft(2, '0');
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$mo-$dd $hh:$mm';
  }

  String get updatedLabel {
    if (updatedAt == null) return '';
    final local = updatedAt!.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return stale ? '上次确认于 $hh:$mm' : '最后更新 $hh:$mm';
  }

  String get statusLabel {
    switch (status) {
      case 'live':
        return '进行中';
      case 'scheduled':
        return '未开始';
      case 'finished':
        return '已结束';
      case 'postponed':
        return '已延期';
      default:
        return '状态未知';
    }
  }
}

class SessionInfo {
  const SessionInfo({
    required this.id,
    required this.state,
    required this.mode,
    required this.controlVersion,
    this.matchId = '',
    this.quiet = true,
    this.textOnly = true,
    this.lowMotion = false,
    this.allowProactive = false,
    this.proactiveKinds = const ['goal'],
    this.endedReason,
    this.retainedUntil,
    this.displayMode = 'personal',
    this.visibilityProfile = 'private',
    this.voiceCapability = 'off',
    this.spoilerMode = 'strict',
  });

  final String id;
  final String matchId;
  final String state;
  final String mode;
  final int controlVersion;
  final bool quiet;
  final bool textOnly;
  final bool lowMotion;

  /// 用户是否允许关键节点主动提醒；默认 false。
  final bool allowProactive;

  /// 允许的类别：goal / key_decision / correction；默认只含 goal。
  final List<String> proactiveKinds;
  final String? endedReason;
  final DateTime? retainedUntil;
  final String displayMode;
  final String visibilityProfile;
  final String voiceCapability;

  /// 防剧透档位：strict / balanced / fast。默认 strict（48 §2.4）。
  final String spoilerMode;

  /// 本部署是否允许声音；off 时开关不出现。
  bool get voiceAvailable => voiceCapability != 'off';

  bool get ended => state == 'ended';
  bool get paused => state == 'paused';
  bool get expired => ended && endedReason == 'expired';

  factory SessionInfo.fromJson(Map<String, dynamic> json) => SessionInfo(
    id: json['session_id'] as String,
    matchId: json['match_id'] as String? ?? '',
    state: json['state'] as String? ?? 'active',
    mode: json['mode'] as String? ?? 'quiet',
    controlVersion: (json['control_version'] as num?)?.toInt() ?? 1,
    quiet: json['quiet'] as bool? ?? true,
    textOnly: json['text_only'] as bool? ?? true,
    lowMotion: json['low_motion'] as bool? ?? false,
    allowProactive: json['allow_proactive'] as bool? ?? false,
    proactiveKinds:
        ((json['proactive_kinds'] as List<dynamic>?) ?? const ['goal'])
            .whereType<String>()
            .toList(growable: false),
    endedReason: json['ended_reason'] as String?,
    retainedUntil: DateTime.tryParse(json['retained_until'] as String? ?? ''),
    displayMode: json['display_mode'] as String? ?? 'personal',
    voiceCapability: json['voice_capability'] as String? ?? 'off',
    visibilityProfile: json['visibility_profile'] as String? ?? 'private',
    spoilerMode: json['spoiler_mode'] as String? ?? 'strict',
  );
}

// ---------------------------------------------------------------------------
// 应用外壳
// ---------------------------------------------------------------------------

/// 低动态偏好：开启后关闭页面切换动画。由房间页的开关驱动，全局生效。
final ValueNotifier<bool> kLowMotion = ValueNotifier<bool>(false);

/// 无动画的页面过渡（低动态模式使用）。
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

const _noTransitionTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: _NoTransitionsBuilder(),
    TargetPlatform.iOS: _NoTransitionsBuilder(),
    TargetPlatform.macOS: _NoTransitionsBuilder(),
    TargetPlatform.windows: _NoTransitionsBuilder(),
    TargetPlatform.linux: _NoTransitionsBuilder(),
    TargetPlatform.fuchsia: _NoTransitionsBuilder(),
  },
);

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    final sessionId = currentSessionParam();
    return ValueListenableBuilder<bool>(
      valueListenable: kLowMotion,
      builder: (context, lowMotion, _) {
        return MaterialApp(
          title: '绿茵陪看',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            // 中文字体随包分发，不依赖 fonts.gstatic.com 的兜底下载
            fontFamily: 'NotoSansSC',
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF2047D4),
            ),
            pageTransitionsTheme: lowMotion ? _noTransitionTheme : null,
          ),
          home: sessionId == null
              ? const MatchListPage()
              : ResumePage(sessionId: sessionId),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 0. 续接：刷新或恢复标签页后，先核验会话，再决定去哪
// ---------------------------------------------------------------------------

class ResumePage extends StatefulWidget {
  const ResumePage({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<ResumePage> createState() => _ResumePageState();
}

class _ResumePageState extends State<ResumePage> {
  String? _status;
  bool _busy = true;
  bool _notFound = false;
  bool _deletedRemote = false;

  @override
  void initState() {
    super.initState();
    _resume();
  }

  Future<void> _resume() async {
    setState(() {
      _busy = true;
      _status = null;
      _notFound = false;
      _deletedRemote = false;
    });

    try {
      final response = await http
          .get(
            Uri.parse('$kGatewayBase/v1/watch-sessions/${widget.sessionId}'),
            // 续接/直链也必须带会话头：网关对会话端点做绑定校验，缺头直接 400。
            headers: {'X-Watch-Session': widget.sessionId},
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 404) {
        setSessionParam(null);
        setState(() {
          _busy = false;
          _notFound = true;
        });
        return;
      }
      if (response.statusCode == 410) {
        // 已删除（撤回屏障生效）：不显示任何旧内容，也不提供"恢复"
        setSessionParam(null);
        setState(() {
          _busy = false;
          _deletedRemote = true;
        });
        return;
      }
      if (response.statusCode != 200) {
        throw Exception('session ${response.statusCode}');
      }

      final session = SessionInfo.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );

      // 恢复时先取最新事实快照，不用本地记忆推演
      MatchInfo match = MatchInfo(
        id: session.matchId,
        home: '比赛信息暂不可用',
        away: '',
        status: 'unknown',
        kickoffAt: '',
      );
      try {
        final listResponse = await http
            .get(Uri.parse('$kFactsBase/v1/matches'))
            .timeout(const Duration(seconds: 5));
        if (listResponse.statusCode == 200) {
          final body = jsonDecode(listResponse.body) as Map<String, dynamic>;
          final items = (body['matches'] as List<dynamic>? ?? []);
          for (final raw in items) {
            final m = MatchInfo.fromJson(raw as Map<String, dynamic>);
            if (m.id == session.matchId) {
              match = m;
              break;
            }
          }
        }
      } catch (_) {
        // 比赛信息取不到不阻止续接，界面会显示"比赛信息暂不可用"
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              RoomPage(match: match, session: session, resumed: true),
        ),
      );
    } catch (_) {
      setState(() {
        _busy = false;
        _status = '实时更新暂不可用，仍可查看最后确认状态。';
      });
    }
  }

  void _backToList() {
    setSessionParam(null);
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MatchListPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const EnvBanner(),
                  const SizedBox(height: 32),
                  if (_busy) const Text('正在恢复本场…', textAlign: TextAlign.center),
                  if (_notFound) ...[
                    Text('上次的本场已无法恢复', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const Text('它可能已结束或过期。你可以重新选择一场比赛。'),
                  ],
                  if (_deletedRemote) ...[
                    Text('本场数据已删除', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const Text('不会再被引用，也无法恢复。你可以重新选择一场比赛。'),
                  ],
                  if (_status != null)
                    Text(_status!, textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  if (!_busy && _status != null)
                    OutlinedButton(
                      onPressed: _resume,
                      child: const Text('重新连接'),
                    ),
                  const SizedBox(height: 8),
                  if (!_busy)
                    TextButton(
                      onPressed: _backToList,
                      child: const Text('返回比赛列表'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部环境横幅：任何页面都不得隐藏"这不是真实赛事环境"。
class EnvBanner extends StatelessWidget {
  const EnvBanner({super.key, this.onDark = false});

  /// 深色底（比赛列表的绿茵背景）上用的配色。
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: onDark ? const Color(0x1FFFFFFF) : const Color(0xFFEEF0F4),
        borderRadius: BorderRadius.circular(999),
        border: onDark ? Border.all(color: const Color(0x33FFFFFF)) : null,
      ),
      child: Text(
        '本机开发环境 · 演示数据，未接入实时比赛赛事流',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: onDark ? const Color(0xCCFFFFFF) : null,
        ),
      ),
    );
  }
}

/// 进入本场时提交的控制项。未选主队时不提交该字段（保持未选）。
Map<String, dynamic> entryControlsBody({
  required String entryMode,
  String? supportedSide,
  required String voiceCapability,
  required int expectedVersion,
}) {
  final kinds = entryMode == 'compact'
      ? ['goal', 'key_decision', 'substitution', 'card', 'correction', 'stage']
      : ['goal', 'key_decision', 'correction', 'stage'];
  return {
    'allow_proactive': true,
    'proactive_kinds': kinds,
    'quiet': entryMode == 'quiet',
    // 默认打开声音；部署不支持声音时保持仅文字。
    if (voiceCapability != 'off') 'text_only': false,
    // 防剧透开关已从界面移除：口径固定为 fast（已确认的事件都提醒）。
    // 候选与未确认事实仍由服务端拦截，不受这个取值影响。
    'spoiler_mode': 'fast',
    'supported_side': ?supportedSide,
    'expected_version': expectedVersion,
  };
}

// ---------------------------------------------------------------------------
// 1. 比赛列表
// ---------------------------------------------------------------------------

class MatchListPage extends StatefulWidget {
  const MatchListPage({super.key, this.loader});

  /// 测试注入的比赛列表加载器；生产环境为空，走 facts 接口。
  final Future<List<MatchInfo>> Function()? loader;

  @override
  State<MatchListPage> createState() => _MatchListPageState();
}

class _MatchListPageState extends State<MatchListPage> {
  Future<List<MatchInfo>>? _future;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  Future<List<MatchInfo>> _fetch() => widget.loader?.call() ?? _load();

  Future<List<MatchInfo>> _load() async {
    final response = await http
        .get(Uri.parse('$kFactsBase/v1/matches'))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) {
      throw Exception('status ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final list = (body['matches'] as List<dynamic>? ?? []);
    return list
        .map((e) => MatchInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void _retry() {
    setState(() {
      _future = _fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF08130C),
      body: PitchBackdrop(
        child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(child: EnvBanner(onDark: true)),
                          const SizedBox(width: 10),
                          Semantics(
                            button: true,
                            label: '提供建议',
                            child: Tooltip(
                              message: '提供建议',
                              child: InkWell(
                                key: const ValueKey('suggestion-entry'),
                                borderRadius: BorderRadius.circular(999),
                                onTap: () => showSuggestionDialog(context),
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0x1FFFFFFF),
                                    border: Border.all(
                                      color: const Color(0x33FFFFFF),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.sports_soccer,
                                    size: 20,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const AiIdentityNotice(
                        compact: true,
                        color: Color(0xB3FFFFFF),
                      ),
                      const SizedBox(height: 28),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '选择一场比赛',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 30,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  '选一场，按你的节奏看。',
                                  style: TextStyle(
                                    color: Color(0x99FFFFFF),
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(left: 8, top: 2),
                            child: Semantics(
                              button: true,
                              label: '打开荣誉柜（示例）',
                              child: InkWell(
                                key: const ValueKey('honor-cabinet-entry'),
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const HonorCabinetPage(),
                                  ),
                                ),
                                child: Image.asset(
                                  'assets/stage/medal.png',
                                  height: 76,
                                  fit: BoxFit.contain,
                                  excludeFromSemantics: true,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Expanded(
                        child: FutureBuilder<List<MatchInfo>>(
                          future: _future,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState !=
                                ConnectionState.done) {
                              return const Center(
                                child: Text(
                                  '正在载入比赛…',
                                  style: TextStyle(color: Color(0xB3FFFFFF)),
                                ),
                              );
                            }
                            if (snapshot.hasError) {
                              return Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Text(
                                    '暂时无法载入比赛。这是本机开发环境，服务可能未启动。',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: Color(0xB3FFFFFF)),
                                  ),
                                  const SizedBox(height: 12),
                                  OutlinedButton(
                                    onPressed: _retry,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(
                                          color: Color(0x66FFFFFF)),
                                    ),
                                    child: const Text('重新载入'),
                                  ),
                                ],
                              );
                            }
                            final matches =
                                snapshot.data ?? const <MatchInfo>[];
                            if (matches.isEmpty) {
                              return const Center(
                                child: Text(
                                  '当前没有可进入的比赛。',
                                  style: TextStyle(color: Color(0xB3FFFFFF)),
                                ),
                              );
                            }
                            return ListView.separated(
                              itemCount: matches.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (context, index) =>
                                  _MatchCard(match: matches[index]),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    );
  }
}

/// 列表里的一场比赛：半透明卡片压在草皮上，状态用色点区分。
class _MatchCard extends StatelessWidget {
  const _MatchCard({required this.match});

  final MatchInfo match;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => MatchEntryPage(match: match)),
        ),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(18, 16, 10, 16),
          decoration: BoxDecoration(
            color: const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x2EFFFFFF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: _MatchTitleText(
                        match: match,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (_stageTagFor(match) != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: _StageTag(tag: _stageTagFor(match)!),
                    ),
                    const SizedBox(width: 2),
                  ],
                  const Padding(
                    padding: EdgeInsets.only(top: 34),
                    child: Icon(Icons.chevron_right, color: Color(0x8AFFFFFF)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 状态在左下角，时间在右下角。
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _statusColor(match.status),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        match.statusLabel,
                        style: const TextStyle(
                          color: Color(0xB3FFFFFF),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    match.kickoffLabel,
                    style: const TextStyle(
                      color: Color(0x8AFFFFFF),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _statusColor(String status) {
  switch (status) {
    case 'live':
      return const Color(0xFFFF6B5E);
    case 'scheduled':
      return const Color(0xFFFFC857);
    default:
      return const Color(0x66FFFFFF);
  }
}

// ---------------------------------------------------------------------------
// 2. 进入前确认（比赛 / 模式 / 事实边界 / 退出权）
// ---------------------------------------------------------------------------

class MatchEntryPage extends StatefulWidget {
  const MatchEntryPage({super.key, required this.match});

  final MatchInfo match;

  @override
  State<MatchEntryPage> createState() => _MatchEntryPageState();
}

class _MatchEntryPageState extends State<MatchEntryPage> {
  SnapshotInfo? _snapshot;
  String? _status;
  bool _busy = false;

  /// 两档陪看方式；默认紧凑。
  String _entryMode = 'compact';

  /// 我的主队：home / away；null 表示未选（不提交）。
  String? _supportedSide;

  @override
  void initState() {
    super.initState();
    _loadSnapshot();
  }

  Future<void> _loadSnapshot() async {
    final snapshot = await fetchSnapshot(widget.match.id, baseUrl: kFactsBase);
    if (snapshot != null && mounted) setState(() => _snapshot = snapshot);
  }

  Future<void> _enter() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在进入…';
    });
    try {
      final response = await http
          .post(
            Uri.parse('$kGatewayBase/v1/watch-sessions'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'match_id': widget.match.id, 'mode': 'quiet'}),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 201) {
        var session = SessionInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        // 选择陪看方式本身就是授权：写入类别、安静与防剧透口径。
        final patch = await http
            .patch(
              Uri.parse(
                '$kGatewayBase/v1/watch-sessions/${session.id}/controls',
              ),
              headers: {
                'Content-Type': 'application/json',
                'X-Watch-Session': session.id,
              },
              body: jsonEncode(entryControlsBody(
                entryMode: _entryMode,
                supportedSide: _supportedSide,
                voiceCapability: session.voiceCapability,
                expectedVersion: session.controlVersion,
              )),
            )
            .timeout(const Duration(seconds: 5));
        if (patch.statusCode != 200) {
          if (!mounted) return;
          setState(() => _status = '无法保存本场设置，请稍后再试。');
          return;
        }
        session = SessionInfo.fromJson(
          jsonDecode(patch.body) as Map<String, dynamic>,
        );
        if (!mounted) return;
        // 会话 id 进地址栏：刷新后能续接，关闭标签页即失效
        setSessionParam(session.id);
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => RoomPage(match: widget.match, session: session),
          ),
        );
        return;
      }
      setState(() => _status = '暂时无法进入本场，请稍后再试。');
    } catch (_) {
      setState(() => _status = '暂时无法进入本场，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.match;
    final homeStyle = _teamStyleFor(m.home, isHome: true);
    final awayStyle = _teamStyleFor(m.away, isHome: false);

    return Scaffold(
      backgroundColor: const Color(0xFF08130C),
      body: PitchBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    const Text(
                      '进入前确认',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _MatchTitleText(
                            match: m,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 14),
                          _HeroCard(
                            match: m,
                            snapshot: _snapshot,
                            homeStyle: homeStyle,
                            awayStyle: awayStyle,
                            supportedSide: _supportedSide,
                            onToggleSide: (side) => setState(() =>
                                _supportedSide =
                                    _supportedSide == side ? null : side),
                          ),
                          const SizedBox(height: 16),
                          const AiIdentityNotice(onDark: true),
                          const SizedBox(height: 22),
                          const Text(
                            '选择陪看方式',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Theme(
                            data: Theme.of(context).copyWith(
                              radioTheme: RadioThemeData(
                                fillColor: WidgetStateProperty.resolveWith(
                                  (states) => states
                                          .contains(WidgetState.selected)
                                      ? Colors.white
                                      : const Color(0x66FFFFFF),
                                ),
                              ),
                            ),
                            child: RadioGroup<String>(
                              groupValue: _entryMode,
                              onChanged: (v) {
                                if (!_busy && v != null) {
                                  setState(() => _entryMode = v);
                                }
                              },
                              child: Column(
                                children: [
                                  RadioListTile<String>(
                                    contentPadding: EdgeInsets.zero,
                                    value: 'quiet',
                                    title: const Text(
                                      '安静陪看',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: const Text(
                                      '不主动聊天、不出声；只提醒进球和判罚',
                                      style: TextStyle(
                                          color: Color(0x99FFFFFF)),
                                    ),
                                  ),
                                  RadioListTile<String>(
                                    contentPadding: EdgeInsets.zero,
                                    value: 'compact',
                                    title: const Text(
                                      '紧凑陪看',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: const Text(
                                      '安静的全部提醒，再加换人',
                                      style: TextStyle(
                                          color: Color(0x99FFFFFF)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            '随时可以结束本场。',
                            style: TextStyle(
                              color: Color(0x99FFFFFF),
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 18),
                          if (_status != null) ...[
                            Text(
                              _status!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xB3FFFFFF)),
                            ),
                            const SizedBox(height: 12),
                          ],
                          SizedBox(
                            height: 50,
                            child: ElevatedButton(
                              onPressed: _busy ? null : _enter,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF0B1F14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: const Text('进入陪看'),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xB3FFFFFF),
                            ),
                            child: const Text('返回比赛列表'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 两队球衣与奖杯：标题下方的视觉主体。
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.match,
    required this.snapshot,
    required this.homeStyle,
    required this.awayStyle,
    required this.supportedSide,
    required this.onToggleSide,
  });

  final MatchInfo match;
  final SnapshotInfo? snapshot;
  final _TeamStyle homeStyle;
  final _TeamStyle awayStyle;
  final String? supportedSide;
  final ValueChanged<String> onToggleSide;

  @override
  Widget build(BuildContext context) {
    final homeShirt = _shirtFor(match.home, isHome: true);
    final awayShirt = _shirtFor(match.away, isHome: false);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x26FFFFFF), Color(0x0DFFFFFF)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _TeamBadge(
                  name: match.home,
                  number: homeShirt.number,
                  shirtLabel: homeShirt.label,
                  style: homeStyle,
                  supported: supportedSide == 'home',
                  onTap: () => onToggleSide('home'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_leagueBadgeFor(match) != null)
                      Image.asset(
                        'assets/stage/epl_logo_v3.png',
                        width: 40,
                        height: 46,
                        fit: BoxFit.contain,
                      )
                    else
                      TrophyGlyph(
                        size: 46,
                        bronze: _isBronzeTrophy(match),
                      ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x33000000),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'VS',
                        style: TextStyle(
                          color: Color(0x8AFFFFFF),
                          fontSize: 11,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _TeamBadge(
                  name: match.away,
                  number: awayShirt.number,
                  shirtLabel: awayShirt.label,
                  style: awayStyle,
                  supported: supportedSide == 'away',
                  onTap: () => onToggleSide('away'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // 比分：居中放在两队之间，未确认时显示占位而不是猜一个数字。
          _ScoreLine(
            home: snapshot?.scoreHome,
            away: snapshot?.scoreAway,
          ),
          const SizedBox(height: 10),
          Container(height: 1, color: const Color(0x1FFFFFFF)),
          const SizedBox(height: 12),
          Text(
            '比赛状态：${match.statusLabel}',
            style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// 比分行：`2 : 1` 或未确认时的 `– : –`。
class _ScoreLine extends StatelessWidget {
  const _ScoreLine({this.home, this.away});

  final int? home;
  final int? away;

  @override
  Widget build(BuildContext context) {
    final known = home != null && away != null;
    final color = known ? Colors.white : const Color(0x59FFFFFF);
    final digit = TextStyle(
      color: color,
      fontSize: 44,
      fontWeight: FontWeight.w800,
      height: 1,
      letterSpacing: 1,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(known ? '$home' : '–', style: digit),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            ':',
            style: TextStyle(
              color: color.withValues(alpha: known ? 0.7 : 0.4),
              fontSize: 34,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
        ),
        Text(known ? '$away' : '–', style: digit),
      ],
    );
  }
}

class _TeamBadge extends StatelessWidget {
  const _TeamBadge({
    required this.name,
    required this.number,
    required this.style,
    required this.supported,
    required this.onTap,
    this.shirtLabel,
  });

  final String name;
  final String number;

  /// 球衣背后的姓氏；缺省只印号码。
  final String? shirtLabel;
  final _TeamStyle style;
  final bool supported;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        JerseyGlyph(
          width: 62,
          color: style.jersey,
          numberColor: style.number,
          number: number,
          label: shirtLabel,
          stripeColor: style.stripe,
        ),
        const SizedBox(height: 8),
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        // 送花标定主队：图形 + 文字都能表达状态，读屏用同一个标签。
        Semantics(
          button: true,
          selected: supported,
          label: supported ? '取消「$name」作为我的主队' : '把「$name」设为主队',
          excludeSemantics: true,
          onTap: onTap,
          child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            // 玫瑰本身就是按钮：选中态靠实心/描边区分，文字只留给读屏。
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: RoseGlyph(size: 40, selected: supported),
            ),
          ),
        ),
      ],
    );
  }
}

/// 「主队 国旗 vs 客队 国旗」。
///
/// 旗帜是矢量绘制，不用 emoji——Windows 上 emoji 国旗会退化成两个字母。
class _MatchTitleText extends StatelessWidget {
  const _MatchTitleText({required this.match, required this.style});

  final MatchInfo match;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final flagWidth = (style.fontSize ?? 16) * 1.35;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: match.home),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _TeamMark(team: match.home, width: flagWidth),
            ),
          ),
          const TextSpan(text: '  vs  '),
          TextSpan(text: match.away),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _TeamMark(team: match.away, width: flagWidth),
            ),
          ),
        ],
      ),
      style: style,
    );
  }
}

/// 俱乐部的示意徽记：缩写 + 两种队色。
class _Club {
  const _Club(this.initials, this.base, this.accent);

  final String initials;
  final Color base;
  final Color accent;
}

_Club? _clubBadgeFor(String team) {
  switch (team) {
    case '巴黎圣日耳曼':
      return const _Club('PSG', Color(0xFF004170), Color(0xFFDA291C));
    case '阿森纳':
      return const _Club('AFC', Color(0xFFEF0107), Color(0xFFFFFFFF));
    case '利物浦':
      return const _Club('LIV', Color(0xFFC8102E), Color(0xFFFFFFFF));
    case '曼联':
      // 和阿森纳同属红色系，用金色环区分。
      return const _Club('MUN', Color(0xFFDA291C), Color(0xFFFBE122));
  }
  return null;
}

/// 国家队画国旗，俱乐部队画徽记。
class _TeamMark extends StatelessWidget {
  const _TeamMark({required this.team, required this.width});

  final String team;
  final double width;

  @override
  Widget build(BuildContext context) {
    final club = _clubBadgeFor(team);
    if (club != null) {
      return ClubBadgeGlyph(
        initials: club.initials,
        base: club.base,
        accent: club.accent,
        width: width * 0.8,
      );
    }
    return FlagGlyph(team: team, width: width);
  }
}

/// 赛事 + 阶段两段文字。
class _StageTagData {
  const _StageTagData(this.competition, this.stage);

  final String competition;
  final String stage;
}

/// 列表右侧的阶段标签。
///
/// 场次数据里没有赛事阶段字段，目前按对阵识别：季军赛与决赛两场。
_StageTagData? _stageTagFor(MatchInfo match) {
  if (match.home == '法国' && match.away == '英格兰') {
    return const _StageTagData('世界杯', '半决赛');
  }
  if (match.home == '阿根廷' && match.away == '西班牙') {
    return const _StageTagData('世界杯', '总决赛');
  }
  if (match.home == '巴黎圣日耳曼' && match.away == '阿森纳') {
    return const _StageTagData('欧冠', '总决赛');
  }
  if (match.home == '利物浦' && match.away == '曼联') {
    return const _StageTagData('英超', '第11轮');
  }
  return null;
}

/// 赛事名小而疏、阶段名大而重：两段用不同字重与字距区分。
class _StageTag extends StatelessWidget {
  const _StageTag({required this.tag});

  final _StageTagData tag;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          tag.competition,
          style: const TextStyle(
            fontFamily: 'WorldCupSerif',
            color: Color(0x99FFFFFF),
            fontSize: 35,
            fontWeight: FontWeight.w400,
            letterSpacing: 2,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 5),
          child: Text(
            '/',
            style: TextStyle(color: Color(0x59FFFFFF), fontSize: 20),
          ),
        ),
        Text(
          tag.stage,
          style: const TextStyle(
            fontFamily: 'StageKai',
            color: Colors.white,
            fontSize: 25,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
      ],
    );
  }
}

class _TeamStyle {
  const _TeamStyle(this.jersey, this.number, [this.stripe]);

  final Color jersey;
  final Color number;

  /// 第二队色；给出时球衣画竖条纹。
  final Color? stripe;
}

/// 队色只用于球衣示意，不包含任何俱乐部或球员标识。
_TeamStyle _teamStyleFor(String team, {required bool isHome}) {
  switch (team) {
    case '法国':
      return const _TeamStyle(Color(0xFF1B3A8C), Colors.white);
    case '英格兰':
      return const _TeamStyle(Color(0xFFF2F2F2), Color(0xFFC8102E));
    case '阿根廷':
      // 蓝白竖条（albiceleste）：浅蓝底 + 白色条纹，深藏号码。
      return const _TeamStyle(
          Color(0xFF75AADB), Color(0xFF0B2C57), Color(0xFFFFFFFF));
    case '西班牙':
      // 红蓝竖条：红色底 + 深蓝条纹，黄色号码。
      return const _TeamStyle(
          Color(0xFFC60B1E), Color(0xFFFFC400), Color(0xFF0B2C57));
    case '巴黎圣日耳曼':
      // 深藏底 + 红色中带。
      return const _TeamStyle(
          Color(0xFF004170), Colors.white, Color(0xFFDA291C));
    case '阿森纳':
      // 红底 + 白色竖条，示意白色袖子。
      return const _TeamStyle(
          Color(0xFFEF0107), Colors.white, Color(0xFFF2F2F2));
    case '利物浦':
      return const _TeamStyle(Color(0xFFC8102E), Colors.white);
    case '曼联':
      // 红底 + 深色条带，和利物浦的纯红区分开。
      return const _TeamStyle(
          Color(0xFFDA291C), Colors.white, Color(0xFF201A1A));
    case '测试主队':
      return const _TeamStyle(Color(0xFF2E7D5B), Colors.white);
    case '测试客队':
      return const _TeamStyle(Color(0xFF3B4A6B), Colors.white);
    default:
      return isHome
          ? const _TeamStyle(Color(0xFF2E7D5B), Colors.white)
          : const _TeamStyle(Color(0xFFF2F2F2), Color(0xFF0B1F14));
  }
}

/// 球衣上的号码与姓氏。
class _Shirt {
  const _Shirt(this.number, [this.label]);

  final String number;
  final String? label;
}

/// 决赛两队的球衣指定到具体球员：阿根廷 10 号梅西、西班牙 19 号亚马尔。
/// 其它场次仍按位置给默认号码，不做球员绑定。
_Shirt _shirtFor(String team, {required bool isHome}) {
  switch (team) {
    case '阿根廷':
      return const _Shirt('10', 'MESSI');
    case '西班牙':
      return const _Shirt('19', 'YAMAL');
    // 俱乐部队取队长：巴黎马尔基尼奥斯、阿森纳厄德高。
    case '巴黎圣日耳曼':
      return const _Shirt('5', 'MARQUINHOS');
    case '阿森纳':
      return const _Shirt('8', 'ØDEGAARD');
    // 队长：利物浦范戴克、曼联布鲁诺·费尔南德斯。
    case '利物浦':
      return const _Shirt('4', 'VAN DIJK');
    case '曼联':
      return const _Shirt('8', 'FERNANDES');
    case '法国':
      return const _Shirt('10', 'MBAPPÉ');
    case '英格兰':
      return const _Shirt('9', 'KANE');
    default:
      return _Shirt(isHome ? '10' : '7');
  }
}

/// 联赛徽记：英超的对决用英超标记，其余仍用奖杯。
_Club? _leagueBadgeFor(MatchInfo match) {
  if (match.home == '利物浦' && match.away == '曼联') {
    return const _Club('PL', Color(0xFF38003C), Color(0xFF00FF85));
  }
  return null;
}

/// 季军赛的奖杯用铜色。
///
/// 场次数据里没有赛事阶段字段，所以先按对阵识别这场季军赛；
/// 以后契约补上 stage 时改为读字段，不要继续堆对阵判断。
bool _isBronzeTrophy(MatchInfo match) =>
    match.id.contains('third') ||
    (match.home == '法国' && match.away == '英格兰');

// ---------------------------------------------------------------------------
// 3. 比赛房间（3 秒内可见：比赛、状态、模式、结束）
// ---------------------------------------------------------------------------

class RoomPage extends StatefulWidget {
  const RoomPage({
    super.key,
    required this.match,
    required this.session,
    this.resumed = false,
    this.initialSnapshot,
    this.snapshotStore,
    this.capabilityPlatform,
    this.announcer,
    this.stageController,
    this.replayClient,
    this.deliveryFetcher,
    this.deliveryAck,
  });

  final MatchInfo match;
  final SessionInfo session;

  /// 是否由续接进入：界面需要说明"已恢复"且不重放旧内容。
  final bool resumed;

  /// 已读取的公开快照；作为同步器的起点，首帧不退回去说"暂不可确认"。
  final SnapshotInfo? initialSnapshot;

  /// CP6b：测试注入的同步器。生产环境为空，由房间页自己建。
  final SnapshotStore? snapshotStore;

  /// CP6c：测试注入的能力探测平台；生产环境按平台条件导入。
  final CapabilityPlatform? capabilityPlatform;

  /// CP6d：测试注入的播报器；生产环境由房间页建一个接到语义服务的。
  final Announcer? announcer;

  /// 测试注入的舞台控制器；生产环境为空，由房间页按本场会话创建。
  final StageController? stageController;

  /// 启动回放用的 HTTP 客户端；测试注入，生产用默认客户端。
  final http.Client? replayClient;


  /// 投递列表与送达核对；测试注入，生产走 director。
  final Future<List<ProactiveAction>> Function(String sessionId)? deliveryFetcher;
  final Future<bool> Function(String sessionId, ProactiveAction action)?
      deliveryAck;

  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> with WidgetsBindingObserver {
  late SessionInfo _session = widget.session;
  /// 比赛时钟：倍速与总时长来自服务端响应；缺失则不显示。
  double? _clockSpeed;
  int? _clockTotalMinutes;
  DateTime? _clockStartedAt;
  double _clockBaseMinutes = 0;
  Timer? _clockTicker;

  /// 本场是否有回放在跑：进场时查一次，决定比分展示与按钮文案。
  bool _resumeAvailable = false;

  /// CP6a：界面上唯一的模式词。由会话初始状态推断，之后由用户选择。
  late PresentationMode _presentationMode = inferPresentationMode(
    quiet: widget.session.quiet,
  );

  /// 用户是否已经手动选过模式；选过就不再被舞台加载结果覆盖。
  final bool _modeChosen = false;

  /// CP6b：事实与同步状态由同步器统一驱动（轮询 + 版本比对 + 跳号重取）。
  /// 生命周期跟着房间页走：进房启动、离开释放。
  late final SnapshotStore _snapshots =
      widget.snapshotStore ??
      SnapshotStore(
        matchId: widget.match.id,
        baseUrl: kFactsBase,
        initial: widget.initialSnapshot,
      );

  SnapshotInfo? get _snapshot => _snapshots.snapshot;

  /// 房间里展示的比分。
  ///
  /// 进来的是「回放」场次：快照版本还没前进之前，界面从 0:0 开始，
  /// 不把已经确认的终场比分直接搬到房间里。等回放推送新的快照版本，
  /// 再显示那时的真实比分。结束语（_fallbackRecap）仍用快照里的真实比分。
  (int?, int?) get _displayScore {
    final snap = _snapshot;
    if (snap == null) return (0, 0);
    // 有回放在跑：显示当前已确认比分，与续接的时钟对齐。
    if (_resumeAvailable) return (snap.scoreHome, snap.scoreAway);
    final base = _baselineVersion;
    if (base == null || snap.version <= base) return (0, 0);
    return (snap.scoreHome, snap.scoreAway);
  }

  /// 进房时看到的第一份快照版本：它及之前的内容一律按 0:0 展示。
  int? _baselineVersion;

  /// RT：实时通道只承担传输；事实仍以快照版本为准。
  RealtimeClient? _realtime;
  /// 快照里的运营安全开关：声音暂停时本场不再自动出声，文字照常。
  bool get _safetyVoicePaused => _snapshot?.safety.voice ?? false;

  bool _greetingSpoken = false;

  /// 进房就念欢迎语；浏览器拦下自动播放时，留到第一次触摸再试。
  ///
  /// 先解锁播放器再合成；如果第一段没有真正出声（自动播放被拦），
  /// 把 _greetingSpoken 复位，由第一次手势重试。同一场只念一次。
  Future<void> _speakGreeting() async {
    if (_greetingSpoken) return;
    if (!mounted || _session.ended || _session.quiet || _session.textOnly) return;
    final panel = _askKey.currentState;
    if (panel == null) return;
    panel.unlockAudio();
    _greetingSpoken = true;
    final played = await panel.speakGreeting(
      _greetingText,
      turnId: 'greeting-${_session.id}',
      controlVersion: _session.controlVersion,
      factVersion: _snapshot?.version ?? 0,
    );
    if (!played && mounted) {
      _greetingSpoken = false;
    }
  }

  /// 进房的第一句话：气泡显示与语音说的是同一句。
  String get _greetingText =>
      '嗨，我是${_stage.config.currentCharacter.name}。第一次一起看球，先看着。';

  /// CP6c：能力探测与降级级别。探测只在用户想用时发生（design D1）。
  late final CapabilityProbe _probe = CapabilityProbe(
    platform: widget.capabilityPlatform,
  );
  CapabilityState? _micState;

  /// CP6d：受控播报。只有五类变化会主动念出来（design D2）。
  late final Announcer _announcer =
      widget.announcer ??
      Announcer(
        sink: (message) {
          // 播报推迟到帧后：initState 期间取 View 会命中"依赖尚未完成"断言。
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            unawaited(
              SemanticsService.sendAnnouncement(
                View.of(context),
                message,
                TextDirection.ltr,
              ),
            );
          });
        },
      );
  String? _announcedCorrection;
  bool _announcedDegradation = false;

  /// 只向更保守方向前进的客户端级别；用户主动恢复时可回落重算（design D6）。
  ClientLevel _level = ClientLevel.d0;

  ClientLevel get clientLevel => _level;

  void _onSnapshotsChanged() {
    if (!mounted) return;
    // 进房时的第一份快照是基线，界面先按 0:0，等新版本再显示比分。
    // 回放前重置会让版本从 1 重新开始：基线跟着下调，否则整场都涨不过旧基线。
    final seen = _snapshots.snapshot?.version;
    if (seen != null) {
      final base = _baselineVersion;
      if (base == null || seen < base) _baselineVersion = seen;
    }
    _recomputeLevel();
    _announceCorrection();
    setState(() {});
  }

  /// 实时状态只影响传输；事实仍靠快照轮询。
  ///
  /// 事实更新目前不走实时推送，连接成功后不能停轮询，否则比分会停在旧版本。
  void _onRealtimeStatus(RealtimeStatus status) {
    if (!mounted) return;
    if (status == RealtimeStatus.unavailable ||
        status == RealtimeStatus.closed) {
      _snapshots.resumePolling();
    }
  }

  /// 更正到达时播报一次；同一段说明不重复念。
  void _announceCorrection() {
    final notice = _snapshots.correctionNotice;
    if (notice == null || notice == _announcedCorrection) return;
    _announcedCorrection = notice;
    _announcer.say(AnnouncementKind.factCorrection, notice);
  }

  /// 由模式、连接、失败次数与舞台能力派生级别，并只向保守方向合并。
  void _recomputeLevel({bool userAction = false}) {
    if (userAction) _level = ClientLevel.d0;
    _level = moreConservative(
      _level,
      deriveClientLevel(
        mode: _presentationMode,
        syncState: _snapshots.state,
        consecutiveFailures: _snapshots.consecutiveFailures,
        stageCapability: _probe.stateOf(CapabilityKey.stage),
        deleted: _deleted,
      ),
    );
    // 严重降级只播报一次，恢复由用户触发后才有下一次。
    if (_level.isAtLeastD2 && !_announcedDegradation) {
      _announcedDegradation = true;
      _announcer.say(AnnouncementKind.severeDegradation, _level.note);
    }
    // 用户没选过模式时才收敛到文字优先；选过的只停能力（design D5）。
    final collapsed = modeAfterDegradation(
      current: _presentationMode,
      chosenByUser: _modeChosen,
      level: _level,
    );
    if (collapsed != _presentationMode) _presentationMode = collapsed;
  }

  String? _status;
  bool _busy = false;
  bool _deleted = false;

  /// PR-1：主动提醒轮询与展示。只展示服务端模板文案，不触发声音。
  Timer? _proactiveTimer;
  // 终场结语播完 10 秒后把左上角状态改成「已结束」。
  bool _matchEndedShown = false;

  /// 回放控制：默认「点击回放」，点击后「进行中」，终场结语播完变「已结束」。
  _ReplayPhase _replay = _ReplayPhase.idle;
  Timer? _matchEndTimer;
  final List<_BubbleItem> _bubbleQueue = [];
  String? _bubbleText;

  bool _bubbleBusy = false;
  final Set<String> _proactiveSeen = {};

  /// 语音采用后，用这个 key 把文字送进文字提问入口。
  final GlobalKey<AskPanelState> _askKey = GlobalKey<AskPanelState>();

  /// 播放状态上报复用同一个客户端；director 不可达时播放会失败关闭。
  late final PlaybackReporter _playbackReporter = HttpPlaybackReporter(
    baseUrl: kDirectorBase,
  );

  /// CP5a：舞台可见性。首次进入默认静态；隐藏本地先生效。
  late final StageController _stage = widget.stageController ??
      StageController(
        sessionId: _session.id,
        baseUrl: kDirectorBase,
        initial: StageConfig.fallback(_session.id),
      );

  /// 角色身后的背景。只在本场内存里，刷新回到默认。
  StageScene _stageScene = StageScene.defaultScene;

  void _onStageChanged() {
    if (mounted) setState(() {});
  }

  /// 共享显示与会话结束时，舞台强制收敛，不给切换入口。
  StageVisibility get _effectiveStage {
    if (_session.ended) return StageVisibility.closed;
    return _stage.visibility;
  }

  /// 离开房间时释放舞台；已结束的会话直接置为本场关闭。
  ///
  /// 顺序不能反：disposeSession 会通知监听者，此时 Element 还在拆，
  /// 先 setState 会命中 defunct 断言，所以先摘监听再置关闭。
  void _startProactivePolling() {
    _proactiveTimer?.cancel();
    // 主动提醒看会话授权；回放解说以「用户点了回放」为授权。
    if (_session.ended) return;
    if (!_session.allowProactive && _replay == _ReplayPhase.idle) return;
    _proactiveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_pollProactive());
    });
    unawaited(_pollProactive());
  }

  Future<void> _pollProactive() async {
    if (!mounted || _session.ended) {
      return;
    }
    // 主动提醒要会话授权；回放解说以「用户点了回放」为授权。
    final commentaryMode = _replay != _ReplayPhase.idle;
    if (!_session.allowProactive && !commentaryMode) {
      return;
    }
    final actions = widget.deliveryFetcher != null
        ? await widget.deliveryFetcher!(_session.id)
        : await fetchDeliveries(_session.id, baseUrl: kDirectorBase);
    // 服务端按创建时间倒序返回；播报要按发生顺序，从最早的开始。
    final ordered = [...actions]
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.actionId.compareTo(b.actionId);
      });
    for (final a in ordered) {
      if (a.intent != 'key_fact' || a.state != 'queued') continue;
      final copy = a.copy?.trim() ?? '';
      if (copy.isEmpty || _proactiveSeen.contains(a.actionId)) continue;
      _proactiveSeen.add(a.actionId);
      final delivered = widget.deliveryAck != null
          ? await widget.deliveryAck!(_session.id, a)
          : await deliverAction(_session.id, a, baseUrl: kDirectorBase);
      if (!delivered || !mounted) continue;
      _bubbleQueue.add(_BubbleItem(
        copy: copy,
        actionId: a.actionId,
        controlVersion: _session.controlVersion,
        factVersion: a.factVersion,
      ));
      unawaited(_pumpBubble());
    }
  }

  /// 事件气泡一次只显示一条：人物把当前这条播完，才切到下一条。
  Future<void> _pumpBubble() async {
    if (_bubbleBusy) return;
    _bubbleBusy = true;
    try {
      while (mounted && !_session.ended && _bubbleQueue.isNotEmpty) {
        final item = _bubbleQueue.removeAt(0);
        setState(() => _bubbleText = item.copy);
        final panel = _askKey.currentState;
        final canSpeak = !_session.quiet && !_session.textOnly && panel != null;
        if (canSpeak) {
          await panel.speakSystemText(
            item.copy,
            turnId: 'proactive-${item.actionId}',
            controlVersion: item.controlVersion,
            factVersion: item.factVersion,
          );
        } else {
          // 不出声时也给这一条留出阅读时间，不闪一下就换。
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        // 结语播完再等 10 秒，才把左上角从「进行中」改成「已结束」。
        if (!_matchEndedShown && isFinalWhistleCopy(item.copy)) {
          _matchEndTimer?.cancel();
          _matchEndTimer = Timer(const Duration(seconds: 10), () {
            if (mounted) {
              setState(() {
                _matchEndedShown = true;
                _replay = _ReplayPhase.ended;
              });
            }
          });
        }
      }
    } finally {
      _bubbleBusy = false;
    }
  }

  @override
  void dispose() {
    _proactiveTimer?.cancel();
    _matchEndTimer?.cancel();
    _stage.removeListener(_onStageChanged);
    if (_session.ended) _stage.disposeSession();
    _stage.dispose();
    WidgetsBinding.instance.removeObserver(this);
    // RT：先断实时连接，再释放同步器。
    _realtime?.dispose();
    // CP6b：离开房间就停轮询，不留下未取消的计时器。
    _clockTicker?.cancel();
    _snapshots.removeListener(_onSnapshotsChanged);
    _snapshots.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // 恢复或进入时同步低动态偏好，避免界面与账号状态不一致
    kLowMotion.value = widget.session.lowMotion;
    // CP6b：同步器自己读第一次再轮询；已结束的会话不再请求快照。
    _snapshots.addListener(_onSnapshotsChanged);
    if (_session.ended) {
      _snapshots.markEnded();
    } else {
      _snapshots.start();
      // RT：能力未开启时静默使用轮询；连接成功后暂停轮询。
      _realtime = RealtimeClient(
        sessionId: _session.id,
        gatewayBase: kGatewayBase,
        onSnapshot: (snapshot) => _snapshots.applyRealtime(snapshot),
        onStatusChanged: _onRealtimeStatus,
        onGap: () => _snapshots.refresh(),
      );
      unawaited(_realtime!.start());
    }
    // PR-1：仅在用户授权、个人显示且未结束时轮询主动提醒。
    _startProactivePolling();
    if (!_session.ended) {
      unawaited(_loadReplayStatus());
    }
    // 默认开声音时，进房后立刻念第一句话；安静、仅文字或已结束不出声。
    // 浏览器若拦截自动播放，第一次触摸/点击时会自动重试。
    if (!_session.textOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_speakGreeting());
      });
    }
    // CP5a：舞台可见性首次读取；失败时保持默认 static。
    // CP6a：读完后按可见性校准模式，避免重进房间时界面与实际呈现不一致。
    unawaited(_syncModeFromStage());
    _stage.addListener(_onStageChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  /// 后台恢复：先核对本场与快照，再尝试续接；不自动重开声音。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!mounted || _session.ended || _deleted) return;
    unawaited(_snapshots.refresh());
    unawaited(_realtime?.retry());
  }

  /// 读取舞台配置，并在用户没有手动选过模式时与之对齐。
  ///
  /// 场景：用户选过「文字优先」后舞台持久化为 hidden，重进房间时
  /// `quiet` 仍是 true；只按会话推断会显示「安静陪看」，与实际不符。
  Future<void> _syncModeFromStage() async {
    final result = await _stage.configureStage();
    if (!mounted || _modeChosen) return;
    if (_session.ended) return;
    if (result != StageResult.applied && result != StageResult.ignoredStale) {
      return;
    }
    final reconciled = presentationModeForVisibility(_stage.visibility);
    if (reconciled != null && reconciled != _presentationMode) {
      setState(() => _presentationMode = reconciled);
    }
  }

  /// 本场结束的固定降级收束；不编造事件。
  String _fallbackRecap() {
    final home = _snapshot?.scoreHome;
    final away = _snapshot?.scoreAway;
    if (home != null && away != null) {
      return '本场结束了。比分 $home:$away。';
    }
    return '本场结束了。';
  }

  /// 点击回放：经 gateway 的会话入口启动本场回放。
  ///
  /// 200 与 409（已经在跑）都进入「进行中」；其它结果回到「点击回放」并提示。
  /// 管理令牌留在服务端，客户端只带会话头。
  Future<void> _startReplay() async {
    if (_replay != _ReplayPhase.idle) return;
    final client = widget.replayClient ?? http.Client();
    try {
      final resp = await client
          .post(
            Uri.parse(
                '$kGatewayBase/v1/watch-sessions/${_session.id}/replay'),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: '{}',
          )
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (resp.statusCode == 200 || resp.statusCode == 409) {
        setState(() => _replay = _ReplayPhase.playing);
        _applyReplayClock(resp.body, alreadyRunning: resp.statusCode == 409);
        // 点了回放就开始接收解说投递。
        _startProactivePolling();
        // 只有新启动的回放才要开场白；409（已经在跑）不重复生成。
        if (resp.statusCode == 200) {
          unawaited(_requestReplayOpening(_readString(resp.body, 'replay_id')));
        }
        return;
      }
      _replayStartFailed();
    } catch (_) {
      _replayStartFailed();
    } finally {
      if (widget.replayClient == null) client.close();
    }
  }

  /// 进场时查询本场是否有回放在跑；失败按「没有在跑」处理，不阻塞进场。
  Future<void> _loadReplayStatus() async {
    final client = widget.replayClient ?? http.Client();
    try {
      final resp = await client.get(
        Uri.parse('$kGatewayBase/v1/watch-sessions/${_session.id}/replay'),
        headers: {'X-Watch-Session': _session.id},
      ).timeout(const Duration(seconds: 1));
      if (!mounted || resp.statusCode != 200) return;
      final body = jsonDecode(resp.body);
      if (body is Map<String, dynamic> && body['running'] == true) {
        setState(() => _resumeAvailable = true);
      }
    } catch (_) {
      // 查询失败：保持默认展示。
    } finally {
      if (widget.replayClient == null) client.close();
    }
  }

  /// 回放真正开始后，请 director 生成一句开场白；失败不影响回放。
  ///
  /// 共享显示不生成；安静模式仍生成，气泡出现但不念，由气泡队列决定。
  Future<void> _requestReplayOpening(String? replayId) async {
    if (replayId == null || replayId.isEmpty) return;
    if (_session.displayMode != 'personal') return;
    final client = widget.replayClient ?? http.Client();
    try {
      await client
          .post(
            Uri.parse(
                '$kDirectorBase/v1/watch-sessions/${_session.id}/replay-opening'),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: jsonEncode({'replay_id': replayId}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 开场白失败就少一句，不阻塞回放与事件解说。
    } finally {
      if (widget.replayClient == null) client.close();
    }
  }

  /// 从回放启动响应里取出倍速与总时长；缺字段就不显示时钟，不猜。
  void _applyReplayClock(String body, {required bool alreadyRunning}) {
    final speed = _readNum(body, 'speed')?.toDouble();
    final total = _readNum(body, 'duration_minutes')?.toDouble();
    if (speed == null || speed <= 0 || total == null || total <= 0) {
      return;
    }
    final elapsed = alreadyRunning ? (_readNum(body, 'elapsed_minutes') ?? 0) : 0;
    _clockTicker?.cancel();
    setState(() {
      _clockSpeed = speed;
      _clockTotalMinutes = total.toInt();
      _clockBaseMinutes = elapsed.toDouble();
      _clockStartedAt = DateTime.now();
    });
    _clockTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  /// 当前应显示的比赛时间；不满足显示条件时返回 null。
  String? get _clockLabel {
    final speed = _clockSpeed;
    final total = _clockTotalMinutes;
    final started = _clockStartedAt;
    if (speed == null || total == null || started == null) return null;
    if (_replay != _ReplayPhase.playing || _session.ended || _matchEndedShown) {
      return null;
    }
    final elapsedSeconds = DateTime.now().difference(started).inMilliseconds / 1000.0;
    var minutes = _clockBaseMinutes + elapsedSeconds * speed;
    if (minutes < 0) minutes = 0;
    if (minutes > total) minutes = total.toDouble();
    final whole = minutes.floor();
    final seconds = ((minutes - whole) * 60).floor();
    final mm = whole.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  num? _readNum(String body, String key) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final v = decoded[key];
        if (v is num) return v;
      }
    } catch (_) {
      // 响应体不是 JSON 时按「没有字段」处理。
    }
    return null;
  }

  String? _readString(String body, String key) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final v = decoded[key];
        if (v is String) return v;
      }
    } catch (_) {
      // 响应体不是 JSON 时按「没有字段」处理。
    }
    return null;
  }

  void _replayStartFailed() {
    if (!mounted) return;
    setState(() => _replay = _ReplayPhase.idle);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('回放暂时无法启动，请稍后再试')),
    );
  }

  Future<void> _endSession() async {
    if (_busy || _session.ended) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      {
        setState(() => _status = '正在整理本场…');
        String text;
        try {
          final recap = await fetchRecap(_session.id, baseUrl: kCompanionBase);
          text = recap.text;
        } catch (_) {
          text = _fallbackRecap();
        }
        if (!mounted) return;
        setState(() => _status = null);
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => RecapDialog(
            text: text,
            onSave: () => saveRecap(
              widget.match.id,
              sessionId: _session.id,
              text: text,
              gatewayBase: kGatewayBase,
            ),
          ),
        );
        if (!mounted) return;
      }
      await _endSessionRemote();
      if (!mounted) return;
      // 结束本场后直接回列表：不再停留在已结束的房间。
      setSessionParam(null);
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MatchListPage()),
        (route) => false,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endSessionRemote() async {
    try {
      final response = await http
          .post(
            Uri.parse('$kGatewayBase/v1/watch-sessions/${_session.id}/end'),
            headers: {'X-Watch-Session': _session.id},
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final updated = SessionInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        if (!mounted) return;
        // CP6b：本场结束后不再请求快照，状态停在"已结束 · 不再更新比赛信息"。
        _snapshots.markEnded();
        _proactiveTimer?.cancel();
        _proactiveTimer = null;
        _announcer.say(AnnouncementKind.sessionEnded, '本场已结束，不会继续主动回应。');
        setState(() => _session = updated);
        return;
      }
      setState(() => _status = '暂时无法结束，请稍后再试。');
    } catch (_) {
      setState(() => _status = '暂时无法结束，请稍后再试。');
    }
  }

  /// 语音入口此刻不能用的原因；能用时为空（CP6c 任务 2.4）。
  String? get _voiceDisabledReason {
    if (_session.ended) return '本场已结束，语音入口已关闭。';
    if (_micState == CapabilityState.notSupported) {
      return capabilityCopy(
        CapabilityKey.microphone,
        CapabilityState.notSupported,
      );
    }
    if (!_level.allowsVoice) return '当前网络或资源状况不允许语音；文字仍可用。';
    return null;
  }

  void _onMicCapability(CapabilityState state) {
    if (!mounted) return;
    setState(() => _micState = state);
  }

  /// 删除本场数据：先说明影响范围，再执行（38 号 §6.2）。
  Future<void> _deleteSession() async {
    if (_busy || _deleted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除本场数据？'),
        content: const Text(
          '将删除：本场会话记录与控制设置。\n'
          '保留：一条"删除已执行"的记录（不含比赛内容），用于防止内容被重新引用。\n'
          '删除后无法恢复，后续也不再引用。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('$kPrivacyBase/v1/privacy/deletions'),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: jsonEncode({'session_id': _session.id}),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        // 会话已不存在，地址栏参数一并清除，避免刷新后徒劳查找
        setSessionParam(null);
        if (!mounted) return;
        // CP6b：删除后停止轮询，不再读写本场任何状态。
        _snapshots.markEnded();
        setState(() {
          _deleted = true;
          _status = '本场数据已删除，不会再被引用。';
        });
        return;
      }
      setState(() => _status = '暂时无法完成删除，请稍后再试。');
    } catch (_) {
      setState(() => _status = '暂时无法完成删除，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 房间菜单：结束与返回放在屏幕中间的弹窗里，不占常驻界面。
  /// 房间菜单：结束与返回放在屏幕中间的弹窗里，不占常驻界面。
  Future<void> _showRoomMenu() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _RoomMenuDialog(
        status: _status,
        ended: _session.ended,
        busy: _busy,
        onEnd: () {
          Navigator.of(ctx).pop();
          unawaited(_endSession());
        },
        onLeave: () {
          Navigator.of(ctx).pop();
          setSessionParam(null);
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const MatchListPage()),
            (route) => false,
          );
        },
        onDelete: _session.ended && !_deleted
            ? () {
                Navigator.of(ctx).pop();
                unawaited(_deleteSession());
              }
            : null,
      ),
    );
  }

  /// 角色入口只在有画面时出现：隐藏或结束后没有画面可换。
  bool get _canSwitchCharacter {
    final vis = _effectiveStage;
    return !_session.ended &&
        (vis == StageVisibility.static_ || vis == StageVisibility.compact) &&
        _stage.config.characters.isNotEmpty;
  }

  /// 更换角色：以文字列出清单与当前选中项，切换后立即生效。
  Future<void> _showCharacterPicker() async {
    final config = _stage.config;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => _CharacterPickerDialog(config: config),
    );
    if (picked == null || !mounted) return;
    await _stage.selectCharacter(picked);
  }

  /// 左侧三条横杠：只列画面相关的两个动作，不混入结束或删除。
  Future<void> _showChangeMenu() async {
    final action = await showDialog<_ChangeAction>(
      context: context,
      builder: (ctx) => _ChangeMenuDialog(
        canSwitchCharacter: _canSwitchCharacter,
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _ChangeAction.character:
        await _showCharacterPicker();
      case _ChangeAction.stage:
        await _showScenePicker();
    }
  }

  /// 更换舞台背景：只看画面，不写服务端；切换立即生效。
  Future<void> _showScenePicker() async {
    final picked = await showDialog<StageScene>(
      context: context,
      builder: (ctx) => _ScenePickerDialog(current: _stageScene),
    );
    if (picked == null || !mounted || picked == _stageScene) return;
    setState(() => _stageScene = picked);
  }

  /// 舞台占位：由级别与模式决定可见性和能否渲染 Live2D。
  Widget _stageWidget() {
    final visibility = _level.showsStage
        ? _effectiveStage
        : (_session.ended ? StageVisibility.closed : StageVisibility.hidden);
    final degradation = _stage.config.degradation;
    final canRenderLive2D =
        (visibility == StageVisibility.static_ ||
            visibility == StageVisibility.compact) &&
        degradation != 'D3';
    if (canRenderLive2D) {
      final config = _stage.config;
      return CharacterStage(
        characterId: config.characterId,
        characters: config.characters,
        portraitBuilder: (modelPath, onFailed) => Live2DPortrait(
          modelPath: modelPath,
          scene: _stageScene,
          onLoadFailed: onFailed,
        ),
      );
    }
    return StagePlaceholder(
      visibility: visibility,
      state: _stage.config.state,
      degradation: degradation,
      statusLine: _session.ended ? '本场已经结束。' : '这场我在，按你的节奏看。',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = widget.match;


    // 已删除：不再展示任何会话派生信息（控制版本、开关），只保留结果与出口
    if (_deleted) {
      return Scaffold(
        appBar: AppBar(title: const Text('本场')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('本场数据已删除', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const Text('不会再被引用，也无法恢复。你可以返回列表重新选一场。'),
                    const SizedBox(height: 24),
                    TextButton(
                      onPressed: () {
                        setSessionParam(null);
                        Navigator.of(context).pushAndRemoveUntil(
                          MaterialPageRoute(
                            builder: (_) => const MatchListPage(),
                          ),
                          (route) => false,
                        );
                      },
                      child: const Text('返回比赛列表'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0B0F17),
      body: Listener(
        onPointerDown: (_) => unawaited(_speakGreeting()),
        child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ScoreRail(
                  home: m.home,
                  away: m.away,
                  homeScore: _displayScore.$1,
                  awayScore: _displayScore.$2,
                  onMenu: () => unawaited(_showRoomMenu()),
                  onChange: _session.ended
                      ? null
                      : () => unawaited(_showChangeMenu()),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        flex: 9,
                        child: _HeroStage(
                          home: m.home,
                          away: m.away,
                          homeScore: _displayScore.$1,
                          awayScore: _displayScore.$2,
                          replayPhase: _replay,
                          resumeAvailable: _resumeAvailable,
                          onReplayTap: () => unawaited(_startReplay()),
                          speaker: _stage.config.currentCharacter.name,
                          bubble: _bubbleText ?? _greetingText,
                          stage: _stageWidget(),
                          ended: _session.ended,
                          clockLabel: _clockLabel,
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // 草皮：房间底部就是球场的一角。
                            Image.asset(
                              'assets/stage/pitch_wide.jpg',
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              excludeFromSemantics: true,
                            ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0xD9285A37),
                                    Color(0xCC1D4527),
                                  ],
                                ),
                              ),
                            ),
                            const Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              child: SizedBox(
                                height: 1.5,
                                child: ColoredBox(color: Color(0x66FFFFFF)),
                              ),
                            ),
                            const Positioned.fill(
                              child: CustomPaint(
                                painter: PitchStripPainter(
                                  lineColor: Color(0x99FFFFFF),
                                  stripeColor: Color(0x1AFFFFFF),
                                  stripeWidth: 52,
                                ),
                              ),
                            ),
                            FocusTraversalGroup(
                              policy: OrderedTraversalPolicy(),
                              child: RoomShell(
                              child: SingleChildScrollView(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 16, 16, 8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SemanticSection(
                                      section: RoomSection.conversation,
                                      label: '文字提问',
                                      child: AskPanel(
                                        key: _askKey,
                                        sessionId: _session.id,
                                        baseUrl: kCompanionBase,
                                        sessionEnded: _session.ended,
                                        voiceAllowed: !_session.textOnly &&
                                            _level.allowsAutoAudio &&
                                            !_safetyVoicePaused,
                                        voiceStopReason: 'voice_off',
                                        controlVersion:
                                            _session.controlVersion,
                                        playbackReporter: _playbackReporter,
                                        onEndSession: _endSession,
                                      ),
                                    ),
                                    if (!_session.ended) ...[
                                      const SizedBox(height: 12),
                                      SemanticSection(
                                        section: RoomSection.conversation,
                                        offset: 0.3,
                                        label: '语音输入',
                                        child: VoicePanel(
                                          sessionId: _session.id,
                                          baseUrl: kVoiceBase,
                                          disabledReason: _voiceDisabledReason,
                                          probeMicrophone: () => _probe.probe(
                                              CapabilityKey.microphone),
                                          onCapabilityChanged: _onMicCapability,
                                          onAnnouncement: (kind, message) =>
                                              _announcer.say(kind, message),
                                          onAdopted: (text, voiceTurnId) {
                                            _askKey.currentState
                                                ?.prefillFromVoice(
                                              text: text,
                                              voiceTurnId: voiceTurnId,
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}

/// 本场操作：深色球场卡片，只放结束、返回与删除。
class _RoomMenuDialog extends StatelessWidget {
  const _RoomMenuDialog({
    required this.status,
    required this.ended,
    required this.busy,
    required this.onEnd,
    required this.onLeave,
    this.onDelete,
  });

  final String? status;
  final bool ended;
  final bool busy;
  final VoidCallback onEnd;
  final VoidCallback onLeave;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF12301F), Color(0xFF08130C)],
            ),
            border: Border.all(color: const Color(0x2EFFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: PitchLinesPainter()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E2A1B),
                            border: Border.all(
                              color: const Color(0xFF3F7A57),
                              width: 1.4,
                            ),
                          ),
                          child: const Icon(
                            Icons.sports_soccer,
                            size: 28,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '本场操作',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 3,
                        ),
                      ),
                      if (status != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          status!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xCCFFFFFF),
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: ended || busy ? null : onEnd,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF0B1F14),
                          disabledBackgroundColor: const Color(0x33FFFFFF),
                          disabledForegroundColor: const Color(0x66FFFFFF),
                          minimumSize: const Size.fromHeight(48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('结束本场'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: onLeave,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xCCFFFFFF),
                          minimumSize: const Size.fromHeight(48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: Color(0x33FFFFFF)),
                          ),
                          textStyle: const TextStyle(fontSize: 15),
                        ),
                        child: const Text('返回比赛列表'),
                      ),
                      if (onDelete != null) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: onDelete,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFF0938A),
                            minimumSize: const Size.fromHeight(48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: const BorderSide(color: Color(0x26FFFFFF)),
                            ),
                            textStyle: const TextStyle(fontSize: 15),
                          ),
                          child: const Text('删除本场数据'),
                        ),
                      ],
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0x99FFFFFF),
                        ),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 更换舞台：深色球场卡片，选角色身后的背景。
class _ScenePickerDialog extends StatelessWidget {
  const _ScenePickerDialog({required this.current});

  final StageScene current;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF12301F), Color(0xFF08130C)],
            ),
            border: Border.all(color: const Color(0x2EFFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: PitchLinesPainter()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E2A1B),
                            border: Border.all(
                              color: const Color(0xFF3F7A57),
                              width: 1.4,
                            ),
                          ),
                          child: const Icon(
                            Icons.stadium_outlined,
                            size: 28,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '更换舞台',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final scene in StageScene.values)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            selected: scene == current,
                            selectedTileColor: const Color(0x1F7BC47F),
                            leading: ClipOval(
                              child: Image.asset(
                                scene.asset,
                                width: 38,
                                height: 38,
                                fit: BoxFit.cover,
                                excludeFromSemantics: true,
                              ),
                            ),
                            title: Text(
                              scene.label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                              ),
                            ),
                            trailing: scene == current
                                ? const Icon(
                                    Icons.check,
                                    color: Color(0xFF7BC47F),
                                  )
                                : null,
                            onTap: () => Navigator.of(context).pop(scene),
                          ),
                        ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xCCFFFFFF),
                        ),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 更换角色：深色球场卡片，列出可切换的角色与当前选中项。
class _CharacterPickerDialog extends StatelessWidget {
  const _CharacterPickerDialog({required this.config});

  final StageConfig config;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF12301F), Color(0xFF08130C)],
            ),
            border: Border.all(color: const Color(0x2EFFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: PitchLinesPainter()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0E2A1B),
                            border: Border.all(
                              color: const Color(0xFF3F7A57),
                              width: 1.4,
                            ),
                          ),
                          child: const JerseyGlyph(
                            color: Colors.white,
                            numberColor: Colors.white,
                            number: '10',
                            width: 30,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '更换角色',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final c in config.characters)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            selected: c.id == config.characterId,
                            selectedTileColor: const Color(0x1F7BC47F),
                            leading: _CharacterAvatar(name: c.name),
                            title: Text(
                              c.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                              ),
                            ),
                            trailing: c.id == config.characterId
                                ? const Icon(
                                    Icons.check,
                                    color: Color(0xFF7BC47F),
                                  )
                                : null,
                            onTap: () => Navigator.of(context).pop(c.id),
                          ),
                        ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xCCFFFFFF),
                        ),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 角色首字头像：圆形，避免额外加载角色立绘。
class _CharacterAvatar extends StatelessWidget {
  const _CharacterAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final initial =
        name.runes.isEmpty ? '' : String.fromCharCode(name.runes.first);
    return Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF1B3B28),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Text(
        initial,
        style: const TextStyle(
          color: Color(0xFFE9F5ED),
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 画面相关的一个动作。
enum _ChangeAction { character, stage }

/// 换画面入口：只列「更换人物」与「更换舞台」。
class _ChangeMenuDialog extends StatelessWidget {
  const _ChangeMenuDialog({required this.canSwitchCharacter});

  final bool canSwitchCharacter;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0F1A13),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x33FFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '更换',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 14),
              _ChangeRow(
                icon: Icons.person_outline,
                label: '更换人物',
                enabled: canSwitchCharacter,
                onTap: () =>
                    Navigator.of(context).pop(_ChangeAction.character),
              ),
              const SizedBox(height: 8),
              _ChangeRow(
                icon: Icons.landscape_outlined,
                label: '更换舞台',
                onTap: () => Navigator.of(context).pop(_ChangeAction.stage),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xCCFFFFFF),
                ),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一行动作：图标 + 名称 + 右箭头。
class _ChangeRow extends StatelessWidget {
  const _ChangeRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? Colors.white : const Color(0x66FFFFFF);
    return Material(
      color: const Color(0x1AFFFFFF),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: color, fontSize: 15),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

/// 左侧红色比分轨：比分、双方与房间菜单入口。
class _ScoreRail extends StatelessWidget {
  const _ScoreRail({
    required this.home,
    required this.away,
    this.homeScore,
    this.awayScore,
    this.onMenu,
    this.onChange,
  });

  final String home;
  final String away;
  final int? homeScore;
  final int? awayScore;
  final VoidCallback? onMenu;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final scoreStyle = const TextStyle(
      color: white,
      fontSize: 28,
      fontWeight: FontWeight.w800,
      height: 1.05,
    );
    return Container(
      width: 48,
      color: const Color(0xFFE5422B),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            const SizedBox(height: 20),
            Text('${homeScore ?? 0}', style: scoreStyle),
            const Text('—', style: TextStyle(color: white, fontSize: 18)),
            Text('${awayScore ?? 0}', style: scoreStyle),
            const SizedBox(height: 14),
            RotatedBox(
              quarterTurns: 1,
              child: Text(
                '$home · $away',
                maxLines: 1,
                style: const TextStyle(
                  color: Color(0xCCFFFFFF),
                  fontSize: 20,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const Spacer(),
            if (onChange != null)
              IconButton(
                onPressed: onChange,
                tooltip: '更换人物或舞台',
                icon: const Icon(Icons.menu, color: Colors.white),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: IconButton(
                onPressed: onMenu,
                tooltip: '本场操作',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 房间主视觉：角色画面、左上比分条、右上现场标识、底部台词气泡。
/// 回放三态：未开始 / 进行中 / 终场。
enum _ReplayPhase { idle, playing, ended }

Color _replayDotColor(_ReplayPhase phase) {
  switch (phase) {
    case _ReplayPhase.idle:
      return const Color(0xFFFFC857); // 黄：等待点击回放
    case _ReplayPhase.playing:
      return const Color(0xFF3DDC84); // 绿：进行中
    case _ReplayPhase.ended:
      return const Color(0xFFFF6B5E); // 红：已结束
  }
}

String _replayLabel(_ReplayPhase phase, {bool resume = false}) {
  switch (phase) {
    case _ReplayPhase.idle:
      return resume ? '继续回看' : '点击回放';
    case _ReplayPhase.playing:
      return '进行中';
    case _ReplayPhase.ended:
      return '已结束';
  }
}

class _HeroStage extends StatelessWidget {
  const _HeroStage({
    required this.home,
    required this.away,
    required this.homeScore,
    required this.awayScore,
    required this.replayPhase,
    required this.resumeAvailable,
    required this.onReplayTap,
    required this.speaker,
    required this.bubble,
    required this.stage,
    required this.ended,
    this.clockLabel,
  });

  final String home;
  final String away;
  final int? homeScore;
  final int? awayScore;
  final _ReplayPhase replayPhase;
  final bool resumeAvailable;
  final VoidCallback onReplayTap;

  /// 气泡上方显示的角色名：取本场当前角色，不写死。
  final String speaker;
  final String bubble;
  final Widget stage;
  final bool ended;

  /// 右上角比赛时钟文本（MM:SS）；为空则不显示。
  final String? clockLabel;


  @override
  Widget build(BuildContext context) {
    return SemanticSection(
      section: RoomSection.stage,
      child: Container(
        color: const Color(0xFF171C26),
        child: Stack(
          children: [
            Positioned.fill(child: stage),
            Positioned(
              left: 12,
              top: 12,
              child: Semantics(
                button: replayPhase == _ReplayPhase.idle,
                label: replayPhase == _ReplayPhase.idle
                    ? '点击回放本场'
                    : '本场${_replayLabel(replayPhase)}',
                child: GestureDetector(
                  key: const Key('room-replay-pill'),
                  onTap: replayPhase == _ReplayPhase.idle ? onReplayTap : null,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xE611141B),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: _replayDotColor(replayPhase),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${_replayLabel(replayPhase, resume: resumeAvailable)} · $home ${homeScore ?? 0}—${awayScore ?? 0} $away',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (clockLabel != null)
              Positioned(
                right: 12,
                top: 12,
                child: Semantics(
                  label: '比赛第 ${clockLabel!.split(':').first} 分钟',
                  excludeSemantics: true,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xE611141B),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      clockLabel!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: const Color(0xE60F1116),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      speaker,
                      style: const TextStyle(
                          color: Color(0x99FFFFFF), fontSize: 11),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      bubble,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 终场结语的识别标记：服务端结语以「终场哨响」开头。
bool isFinalWhistleCopy(String copy) => copy.trimLeft().startsWith('终场哨响');

/// 待展示的一条事件气泡；版本在入队时固定，避免会话切换后串版本。
class _BubbleItem {
  const _BubbleItem({
    required this.copy,
    required this.actionId,
    required this.controlVersion,
    required this.factVersion,
  });

  final String copy;
  final String actionId;
  final int controlVersion;
  final int factVersion;
}
