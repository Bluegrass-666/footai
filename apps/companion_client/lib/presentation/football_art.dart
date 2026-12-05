// 足球装饰图形：球衣与奖杯，纯矢量绘制。
//
// 只借用足球的通用元素（球衣、奖杯、队色），不使用真实球员肖像或俱乐部标识。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 一件球衣：队色衣身 + 号码，可选印上球员姓氏。
class JerseyGlyph extends StatelessWidget {
  const JerseyGlyph({
    super.key,
    required this.color,
    required this.numberColor,
    this.number = '10',
    this.label,
    this.stripeColor,
    this.width = 64,
  });

  final Color color;
  final Color numberColor;
  final String number;

  /// 球衣背后的姓氏，例如 `MESSI`。为空时只印号码。
  final String? label;

  /// 第二种队色。给出时画竖条纹（阿根廷蓝白、西班牙红蓝）。
  final Color? stripeColor;
  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, width * 1.02),
      painter: _JerseyPainter(
        color: color,
        numberColor: numberColor,
        number: number,
        label: label,
        stripeColor: stripeColor,
      ),
    );
  }
}

class _JerseyPainter extends CustomPainter {
  const _JerseyPainter({
    required this.color,
    required this.numberColor,
    required this.number,
    this.label,
    this.stripeColor,
  });

  final Color color;
  final Color numberColor;
  final String number;
  final String? label;
  final Color? stripeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final body = Path()
      ..moveTo(w * 0.32, h * 0.14)
      ..lineTo(w * 0.42, h * 0.10)
      ..quadraticBezierTo(w * 0.50, h * 0.18, w * 0.58, h * 0.10)
      ..lineTo(w * 0.68, h * 0.14)
      ..lineTo(w * 0.82, h * 0.32)
      ..lineTo(w * 0.71, h * 0.40)
      ..lineTo(w * 0.69, h * 0.88)
      ..quadraticBezierTo(w * 0.50, h * 0.94, w * 0.31, h * 0.88)
      ..lineTo(w * 0.29, h * 0.40)
      ..lineTo(w * 0.18, h * 0.32)
      ..close();

    canvas.drawPath(
      body,
      Paint()
        ..color = color
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color, Color.lerp(color, Colors.black, 0.18)!],
        ).createShader(Offset.zero & size),
    );

    // 第二种队色：竖条纹，裁剪在衣身内，边缘随衣形收口。
    final stripe = stripeColor;
    if (stripe != null) {
      canvas.save();
      canvas.clipPath(body);
      final stripeWidth = w * 0.085;
      final stripePaint = Paint()..color = stripe;
      for (var x = w * 0.14; x < w; x += stripeWidth * 2) {
        canvas.drawRect(Rect.fromLTWH(x, 0, stripeWidth, h), stripePaint);
      }
      canvas.restore();
    }

    // 领口
    final collar = Path()
      ..moveTo(w * 0.445, h * 0.135)
      ..quadraticBezierTo(w * 0.50, h * 0.20, w * 0.555, h * 0.135);
    canvas.drawPath(
      collar,
      Paint()
        ..color = numberColor.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.035
        ..strokeCap = StrokeCap.round,
    );

    // 姓氏：字号小、贴胸线，超出衣宽时按比例缩到放得下。
    final name = label;
    if (name != null && name.isNotEmpty) {
      var fontSize = w * 0.115;
      TextPainter nameTp = _layoutName(name, fontSize, w * 0.52);
      if (nameTp.width > w * 0.52) {
        fontSize *= (w * 0.52) / nameTp.width;
        nameTp = _layoutName(name, fontSize, w * 0.52);
      }
      nameTp.paint(
        canvas,
        Offset((w - nameTp.width) / 2, h * 0.28),
      );
    }

    // 号码
    final tp = TextPainter(
      text: TextSpan(
        text: number,
        style: TextStyle(
          color: numberColor,
          fontSize: w * 0.26,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset((w - tp.width) / 2, h * 0.52 - tp.height / 2),
    );
  }

  TextPainter _layoutName(String text, double fontSize, double maxWidth) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: numberColor.withValues(alpha: 0.92),
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: fontSize * 0.08,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: maxWidth * 2);
  }

  @override
  bool shouldRepaint(_JerseyPainter old) =>
      old.color != color ||
      old.number != number ||
      old.label != label ||
      old.stripeColor != stripeColor;
}

