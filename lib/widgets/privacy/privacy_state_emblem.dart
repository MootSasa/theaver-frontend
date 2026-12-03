import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'privacy_visual_tokens.dart';

enum PrivacyEmblemKind {
  lock,
  twoFactor,
  autoDelete,
  email,
  blockedEmpty,
}

/// Lightweight, borderless pastel vector emblem with smooth state-driven
/// CustomPainter morphing (zero idle GPU tickers, RepaintBoundary-isolated).
class PrivacyStateEmblem extends StatelessWidget {
  final PrivacyEmblemKind kind;

  /// Normalized semantic progress in `[0.0, 1.0]`:
  /// - `lock`: 0.0 = open shackle, 1.0 = locked shackle
  /// - `twoFactor`: 0.0 = inactive (peach), 1.0 = active (mint)
  /// - `autoDelete`: 0.0 = off, 0.33 = 24h, 0.66 = 7d, 1.0 = 30d
  /// - `email`: 0.0 = unverified, 1.0 = verified
  /// - `blockedEmpty`: 1.0 = calm clear shield
  final double progress;

  /// Optional error highlight (e.g. wrong PIN).
  final bool isError;
  final double size;

  const PrivacyStateEmblem({
    super.key,
    required this.kind,
    this.progress = 0.0,
    this.isError = false,
    this.size = 76.0,
  });

