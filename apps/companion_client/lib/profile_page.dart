// D3 资料页：身份建立与偏好管理。
//
// 约束（45 号 §4.3 / §6.3，DEC-0003）：
//   · 访客不能保存任何持久资料；页面只提供建立身份的解释与入口
//   · 共享显示下服务端拒绝私人资料，页面只显示"此设备暂不能查看"
//   · 删除立即停止引用，不做挽留；注销会同时删除资料
//   · 身份确认为 stub：展示一次性演示码，不收集真实凭据
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'feedback/feedback_entry.dart';

enum _Mode { loading, disabled, guest, shared, verified, closed, error }

class ProfileSubject {
  const ProfileSubject({required this.id, required this.displayName});
  final String id;
  final String? displayName;
}

class ProfilePreference {
  const ProfilePreference({
    required this.id,
    required this.kind,
    required this.state,
    required this.version,
  });

  final String id;
  final String kind;
  final String state;
  final int version;

  String get kindLabel {
    switch (kind) {
      case 'info_density':
        return '信息密度';
      case 'sound_mode':
        return '声音方式';
      case 'low_motion_default':
        return '低动态默认';
      case 'quiet_default':
        return '默安静';
      default:
        return kind;
    }
  }

  String get stateLabel => state == 'paused' ? '已暂停' : '使用中';
}

// CP4a：一张许可卡。界面只呈现"能用什么、用在哪、什么时候失效、怎么关"，
// 不呈现任何状态名、等级或成就式文案（51 号 §2.3、H3 保守处理）。
class ProfileConsent {
  const ProfileConsent({
    required this.scope,
    required this.consentType,
    required this.granted,
    required this.expiresAt,
  });

  final String scope;
  final String consentType;
  final bool granted;
  final String? expiresAt;

  static const Map<String, String> scopeLabels = {
    'info_density': '信息密度',
    'sound_mode': '声音方式',
    'team_preference': '主队偏好',
    'explains_terms': '解释术语',
  };

  static const Map<String, String> scopePurposes = {
    'info_density': '决定本场说得更细还是更简短',
    'sound_mode': '决定文字还是声音为先',
    'team_preference': '按你选的主队过滤默认解释',
    'explains_terms': '遇到术语时顺带解释一句',
  };

  String get label => scopeLabels[scope] ?? scope;
  String get purpose => scopePurposes[scope] ?? '';

  /// 到期展示：已过期要说清楚，未设置要说"可以随时设定"，不假装永久。
  String get expiryLabel {
    final raw = expiresAt;
    if (raw == null) return '还没有设置到期，可以随时设定';
    final at = DateTime.tryParse(raw);
    if (at == null) return '到期：$raw';
    if (!at.isAfter(DateTime.now())) return '已到期，需要重新选择';
    return '到期：${at.toLocal().toString().split('.').first}';
  }
}

/// 许可的保留档位。三档固定选项，写入具体时刻；不提供默认值。
class ProfileExpiryOption {
  const ProfileExpiryOption({required this.label, required this.days});
  final String label;

  /// 0 表示"本场"：按当天结束计算。
  final int days;
}

const List<ProfileExpiryOption> profileExpiryOptions = [
  ProfileExpiryOption(label: '本场', days: 0),
  ProfileExpiryOption(label: '30 天', days: 30),
  ProfileExpiryOption(label: '长期', days: 365),
];

