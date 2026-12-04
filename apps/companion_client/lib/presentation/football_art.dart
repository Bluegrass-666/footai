// 足球装饰图形：球衣与奖杯，纯矢量绘制。
//
// 只借用足球的通用元素（球衣、奖杯、队色），不使用真实球员肖像或俱乐部标识。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 一件球衣：队色衣身 + 号码。
class JerseyGlyph extends StatelessWidget {
  const JerseyGlyph({
    super.key,
    required this.color,
    required this.numberColor,
    this.number = '10',
    this.width = 64,
  });

  final Color color;
  final Color numberColor;
  final String number;
  final double width;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, width * 1.02),
      painter: _JerseyPainter(
        color: color,
        numberColor: numberColor,
        number: number,
      ),
    );
  }
}

class _JerseyPainter extends CustomPainter {
  const _JerseyPainter({
    required this.color,
    required this.numberColor,
    required this.number,
  });

  final Color color;
  final Color numberColor;
  final String number;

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

  @override
  bool shouldRepaint(_JerseyPainter old) =>
      old.color != color || old.number != number;
}

/// 一座奖杯：金色高光 + 杯身 + 底座。
class TrophyGlyph extends StatelessWidget {
  const TrophyGlyph({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: const _TrophyPainter(),
    );
  }
}

class _TrophyPainter extends CustomPainter {
  const _TrophyPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final gold = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFFE9A8), Color(0xFFE0B24A), Color(0xFFB8862B)],
      ).createShader(rect);

    // 杯身（球体）
    canvas.drawCircle(Offset(w * 0.5, h * 0.27), w * 0.19, gold);

    // 两侧托臂
    final arm = Paint()
      ..color = const Color(0xFFD9A441)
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
  bool shouldRepaint(_TrophyPainter oldDelegate) => false;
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

double _cos(double a) => math.cos(a);
double _sin(double a) => math.sin(a);
