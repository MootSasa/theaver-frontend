import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/os_shell_detector.dart';

/// Standard built-in OS applications rendered inside the full-screen home
/// screen / desktop preview.
enum OsStandardAppKind {
  phone,
  messages,
  safari,
  chrome,
  camera,
  photos,
  maps,
  calendar,
  clock,
  weather,
  notes,
  mail,
  music,
  settings,
  files,
  store,
  youtube,
  calculator,
  finder,
  trash,
  winStart,
  edge,
  terminal,
  firefox,
  ubuntuApps,
  msStore,
}

/// Mathematical superellipse ("squircle") [OutlinedBorder] following
/// `|x / a|^n + |y / b|^n = 1`.
///
/// - `exponent = 4.6` matches the iconic iOS / HyperOS / HarmonyOS / ColorOS
///   continuous squircle (flat sides with smooth G-infinity corner transitions).
/// - `exponent = 3.8` matches Samsung One UI's softer superellipse.
/// - `exponent = 2.0` produces a pure circle (ideal for smooth morphing to
///   Pixel adaptive circular icons).
class SquircleBorder extends OutlinedBorder {
  final double exponent;

  const SquircleBorder({
    this.exponent = 4.6,
    super.side,
  });

  @override
  OutlinedBorder copyWith({BorderSide? side, double? exponent}) {
    return SquircleBorder(
      exponent: exponent ?? this.exponent,
      side: side ?? this.side,
    );
  }

  @override
  ShapeBorder scale(double t) {
    return SquircleBorder(
      exponent: exponent,
      side: side.scale(t),
    );
  }

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is SquircleBorder) {
      return SquircleBorder(
        exponent: a.exponent + (exponent - a.exponent) * t,
        side: BorderSide.lerp(a.side, side, t),
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is SquircleBorder) {
      return SquircleBorder(
        exponent: exponent + (b.exponent - exponent) * t,
        side: BorderSide.lerp(side, b.side, t),
      );
    }
    return super.lerpTo(b, t);
  }

  Path _buildPath(Rect rect) {
    final path = Path();
    if (rect.isEmpty) return path;

    final double cx = rect.center.dx;
    final double cy = rect.center.dy;
    final double rx = rect.width / 2.0;
    final double ry = rect.height / 2.0;
    final double power = 2.0 / exponent.clamp(2.0, 12.0);
    const int steps = 96;

    for (int i = 0; i < steps; i++) {
      final double theta = (i / steps) * math.pi * 2.0;
      final double cosT = math.cos(theta);
      final double sinT = math.sin(theta);
      final double x =
          cx + rx * cosT.sign * math.pow(cosT.abs(), power).toDouble();
      final double y =
          cy + ry * sinT.sign * math.pow(sinT.abs(), power).toDouble();
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    return path;
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) {
    final double inset = side.strokeInset;
    return _buildPath(rect.deflate(inset));
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    return _buildPath(rect);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width <= 0) return;
    final double strokeOffset = side.strokeOffset;
    final Rect strokeRect = rect.inflate(strokeOffset / 2.0);
    canvas.drawPath(_buildPath(strokeRect), side.toPaint());
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SquircleBorder &&
          other.exponent == exponent &&
          other.side == side;

  @override
  int get hashCode => Object.hash(exponent, side);
}

/// Clips any icon (standard app or Theaver icon) to the authentic mask of
/// [shell] — smooth squircle for Apple/HyperOS/HarmonyOS/ColorOS, soft
/// superellipse for One UI, circle for Pixel, and rounded tiles for Desktop.
class OsIconClip extends StatelessWidget {
  final OsHomeShell shell;
  final double size;
  final Widget child;
  final bool showShadow;
  final bool darkSurfaceRim;

  const OsIconClip({
    super.key,
    required this.shell,
    required this.size,
    required this.child,
    this.showShadow = true,
    this.darkSurfaceRim = false,
  });

  static ShapeBorder shapeFor(OsHomeShell shell, double size) {
    if (shell == OsHomeShell.pixel) {
      return const SquircleBorder(exponent: 2.0);
    }
    if (shell.usesSquircleMask) {
      return SquircleBorder(exponent: shell == OsHomeShell.oneUi ? 3.8 : 4.6);
    }
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size * shell.iconCornerRatio),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shape = shapeFor(shell, size);
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        shape: shape,
        shadows: showShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: size * 0.18,
                  offset: Offset(0, size * 0.06),
                ),
              ]
            : null,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (darkSurfaceRim)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: _rimShape(shell, size),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static ShapeBorder _rimShape(OsHomeShell shell, double size) {
    final side = BorderSide(
      color: Colors.white.withValues(alpha: 0.14),
      width: 0.6,
    );
    if (shell == OsHomeShell.pixel) {
      return SquircleBorder(exponent: 2.0, side: side);
    }
    if (shell.usesSquircleMask) {
      return SquircleBorder(
        exponent: shell == OsHomeShell.oneUi ? 3.8 : 4.6,
        side: side,
      );
    }
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size * shell.iconCornerRatio),
      side: side,
    );
  }
}