/// 把档位换算成具体到期时刻（UTC RFC3339）。
String profileExpiryAt(ProfileExpiryOption option) {
  final now = DateTime.now();
  final at = option.days == 0
      ? DateTime(now.year, now.month, now.day, 23, 59, 59)
      : now.add(Duration(days: option.days));
  return at.toUtc().toIso8601String();
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.sessionId,
    required this.baseUrl,
    this.banner,
  });

  final String sessionId;
  final String baseUrl;
  final Widget? banner;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  _Mode _mode = _Mode.loading;
  bool _busy = false;
  String? _status;
  ProfileSubject? _subject;
  List<ProfilePreference> _preferences = const [];
  List<ProfileConsent> _consents = const [];
  List<String> _capabilities = const [];
  List<String> _needsReview = const [];
  bool _consentsAvailable = false;
  String? _challengeId;
  String? _demoCode;

  Map<String, String> get _headers => {'X-Watch-Session': widget.sessionId};

  String _newKey(String action) =>
      'ui-$action-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(10000)}';

  String _codeOf(http.Response response) {
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      return json['code'] as String? ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _mode = _Mode.loading;
      _status = null;
    });
    try {
      final response = await http
          .get(Uri.parse('${widget.baseUrl}/v1/subjects/me'), headers: _headers)
          .timeout(const Duration(seconds: 5));

      switch (response.statusCode) {
        case 200:
          final json = jsonDecode(response.body) as Map<String, dynamic>;
          _subject = ProfileSubject(
            id: json['subject_id'] as String,
            displayName: json['display_name'] as String?,
          );
          await _loadPreferences();
          await _loadConsents();
          if (mounted) setState(() => _mode = _Mode.verified);
          return;
        case 403:
          final json = jsonDecode(response.body) as Map<String, dynamic>;
          final code = json['code'] as String? ?? '';
          if (mounted) {
            setState(() {
              _mode = code == 'unauthorized_scope' ? _Mode.shared : _Mode.guest;
            });
          }
          return;
        case 404:
          if (mounted) setState(() => _mode = _Mode.disabled);
          return;
        case 410:
          if (mounted) setState(() => _mode = _Mode.closed);
          return;
        default:
          if (mounted) setState(() => _mode = _Mode.error);
      }
    } catch (_) {
      if (mounted) setState(() => _mode = _Mode.error);
    }
  }

  Future<void> _loadPreferences() async {
    final response = await http
        .get(Uri.parse('${widget.baseUrl}/v1/preferences'), headers: _headers)
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return;
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (json['preferences'] as List<dynamic>? ?? []);
    _preferences = items.map((raw) {
      final p = raw as Map<String, dynamic>;
      return ProfilePreference(
        id: p['preference_id'] as String,
        kind: p['kind'] as String? ?? '',
        state: p['state'] as String? ?? 'active',
        version: (p['version'] as num?)?.toInt() ?? 1,
      );
    }).toList();
  }

  // 读取许可卡与派生能力。关系能力关闭时接口不存在（404），界面不显示这一节。
  Future<void> _loadConsents() async {
    try {
      final response = await http
          .get(Uri.parse('${widget.baseUrl}/v1/consents'), headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 404) {
        _consentsAvailable = false;
        _consents = const [];
        return;
      }
      _consentsAvailable = response.statusCode == 200;
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        final items = (json['consents'] as List<dynamic>? ?? []);
        _consents = items.map((raw) {
          final c = raw as Map<String, dynamic>;
          return ProfileConsent(
            scope: c['scope'] as String? ?? '',
            consentType: c['consent_type'] as String? ?? '',
            granted: (c['state'] as String? ?? '') == 'granted',
            expiresAt: c['expires_at'] as String?,
          );
        }).toList();
      }
      final state = await http
          .get(Uri.parse('${widget.baseUrl}/v1/relationship-state'), headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (state.statusCode == 200) {
        final json = jsonDecode(state.body) as Map<String, dynamic>;
        _capabilities = ((json['active_capabilities'] as List<dynamic>?) ?? [])
            .map((v) => v.toString())
            .toList();
        _needsReview = ((json['needs_review'] as List<dynamic>?) ?? [])
            .map((v) => v.toString())
            .toList();
      }
    } catch (_) {
      _consentsAvailable = false;
    }
  }

  Future<void> _toggleConsent(String scope, String consentType, bool on) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('${widget.baseUrl}/v1/consents'),
            headers: {
              ..._headers,
              'Content-Type': 'application/json',
              'Idempotency-Key': _newKey('consent'),
            },
            body: jsonEncode({
              'consent_type': consentType,
              'scope': scope,
              'state': on ? 'granted' : 'revoked',
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 201) {
        await _loadConsents();
        if (mounted) {
          setState(() => _status = on ? '已允许，本场立即生效。' : '已关闭，下次不会再使用这项。');
        }
      } else {
        setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startIdentity() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse(
                '${widget.baseUrl}/v1/watch-sessions/${widget.sessionId}/identity-requests'),
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: '{}',
          )
          .timeout(const Duration(seconds: 5));
      final json = response.body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 201) {
        setState(() {
          _challengeId = json['challenge_id'] as String?;
          _demoCode = json['demo_code'] as String?;
        });
      } else if (response.statusCode == 409) {
        await _load();
      } else {
        setState(() => _status = '暂时无法发起确认，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法发起确认，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmIdentity() async {
    if (_busy || _challengeId == null || _demoCode == null) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('${widget.baseUrl}/v1/identity-confirmations/$_challengeId'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'code': _demoCode}),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        _challengeId = null;
        _demoCode = null;
        await _load();
      } else {
        setState(() => _status = '确认码无效或已过期，请重新获取。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法完成确认，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPreference() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('${widget.baseUrl}/v1/preferences'),
            headers: {
              ..._headers,
              'Content-Type': 'application/json',
              'Idempotency-Key': _newKey('add'),
            },
            body: jsonEncode({
              'kind': 'info_density',
              'value': {'level': 'low'},
              'purpose': '下一场沿用信息密度',
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 201) {
        await _loadPreferences();
        if (mounted) setState(() => _status = '已保存。你可以在下一场之前随时删除。');
      } else if (response.statusCode == 403 && _codeOf(response) == 'CONSENT_REQUIRED') {
        setState(() => _status = '这项还没有被你允许；先在上面打开对应的一项即可。');
      } else if (response.statusCode == 409 && _codeOf(response) == 'CONSENT_EXPIRED') {
        setState(() => _status = '这项的允许已经到期，需要重新选择。');
      } else {
        setState(() => _status = '暂时无法保存，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法保存，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 设置一项许可的保留档位：写入具体到期时刻，不替用户补默认值。
  Future<void> _setConsentExpiry(
      ProfileConsent item, ProfileExpiryOption option) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('${widget.baseUrl}/v1/consents'),
            headers: {
              ..._headers,
              'Content-Type': 'application/json',
              'Idempotency-Key': _newKey('expiry'),
            },
            body: jsonEncode({
              'consent_type': item.consentType,
              'scope': item.scope,
              'state': 'granted',
              'expires_at': profileExpiryAt(option),
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 201) {
        await _loadConsents();
        if (mounted) {
          setState(() => _status = '已设为「${option.label}」，到期后这项会自动停止使用。');
        }
      } else {
        setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 暂停或恢复一项对象：暂停后本场与以后都不再被提起，选择本身保留。
  Future<void> _togglePreference(ProfilePreference pref) async {
    if (_busy) return;
    final next = pref.state == 'paused' ? 'active' : 'paused';
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .patch(
            Uri.parse('${widget.baseUrl}/v1/preferences/${pref.id}'),
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: jsonEncode({'state': next}),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        await _loadPreferences();
        await _loadConsents();
        if (mounted) {
          setState(() => _status =
              next == 'paused' ? '已暂停，之后不会再被提起。' : '已恢复，下次按条件重新判断。');
        }
      } else {
        setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法保存这项选择，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletePreference(ProfilePreference pref) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .delete(
            Uri.parse('${widget.baseUrl}/v1/preferences/${pref.id}'),
            headers: {
              ..._headers,
              'Idempotency-Key': _newKey('del'),
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        await _loadPreferences();
        if (mounted) setState(() => _status = '已删除，不会再被引用。');
      } else {
        setState(() => _status = '暂时无法删除，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法删除，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeSubject() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('注销身份并删除资料？'),
        content: const Text(
          '将删除：显示名、保存的偏好与提醒。\n'
          '保留：一条"删除已执行"的记录（不含内容），用于防止内容被重新引用。\n'
          '注销后无法恢复；本场会话仍可作为访客继续。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认注销'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final response = await http
          .delete(
            Uri.parse('${widget.baseUrl}/v1/subjects/me'),
            headers: {
              ..._headers,
              'Idempotency-Key': _newKey('close'),
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        if (mounted) setState(() => _mode = _Mode.closed);
      } else {
        setState(() => _status = '暂时无法完成注销，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法完成注销，请稍后再试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('资料与偏好')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.banner != null) ...[
                    widget.banner!,
                    const SizedBox(height: 16),
                  ],
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ..._body(context, theme),
                          const SizedBox(height: 24),
                          const Divider(),
                          const SizedBox(height: 8),
                          FeedbackEntry(
                            sessionId: widget.sessionId,
                            baseUrl: widget.baseUrl,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_status != null) ...[
                    const SizedBox(height: 8),
                    Text(_status!, textAlign: TextAlign.center),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, ThemeData theme) {
    switch (_mode) {
      case _Mode.loading:
        return const [Text('正在读取资料状态…', textAlign: TextAlign.center)];
      case _Mode.error:
        return [
          const Text('暂时无法读取资料状态。这是本机开发环境，服务可能未启动。'),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('重新读取')),
        ];
      case _Mode.disabled:
        return const [
          Text('当前版本没有开启资料管理。'),
          SizedBox(height: 8),
          Text('本场仍可继续；资料功能需要显式开启后才能使用。'),
        ];
      case _Mode.shared:
        return const [
          Text('此设备处于共享显示，暂不能查看私人资料。'),
          SizedBox(height: 8),
          Text('回到个人显示后即可管理。共享显示不会因为同一身份而自动展示私人内容。'),
        ];
      case _Mode.closed:
        return const [
          Text('身份已注销，资料已删除，不会再被引用。'),
          SizedBox(height: 8),
          Text('你仍可以作为访客继续观看本场。'),
        ];
      case _Mode.guest:
        return _guestBody(theme);
      case _Mode.verified:
        return _verifiedBody(theme);
    }
  }

  List<Widget> _guestBody(ThemeData theme) {
    return [
      Text('保存偏好需要先建立可管理的身份', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      const Text('不建立也可以继续本场。建立后只会新增你明确选择的连续能力，不会保存本场对话。'),
      const SizedBox(height: 16),
      if (_demoCode == null) ...[
        FilledButton(
          onPressed: _busy ? null : _startIdentity,
          child: const Text('建立可管理身份'),
        ),
      ] else ...[
        Text('演示确认码：$_demoCode', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('10 分钟内有效。这是本机演示，不收集真实凭据。'),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : _confirmIdentity,
          child: const Text('用这个码确认'),
        ),
        TextButton(
          onPressed: _busy ? null : _startIdentity,
          child: const Text('重新获取确认码'),
        ),
      ],
    ];
  }

  // 界面只呈现"能用什么"，不呈现状态名或等级。
  List<ProfileConsent> _consentRows() {
    const defaults = [
      ProfileConsent(
          scope: 'info_density', consentType: 'expression_preference', granted: false, expiresAt: null),
      ProfileConsent(
          scope: 'sound_mode', consentType: 'expression_preference', granted: false, expiresAt: null),
      ProfileConsent(
          scope: 'team_preference', consentType: 'match_preference', granted: false, expiresAt: null),
      ProfileConsent(
          scope: 'explains_terms', consentType: 'match_preference', granted: false, expiresAt: null),
    ];
    return defaults.map((base) {
      for (final c in _consents) {
        if (c.scope == base.scope) return c;
      }
      return base;
    }).toList();
  }

  List<Widget> _verifiedBody(ThemeData theme) {
    final activeLabels = _capabilities
        .map((s) => ProfileConsent.scopeLabels[s] ?? s)
        .join('、');
    return [
      Text(
        '可管理身份：${_subject?.displayName ?? '未命名'}',
        style: theme.textTheme.titleMedium,
      ),
      const SizedBox(height: 4),
      const Text('这里只保存你主动选择的内容；删除会立即停止引用。'),
      const Divider(height: 32),
      if (_consentsAvailable) ...[
        Text('你允许我按什么方式说', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text('每一项都能单独关掉；关掉后本场与以后都不再使用，也不影响你继续看球。'),
        const SizedBox(height: 8),
        for (final item in _consentRows()) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: item.granted,
            onChanged:
                _busy ? null : (v) => _toggleConsent(item.scope, item.consentType, v),
            title: Text(item.label),
            subtitle: Text('${item.purpose}\n${item.expiryLabel}'),
          ),
          if (item.granted)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  const Text('保留到：', style: TextStyle(fontSize: 12)),
                  for (final option in profileExpiryOptions)
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _setConsentExpiry(item, option),
                      child: Text(option.label),
                    ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 4),
        Text('当前生效：${activeLabels.isEmpty ? '没有允许任何一项' : activeLabels}'),
        if (_needsReview.isNotEmpty) ...[
          const SizedBox(height: 4),
          const Text(
            '有几项还没有设定到期时间，你可以随时补上。',
            style: TextStyle(fontSize: 12, color: Color(0xFF626A73)),
          ),
        ],
        const Divider(height: 32),
      ],
      if (_preferences.isEmpty)
        const Text('还没有保存任何偏好。')
      else
        for (final pref in _preferences)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(pref.kindLabel),
            subtitle: Text('${pref.stateLabel} · v${pref.version}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _togglePreference(pref),
                  child: Text(pref.state == 'paused' ? '恢复' : '暂停'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _deletePreference(pref),
                  child: const Text('删除'),
                ),
              ],
            ),
          ),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _busy ? null : _addPreference,
        child: const Text('保存「信息密度：低」'),
      ),
      const SizedBox(height: 4),
      const Text(
        '示例偏好：下一场沿用较低的信息密度。你可以随时删除。',
        style: TextStyle(fontSize: 12, color: Color(0xFF626A73)),
      ),
      const Divider(height: 32),
      TextButton(
        onPressed: _busy ? null : _closeSubject,
        child: const Text('注销身份并删除资料'),
      ),
    ];
  }
}
