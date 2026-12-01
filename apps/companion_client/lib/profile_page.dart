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
  String? _challengeId;
  String? _demoCode;

  Map<String, String> get _headers => {'X-Watch-Session': widget.sessionId};

  String _newKey(String action) =>
      'ui-$action-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(10000)}';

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
      } else {
        setState(() => _status = '暂时无法保存，请稍后再试。');
      }
    } catch (_) {
      setState(() => _status = '暂时无法保存，请稍后再试。');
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
                        children: _body(context, theme),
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

  List<Widget> _verifiedBody(ThemeData theme) {
    return [
      Text(
        '可管理身份：${_subject?.displayName ?? '未命名'}',
        style: theme.textTheme.titleMedium,
      ),
      const SizedBox(height: 4),
      const Text('这里只保存你主动选择的内容；删除会立即停止引用。'),
      const Divider(height: 32),
      if (_preferences.isEmpty)
        const Text('还没有保存任何偏好。')
      else
        for (final pref in _preferences)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(pref.kindLabel),
            subtitle: Text('${pref.stateLabel} · v${pref.version}'),
            trailing: TextButton(
              onPressed: _busy ? null : () => _deletePreference(pref),
              child: const Text('删除'),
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