/// 一座奖杯：金色高光 + 杯身 + 底座。季军赛用铜色。
class TrophyGlyph extends StatelessWidget {
  const TrophyGlyph({super.key, this.size = 44, this.bronze = false});

  final double size;

  /// true 时用铜色：季军赛的奖杯。
  final bool bronze;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _TrophyPainter(bronze: bronze),
    );
  }
}

class _TrophyPainter extends CustomPainter {
  const _TrophyPainter({this.bronze = false});

  final bool bronze;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final gold = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: bronze
            ? const [Color(0xFFF0C9A0), Color(0xFFC8813F), Color(0xFF8C4F22)]
            : const [Color(0xFFFFE9A8), Color(0xFFE0B24A), Color(0xFFB8862B)],
      ).createShader(rect);

    // 杯身（球体）
    canvas.drawCircle(Offset(w * 0.5, h * 0.27), w * 0.19, gold);

    // 两侧托臂
    final arm = Paint()
      ..color = bronze ? const Color(0xFFB06A32) : const Color(0xFFD9A441)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.055
      ..strokeCap = StrokeCap.round;
    final left = Path()
      ..moveTo(w * 0.31, h * 0.23)
      ..quadraticBezierTo(w * 0.31, h * 0.44, w * 0.47, h * 0.50);
    final right = Path()
      ..moveTo(w * 0.69, h * 0.23)
      ..quadraticBezierTo(w * 0.69, h * 0.44, w * 0.53, h * 0.50);
    canvas.drawPath(left, arm);
    canvas.drawPath(right, arm);

    // 颈部与底座
    final stem = Path()
      ..moveTo(w * 0.455, h * 0.50)
      ..lineTo(w * 0.545, h * 0.50)
      ..lineTo(w * 0.52, h * 0.74)
      ..lineTo(w * 0.48, h * 0.74)
      ..close();
    canvas.drawPath(stem, gold);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, h * 0.74, w * 0.32, h * 0.10),
        Radius.circular(w * 0.03),
      ),
      gold,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.38, h * 0.84, w * 0.24, h * 0.08),
        Radius.circular(w * 0.03),
      ),
      gold,
    );
  }

  @override
  bool shouldRepaint(_TrophyPainter oldDelegate) =>
      oldDelegate.bronze != bronze;
}

/// 一面小国旗：按国家名画简化旗面。
///
/// 不用 emoji 国旗——Windows 上会退化成「AR」「ES」两个字母。
class FlagGlyph extends StatelessWidget {
  const FlagGlyph({super.key, required this.team, this.width = 22});

  final String team;
  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, width * 0.66),
      painter: _FlagPainter(team),
    );
  }
}

class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.team);

  final String team;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final clip = RRect.fromRectAndRadius(rect, Radius.circular(size.height * 0.18));
    canvas.save();
    canvas.clipRRect(clip);
    switch (team) {
      case '法国':
        _vertical(canvas, rect, const [
          Color(0xFF0055A4),
          Color(0xFFFFFFFF),
          Color(0xFFEF4135),
        ]);
        break;
      case '英格兰':
        canvas.drawRect(rect, Paint()..color = Colors.white);
        final cross = Paint()..color = const Color(0xFFCE1124);
        canvas.drawRect(
          Rect.fromLTWH(0, size.height * 0.36, size.width, size.height * 0.28),
          cross,
        );
        canvas.drawRect(
          Rect.fromLTWH(size.width * 0.40, 0, size.width * 0.20, size.height),
          cross,
        );
        break;
      case '阿根廷':
        _horizontal(canvas, rect, const [
          Color(0xFF74ACDF),
          Color(0xFFFFFFFF),
          Color(0xFF74ACDF),
        ]);
        break;
      case '西班牙':
        _horizontal(canvas, rect, const [
          Color(0xFFAA151B),
          Color(0xFFF1BF00),
          Color(0xFFAA151B),
        ], weights: const [1, 2, 1]);
        break;
      default:
        canvas.drawRect(rect, Paint()..color = const Color(0x55FFFFFF));
    }
    canvas.restore();

    // 描边：浅色旗面在深色背景上也能看清边界。
    canvas.drawRRect(
      clip,
      Paint()
        ..color = const Color(0x33FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  void _vertical(Canvas canvas, Rect rect, List<Color> colors) {
    final w = rect.width / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(rect.left + w * i, rect.top, w, rect.height),
        Paint()..color = colors[i],
      );
    }
  }

  void _horizontal(
    Canvas canvas,
    Rect rect,
    List<Color> colors, {
    List<int>? weights,
  }) {
    final ws = weights ?? List.filled(colors.length, 1);
    final total = ws.reduce((a, b) => a + b);
    var y = rect.top;
    for (var i = 0; i < colors.length; i++) {
      final h = rect.height * ws[i] / total;
      canvas.drawRect(Rect.fromLTWH(rect.left, y, rect.width, h),
          Paint()..color = colors[i]);
      y += h;
    }
  }

  @override
  bool shouldRepaint(_FlagPainter old) => old.team != team;
}

