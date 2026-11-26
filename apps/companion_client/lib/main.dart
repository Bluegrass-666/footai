// 本机开发环境的最小健康检查页。
//
// 设计约束（施工设计 §8）：
//   · 纯文字，无动画、无背景音、无角色形象
//   · 不请求麦克风 / 通知 / 定位，不写本地存储，不加载外部字体素材
//   · 不自动发起网络请求——只有按下"检查服务"才发出一次请求
//   · 失败时给中性说明，不做重试风暴
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// 应用版本，需与 pubspec 的 version 保持一致。
const String kAppVersion = '0.1.0-dev';

/// 契约版本，需与 packages/contracts 的 info.version 保持一致。
const String kContractVersion = '0.1.0';

/// 服务基地址；默认指向本机 gateway。
/// 可用 --dart-define=SERVICE_BASE_URL=... 覆盖。
const String kServiceBase = String.fromEnvironment(
  'SERVICE_BASE_URL',
  defaultValue: 'http://127.0.0.1:8080',
);

void main() {
  runApp(const CompanionApp());
}

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '足球陪看（本机开发）',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2047D4)),
      ),
      home: const HealthPage(),
    );
  }
}

class HealthPage extends StatefulWidget {
  const HealthPage({super.key});

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  String _status = '尚未检查';
  bool _checking = false;

  Future<void> _checkService() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _status = '正在检查…';
    });

    var message = '';
    try {
      final response = await http
          .get(Uri.parse('$kServiceBase/healthz'))
          .timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final service = body['service'] as String? ?? '未知服务';
        final status = body['status'] as String? ?? 'unknown';
        message = '服务可达：$service（$status）';
      } else {
        message = '服务返回 ${response.statusCode}。这是本机开发环境，稍后可再次检查。';
      }
    } catch (_) {
      message = '服务暂时不可达。当前为本机开发环境，没有真实赛事数据。';
    }

    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 顶部横幅：明确告知这不是真实赛事环境
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF0F4),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '本机开发环境 · 无真实赛事数据',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text('版本 $kAppVersion', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 4),
                  Text('契约版本 $kContractVersion', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 28),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _checking ? null : _checkService,
                      child: const Text('检查服务'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  // 状态用文字表达，不依赖颜色或图标
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _status,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: 40),
                  Text(
                    '本页不请求麦克风、通知或定位，不写入本地存储；关闭窗口即结束本场。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: const Color(0xFF626A73)),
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