/// Renders a crisp, custom vector-painted standard OS app icon.
class OsStandardAppIcon extends StatelessWidget {
  final OsStandardAppKind kind;
  final OsHomeShell shell;
  final double size;
  final bool isDark;
  final bool showShadow;

  const OsStandardAppIcon({
    super.key,
    required this.kind,
    required this.shell,
    required this.size,
    required this.isDark,
    this.showShadow = true,
  });

  bool get _isFramelessDesktopIcon =>
      (shell == OsHomeShell.windows11 &&
          (kind == OsStandardAppKind.winStart ||
              kind == OsStandardAppKind.files ||
              kind == OsStandardAppKind.edge ||
              kind == OsStandardAppKind.msStore ||
              kind == OsStandardAppKind.trash ||
              kind == OsStandardAppKind.settings)) ||
      (shell == OsHomeShell.ubuntu &&
          (kind == OsStandardAppKind.firefox ||
              kind == OsStandardAppKind.ubuntuApps)) ||
      (shell == OsHomeShell.macOs && kind == OsStandardAppKind.trash);

  @override
  Widget build(BuildContext context) {
    final artwork = CustomPaint(
      size: Size.square(size),
      painter: _OsStandardAppPainter(
        kind: kind,
        shell: shell,
        isDark: isDark,
      ),
    );

    if (_isFramelessDesktopIcon) {
      return SizedBox(width: size, height: size, child: artwork);
    }

    return OsIconClip(
      shell: shell,
      size: size,
      showShadow: showShadow,
      darkSurfaceRim: isDark &&
          (shell == OsHomeShell.ios ||
              shell == OsHomeShell.ipadOs ||
              shell == OsHomeShell.macOs),
      child: artwork,
    );
  }
}

class _OsStandardAppPainter extends CustomPainter {
  final OsStandardAppKind kind;
  final OsHomeShell shell;
  final bool isDark;