/// 俱乐部标记：圆形队色底 + 三字母缩写。
///
/// 是示意徽记，不是真实俱乐部队徽——不复制任何商标图形。
class ClubBadgeGlyph extends StatelessWidget {
  const ClubBadgeGlyph({
    super.key,
    required this.initials,
    required this.base,
    required this.accent,
    this.width = 22,
  });

  final String initials;
  final Color base;
  final Color accent;
  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, width),
      painter: _ClubBadgePainter(
        initials: initials,
        base: base,
        accent: accent,
      ),
    );
  }
}

class _ClubBadgePainter extends CustomPainter {
  const _ClubBadgePainter({
    required this.initials,
    required this.base,
    required this.accent,
  });

  final String initials;
  final Color base;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final center = Offset(s / 2, s / 2);
    canvas.drawCircle(center, s * 0.48, Paint()..color = base);
    canvas.drawCircle(
      center,
      s * 0.48,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.10,
    );

    final tp = TextPainter(
      text: TextSpan(
        text: initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: s * 0.34,
          fontWeight: FontWeight.w800,
          letterSpacing: s * 0.01,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s - tp.width) / 2, (s - tp.height) / 2));
  }

  @override
  bool shouldRepaint(_ClubBadgePainter old) =>
      old.initials != initials || old.base != base || old.accent != accent;
}

/// 联赛徽记：圆角方块 + 缩写 + 描边。
///
/// 是示意徽记，不是真实联赛 logo——不复制任何商标图形。
class LeagueBadgeGlyph extends StatelessWidget {
  const LeagueBadgeGlyph({
    super.key,
    required this.initials,
    required this.base,
    required this.accent,
    this.size = 46,
  });

  final String initials;
  final Color base;
  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _LeagueBadgePainter(
        initials: initials,
        base: base,
        accent: accent,
      ),
    );
  }
}

class _LeagueBadgePainter extends CustomPainter {
  const _LeagueBadgePainter({
    required this.initials,
    required this.base,
    required this.accent,
  });

  final String initials;
  final Color base;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final rect = Rect.fromLTWH(s * 0.06, s * 0.06, s * 0.88, s * 0.88);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(s * 0.16));

    canvas.drawRRect(rrect, Paint()..color = base);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.05,
    );

    final tp = TextPainter(
      text: TextSpan(
        text: initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: s * 0.34,
          fontWeight: FontWeight.w900,
          letterSpacing: s * 0.02,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((s - tp.width) / 2, (s - tp.height) / 2));
  }

  @override
  bool shouldRepaint(_LeagueBadgePainter old) =>
      old.initials != initials || old.base != base || old.accent != accent;
}

/// 一朵玫瑰：未选为线稿，选中为实心。用于「送花标定主队」。
class RoseGlyph extends StatelessWidget {
  const RoseGlyph({super.key, this.size = 44, this.selected = false});

  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _RosePainter(selected: selected),
    );
  }
}

class _RosePainter extends CustomPainter {
  const _RosePainter({required this.selected});

  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final rose = selected ? const Color(0xFFE8576B) : const Color(0xCCFFFFFF);
    final leaf = selected ? const Color(0xFF7BC47F) : const Color(0x99FFFFFF);
    final cx = s / 2;
    final cy = s * 0.40;
    final r = s * 0.24;

