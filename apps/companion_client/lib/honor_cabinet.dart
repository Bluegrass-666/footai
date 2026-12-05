// 荣誉柜（示例）：纯演示的只读页面，不记录、不判断、不奖励。
//
// 约束（DEC-0008 / 37 号 §「不做成就式表达」）：
//   · 奖章是固定示例，不绑定用户、不跨场、不写库、不写本地存储；
//   · 页面必须明确标注「示例」，不出现「已获得 / 解锁 / 进度 / 连续」；
//   · 不提供分享、通知、排行榜或二级详情；
//   · 共享显示可以展示：本页不含任何私人资料。
//
// 呈现：木柜照片做底，四枚奖牌按柜内四层的位置摆放；鼠标悬停（或触摸点击）
// 弹出名称、说明与「示例」标签，移开即消失。
import 'package:material_ui/material_ui.dart';

import 'presentation/pitch_backdrop.dart';

class HonorMedal {
  const HonorMedal({
    required this.name,
    required this.description,
    required this.asset,
    required this.fx,
    required this.fy,
  });

  final String name;
  final String description;
  final String asset;

  /// 奖牌中心在柜子画面中的比例位置（0–1）。
  final double fx;
  final double fy;
}

const kHonorMedals = <HonorMedal>[
  HonorMedal(
    name: '完整陪看一场',
    description: '从开球看到终场，中间没有离开。',
    asset: 'assets/stage/medal_one.png',
    fx: 0.32,
    fy: 0.326,
  ),
  HonorMedal(
    name: '第一次一起看球',
    description: '第一次走进这间房间。',
    asset: 'assets/stage/medal_silver_new.png',
    fx: 0.407,
    fy: 0.326,
  ),
  HonorMedal(
    name: '安静看完一场',
    description: '全程安静模式，也很自在。',
    asset: 'assets/stage/medal_bronze_new.png',
    fx: 0.494,
    fy: 0.326,
  ),
  HonorMedal(
    name: '深夜的球',
    description: '在深夜打开一场比赛。',
    asset: 'assets/stage/medal_night.png',
    fx: 0.581,
    fy: 0.326,
  ),
];

// 每枚素材的宽高比（宽/高）；渲染时按同一高度、随各自比例给宽度，
// 保证绶带顶部与奖牌底部在同一水平线上。
const kMedalAspects = <double>[
  582 / 900,
  683 / 900,
  612 / 900,
  613 / 900,
];

class HonorCabinetPage extends StatefulWidget {
  const HonorCabinetPage({super.key});

  @override
  State<HonorCabinetPage> createState() => _HonorCabinetPageState();
}

class _HonorCabinetPageState extends State<HonorCabinetPage> {
  static const _cabinetAspect = 945 / 824;
  static const _medalWidthFactor = 0.065 * 8 / 9 * 10 / 11;
  static const _labelWidth = 240.0;
  static const _labelHeight = 92.0;

  int? _hovered;

  void _show(int index) {
    if (_hovered == index) return;
    setState(() => _hovered = index);
  }

  void _hide(int index) {
    if (_hovered != index) return;
    setState(() => _hovered = null);
  }

  void _toggle(int index) {
    setState(() => _hovered = _hovered == index ? null : index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF08130C),
      body: PitchBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back,
                            color: Colors.white, size: 20),
                        label: const Text(
                          '返回',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '荣誉柜',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 50,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const _DemoBanner(),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: _cabinetAspect,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final w = constraints.maxWidth;
                              final h = constraints.maxHeight;
                              final medalW = w * _medalWidthFactor;
                              final medalH = medalW * 462 / 290;
                              return Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Positioned.fill(
                                    child: Image.asset(
                                      'assets/stage/honor_cabinet.png',
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                  // 右上角留白处的「知乎」金色字标，纯装饰。
                                  Positioned(
                                    left: w * 0.66,
                                    top: h * 0.155 -
                                        (w * 0.30 * 682 / 1190) / 2,
                                    width: w * 0.30,
                                    child: Image.asset(
                                      'assets/stage/zhi_hu.png',
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                  // 右侧格栅板上方的小吉祥物，纯装饰。
                                  Positioned(
                                    left: w * 0.7085,
                                    top: h * 0.325,
                                    width: w * 0.105,
                                    child: Image.asset(
                                      'assets/stage/mascot.png',
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                  // 右侧下层隔板上的「深圳大学」紫色字标，纯装饰。
                                  Positioned(
                                    left: w * 0.665,
                                    top: h * 0.710 +
                                        (w * 0.28 / 3.53) / 2,
                                    width: w * 0.28,
                                    child: Image.asset(
                                      'assets/stage/szu.png',
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                  // 隔板下方的「黑客松」奖杯，纯装饰。
                                  Positioned(
                                    left: w * 0.73 - h * 0.035,
                                    top: h * 0.686 -
                                        (w * 0.22 / 2.446) / 2,
                                    width: w * 0.22,
                                    child: Image.asset(
                                      'assets/stage/hackathon.png',
                                      fit: BoxFit.contain,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                  for (var i = 0;
                                      i < kHonorMedals.length;
                                      i++)
                                    _positionedMedal(i, w, h, medalW, medalH),
                                  if (_hovered != null)
                                    _positionedLabel(
                                      kHonorMedals[_hovered!],
                                      w,
                                      h,
                                      medalW,
                                      medalH,
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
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

  Widget _positionedMedal(
      int index, double w, double h, double medalW, double medalH) {
    final medal = kHonorMedals[index];
    // 按同一高度渲染，宽度随素材比例；绶带顶部与奖牌底部自然对齐。
    final width = medalH * kMedalAspects[index];
    return Positioned(
      left: medal.fx * w - width / 2,
      top: medal.fy * h - medalH / 2,
      width: width,
      height: medalH,
      child: MouseRegion(
        key: ValueKey('honor-medal-$index'),
        onEnter: (_) => _show(index),
        onExit: (_) => _hide(index),
        child: GestureDetector(
          onTap: () => _toggle(index),
          child: Semantics(
            button: true,
            label: '示例奖章：${medal.name}。${medal.description}',
            child: Image.asset(
              medal.asset,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _positionedLabel(
      HonorMedal medal, double w, double h, double medalW, double medalH) {
    final cx = medal.fx * w;
    final cy = medal.fy * h;
    final left = (cx - _labelWidth / 2).clamp(4.0, w - _labelWidth - 4);
    var top = cy - medalH / 2 - _labelHeight - 10;
    if (top < 4) {
      top = cy + medalH / 2 + 10;
    }
    top = top.clamp(4.0, h - _labelHeight - 4);
    return Positioned(
      left: left,
      top: top,
      width: _labelWidth,
      child: IgnorePointer(
        child: _MedalLabel(medal: medal),
      ),
    );
  }
}

class _DemoBanner extends StatelessWidget {
  const _DemoBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0x1FFFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: const Text(
        '示例奖章 · 仅用于演示，不是你的真实记录',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Color(0xCCFFFFFF),
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MedalLabel extends StatelessWidget {
  const _MedalLabel({required this.medal});

  final HonorMedal medal;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xF20B1410),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x33FFFFFF)),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  medal.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const _ExampleTag(),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            medal.description,
            style: const TextStyle(
              color: Color(0xB3FFFFFF),
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExampleTag extends StatelessWidget {
  const _ExampleTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x33000000),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: const Text(
        '示例',
        style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 11),
      ),
    );
  }
}