  const _OsStandardAppPainter({
    required this.kind,
    required this.shell,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    switch (kind) {
      case OsStandardAppKind.phone:
        _paintPhone(canvas, size);
        break;
      case OsStandardAppKind.messages:
        _paintMessages(canvas, size);
        break;
      case OsStandardAppKind.safari:
        _paintSafari(canvas, size);
        break;
      case OsStandardAppKind.chrome:
        _paintChrome(canvas, size);
        break;
      case OsStandardAppKind.camera:
        _paintCamera(canvas, size);
        break;
      case OsStandardAppKind.photos:
        _paintPhotos(canvas, size);
        break;
      case OsStandardAppKind.maps:
        _paintMaps(canvas, size);
        break;
      case OsStandardAppKind.calendar:
        _paintCalendar(canvas, size);
        break;
      case OsStandardAppKind.clock:
        _paintClock(canvas, size);
        break;
      case OsStandardAppKind.weather:
        _paintWeather(canvas, size);
        break;
      case OsStandardAppKind.notes:
        _paintNotes(canvas, size);
        break;
      case OsStandardAppKind.mail:
        _paintMail(canvas, size);
        break;
      case OsStandardAppKind.music:
        _paintMusic(canvas, size);
        break;
      case OsStandardAppKind.settings:
        _paintSettings(canvas, size);
        break;
      case OsStandardAppKind.files:
        _paintFiles(canvas, size);
        break;
      case OsStandardAppKind.store:
        _paintStore(canvas, size);
        break;
      case OsStandardAppKind.youtube:
        _paintYouTube(canvas, size);
        break;
      case OsStandardAppKind.calculator:
        _paintCalculator(canvas, size);
        break;
      case OsStandardAppKind.finder:
        _paintFinder(canvas, size);
        break;
      case OsStandardAppKind.trash:
        _paintTrash(canvas, size);
        break;
      case OsStandardAppKind.winStart:
        _paintWinStart(canvas, size);
        break;
      case OsStandardAppKind.edge:
        _paintEdge(canvas, size);
        break;
      case OsStandardAppKind.terminal:
        _paintTerminal(canvas, size);
        break;
      case OsStandardAppKind.firefox:
        _paintFirefox(canvas, size);
        break;
      case OsStandardAppKind.ubuntuApps:
        _paintUbuntuApps(canvas, size);
        break;
      case OsStandardAppKind.msStore:
        _paintMsStore(canvas, size);
        break;
    }
  }

  void _fillGrad(Canvas canvas, Size size, Color top, Color bottom) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(rect),
    );
  }

  void _paintPhone(Canvas canvas, Size s) {
    if (shell == OsHomeShell.pixel) {
      _fillGrad(canvas, s, const Color(0xFF34A853), const Color(0xFF1E8E3E));
    } else if (shell == OsHomeShell.oneUi) {
      _fillGrad(canvas, s, const Color(0xFF4CD964), const Color(0xFF28B446));
    } else {
      _fillGrad(canvas, s, const Color(0xFF65E874), const Color(0xFF1DB93D));
    }
    final w = s.width;
    final p = Paint()..color = Colors.white;
    final path = Path()
      ..moveTo(w * 0.34, w * 0.24)
      ..quadraticBezierTo(w * 0.25, w * 0.27, w * 0.25, w * 0.37)
      ..quadraticBezierTo(w * 0.28, w * 0.67, w * 0.63, w * 0.75)
      ..quadraticBezierTo(w * 0.73, w * 0.75, w * 0.76, w * 0.66)
      ..lineTo(w * 0.73, w * 0.56)
      ..quadraticBezierTo(w * 0.69, w * 0.52, w * 0.63, w * 0.55)
      ..lineTo(w * 0.58, w * 0.59)
      ..quadraticBezierTo(w * 0.46, w * 0.53, w * 0.41, w * 0.42)
      ..lineTo(w * 0.45, w * 0.37)
      ..quadraticBezierTo(w * 0.48, w * 0.31, w * 0.44, w * 0.27)
      ..close();
    canvas.drawPath(path, p);
  }

  void _paintMessages(Canvas canvas, Size s) {
    if (shell == OsHomeShell.pixel || shell == OsHomeShell.oneUi) {
      _fillGrad(canvas, s, const Color(0xFF4C9BFF), const Color(0xFF1A73E8));
    } else {
      _fillGrad(canvas, s, const Color(0xFF64EC76), const Color(0xFF1CC63F));
    }
    final w = s.width;
    final p = Paint()..color = Colors.white;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.5, w * 0.47),
        width: w * 0.60,
        height: w * 0.46,
      ),
      p,
    );
    final tail = Path()
      ..moveTo(w * 0.33, w * 0.62)
      ..quadraticBezierTo(w * 0.27, w * 0.73, w * 0.21, w * 0.74)
      ..quadraticBezierTo(w * 0.34, w * 0.74, w * 0.44, w * 0.67)
      ..close();
    canvas.drawPath(tail, p);
  }

  void _paintSafari(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(
      canvas,
      s,
      isDark ? const Color(0xFF23262E) : const Color(0xFFFDFEFE),
      isDark ? const Color(0xFF181B22) : const Color(0xFFEAF0F7),
    );
    final center = Offset(w * 0.5, w * 0.5);
    final dialR = w * 0.41;
    canvas.drawCircle(
      center,
      dialR,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF39C6FF), Color(0xFF157EFB)],
        ).createShader(Rect.fromCircle(center: center, radius: dialR)),
    );
    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..strokeWidth = w * 0.018
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 24; i++) {
      final a = (i / 24.0) * math.pi * 2;
      final isMajor = i % 3 == 0;
      final r1 = dialR * (isMajor ? 0.74 : 0.82);
      final r2 = dialR * 0.92;
      canvas.drawLine(
        Offset(center.dx + math.cos(a) * r1, center.dy + math.sin(a) * r1),
        Offset(center.dx + math.cos(a) * r2, center.dy + math.sin(a) * r2),
        tickPaint,
      );
    }
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-math.pi / 4);
    final redNeedle = Path()
      ..moveTo(0, -dialR * 0.72)
      ..lineTo(dialR * 0.19, 0)
      ..lineTo(-dialR * 0.19, 0)
      ..close();
    canvas.drawPath(redNeedle, Paint()..color = const Color(0xFFFF3B30));
    final whiteNeedle = Path()
      ..moveTo(0, dialR * 0.72)
      ..lineTo(dialR * 0.19, 0)
      ..lineTo(-dialR * 0.19, 0)
      ..close();
    canvas.drawPath(whiteNeedle, Paint()..color = Colors.white);
    canvas.restore();
  }

  void _paintChrome(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    final r = w * 0.44;
    // Red top arc
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi * 0.85,
      math.pi * 0.72,
      true,
      Paint()..color = const Color(0xFFEA4335),
    );
    // Yellow right arc
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi * 0.13,
      math.pi * 0.66,
      true,
      Paint()..color = const Color(0xFFFBBC05),
    );
    // Green bottom-left arc
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      math.pi * 0.53,
      math.pi * 0.62,
      true,
      Paint()..color = const Color(0xFF34A853),
    );
    // White inner ring + blue core
    canvas.drawCircle(c, r * 0.48, Paint()..color = Colors.white);
    canvas.drawCircle(c, r * 0.37, Paint()..color = const Color(0xFF1A73E8));
  }

  void _paintCamera(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.oneUi) {
      _fillGrad(canvas, s, const Color(0xFFFF5252), const Color(0xFFD52D3F));
    } else if (shell == OsHomeShell.harmonyOs || shell == OsHomeShell.hyperOs) {
      _fillGrad(canvas, s, const Color(0xFF3B4354), const Color(0xFF1B1F2A));
    } else {
      _fillGrad(canvas, s, const Color(0xFFE2E6EC), const Color(0xFFB5BCC7));
    }
    // Camera silhouette body
    final bodyColor = shell == OsHomeShell.oneUi
        ? Colors.white
        : const Color(0xFF232730);
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.15, w * 0.30, w * 0.70, w * 0.46),
      Radius.circular(w * 0.09),
    );
    canvas.drawRRect(bodyRect, Paint()..color = bodyColor);
    // Top viewfinder hump
    final hump = Path()
      ..moveTo(w * 0.34, w * 0.31)
      ..lineTo(w * 0.40, w * 0.21)
      ..lineTo(w * 0.60, w * 0.21)
      ..lineTo(w * 0.66, w * 0.31)
      ..close();
    canvas.drawPath(hump, Paint()..color = bodyColor);
    // Multi-ring lens
    final lensCenter = Offset(w * 0.50, w * 0.53);
    canvas.drawCircle(
      lensCenter,
      w * 0.175,
      Paint()..color = const Color(0xFF475060),
    );
    canvas.drawCircle(
      lensCenter,
      w * 0.14,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.3, -0.3),
          colors: [Color(0xFF2563EB), Color(0xFF0F172A), Color(0xFF020617)],
        ).createShader(
          Rect.fromCircle(center: lensCenter, radius: w * 0.14),
        ),
    );
    // Lens glass glare
    canvas.drawCircle(
      Offset(w * 0.46, w * 0.49),
      w * 0.036,
      Paint()..color = const Color(0xAA7DD3FC),
    );
    // Flash indicator dot
    canvas.drawCircle(
      Offset(w * 0.74, w * 0.38),
      w * 0.028,
      Paint()..color = const Color(0xFFFACC15),
    );
  }

  void _paintPhotos(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(
      Offset.zero & s,
      Paint()..color = isDark ? const Color(0xFF1F232C) : Colors.white,
    );
    final c = Offset(w * 0.5, w * 0.5);
    if (shell == OsHomeShell.pixel) {
      // Google Photos 4-blade pinwheel
      final blades = [
        (0.0, const Color(0xFFFBBC05)),
        (math.pi / 2, const Color(0xFFEA4335)),
        (math.pi, const Color(0xFF4285F4)),
        (3 * math.pi / 2, const Color(0xFF34A853)),
      ];
      for (final (angle, color) in blades) {
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(angle);
        canvas.drawArc(
          Rect.fromLTWH(-w * 0.34, -w * 0.17, w * 0.34, w * 0.34),
          math.pi,
          math.pi,
          true,
          Paint()..color = color,
        );
        canvas.restore();
      }
      return;
    }
    // 8-petal translucent chromatic flower (Apple / One UI / HyperOS Gallery)
    const petalColors = [
      Color(0xCCFF9F0A),
      Color(0xCCFFD60A),
      Color(0xCC30D158),
      Color(0xCC32ADE6),
      Color(0xCC0A84FF),
      Color(0xCC5E5CE6),
      Color(0xCCBF5AF2),
      Color(0xCCFF375F),
    ];
    for (int i = 0; i < 8; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate((i / 8.0) * math.pi * 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(-w * 0.095, -w * 0.38, w * 0.19, w * 0.31),
          Radius.circular(w * 0.095),
        ),
        Paint()..color = petalColors[i],
      );
      canvas.restore();
    }
  }

  void _paintMaps(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFFE9F2E4));
    // Park patch
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w * 0.48, w * 0.55),
      Paint()..color = const Color(0xFF7AD97B),
    );
    // Secondary cream map quadrant
    canvas.drawRect(
      Rect.fromLTWH(w * 0.48, w * 0.48, w * 0.52, w * 0.52),
      Paint()..color = const Color(0xFFF7F2E7),
    );
    // Yellow road
    canvas.drawLine(
      Offset(0, w * 0.52),
      Offset(w, w * 0.52),
      Paint()
        ..color = const Color(0xFFFFCA28)
        ..strokeWidth = w * 0.10,
    );
    // Blue highway vertical
    canvas.drawLine(
      Offset(w * 0.52, 0),
      Offset(w * 0.52, w),
      Paint()
        ..color = const Color(0xFF2196F3)
        ..strokeWidth = w * 0.12,
    );
    // Navigation circle & arrow
    final badgeC = Offset(w * 0.32, w * 0.68);
    canvas.drawCircle(badgeC, w * 0.18, Paint()..color = Colors.white);
    canvas.drawCircle(
      badgeC,
      w * 0.145,
      Paint()..color = const Color(0xFF1D8BFF),
    );
    final arrow = Path()
      ..moveTo(badgeC.dx, badgeC.dy - w * 0.085)
      ..lineTo(badgeC.dx + w * 0.068, badgeC.dy + w * 0.065)
      ..lineTo(badgeC.dx, badgeC.dy + w * 0.03)
      ..lineTo(badgeC.dx - w * 0.068, badgeC.dy + w * 0.065)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);
  }

  void _paintCalendar(Canvas canvas, Size s) {
    final w = s.width;
    final bg = isDark ? const Color(0xFF23252C) : Colors.white;
    canvas.drawRect(Offset.zero & s, Paint()..color = bg);
    final accent = shell == OsHomeShell.pixel
        ? const Color(0xFF1A73E8)
        : const Color(0xFFFF3B30);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, w * 0.29),
      Paint()..color = accent,
    );
    final now = DateTime.now();
    final dayPainter = TextPainter(
      text: TextSpan(
        text: '${now.day}',
        style: TextStyle(
          color: isDark ? Colors.white : const Color(0xFF1C1C1E),
          fontSize: w * 0.44,
          fontWeight: FontWeight.w500,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    dayPainter.paint(
      canvas,
      Offset(
        (w - dayPainter.width) / 2,
        w * 0.37 + (w * 0.56 - dayPainter.height) / 2,
      ),
    );
  }

  void _paintClock(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF17181E));
    final c = Offset(w * 0.5, w * 0.5);
    final r = w * 0.40;
    canvas.drawCircle(
      c,
      r,
      Paint()..color = isDark ? const Color(0xFF292B34) : Colors.white,
    );
    final tickColor = isDark ? Colors.white70 : const Color(0xFF1E2028);
    for (int i = 0; i < 12; i++) {
      final a = (i / 12.0) * math.pi * 2;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * r * 0.78, c.dy + math.sin(a) * r * 0.78),
        Offset(c.dx + math.cos(a) * r * 0.90, c.dy + math.sin(a) * r * 0.90),
        Paint()
          ..color = tickColor
          ..strokeWidth = w * 0.024
          ..strokeCap = StrokeCap.round,
      );
    }
    // Hour & minute hands (10:10 aesthetic)
    canvas.drawLine(
      c,
      Offset(c.dx - r * 0.42, c.dy - r * 0.26),
      Paint()
        ..color = tickColor
        ..strokeWidth = w * 0.045
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      c,
      Offset(c.dx + r * 0.55, c.dy - r * 0.36),
      Paint()
        ..color = tickColor
        ..strokeWidth = w * 0.035
        ..strokeCap = StrokeCap.round,
    );
    // Orange-red second hand
    canvas.drawLine(
      c,
      Offset(c.dx + r * 0.08, c.dy + r * 0.64),
      Paint()
        ..color = const Color(0xFFFF6B00)
        ..strokeWidth = w * 0.02
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(c, w * 0.04, Paint()..color = const Color(0xFFFF6B00));
  }

  void _paintWeather(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(canvas, s, const Color(0xFF1D78E8), const Color(0xFF5FC3FF));
    // Glowing sun
    canvas.drawCircle(
      Offset(w * 0.62, w * 0.39),
      w * 0.17,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFFFEA70), Color(0xFFFFB300)],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.62, w * 0.39), radius: w * 0.17),
        ),
    );
    // Soft sculpted cloud
    final cloudPaint = Paint()..color = Colors.white.withValues(alpha: 0.94);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.18, w * 0.49, w * 0.60, w * 0.25),
        Radius.circular(w * 0.13),
      ),
      cloudPaint,
    );
    canvas.drawCircle(Offset(w * 0.37, w * 0.48), w * 0.15, cloudPaint);
    canvas.drawCircle(Offset(w * 0.55, w * 0.51), w * 0.12, cloudPaint);
  }

  void _paintNotes(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(
      Offset.zero & s,
      Paint()..color = isDark ? const Color(0xFF232429) : const Color(0xFFFFFEFA),
    );
    _fillGrad(
      canvas,
      Size(w, w * 0.28),
      const Color(0xFFFFD43B),
      const Color(0xFFF5B700),
    );
    final linePaint = Paint()
      ..color = isDark ? Colors.white12 : const Color(0xFFE2E4EA)
      ..strokeWidth = w * 0.02;
    for (int i = 0; i < 4; i++) {
      final y = w * (0.43 + i * 0.14);
      canvas.drawLine(Offset(w * 0.12, y), Offset(w * 0.88, y), linePaint);
    }
  }

  void _paintMail(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(canvas, s, const Color(0xFF1A84FF), const Color(0xFF47C5FF));
    final envRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.17, w * 0.29, w * 0.66, w * 0.42),
      Radius.circular(w * 0.06),
    );
    canvas.drawRRect(envRect, Paint()..color = Colors.white);
    final flap = Path()
      ..moveTo(w * 0.19, w * 0.31)
      ..lineTo(w * 0.50, w * 0.54)
      ..lineTo(w * 0.81, w * 0.31);
    canvas.drawPath(
      flap,
      Paint()
        ..color = const Color(0xFF2B99FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.042
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintMusic(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(canvas, s, const Color(0xFFFF4B6B), const Color(0xFFFA1F43));
    final p = Paint()..color = Colors.white;
    final stem = Path()
      ..moveTo(w * 0.40, w * 0.63)
      ..lineTo(w * 0.40, w * 0.28)
      ..lineTo(w * 0.72, w * 0.22)
      ..lineTo(w * 0.72, w * 0.57)
      ..lineTo(w * 0.65, w * 0.57)
      ..lineTo(w * 0.65, w * 0.34)
      ..lineTo(w * 0.47, w * 0.38)
      ..lineTo(w * 0.47, w * 0.63)
      ..close();
    canvas.drawPath(stem, p);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.37, w * 0.67),
        width: w * 0.18,
        height: w * 0.13,
      ),
      p,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.62, w * 0.61),
        width: w * 0.18,
        height: w * 0.13,
      ),
      p,
    );
  }

  void _paintSettings(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.windows11) {
      final c = Offset(w * 0.5, w * 0.5);
      _drawGear(
        canvas,
        c,
        w * 0.40,
        8,
        const Color(0xFF60A5FA),
        const Color(0xFF1D4ED8),
      );
      canvas.drawCircle(c, w * 0.14, Paint()..color = const Color(0xFF1E293B));
      return;
    }
    _fillGrad(canvas, s, const Color(0xFFD9DEE6), const Color(0xFF8C94A2));
    final c = Offset(w * 0.5, w * 0.5);
    _drawGear(
      canvas,
      c,
      w * 0.36,
      10,
      const Color(0xFF474E5A),
      const Color(0xFF2C313A),
    );
    canvas.drawCircle(c, w * 0.13, Paint()..color = const Color(0xFFD2D8E0));
  }

  void _drawGear(
    Canvas canvas,
    Offset c,
    double radius,
    int teeth,
    Color top,
    Color bottom,
  ) {
    final path = Path();
    final innerR = radius * 0.76;
    for (int i = 0; i < teeth * 2; i++) {
      final r = i.isEven ? radius : innerR;
      final a = (i / (teeth * 2)) * math.pi * 2;
      final pt = Offset(c.dx + math.cos(a) * r, c.dy + math.sin(a) * r);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(Rect.fromCircle(center: c, radius: radius)),
    );
  }

  void _paintFiles(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.windows11) {
      // Iconic Windows 11 golden folder with blue bottom clasp
      final tab = Path()
        ..moveTo(w * 0.08, w * 0.24)
        ..lineTo(w * 0.42, w * 0.24)
        ..lineTo(w * 0.50, w * 0.34)
        ..lineTo(w * 0.92, w * 0.34)
        ..lineTo(w * 0.92, w * 0.80)
        ..lineTo(w * 0.08, w * 0.80)
        ..close();
      canvas.drawPath(
        tab,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFD54F), Color(0xFFF5A623)],
          ).createShader(Offset.zero & s),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.24, w * 0.67, w * 0.52, w * 0.14),
          Radius.circular(w * 0.05),
        ),
        Paint()..color = const Color(0xFF0078D4),
      );
      return;
    }
    if (shell == OsHomeShell.ubuntu) {
      _fillGrad(canvas, s, const Color(0xFFF27835), const Color(0xFFD9531E));
    } else {
      canvas.drawRect(
        Offset.zero & s,
        Paint()..color = isDark ? const Color(0xFF202530) : Colors.white,
      );
    }
    final folderPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: shell == OsHomeShell.ubuntu
            ? const [Color(0xFFFFE0C7), Color(0xFFF9B684)]
            : const [Color(0xFF4CA8FF), Color(0xFF0A66E6)],
      ).createShader(Offset.zero & s);
    final folder = Path()
      ..moveTo(w * 0.16, w * 0.28)
      ..lineTo(w * 0.42, w * 0.28)
      ..lineTo(w * 0.49, w * 0.36)
      ..lineTo(w * 0.84, w * 0.36)
      ..lineTo(w * 0.84, w * 0.74)
      ..lineTo(w * 0.16, w * 0.74)
      ..close();
    canvas.drawPath(folder, folderPaint);
  }

  void _paintStore(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.harmonyOs) {
      _fillGrad(canvas, s, const Color(0xFFE53935), const Color(0xFFB71C1C));
      canvas.drawArc(
        Rect.fromLTWH(w * 0.32, w * 0.28, w * 0.36, w * 0.32),
        0,
        math.pi,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.075
          ..strokeCap = StrokeCap.round,
      );
      return;
    }
    if (shell == OsHomeShell.pixel ||
        shell == OsHomeShell.oneUi ||
        shell == OsHomeShell.hyperOs ||
        shell == OsHomeShell.colorOs) {
      // Google Play vibrant 4-color triangle on white/dark tile
      canvas.drawRect(
        Offset.zero & s,
        Paint()..color = isDark ? const Color(0xFF23252C) : Colors.white,
      );
      final play = Path()
        ..moveTo(w * 0.29, w * 0.22)
        ..lineTo(w * 0.78, w * 0.50)
        ..lineTo(w * 0.29, w * 0.78)
        ..close();
      canvas.drawPath(
        play,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF00D2FF), Color(0xFF34A853), Color(0xFFFBBC05), Color(0xFFEA4335)],
          ).createShader(Offset.zero & s),
      );
      return;
    }
    // Apple App Store blue A-frame
    _fillGrad(canvas, s, const Color(0xFF21B6FF), const Color(0xFF1565F5));
    final stroke = Paint()
      ..color = Colors.white
      ..strokeWidth = w * 0.075
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.50, w * 0.23), Offset(w * 0.27, w * 0.74), stroke);
    canvas.drawLine(Offset(w * 0.50, w * 0.23), Offset(w * 0.73, w * 0.74), stroke);
    canvas.drawLine(Offset(w * 0.24, w * 0.60), Offset(w * 0.76, w * 0.60), stroke);
  }

  void _paintYouTube(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(
      Offset.zero & s,
      Paint()..color = isDark ? const Color(0xFF20222A) : Colors.white,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.14, w * 0.26, w * 0.72, w * 0.48),
        Radius.circular(w * 0.12),
      ),
      Paint()..color = const Color(0xFFFF0000),
    );
    final tri = Path()
      ..moveTo(w * 0.43, w * 0.38)
      ..lineTo(w * 0.63, w * 0.50)
      ..lineTo(w * 0.43, w * 0.62)
      ..close();
    canvas.drawPath(tri, Paint()..color = Colors.white);
  }

  void _paintCalculator(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(canvas, s, const Color(0xFF2B2E36), const Color(0xFF191B20));
    final cells = [
      (0.27, 0.34, const Color(0xFF7B818E)),
      (0.50, 0.34, const Color(0xFF7B818E)),
      (0.73, 0.34, const Color(0xFFFF9F0A)),
      (0.27, 0.55, const Color(0xFF4C505C)),
      (0.50, 0.55, const Color(0xFF4C505C)),
      (0.73, 0.55, const Color(0xFFFF9F0A)),
      (0.27, 0.75, const Color(0xFF4C505C)),
      (0.50, 0.75, const Color(0xFF4C505C)),
      (0.73, 0.75, const Color(0xFFFF9F0A)),
    ];
    for (final (cx, cy, color) in cells) {
      canvas.drawCircle(Offset(w * cx, w * cy), w * 0.082, Paint()..color = color);
    }
  }

  void _paintFinder(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(canvas, s, const Color(0xFF39A6FF), const Color(0xFF1368E6));
    // Right pale face half
    final rightHalf = Path()
      ..moveTo(w * 0.54, 0)
      ..quadraticBezierTo(w * 0.44, w * 0.50, w * 0.52, w * 0.56)
      ..lineTo(w * 0.57, w * 0.56)
      ..lineTo(w * 0.54, w)
      ..lineTo(w, w)
      ..lineTo(w, 0)
      ..close();
    canvas.drawPath(rightHalf, Paint()..color = const Color(0xFFE7F4FF));
    // Eyes
    final eyePaint = Paint()
      ..color = const Color(0xFF152A4A)
      ..strokeWidth = w * 0.055
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.30, w * 0.30), Offset(w * 0.30, w * 0.41), eyePaint);
    canvas.drawLine(Offset(w * 0.72, w * 0.30), Offset(w * 0.72, w * 0.41), eyePaint);
    // Smile
    canvas.drawArc(
      Rect.fromLTWH(w * 0.24, w * 0.45, w * 0.52, w * 0.28),
      0.18 * math.pi,
      0.64 * math.pi,
      false,
      Paint()
        ..color = const Color(0xFF152A4A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.052
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintTrash(Canvas canvas, Size s) {
    final w = s.width;
    final body = Path()
      ..moveTo(w * 0.20, w * 0.24)
      ..lineTo(w * 0.80, w * 0.24)
      ..lineTo(w * 0.72, w * 0.88)
      ..lineTo(w * 0.28, w * 0.88)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE2E8F0), Color(0xFF94A3B8)],
        ).createShader(Offset.zero & s),
    );
    canvas.drawOval(
      Rect.fromLTWH(w * 0.20, w * 0.17, w * 0.60, w * 0.13),
      Paint()..color = const Color(0xFFF8FAFC),
    );
  }

  void _paintWinStart(Canvas canvas, Size s) {
    final w = s.width;
    final gap = w * 0.06;
    final cell = (w * 0.76 - gap) / 2;
    final start = w * 0.12;
    final rect = Offset.zero & s;
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF60D5FF), Color(0xFF0078D4)],
      ).createShader(rect);
    final r = Radius.circular(w * 0.05);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(start, start, cell, cell), r), paint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(start + cell + gap, start, cell, cell), r), paint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(start, start + cell + gap, cell, cell), r), paint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(start + cell + gap, start + cell + gap, cell, cell), r), paint);
  }

  void _paintEdge(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawCircle(
      c,
      w * 0.40,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF34D399), Color(0xFF0EA5E9), Color(0xFF1D4ED8)],
        ).createShader(Rect.fromCircle(center: c, radius: w * 0.40)),
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset(w * 0.55, w * 0.52), radius: w * 0.23),
      0.2,
      math.pi * 1.4,
      false,
      Paint()
        ..color = const Color(0xFF0F172A).withValues(alpha: 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.12
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintTerminal(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(
      canvas,
      s,
      shell == OsHomeShell.ubuntu
          ? const Color(0xFF3E1C36)
          : const Color(0xFF272B36),
      const Color(0xFF12141B),
    );
    final p = Paint()
      ..color = Colors.white
      ..strokeWidth = w * 0.068
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final chevron = Path()
      ..moveTo(w * 0.24, w * 0.36)
      ..lineTo(w * 0.42, w * 0.50)
      ..lineTo(w * 0.24, w * 0.64);
    canvas.drawPath(chevron, p);
    canvas.drawLine(Offset(w * 0.49, w * 0.64), Offset(w * 0.72, w * 0.64), p);
  }

  void _paintFirefox(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawCircle(
      c,
      w * 0.34,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF8B5CF6), Color(0xFF3B1D8F)],
        ).createShader(Rect.fromCircle(center: c, radius: w * 0.34)),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: w * 0.36),
      -math.pi * 0.2,
      math.pi * 1.45,
      false,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFFD54F), Color(0xFFFF6D00), Color(0xFFE11D48)],
        ).createShader(Offset.zero & s)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.16
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintUbuntuApps(Canvas canvas, Size s) {
    final w = s.width;
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.92);
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        canvas.drawCircle(
          Offset(w * (0.28 + c * 0.22), w * (0.28 + r * 0.22)),
          w * 0.06,
          dotPaint,
        );
      }
    }
  }

  void _paintMsStore(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.14, w * 0.26, w * 0.72, w * 0.60),
        Radius.circular(w * 0.08),
      ),
      Paint()..color = const Color(0xFFE2E8F0),
    );
    canvas.drawArc(
      Rect.fromLTWH(w * 0.34, w * 0.12, w * 0.32, w * 0.26),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = const Color(0xFF94A3B8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.065,
    );
    final sq = w * 0.15;
    final g = w * 0.03;
    final ox = w * 0.335;
    final oy = w * 0.42;
    canvas.drawRect(Rect.fromLTWH(ox, oy, sq, sq), Paint()..color = const Color(0xFFF25022));
    canvas.drawRect(Rect.fromLTWH(ox + sq + g, oy, sq, sq), Paint()..color = const Color(0xFF7FBA00));
    canvas.drawRect(Rect.fromLTWH(ox, oy + sq + g, sq, sq), Paint()..color = const Color(0xFF00A4EF));
    canvas.drawRect(Rect.fromLTWH(ox + sq + g, oy + sq + g, sq, sq), Paint()..color = const Color(0xFFFFB900));
  }

  @override
  bool shouldRepaint(covariant _OsStandardAppPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.shell != shell ||
      oldDelegate.isDark != isDark;
}