    // 花茎与叶
    final stem = Paint()
      ..color = leaf
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.055
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, cy + r * 0.9), Offset(cx, s * 0.93), stem);
    final leafPath = Path()
      ..moveTo(cx, s * 0.78)
      ..quadraticBezierTo(cx + s * 0.16, s * 0.70, cx + s * 0.20, s * 0.80)
      ..quadraticBezierTo(cx + s * 0.10, s * 0.84, cx, s * 0.78);
    canvas.drawPath(
      leafPath,
      Paint()
        ..color = leaf
        ..style = selected ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = s * 0.045,
    );

    // 花瓣：五片外圈 + 中心
    final petal = Paint()
      ..color = rose
      ..strokeWidth = s * 0.045
      ..style = selected ? PaintingStyle.fill : PaintingStyle.stroke;
    for (var i = 0; i < 5; i++) {
      final a = -1.5708 + i * 1.2566;
      final pc = Offset(cx + r * 0.55 * _cos(a), cy + r * 0.55 * _sin(a));
      canvas.drawCircle(pc, r * 0.5, petal);
    }
    canvas.drawCircle(
      Offset(cx, cy),
      r * 0.34,
      Paint()
        ..color = selected ? const Color(0xFFF795A4) : rose
        ..style = selected ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = s * 0.045,
    );
  }

  @override
  bool shouldRepaint(_RosePainter oldDelegate) =>
      oldDelegate.selected != selected;
}

/// 球场底纹：中线、中圈、两端球门区，只画线条。
///
/// 用作收束卡、结果卡的背景装饰；默认 8% 白，不抢正文。
class PitchLinesPainter extends CustomPainter {
  const PitchLinesPainter({this.color = const Color(0x14FFFFFF)});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;

    const inset = 12.0;
    final field = Rect.fromLTWH(
      inset,
      inset,
      size.width - inset * 2,
      size.height - inset * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(field, const Radius.circular(16)),
      line,
    );

    // 中线
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(inset, midY),
      Offset(size.width - inset, midY),
      line,
    );

    // 中圈与中点
    final r = math.min(size.width * 0.18, 48.0);
    canvas.drawCircle(Offset(size.width / 2, midY), r, line);
    canvas.drawCircle(
      Offset(size.width / 2, midY),
      2.2,
      Paint()..color = color.withValues(alpha: 0.22),
    );

    // 上下球门区
    final boxW = size.width * 0.44;
    final boxH = size.height * 0.085;
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(size.width / 2, inset),
        width: boxW,
        height: boxH,
      ),
      line,
    );
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height - inset),
        width: boxW,
        height: boxH,
      ),
      line,
    );
  }

  @override
  bool shouldRepaint(PitchLinesPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 球场横幅：草皮条纹 + 中线 + 中圈 + 两端球门区。
///
/// 铺在草皮照片上，让房间底部的提问栏读起来是「球场」而不是普通工具栏。
class PitchStripPainter extends CustomPainter {
  const PitchStripPainter({
    this.lineColor = const Color(0x66FFFFFF),
    this.stripeColor = const Color(0x10FFFFFF),
    this.stripeWidth = 46,
  });

  final Color lineColor;
  final Color stripeColor;
  final double stripeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    // 割草条纹
    final stripe = Paint()..color = stripeColor;
    for (var x = 0.0; x < size.width; x += stripeWidth * 2) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, stripeWidth, size.height),
        stripe,
      );
    }

    final line = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    const inset = 10.0;
    final field = Rect.fromLTWH(
      inset,
      inset,
      size.width - inset * 2,
      size.height - inset * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(field, const Radius.circular(12)),
      line,
    );

    // 中线（竖）
    final midX = size.width / 2;
    canvas.drawLine(
      Offset(midX, inset),
      Offset(midX, size.height - inset),
      line,
    );

    // 中圈与中点
    final cy = size.height / 2;
    final r = math.min(size.height * 0.30, 52.0);
    canvas.drawCircle(Offset(midX, cy), r, line);
    canvas.drawCircle(
      Offset(midX, cy),
      2.0,
      Paint()..color = lineColor,
    );

    // 两端球门区
    final boxH = size.height * 0.46;
    final boxW = math.min(size.width * 0.10, 54.0);
    canvas.drawRect(
      Rect.fromLTWH(inset, cy - boxH / 2, boxW, boxH),
      line,
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width - inset - boxW, cy - boxH / 2, boxW, boxH),
      line,
    );
  }

  @override
  bool shouldRepaint(PitchStripPainter oldDelegate) =>
      oldDelegate.lineColor != lineColor ||
      oldDelegate.stripeColor != stripeColor ||
      oldDelegate.stripeWidth != stripeWidth;
}

double _cos(double a) => math.cos(a);
double _sin(double a) => math.sin(a);