  PrivacyTone _tone() {
    if (isError) return PrivacyTone.rose;
    return switch (kind) {
      PrivacyEmblemKind.lock => PrivacyTone.lavender,
      PrivacyEmblemKind.twoFactor =>
        progress >= 0.5 ? PrivacyTone.mint : PrivacyTone.peach,
      PrivacyEmblemKind.autoDelete =>
        progress > 0.05 ? PrivacyTone.lilac : PrivacyTone.sky,
      PrivacyEmblemKind.email =>
        progress >= 0.5 ? PrivacyTone.mint : PrivacyTone.sky,
      PrivacyEmblemKind.blockedEmpty => PrivacyTone.sage,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tone = PrivacyPastelPalette.resolve(context, _tone());
    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 360,
    );

    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: progress.clamp(0.0, 1.0)),
          duration: duration,
          curve: Curves.easeOutCubic,
          builder: (context, animValue, _) {
            return TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: tone.foreground),
              duration: duration,
              curve: Curves.easeOutCubic,
              builder: (context, fgColor, _) {
                final fg = fgColor ?? tone.foreground;
                return CustomPaint(
                  size: Size.square(size),
                  painter: _PrivacyEmblemPainter(
                    kind: kind,
                    progress: animValue,
                    foreground: fg,
                    fill: fg.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.16
                          : 0.12,
                    ),
                    halo: fg.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.08
                          : 0.06,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _PrivacyEmblemPainter extends CustomPainter {
  final PrivacyEmblemKind kind;
  final double progress;
  final Color foreground;
  final Color fill;
  final Color halo;

  const _PrivacyEmblemPainter({
    required this.kind,
    required this.progress,
    required this.foreground,
    required this.fill,
    required this.halo,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2;

    // Soft double-layer pastel organic backdrop (zero outline/border).
    canvas.drawCircle(center, r, Paint()..color = halo);
    canvas.drawCircle(center, r * 0.78, Paint()..color = fill);

    switch (kind) {
      case PrivacyEmblemKind.lock:
        _paintLock(canvas, center, r);
        break;
      case PrivacyEmblemKind.twoFactor:
        _paintTwoFactor(canvas, center, r);
        break;
      case PrivacyEmblemKind.autoDelete:
        _paintAutoDelete(canvas, center, r);
        break;
      case PrivacyEmblemKind.email:
        _paintEmail(canvas, center, r);
        break;
      case PrivacyEmblemKind.blockedEmpty:
        _paintBlockedEmpty(canvas, center, r);
        break;
    }
  }

  void _paintLock(Canvas canvas, Offset c, double r) {
    final bodyW = r * 0.72;
    final bodyH = r * 0.54;
    final bodyTop = c.dy - bodyH * 0.14;
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(c.dx, bodyTop + bodyH / 2),
        width: bodyW,
        height: bodyH,
      ),
      Radius.circular(r * 0.16),
    );

    // Animated shackle: slides smoothly down and locks as progress -> 1.0.
    final lift = (1.0 - progress) * r * 0.16;
    final shackleR = r * 0.21;
    final shacklePaint = Paint()
      ..color = foreground
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.085
      ..strokeCap = StrokeCap.round;

    final shacklePath = Path();
    final leftX = c.dx - shackleR;
    final rightX = c.dx + shackleR;
    final archY = bodyTop - r * 0.12 - lift;
    shacklePath.moveTo(leftX, bodyTop + r * 0.04);
    shacklePath.lineTo(leftX, archY);
    shacklePath.arcToPoint(
      Offset(rightX, archY),
      radius: Radius.circular(shackleR),
      clockwise: true,
    );
    shacklePath.lineTo(rightX, bodyTop + r * 0.04 - lift * 0.65);
    canvas.drawPath(shacklePath, shacklePaint);

    // Solid pastel lock body
    canvas.drawRRect(bodyRect, Paint()..color = foreground);

    // Soft keyhole cutout
    final keyholePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92);
    canvas.drawCircle(
      Offset(c.dx, bodyTop + bodyH * 0.44),
      r * 0.068,
      keyholePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(c.dx, bodyTop + bodyH * 0.60),
          width: r * 0.068,
          height: r * 0.16,
        ),
        Radius.circular(r * 0.034),
      ),
      keyholePaint,
    );
  }

  void _paintTwoFactor(Canvas canvas, Offset c, double r) {
    final shieldPath = Path()
      ..moveTo(c.dx, c.dy - r * 0.46)
      ..cubicTo(
        c.dx + r * 0.18,
        c.dy - r * 0.44,
        c.dx + r * 0.34,
        c.dy - r * 0.36,
        c.dx + r * 0.38,
        c.dy - r * 0.30,
      )
      ..lineTo(c.dx + r * 0.38, c.dy + r * 0.02)
      ..cubicTo(
        c.dx + r * 0.38,
        c.dy + r * 0.28,
        c.dx + r * 0.16,
        c.dy + r * 0.42,
        c.dx,
        c.dy + r * 0.48,
      )
      ..cubicTo(
        c.dx - r * 0.16,
        c.dy + r * 0.42,
        c.dx - r * 0.38,
        c.dy + r * 0.28,
        c.dx - r * 0.38,
        c.dy + r * 0.02,
      )
      ..lineTo(c.dx - r * 0.38, c.dy - r * 0.30)
      ..cubicTo(
        c.dx - r * 0.34,
        c.dy - r * 0.36,
        c.dx - r * 0.18,
        c.dy - r * 0.44,
        c.dx,
        c.dy - r * 0.46,
      )
      ..close();

    canvas.drawPath(shieldPath, Paint()..color = foreground);

    final innerPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.94)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.09
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (progress >= 0.5) {
      // Morph into check mark
      final t = ((progress - 0.5) * 2.0).clamp(0.0, 1.0);
      final check = Path()
        ..moveTo(c.dx - r * 0.16, c.dy + r * 0.01)
        ..lineTo(c.dx - r * 0.03, c.dy + r * 0.14)
        ..lineTo(
          c.dx - r * 0.03 + r * 0.22 * t,
          c.dy + r * 0.14 - r * 0.24 * t,
        );
      canvas.drawPath(check, innerPaint);
    } else {
      // Key silhouette inside shield
      canvas.drawCircle(
        Offset(c.dx, c.dy - r * 0.08),
        r * 0.10,
        innerPaint,
      );
      canvas.drawLine(
        Offset(c.dx, c.dy + r * 0.02),
        Offset(c.dx, c.dy + r * 0.22),
        innerPaint,
      );
      canvas.drawLine(
        Offset(c.dx, c.dy + r * 0.15),
        Offset(c.dx + r * 0.09, c.dy + r * 0.15),
        innerPaint,
      );
    }
  }

  void _paintAutoDelete(Canvas canvas, Offset c, double r) {
    final trackPaint = Paint()
      ..color = foreground.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.11
      ..strokeCap = StrokeCap.round;
    final dialR = r * 0.44;
    canvas.drawCircle(c, dialR, trackPaint);

    // Animated sweep arc matching selected auto-delete interval
    final sweep = (progress <= 0.01) ? 0.0 : (math.pi * 0.35 + progress * math.pi * 1.45);
    if (sweep > 0) {
      final arcPaint = Paint()
        ..color = foreground
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.11
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: dialR),
        -math.pi / 2,
        sweep,
        false,
        arcPaint,
      );
    }

    // Minimalist clock hands
    final handPaint = Paint()
      ..color = foreground
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.085
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c, Offset(c.dx, c.dy - r * 0.22), handPaint);
    final angle = -math.pi / 2 + (progress * math.pi * 1.35);
    canvas.drawLine(
      c,
      Offset(
        c.dx + math.cos(angle) * r * 0.17,
        c.dy + math.sin(angle) * r * 0.17,
      ),
      handPaint,
    );
    canvas.drawCircle(c, r * 0.055, Paint()..color = foreground);
  }

  void _paintEmail(Canvas canvas, Offset c, double r) {
    final envW = r * 0.88;
    final envH = r * 0.60;
    final envRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: envW, height: envH),
      Radius.circular(r * 0.14),
    );
    canvas.drawRRect(envRect, Paint()..color = foreground);

    final flapPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.90)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.075
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final flap = Path()
      ..moveTo(c.dx - envW * 0.34, c.dy - envH * 0.22)
      ..lineTo(c.dx, c.dy + envH * 0.08)
      ..lineTo(c.dx + envW * 0.34, c.dy - envH * 0.22);
    canvas.drawPath(flap, flapPaint);

    if (progress >= 0.5) {
      final badgeC = Offset(c.dx + envW * 0.38, c.dy - envH * 0.34);
      canvas.drawCircle(badgeC, r * 0.18, Paint()..color = Colors.white);
      canvas.drawCircle(badgeC, r * 0.14, Paint()..color = foreground);
      final check = Path()
        ..moveTo(badgeC.dx - r * 0.06, badgeC.dy)
        ..lineTo(badgeC.dx - r * 0.01, badgeC.dy + r * 0.05)
        ..lineTo(badgeC.dx + r * 0.07, badgeC.dy - r * 0.05);
      canvas.drawPath(
        check,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.055
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  void _paintBlockedEmpty(Canvas canvas, Offset c, double r) {
    final ringPaint = Paint()
      ..color = foreground.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.09;
    canvas.drawCircle(c, r * 0.42, ringPaint);

    final checkPaint = Paint()
      ..color = foreground
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.10
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final check = Path()
      ..moveTo(c.dx - r * 0.18, c.dy + r * 0.02)
      ..lineTo(c.dx - r * 0.03, c.dy + r * 0.16)
      ..lineTo(c.dx + r * 0.21, c.dy - r * 0.14);
    canvas.drawPath(check, checkPaint);
  }

  @override
  bool shouldRepaint(covariant _PrivacyEmblemPainter oldDelegate) {
    return oldDelegate.kind != kind ||
        (oldDelegate.progress - progress).abs() > 0.001 ||
        oldDelegate.foreground != foreground ||
        oldDelegate.fill != fill;
  }
}
