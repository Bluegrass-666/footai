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
import 'accessibility/focus_ring.dart';
import 'accessibility/semantic_order.dart';
import 'ask/ask_panel.dart';
import 'capabilities/capability_platform.dart';
import 'capabilities/capability_probe.dart';
import 'match_room/client_degradation.dart';
import 'match_room/connection_state.dart';
import 'match_room/control_surface.dart';
import 'match_room/fact_header.dart';
import 'match_room/presentation_picker.dart';
import 'match_room/room_shell.dart';
import 'identity/ai_identity_notice.dart';
import 'match_room/proactive_client.dart';
import 'match_room/recap_api.dart';
import 'match_room/recap_dialog.dart';
import 'match_room/snapshot_store.dart';
import 'match_room/timeline_panel.dart';
import 'presentation/mode_switch.dart';
import 'presentation/presentation_mode.dart';
import 'realtime/realtime_client.dart';
import 'stage/stage_controller.dart';
import 'stage/stage_models.dart';
import 'stage/live2d_stage.dart';
import 'stage/stage_placeholder.dart';
import 'ask/playback_reporter.dart';
import 'profile_page.dart';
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

  String get kickoffLabel {
    if (timeStatus != 'confirmed' || kickoffCurrent == null) {
      return '时间待确认';
    }
    final local = kickoffCurrent!.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm 开球';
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
          title: '足球陪看（本机开发）',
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
  const EnvBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF0F4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '本机开发环境 · 演示数据，无真实赛事',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 1. 比赛列表
// ---------------------------------------------------------------------------

class MatchListPage extends StatefulWidget {
  const MatchListPage({super.key});

  @override
  State<MatchListPage> createState() => _MatchListPageState();
}

class _MatchListPageState extends State<MatchListPage> {
  Future<List<MatchInfo>>? _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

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
      _future = _load();
    });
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const EnvBanner(),
                  const SizedBox(height: 12),
                  const AiIdentityNotice(compact: true),
                  const SizedBox(height: 24),
                  Text('选择一场比赛', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 12),
                  Expanded(
                    child: FutureBuilder<List<MatchInfo>>(
                      future: _future,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Center(child: Text('正在载入比赛…'));
                        }
                        if (snapshot.hasError) {
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Text(
                                '暂时无法载入比赛。这是本机开发环境，服务可能未启动。',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: _retry,
                                child: const Text('重新载入'),
                              ),
                            ],
                          );
                        }
                        final matches = snapshot.data ?? const <MatchInfo>[];
                        if (matches.isEmpty) {
                          return const Center(child: Text('当前没有可进入的比赛。'));
                        }
                        return ListView.separated(
                          itemCount: matches.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            final m = matches[index];
                            return Card(
                              child: ListTile(
                                isThreeLine: true,
                                title: Text(m.title),
                                subtitle: Text(
                                  '状态：${m.statusLabel} · ${m.kickoffLabel}\n${m.updatedLabel}',
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => MatchEntryPage(match: m),
                                  ),
                                ),
                              ),
                            );
                          },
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
    );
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

  /// 只提醒已经看到的事件；默认关（允许提醒）。
  bool _protectSeen = false;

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
        final kinds = _entryMode == 'compact'
            ? ['goal', 'key_decision', 'substitution', 'correction']
            : ['goal', 'key_decision', 'correction'];
        final patch = await http
            .patch(
              Uri.parse(
                '$kGatewayBase/v1/watch-sessions/${session.id}/controls',
              ),
              headers: {
                'Content-Type': 'application/json',
                'X-Watch-Session': session.id,
              },
              body: jsonEncode({
                'allow_proactive': true,
                'proactive_kinds': kinds,
                'quiet': _entryMode == 'quiet',
                // 默认打开声音；部署不支持声音时保持仅文字。
                if (session.voiceCapability != 'off') 'text_only': false,
                'spoiler_mode': _protectSeen ? 'strict' : 'fast',
                'expected_version': session.controlVersion,
              }),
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
    final theme = Theme.of(context);
    final m = widget.match;
    return Scaffold(
      appBar: AppBar(title: const Text('进入前确认')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(m.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text('比赛状态：${m.statusLabel}'),
                    Text('事实状态：${_snapshot?.display ?? '暂无可用状态'}'),
                    const SizedBox(height: 12),
                    const AiIdentityNotice(),
                    const Divider(height: 32),
                    Text('选择陪看方式', style: theme.textTheme.titleMedium),
                    RadioGroup<String>(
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
                            title: const Text('安静陪看'),
                            subtitle: const Text('不主动聊天、不出声；只提醒进球和判罚'),
                          ),
                          RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            value: 'compact',
                            title: const Text('紧凑陪看'),
                            subtitle: const Text('安静的全部提醒，再加换人'),
                          ),
                        ],
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _protectSeen,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _protectSeen = v),
                      title: const Text('只提醒我已经看到的'),
                      subtitle: const Text('打开后，没看到的事件不会被主动提醒。'),
                    ),
                    const SizedBox(height: 8),
                    const Text('随时可以结束本场，结束不会被追问原因。'),
                    const SizedBox(height: 8),
                    const Text('本场有明确期限：长时间无互动或到达上限后会结束，不会重放内容。'),
                    const SizedBox(height: 16),
                    if (_status != null) ...[
                      Text(_status!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                    ],
                    SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _enter,
                        child: const Text('进入陪看'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('返回比赛列表'),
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

  @override
  State<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends State<RoomPage> with WidgetsBindingObserver {
  late SessionInfo _session = widget.session;

  /// CP6a：界面上唯一的模式词。由会话初始状态推断，之后由用户选择。
  late PresentationMode _presentationMode = inferPresentationMode(
    quiet: widget.session.quiet,
  );

  /// 用户是否已经手动选过模式；选过就不再被舞台加载结果覆盖。
  bool _modeChosen = false;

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
  SyncState get _syncState => _snapshots.state;

  /// RT：实时通道只承担传输；事实仍以快照版本为准。
  RealtimeClient? _realtime;
  RealtimeStatus _realtimeStatus = RealtimeStatus.connecting;

  /// 快照里的运营安全开关：声音暂停时本场不再自动出声，文字照常。
  bool get _safetyVoicePaused => _snapshot?.safety.voice ?? false;

  /// CP6c：能力探测与降级级别。探测只在用户想用时发生（design D1）。
  late final CapabilityProbe _probe = CapabilityProbe(
    platform: widget.capabilityPlatform,
  );
  CapabilityState? _audioState;
  CapabilityState? _micState;
  bool _soundBusy = false;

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
    _recomputeLevel();
    _announceCorrection();
    setState(() {});
  }

  /// 实时状态只影响传输；事实仍靠快照轮询。
  ///
  /// 事实更新目前不走实时推送，连接成功后不能停轮询，否则比分会停在旧版本。
  void _onRealtimeStatus(RealtimeStatus status) {
    if (!mounted) return;
    setState(() => _realtimeStatus = status);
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
  final List<String> _proactiveMessages = [];
  final Set<String> _proactiveSeen = {};

  /// 语音采用后，用这个 key 把文字送进文字提问入口。
  final GlobalKey<AskPanelState> _askKey = GlobalKey<AskPanelState>();

  /// 播放状态上报复用同一个客户端；director 不可达时播放会失败关闭。
  late final PlaybackReporter _playbackReporter = HttpPlaybackReporter(
    baseUrl: kDirectorBase,
  );

  /// CP5a：舞台可见性。首次进入默认静态；隐藏本地先生效。
  late final StageController _stage = StageController(
    sessionId: _session.id,
    baseUrl: kDirectorBase,
    initial: StageConfig.fallback(_session.id),
  );

  void _onStageChanged() {
    if (mounted) setState(() {});
  }

  /// 共享显示与会话结束时，舞台强制收敛，不给切换入口。
  StageVisibility get _effectiveStage {
    if (_session.ended) return StageVisibility.closed;
    if (_session.displayMode == 'shared') return StageVisibility.hidden;
    return _stage.visibility;
  }

  /// 离开房间时释放舞台；已结束的会话直接置为本场关闭。
  ///
  /// 顺序不能反：disposeSession 会通知监听者，此时 Element 还在拆，
  /// 先 setState 会命中 defunct 断言，所以先摘监听再置关闭。
  void _startProactivePolling() {
    _proactiveTimer?.cancel();
    if (!_session.allowProactive ||
        _session.ended ||
        _session.displayMode != 'personal') {
      return;
    }
    _proactiveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_pollProactive());
    });
    unawaited(_pollProactive());
  }

  Future<void> _pollProactive() async {
    if (!mounted ||
        _session.ended ||
        !_session.allowProactive ||
        _session.displayMode != 'personal') {
      return;
    }
    final actions = await fetchDeliveries(_session.id, baseUrl: kDirectorBase);
    for (final a in actions) {
      if (a.intent != 'key_fact' || a.state != 'queued') continue;
      final copy = a.copy?.trim() ?? '';
      if (copy.isEmpty || _proactiveSeen.contains(a.actionId)) continue;
      _proactiveSeen.add(a.actionId);
      final delivered = await deliverAction(
        _session.id,
        a,
        baseUrl: kDirectorBase,
      );
      if (!delivered || !mounted) continue;
      setState(() => _proactiveMessages.add(copy));
      // 紧凑模式 + 声音开启时，用角色声音播报同一条文案；失败只留文字。
      if (_presentationMode == PresentationMode.compact && !_session.textOnly) {
        final panel = _askKey.currentState;
        if (panel != null) {
          unawaited(
            panel
                .speakSystemText(
                  copy,
                  turnId: 'proactive-${a.actionId}',
                  controlVersion: _session.controlVersion,
                  factVersion: a.factVersion,
                )
                .then<void>((_) {}),
          );
        }
      }
    }
  }

  /// 一键关闭：立即取消排队并停止轮询，不追问原因。
  Future<void> _disableProactive() async {
    _proactiveTimer?.cancel();
    _proactiveTimer = null;
    setState(() {
      _proactiveMessages.clear();
    });
    try {
      final response = await http
          .patch(
            Uri.parse(
              '$kGatewayBase/v1/watch-sessions/${_session.id}/controls',
            ),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: jsonEncode({
              'allow_proactive': false,
              'expected_version': _session.controlVersion,
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200 && mounted) {
        setState(() {
          _session = SessionInfo.fromJson(
            jsonDecode(response.body) as Map<String, dynamic>,
          );
        });
      }
    } catch (_) {
      // 关闭失败也停止本地展示；服务端会在下次轮询按授权收敛。
    }
  }

  @override
  void dispose() {
    _proactiveTimer?.cancel();
    _stage.removeListener(_onStageChanged);
    if (_session.ended) _stage.disposeSession();
    _stage.dispose();
    WidgetsBinding.instance.removeObserver(this);
    // RT：先断实时连接，再释放同步器。
    _realtime?.dispose();
    // CP6b：离开房间就停轮询，不留下未取消的计时器。
    _snapshots.removeListener(_onSnapshotsChanged);
    _snapshots.dispose();
    super.dispose();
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
    // 默认开声音时，进房后尝试解锁播放器；浏览器仍可能在首次手势前拦截。
    if (!_session.textOnly && _session.displayMode == 'personal') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _askKey.currentState?.unlockAudio();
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
    if (_session.ended || _session.displayMode != 'personal') return;
    if (result != StageResult.applied && result != StageResult.ignoredStale) {
      return;
    }
    final reconciled = presentationModeForVisibility(_stage.visibility);
    if (reconciled != null && reconciled != _presentationMode) {
      setState(() => _presentationMode = reconciled);
    }
  }

  Future<void> _reloadSession() async {
    try {
      final response = await http
          .get(
            Uri.parse('$kGatewayBase/v1/watch-sessions/${_session.id}'),
            headers: {'X-Watch-Session': _session.id},
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final updated = SessionInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        if (updated.ended) _snapshots.markEnded();
        if (mounted) setState(() => _session = updated);
      }
    } catch (_) {
      // 读取失败不改变本地状态，用户可再试
    }
  }

  /// 更新本场控制。带 expected_version，冲突时重新读取而不是盲目覆盖。
  /// 返回是否真的写成功：切模式需要据此决定是否回滚。
  Future<bool> _patchControls(Map<String, dynamic> changes) async {
    if (_busy || _session.ended) return false;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .patch(
            Uri.parse(
              '$kGatewayBase/v1/watch-sessions/${_session.id}/controls',
            ),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: jsonEncode({
              ...changes,
              'expected_version': _session.controlVersion,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final updated = SessionInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        if (!mounted) return false;
        setState(() => _session = updated);
        kLowMotion.value = updated.lowMotion;
        return true;
      } else if (response.statusCode == 409) {
        setState(() => _status = '设置已被更新，已重新读取最新状态。');
        await _reloadSession();
      } else {
        setState(() => _status = '暂时无法更改设置，请稍后再试。');
      }
      return false;
    } catch (_) {
      setState(() => _status = '暂时无法更改设置，请稍后再试。');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 防剧透档位：走既有控制端点，带版本校验；冲突时重读并提示已更新。
  Future<void> _setSpoilerMode(String mode) async {
    final ok = await _patchControls({'spoiler_mode': mode});
    if (ok) {
      _announcer.say(
        AnnouncementKind.controlApplied,
        '防剧透档位已切换为${kSpoilerLabels[mode] ?? mode}',
      );
    }
  }

  /// 切换呈现模式：舞台本地先生效，两个写入任一失败即回滚到原模式。
  ///
  /// 回滚用的是切换前的**实际值**，不是上一个模式的派生值——否则
  /// `text_first` 写进去的低动态会在回滚时被当成"用户的设置"留下来。
  Future<void> _setMode(PresentationMode next) async {
    if (_busy || _session.ended) return;
    _modeChosen = true;
    final previous = _presentationMode;
    final rollbackVisibility = _stage.visibility;
    final rollbackControls = {
      'quiet': _session.quiet,
      'low_motion': _session.lowMotion,
    };

    setState(() => _presentationMode = next);

    final report = await switchPresentationMode(
      target: next,
      rollbackVisibility: rollbackVisibility,
      rollbackControls: rollbackControls,
      writeStage: _stage.setVisibility,
      writeControls: _patchControls,
    );

    // 想看见角色时才探测舞台能力；不在这之前预加载任何东西。
    if (next != PresentationMode.textFirst &&
        _probe.stateOf(CapabilityKey.stage) == null) {
      await _probe.probe(CapabilityKey.stage);
    }
    if (!mounted) return;
    _recomputeLevel(userAction: true);
    if (report.applied) {
      setState(() => _status = null);
      // 切换模式时同步提醒类别：紧凑包含换人，安静不包含。
      if (_session.allowProactive) {
        final kinds = next == PresentationMode.compact
            ? ['goal', 'key_decision', 'substitution', 'correction']
            : ['goal', 'key_decision', 'correction'];
        await _patchControls({'proactive_kinds': kinds});
      }
      return;
    }
    setState(() {
      _presentationMode = previous;
      _status = report.message;
    });
  }

  /// 允许/关闭声音。关闭等价于仅文字，并立刻停止正在播放的音频。
  Future<bool> _setVoice(bool allow) async {
    return _patchControls({'text_only': !allow});
  }

  /// CP6c：开启声音是一个显式动作。先探测播放能力（用户意图触发，
  /// design D1），明确不支持时不写控制、不循环重试；其余情况照常写。
  Future<void> _setSound(bool allow) async {
    if (allow && _soundBusy) return;
    if (allow) {
      // 点击"开启声音"是用户手势：先解锁音频元素，保证稍后的 TTS 能播放。
      _askKey.currentState?.unlockAudio();
      setState(() => _soundBusy = true);
      final probed = await _probe.probe(CapabilityKey.audioPlayback);
      if (!mounted) return;
      setState(() {
        _audioState = probed;
        _soundBusy = false;
      });
      _recomputeLevel(userAction: true);
      if (probed == CapabilityState.notSupported) return;
    }
    final ok = await _setVoice(allow);
    if (ok) {
      _announcer.say(
        AnnouncementKind.controlApplied,
        allow ? '本场声音已开启' : '本场声音已关闭',
      );
    }
  }

  /// 切换共享显示。共享下服务端只返回公开字段；界面不承诺私人内容。
  Future<void> _setSharedDisplay(bool shared) async {
    if (_busy || _session.ended) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .patch(
            Uri.parse(
              '$kGatewayBase/v1/watch-sessions/${_session.id}/environment',
            ),
            headers: {
              'Content-Type': 'application/json',
              'X-Watch-Session': _session.id,
            },
            body: jsonEncode({'display_mode': shared ? 'shared' : 'personal'}),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final updated = SessionInfo.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        );
        if (!mounted) return;
        setState(() {
          _session = updated;
          _status = shared ? '已切到共享显示：私人资料不会在这台设备显示。' : '已切回个人显示。';
        });
        return;
      }
      setState(() => _status = '暂时无法切换显示方式，请稍后再试。');
    } catch (_) {
      setState(() => _status = '暂时无法切换显示方式，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 只显示到分钟：用户需要知道"保留到何时"，不需要秒级精度。
  String _clock(DateTime? time) {
    if (time == null) return '';
    final local = time.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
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

  Future<void> _endSession() async {
    if (_busy || _session.ended) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      // 赛后收束只在个人显示出现；共享显示直接结束，不展示私人总结。
      if (_session.displayMode == 'personal') {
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

  /// 手动重读一次快照：清掉退避，按下即生效。
  Future<void> _retrySnapshot() async {
    if (_busy) return;
    _recomputeLevel(userAction: true);
    await _snapshots.refresh();
  }

  /// CP6b：同步状态与更正说明。状态由同步器独占（design D7），
  /// 这里只负责呈现——不自己拼文案，也不用颜色单独表达。
  Widget _syncStatusLine(ThemeData theme) {
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: const Color(0xFF626A73),
    );
    final label = _syncState.describe(
      factUpdatedAt: _snapshot?.updatedAt,
      lastConfirmedAt: _snapshots.lastConfirmedAt,
    );
    final caveat = _syncState.caveat;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: muted)),
            if (_syncState.offersRetry)
              FocusRing(
                radius: 12,
                child: TextButton(
                  onPressed: _busy ? null : () => unawaited(_retrySnapshot()),
                  child: const Text('重新获取'),
                ),
              ),
          ],
        ),
        if (caveat != null) Text(caveat, style: muted),
        // CP6c：自动降级必须留下可见说明，用户才知道发生了什么（design D5）。
        if (_level.note.isNotEmpty)
          Text(_level.note, style: theme.textTheme.bodySmall),
      ],
    );
  }

  /// 更正说明跟着事实走：更正到达时它就贴在比分旁边，
  /// 不用滚到状态区才看见（首屏顺序调整后状态区在控制之后）。
  Widget? _correctionNotice(ThemeData theme) {
    final notice = _snapshots.correctionNotice;
    if (notice == null) return null;
    return Row(
      children: [
        Expanded(child: Text(notice, style: theme.textTheme.bodyMedium)),
        FocusRing(
          radius: 12,
          child: TextButton(
            onPressed: _snapshots.dismissCorrection,
            child: const Text('知道了'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = widget.match;
    final correction = _correctionNotice(theme);

    // 声音被暂停，且本场本来会出声时才说明；用户自己选了仅文字或投屏
    // 时不必再解释一件他本来就听不到的事。
    final safetyVoiceNotice =
        _safetyVoicePaused &&
        !_session.ended &&
        !_session.textOnly &&
        _session.displayMode == 'personal';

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
      appBar: AppBar(title: const Text('本场')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            // 内容区可滚动、操作区固定在底部：小屏（含 800×600）也不会溢出
            child: Column(
              children: [
                Expanded(
                  // CP6d：Tab 顺序与读屏顺序共用 SemanticSection.order。
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: RoomShell(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SemanticSection(
                            section: RoomSection.matchFacts,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  m.title,
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                Text('比赛状态：${m.statusLabel}'),
                                const SizedBox(height: 4),
                                const AiIdentityNotice(compact: true),
                                const SizedBox(height: 4),
                                // CP6a：事实头与比分/状态同屏；比分未知时不给数字。
                                FactHeader(
                                  homeTeam: m.home,
                                  awayTeam: m.away,
                                  scoreHome: _snapshot?.scoreHome,
                                  scoreAway: _snapshot?.scoreAway,
                                  completeness: _snapshot?.completeness ?? '',
                                  factStatus: _snapshot?.state ?? 'unknown',
                                  // 用快照自带的事实更新时间；没有才回落到赛程更新时间。
                                  updatedAt:
                                      _snapshot?.updatedAt ?? m.updatedAt,
                                ),
                                if (correction != null) ...[
                                  const SizedBox(height: 4),
                                  correction,
                                ],
                                // 用户主动查看的只读事件线；共享显示保守关闭，
                                // 仍只看到公开快照。
                                TimelinePanel(
                                  matchId: m.id,
                                  baseUrl: kFactsBase,
                                  scoreHome: _snapshot?.scoreHome,
                                  scoreAway: _snapshot?.scoreAway,
                                  enabled: _session.displayMode == 'personal',
                                ),
                                if (_session.allowProactive) ...[
                                  const SizedBox(height: 8),
                                  for (final message in _proactiveMessages)
                                    Container(
                                      margin: const EdgeInsets.symmetric(
                                        vertical: 3,
                                      ),
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: theme
                                            .colorScheme
                                            .secondaryContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '球球',
                                            style: theme.textTheme.labelSmall,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(message),
                                        ],
                                      ),
                                    ),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () =>
                                                unawaited(_disableProactive()),
                                      child: const Text('关闭主动提醒'),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // CP6a：本场控制面。安静与低动态已由呈现模式派生，
                          // 不再作为独立开关出现（避免两套开关互相矛盾）。
                          // 结束入口保留在页面底部常驻按钮，这里不重复。
                          // CP6d 之后：档位必须与事实同屏（macOS 两格回填），
                          // 且排在呈现方式之前，与语义顺序一致。
                          const SizedBox(height: 12),
                          SemanticSection(
                            section: RoomSection.controls,
                            offset: 0.0,
                            child: ControlSurface(
                              spoilerMode: _session.spoilerMode,
                              muted: _session.textOnly,
                              audioState: _audioState,
                              voiceAvailable:
                                  _session.voiceAvailable &&
                                  _session.displayMode == 'personal',
                              disabled:
                                  _session.ended ||
                                  _busy ||
                                  _session.displayMode != 'personal',
                              onSpoilerChanged: (v) =>
                                  unawaited(_setSpoilerMode(v)),
                              onMutedChanged: (muted) =>
                                  unawaited(_setSound(!muted)),
                              onEnd: () => unawaited(_endSession()),
                              showEnd: false,
                            ),
                          ),
                          if (!_session.ended &&
                              _session.displayMode == 'personal') ...[
                            const SizedBox(height: 8),
                            // CP6a：界面上唯一的模式入口。共享显示下不给入口。
                            // CP6d：读屏与 Tab 都把它放在控制区（档位之后）。
                            SemanticSection(
                              section: RoomSection.controls,
                              offset: 0.1,
                              label: '呈现方式',
                              child: PresentationPicker(
                                mode: _presentationMode,
                                onChanged: (v) => unawaited(_setMode(v)),
                                disabled: _busy,
                              ),
                            ),
                            const Text(
                              '呈现方式只影响角色与动效；事实、文字与结束不受影响。',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF626A73),
                              ),
                            ),
                          ],
                          SemanticSection(
                            section: RoomSection.controls,
                            offset: 0.2,
                            label: '共享显示',
                            child: FocusRing(
                              radius: 12,
                              child: SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('共享显示'),
                                subtitle: const Text(
                                  '投到大屏时只显示公开信息；偏好、提醒与共同记录不会返回',
                                ),
                                value: _session.displayMode == 'shared',
                                onChanged: _session.ended || _busy
                                    ? null
                                    : (v) => _setSharedDisplay(v),
                              ),
                            ),
                          ),
                          // 只读行而非禁用开关：禁用开关会让人以为自己随时能打开，
                          // 且在不同主题下容易渲染成"关闭"，与"已固定开启"矛盾。
                          if (!_session.voiceAvailable)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('仅文字', style: theme.textTheme.bodyLarge),
                                  const SizedBox(height: 2),
                                  Text(
                                    '本版本没有声音输出，已固定开启',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF626A73),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (_session.voiceAvailable &&
                              _session.displayMode != 'personal')
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '本场声音',
                                    style: theme.textTheme.bodyLarge,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '投屏时本场不出声；回到个人显示后可再打开声音',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF626A73),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          SemanticSection(
                            section: RoomSection.controls,
                            offset: 0.3,
                            child: FocusRing(
                              radius: 12,
                              child: TextButton(
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ProfilePage(
                                      sessionId: _session.id,
                                      baseUrl: kGatewayBase,
                                      banner: const EnvBanner(),
                                    ),
                                  ),
                                ),
                                child: const Text('资料与偏好'),
                              ),
                            ),
                          ),
                          // 状态说明排在本场控制之后：先给能做的事，再给解释。
                          SemanticSection(
                            section: RoomSection.status,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // CP6b：同步状态一行。五类状态各有自己的话，
                                // 断网、跳号与"一切都好"不会被说成同一件事。
                                _syncStatusLine(theme),
                                if (_realtimeStatus ==
                                    RealtimeStatus.connected) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '实时更新已连接；断线会自动回到快照。',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ] else if (_realtimeStatus ==
                                    RealtimeStatus.unavailable) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '实时更新暂不可用，仍可查看最后确认状态。',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                                const SizedBox(height: 4),
                                Text('控制版本：v${_session.controlVersion}'),
                                if (!_session.ended &&
                                    _session.retainedUntil != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '本场保留到 ${_clock(_session.retainedUntil)}',
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '长时间无互动或到达期限会结束，不会重放旧内容。',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: const Color(0xFF626A73),
                                    ),
                                  ),
                                ],
                                if (widget.resumed) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    '已恢复本场；不会重放之前的内容。',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF16794B),
                                    ),
                                  ),
                                ],
                                if (_session.paused) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    '已暂停本场；不会继续回应，恢复后也不会重放之前的内容。',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF8A5A00),
                                    ),
                                  ),
                                ],
                                // 运营暂停只停自动声音：文字、控制与结束都不变。
                                if (safetyVoiceNotice) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    '本场声音暂时停止；文字与你的控制仍可用。',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFF8A5A00),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // 文字提问放在语音之前：文字始终可用，语音只是可选入口
                          const Divider(height: 32),
                          SemanticSection(
                            section: RoomSection.conversation,
                            label: '文字提问',
                            child: AskPanel(
                              key: _askKey,
                              sessionId: _session.id,
                              baseUrl: kCompanionBase,
                              sessionEnded: _session.ended,
                              // 共享显示或仅文字时，前端不发起任何播放。
                              // D2 及以下停自动声音：迟到的音频也不出声。
                              voiceAllowed:
                                  !_session.textOnly &&
                                  _session.displayMode == 'personal' &&
                                  _level.allowsAutoAudio &&
                                  !_safetyVoicePaused,
                              voiceStopReason: _session.displayMode == 'shared'
                                  ? 'shared_display'
                                  : 'voice_off',
                              controlVersion: _session.controlVersion,
                              playbackReporter: _playbackReporter,
                              onEndSession: _endSession,
                            ),
                          ),
                          if (!_session.ended) ...[
                            const Divider(height: 32),
                            SemanticSection(
                              section: RoomSection.conversation,
                              offset: 0.3,
                              label: '语音输入',
                              child: VoicePanel(
                                sessionId: _session.id,
                                baseUrl: kVoiceBase,
                                disabledReason: _voiceDisabledReason,
                                probeMicrophone: () =>
                                    _probe.probe(CapabilityKey.microphone),
                                onCapabilityChanged: _onMicCapability,
                                onAnnouncement: (kind, message) =>
                                    _announcer.say(kind, message),
                                onAdopted: (text, voiceTurnId) {
                                  _askKey.currentState?.prefillFromVoice(
                                    text: text,
                                    voiceTurnId: voiceTurnId,
                                  );
                                },
                              ),
                            ),
                          ],
                          // CP6c：级别决定能不能出现，模式决定出现成什么样。
                          // CP6d：舞台排在对话之后读，且不抢初始焦点。
                          SemanticSection(
                            section: RoomSection.stage,
                            child: Builder(
                              builder: (context) {
                                final visibility = _level.showsStage
                                    ? _effectiveStage
                                    : (_session.ended
                                          ? StageVisibility.closed
                                          : StageVisibility.hidden);
                                final degradation = _stage.config.degradation;
                                final canRenderLive2D =
                                    (visibility == StageVisibility.static_ ||
                                        visibility ==
                                            StageVisibility.compact) &&
                                    degradation != 'D3';
                                return StagePlaceholder(
                                  visibility: visibility,
                                  state: _stage.config.state,
                                  degradation: degradation,
                                  statusLine: _session.ended
                                      ? '本场已经结束。'
                                      : '这场我在，按你的节奏看。',
                                  portrait: canRenderLive2D
                                      ? const Live2DPortrait(
                                          modelPath: 'rabbit/rabbit_768_16step.model3.json',
                                        )
                                      : null,
                                );
                              },
                            ),
                          ),
                          SemanticSection(
                            section: RoomSection.input,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Divider(height: 32),
                                if (_deleted) ...[
                                  Text(
                                    '本场数据已删除',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  const Text('不会再被引用，也无法恢复。你可以返回列表重新选一场。'),
                                ] else if (_session.ended) ...[
                                  Text(
                                    _session.expired ? '本场已到期结束' : '本场已结束',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  const Text('不会继续主动回应，也不会保存这场的内容。'),
                                  const SizedBox(height: 16),
                                  FocusRing(
                                    radius: 12,
                                    child: OutlinedButton(
                                      onPressed: _busy ? null : _deleteSession,
                                      child: const Text('删除本场数据'),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    '删除会先说明影响范围，再执行。',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF626A73),
                                    ),
                                  ),
                                ] else ...[
                                  const Text('你可以随时结束本场；结束后不会继续主动回应。'),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SemanticSection(
                  section: RoomSection.input,
                  offset: 0.5,
                  label: '本场操作',
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_status != null) ...[
                          Text(_status!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                        ],
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: FocusRing(
                            radius: 12,
                            child: FilledButton(
                              onPressed: _session.ended || _busy || _deleted
                                  ? null
                                  : _endSession,
                              child: const Text('结束本场'),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FocusRing(
                          radius: 12,
                          child: TextButton(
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
                        ),
                      ],
                    ),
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
