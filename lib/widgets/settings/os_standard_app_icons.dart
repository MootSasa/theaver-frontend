import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/os_shell_detector.dart';

/// Standard built-in OS applications rendered inside the full-screen late-2026
/// home screen / desktop previews.
enum OsStandardAppKind {
  phone,
  messages,
  safari,
  chrome,
  browser,
  camera,
  photos,
  maps,
  calendar,
  clock,
  weather,
  notes,
  mail,
  gmail,
  music,
  facetime,
  settings,
  files,
  store,
  themes,
  security,
  youtube,
  calculator,
  finder,
  trash,
  winStart,
  edge,
  terminal,
  firefox,
  thunderbird,
  rhythmbox,
  libreoffice,
  ubuntuHelp,
  ubuntuApps,
  ubuntuHome,
  msStore,
}

/// Mathematical superellipse ("squircle") [OutlinedBorder] following
/// `|x / a|^n + |y / b|^n = 1`.
///
/// - `exponent = 4.6` matches the iconic iOS 26 / HyperOS 3 / HarmonyOS 6 /
///   ColorOS 16 continuous squircle.
/// - `exponent = 3.8` matches Samsung One UI 8.5's softer superellipse.
/// - `exponent = 2.0` produces a pure circle for Pixel Android 17 icons.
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
/// [shell], including optional Apple iOS 26 / iPadOS 26 / macOS 26 Liquid Glass
/// specular edge highlights.
class OsIconClip extends StatelessWidget {
  final OsHomeShell shell;
  final double size;
  final Widget child;
  final bool showShadow;
  final bool darkSurfaceRim;
  final bool liquidGlassRim;

  const OsIconClip({
    super.key,
    required this.shell,
    required this.size,
    required this.child,
    this.showShadow = true,
    this.darkSurfaceRim = false,
    this.liquidGlassRim = false,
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
            if (liquidGlassRim)
              IgnorePointer(
                child: CustomPaint(
                  painter: _LiquidGlassRimPainter(
                    shape: shape,
                    isDark: darkSurfaceRim,
                  ),
                ),
              )
            else if (darkSurfaceRim)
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
      color: Colors.white.withValues(alpha: 0.16),
      width: 0.7,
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

class _LiquidGlassRimPainter extends CustomPainter {
  final ShapeBorder shape;
  final bool isDark;

  const _LiquidGlassRimPainter({
    required this.shape,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect.deflate(0.45));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.022).clamp(0.8, 1.5)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.34 : 0.46),
          Colors.white.withValues(alpha: 0.04),
          Colors.white.withValues(alpha: isDark ? 0.22 : 0.28),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(rect);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.shape != shape || oldDelegate.isDark != isDark;
}

/// Renders a crisp, custom vector-painted standard OS app icon matching
/// late-2026 operating system releases.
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

  bool get _isApple =>
      shell == OsHomeShell.ios ||
      shell == OsHomeShell.ipadOs ||
      shell == OsHomeShell.macOs;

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
              kind == OsStandardAppKind.thunderbird ||
              kind == OsStandardAppKind.rhythmbox ||
              kind == OsStandardAppKind.libreoffice ||
              kind == OsStandardAppKind.ubuntuHelp ||
              kind == OsStandardAppKind.trash ||
              kind == OsStandardAppKind.ubuntuApps ||
              kind == OsStandardAppKind.ubuntuHome)) ||
      (shell == OsHomeShell.macOs && kind == OsStandardAppKind.trash);

  @override
  Widget build(BuildContext context) {
    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    final isRu = Localizations.maybeLocaleOf(context)?.languageCode == 'ru';
    final artwork = CustomPaint(
      size: Size.square(size),
      painter: _OsStandardAppPainter(
        kind: kind,
        shell: shell,
        isDark: isDark,
        fontFamily: fontFamily,
        isRu: isRu,
      ),
    );

    if (_isFramelessDesktopIcon) {
      return SizedBox(width: size, height: size, child: artwork);
    }

    return OsIconClip(
      shell: shell,
      size: size,
      showShadow: showShadow,
      darkSurfaceRim: isDark && _isApple,
      liquidGlassRim: _isApple,
      child: artwork,
    );
  }
}

class _OsStandardAppPainter extends CustomPainter {
  final OsStandardAppKind kind;
  final OsHomeShell shell;
  final bool isDark;
  final String? fontFamily;
  final bool isRu;

  const _OsStandardAppPainter({
    required this.kind,
    required this.shell,
    required this.isDark,
    this.fontFamily,
    this.isRu = false,
  });

  bool get _isApple =>
      shell == OsHomeShell.ios ||
      shell == OsHomeShell.ipadOs ||
      shell == OsHomeShell.macOs;

  bool get _appleDark => _isApple && isDark;

  void _fillAppleDarkBase(Canvas canvas, Size s) {
    _fillGrad(canvas, s, const Color(0xFF282A30), const Color(0xFF15161B));
  }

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
      case OsStandardAppKind.browser:
        _paintOemBrowser(canvas, size);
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
      case OsStandardAppKind.gmail:
        _paintGmail(canvas, size);
        break;
      case OsStandardAppKind.music:
        _paintMusic(canvas, size);
        break;
      case OsStandardAppKind.facetime:
        _paintFaceTime(canvas, size);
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
      case OsStandardAppKind.themes:
        _paintThemes(canvas, size);
        break;
      case OsStandardAppKind.security:
        _paintSecurity(canvas, size);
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
      case OsStandardAppKind.thunderbird:
        _paintThunderbird(canvas, size);
        break;
      case OsStandardAppKind.rhythmbox:
        _paintRhythmbox(canvas, size);
        break;
      case OsStandardAppKind.libreoffice:
        _paintLibreOffice(canvas, size);
        break;
      case OsStandardAppKind.ubuntuHelp:
        _paintUbuntuHelp(canvas, size);
        break;
      case OsStandardAppKind.ubuntuApps:
        _paintUbuntuApps(canvas, size);
        break;
      case OsStandardAppKind.ubuntuHome:
        _paintUbuntuHome(canvas, size);
        break;
      case OsStandardAppKind.msStore:
        _paintMsStore(canvas, size);
        break;
    }
  }

  void _fillGrad(
    Canvas canvas,
    Size s,
    Color top,
    Color bottom, {
    Alignment begin = Alignment.topCenter,
    Alignment end = Alignment.bottomCenter,
  }) {
    final rect = Offset.zero & s;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: begin,
          end: end,
          colors: [top, bottom],
        ).createShader(rect),
    );
  }

  void _paintPhone(Canvas canvas, Size s) {
    final w = s.width;
    Color glyphColor = Colors.white;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
      glyphColor = const Color(0xFF34E063);
    } else if (shell == OsHomeShell.pixel || shell == OsHomeShell.colorOs) {
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
      glyphColor = const Color(0xFF1A73E8);
    } else if (shell == OsHomeShell.oneUi) {
      _fillGrad(canvas, s, const Color(0xFF47DF6C), const Color(0xFF18A945));
    } else if (shell == OsHomeShell.hyperOs) {
      _fillGrad(canvas, s, const Color(0xFF4DE064), const Color(0xFF19B53B));
    } else {
      _fillGrad(canvas, s, const Color(0xFF65E874), const Color(0xFF1DB93D));
    }
    final p = Paint()..color = glyphColor;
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
    final w = s.width;
    if (shell == OsHomeShell.pixel) {
      // Android 17 Google Messages: white circle + overlapping royal/sky bubbles with chat tails.
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
      final backBubble = Paint()..color = const Color(0xFF1A73E8);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.19, w * 0.24, w * 0.50, w * 0.36),
          Radius.circular(w * 0.15),
        ),
        backBubble,
      );
      final backTail = Path()
        ..moveTo(w * 0.22, w * 0.50)
        ..lineTo(w * 0.18, w * 0.65)
        ..lineTo(w * 0.34, w * 0.57)
        ..close();
      canvas.drawPath(backTail, backBubble);

      final frontBubble = Paint()..color = const Color(0xFF66B2FF);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.33, w * 0.39, w * 0.48, w * 0.34),
          Radius.circular(w * 0.15),
        ),
        frontBubble,
      );
      final frontTail = Path()
        ..moveTo(w * 0.77, w * 0.64)
        ..lineTo(w * 0.82, w * 0.76)
        ..lineTo(w * 0.66, w * 0.71)
        ..close();
      canvas.drawPath(frontTail, frontBubble);
      return;
    }

    Color bubbleColor = Colors.white;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
      bubbleColor = const Color(0xFF34E063);
    } else if (shell == OsHomeShell.oneUi) {
      // Samsung One UI 8.5 Messages: sky-blue gradient squircle + white bubble with 3 blue dots.
      _fillGrad(
        canvas,
        s,
        const Color(0xFF47B3FF),
        const Color(0xFF1A78F5),
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
      bubbleColor = Colors.white;
    } else if (shell == OsHomeShell.colorOs) {
      _fillGrad(canvas, s, const Color(0xFF6AE057), const Color(0xFF2DC53F));
    } else {
      _fillGrad(canvas, s, const Color(0xFF64EC76), const Color(0xFF1CC63F));
    }

    final p = Paint()..color = bubbleColor;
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

    if (shell == OsHomeShell.oneUi) {
      final dotP = Paint()..color = const Color(0xFF1F82F8);
      for (final dx in const [0.37, 0.50, 0.63]) {
        canvas.drawCircle(Offset(w * dx, w * 0.47), w * 0.044, dotP);
      }
    }
  }

  void _paintFaceTime(Canvas canvas, Size s) {
    final w = s.width;
    Color glyph = Colors.white;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
      glyph = const Color(0xFF34E063);
    } else {
      _fillGrad(canvas, s, const Color(0xFF63EB73), const Color(0xFF1CC53F));
    }
    final p = Paint()..color = glyph;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.18, w * 0.31, w * 0.44, w * 0.38),
        Radius.circular(w * 0.09),
      ),
      p,
    );
    final lens = Path()
      ..moveTo(w * 0.64, w * 0.43)
      ..lineTo(w * 0.82, w * 0.33)
      ..lineTo(w * 0.82, w * 0.67)
      ..lineTo(w * 0.64, w * 0.57)
      ..close();
    canvas.drawPath(lens, p);
  }

  void _paintSafari(Canvas canvas, Size s) {
    final w = s.width;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
    } else {
      _fillGrad(canvas, s, const Color(0xFFFFFFFF), const Color(0xFFF0F4F9));
    }
    final center = Offset(w * 0.5, w * 0.5);
    final dialR = w * 0.425;
    canvas.drawCircle(
      center,
      dialR,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: _appleDark
              ? const [Color(0xFF1E9BF0), Color(0xFF0A48A8)]
              : const [Color(0xFF1ED6FF), Color(0xFF1B64F2)],
        ).createShader(Rect.fromCircle(center: center, radius: dialR)),
    );
    // Authentic Apple Safari 60 alternating long & short perimeter compass ticks
    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.88)
      ..strokeWidth = w * 0.011
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 60; i++) {
      final a = (i / 60.0) * math.pi * 2;
      final isMajor = i % 5 == 0;
      final r1 = dialR * (isMajor ? 0.72 : 0.83);
      final r2 = dialR * 0.935;
      canvas.drawLine(
        Offset(center.dx + math.cos(a) * r1, center.dy + math.sin(a) * r1),
        Offset(center.dx + math.cos(a) * r2, center.dy + math.sin(a) * r2),
        tickPaint,
      );
    }
    // Sleek, long, sharp 45-degree NE red / SW white faceted Safari needle reaching into ticks
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(math.pi / 4);
    final needleLen = dialR * 0.87;
    final needleHalfW = dialR * 0.145;
    final shadowPath = Path()
      ..moveTo(0, -needleLen)
      ..lineTo(needleHalfW, 0)
      ..lineTo(0, needleLen)
      ..lineTo(-needleHalfW, 0)
      ..close();
    canvas.save();
    canvas.translate(0, w * 0.018);
    canvas.drawPath(
      shadowPath,
      Paint()..color = Colors.black.withValues(alpha: 0.24),
    );
    canvas.restore();

    // Red NE half (faceted light left / deep crimson right)
    canvas.drawPath(
      Path()
        ..moveTo(0, -needleLen)
        ..lineTo(0, 0)
        ..lineTo(-needleHalfW, 0)
        ..close(),
      Paint()..color = const Color(0xFFFF453A),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, -needleLen)
        ..lineTo(needleHalfW, 0)
        ..lineTo(0, 0)
        ..close(),
      Paint()..color = const Color(0xFFD92118),
    );

    // White SW half (faceted pure white left / silver right)
    canvas.drawPath(
      Path()
        ..moveTo(0, needleLen)
        ..lineTo(-needleHalfW, 0)
        ..lineTo(0, 0)
        ..close(),
      Paint()..color = Colors.white,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, needleLen)
        ..lineTo(0, 0)
        ..lineTo(needleHalfW, 0)
        ..close(),
      Paint()..color = const Color(0xFFDCE3EE),
    );
    canvas.restore();
  }

  void _paintChrome(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    // Full-bleed circle on Pixel 17; crisp centered badge on white squircle for OEMs.
    final r = shell == OsHomeShell.pixel ? w * 0.50 : w * 0.425;
    final tR = r * 0.455;

    // Authentic Google Chrome: 3 flat vivid tangential arms at exact 120-degree symmetry
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    canvas.translate(c.dx, c.dy);

    const armColors = [
      Color(0xFFEA4335), // Top red
      Color(0xFFFBBC04), // Bottom-right yellow
      Color(0xFF34A853), // Bottom-left green
    ];
    const prevAngle = -math.pi / 2 - (2 * math.pi / 3);
    final pPrevX = tR * math.cos(prevAngle);
    final pPrevY = tR * math.sin(prevAngle);
    final dirPrevX = math.cos(prevAngle + math.pi / 2);
    final dirPrevY = math.sin(prevAngle + math.pi / 2);

    for (int i = 0; i < 3; i++) {
      canvas.save();
      canvas.rotate(i * (2 * math.pi / 3));
      final arm = Path()
        ..moveTo(0, 0)
        ..lineTo(pPrevX, pPrevY)
        ..lineTo(pPrevX + dirPrevX * r * 1.5, pPrevY + dirPrevY * r * 1.5)
        ..lineTo(0, -r * 1.7)
        ..lineTo(r * 1.5, -r * 1.2)
        ..lineTo(r * 1.5, -tR)
        ..lineTo(0, -tR)
        ..close();
      canvas.drawPath(arm, Paint()..color = armColors[i]);
      canvas.restore();
    }
    canvas.restore();

    // Even white halo ring and vivid flat Google blue center dot
    canvas.drawCircle(c, r * 0.47, Paint()..color = Colors.white);
    canvas.drawCircle(c, r * 0.385, Paint()..color = const Color(0xFF1A73E8));
  }

  void _paintOemBrowser(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    if (shell == OsHomeShell.oneUi) {
      // Samsung Internet (One UI 8.5): violet-to-indigo squircle + 3D white planet + tilted Saturn ring.
      _fillGrad(
        canvas,
        s,
        const Color(0xFF7D65FF),
        const Color(0xFF4F36E6),
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
      final orbitRect = Rect.fromCenter(
        center: Offset.zero,
        width: w * 0.80,
        height: w * 0.27,
      );
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(-0.44);
      canvas.drawArc(
        orbitRect,
        math.pi * 1.02,
        math.pi * 0.96,
        false,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.90)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.062
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();

      canvas.drawCircle(c, w * 0.258, Paint()..color = const Color(0xFF6147EE));
      canvas.drawCircle(
        c,
        w * 0.225,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.32, -0.32),
            colors: [Color(0xFFFFFFFF), Color(0xFFEEEAFF), Color(0xFFC9BEFF)],
          ).createShader(Rect.fromCircle(center: c, radius: w * 0.225)),
      );

      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(-0.44);
      canvas.drawArc(
        orbitRect,
        0.10,
        math.pi - 0.20,
        false,
        Paint()
          ..color = const Color(0xFF5D43EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.114
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawArc(
        orbitRect,
        -0.06,
        math.pi + 0.12,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.066
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
      return;
    }

    // All late-2026 Asian OEM browsers (HyperOS 3 Mi Browser, HarmonyOS 6 Browser, ColorOS 16 Internet)
    // use a crisp WHITE squircle with distinct royal/sky-blue globes and orbital arcs!
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);

    if (shell == OsHomeShell.harmonyOs) {
      // Huawei HarmonyOS 6 Browser: white squircle + royal-blue globe + tilted white star/orbital compass arc.
      final globeR = w * 0.34;
      canvas.drawCircle(
        c,
        globeR,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.30, -0.30),
            colors: [Color(0xFF389CFF), Color(0xFF1A64EB), Color(0xFF1041B8)],
          ).createShader(Rect.fromCircle(center: c, radius: globeR)),
      );
      // Clean white compass needle / orbital swoosh inside globe
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(-0.62);
      canvas.drawArc(
        Rect.fromCenter(center: Offset.zero, width: w * 0.78, height: w * 0.24),
        -0.12,
        math.pi + 0.24,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.058
          ..strokeCap = StrokeCap.round,
      );
      // 4-point star sparkle at upper-right orbit crest
      final star = Path()
        ..moveTo(w * 0.24, -w * 0.19)
        ..lineTo(w * 0.27, -w * 0.12)
        ..lineTo(w * 0.34, -w * 0.09)
        ..lineTo(w * 0.27, -w * 0.06)
        ..lineTo(w * 0.24, w * 0.01)
        ..lineTo(w * 0.21, -w * 0.06)
        ..lineTo(w * 0.14, -w * 0.09)
        ..lineTo(w * 0.21, -w * 0.12)
        ..close();
      canvas.drawPath(star, Paint()..color = Colors.white);
      canvas.restore();
      return;
    }

    if (shell == OsHomeShell.colorOs) {
      // OPPO ColorOS 16 Internet: white squircle + royal-blue 3D sphere + tilted cyan-blue orbital ring.
      final globeR = w * 0.31;
      final orbitRect = Rect.fromCenter(
        center: Offset.zero,
        width: w * 0.80,
        height: w * 0.26,
      );
      // Back cyan orbital ring
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(-0.46);
      canvas.drawArc(
        orbitRect,
        math.pi * 1.04,
        math.pi * 0.92,
        false,
        Paint()
          ..color = const Color(0xFF38BDF8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.060
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();

      // 3D royal-blue glossy sphere
      canvas.drawCircle(
        c,
        globeR,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.34, -0.34),
            colors: [Color(0xFF56C2FF), Color(0xFF2176F5), Color(0xFF1048C8)],
          ).createShader(Rect.fromCircle(center: c, radius: globeR)),
      );

      // Front luminous cyan-to-white orbital ring with subtle blue depth gap
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(-0.46);
      canvas.drawArc(
        orbitRect,
        0.08,
        math.pi - 0.16,
        false,
        Paint()
          ..color = const Color(0xFF1048C8).withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.095
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawArc(
        orbitRect,
        -0.05,
        math.pi + 0.10,
        false,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFF22D3EE), Color(0xFF7DD3FC), Color(0xFF38BDF8)],
          ).createShader(orbitRect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.062
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
      return;
    }

    // Xiaomi HyperOS 3 Mi Browser: white squircle + sky-to-royal blue globe + tilted white/cyan orbital swoosh.
    final globeR = w * 0.35;
    canvas.drawCircle(
      c,
      globeR,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.32, -0.32),
          colors: [Color(0xFF56D4FF), Color(0xFF1E84FA), Color(0xFF0E52D8)],
        ).createShader(Rect.fromCircle(center: c, radius: globeR)),
    );
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: c, radius: globeR)),
    );
    // Subtle translucent white globe meridians
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.022;
    canvas.drawOval(
      Rect.fromCenter(center: c, width: globeR * 1.02, height: globeR * 2.02),
      gridPaint,
    );
    canvas.drawLine(
      Offset(c.dx - globeR, c.dy),
      Offset(c.dx + globeR, c.dy),
      gridPaint,
    );
    canvas.restore();

    // Sweeping SW-to-NE white/cyan orbital swoosh
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.52);
    canvas.drawArc(
      Rect.fromCenter(center: Offset.zero, width: w * 0.76, height: w * 0.25),
      -0.08,
      math.pi + 0.16,
      false,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFFFFFF), Color(0xFFBAE6FD), Color(0xFFFFFFFF)],
        ).createShader(
          Rect.fromCenter(center: Offset.zero, width: w * 0.76, height: w * 0.25),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.062
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  void _paintCamera(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);

    if (shell == OsHomeShell.oneUi || shell == OsHomeShell.colorOs) {
      // Samsung One UI 8.5 & OPPO ColorOS 16: light-grey/silver-white squircle +
      // dark charcoal rounded camera body silhouette + black optical lens + accent dot!
      _fillGrad(canvas, s, const Color(0xFFF2F4F8), const Color(0xFFDDE2EB));
      const bodyColor = Color(0xFF282D38);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.16, w * 0.31, w * 0.68, w * 0.45),
          Radius.circular(w * 0.11),
        ),
        Paint()..color = bodyColor,
      );
      final hump = Path()
        ..moveTo(w * 0.33, w * 0.32)
        ..lineTo(w * 0.39, w * 0.22)
        ..lineTo(w * 0.61, w * 0.22)
        ..lineTo(w * 0.67, w * 0.32)
        ..close();
      canvas.drawPath(hump, Paint()..color = bodyColor);
      final lensC = Offset(w * 0.50, w * 0.535);
      canvas.drawCircle(
        lensC,
        w * 0.16,
        Paint()..color = const Color(0xFFE5E9F0),
      );
      canvas.drawCircle(
        lensC,
        w * 0.125,
        Paint()..color = const Color(0xFF111622),
      );
      canvas.drawCircle(
        Offset(w * 0.46, w * 0.50),
        w * 0.032,
        Paint()..color = const Color(0xCC93C5FD),
      );
      // Iconic One UI coral-red dot / ColorOS orange dot at top-right of camera body
      canvas.drawCircle(
        Offset(w * 0.72, w * 0.40),
        w * 0.036,
        Paint()
          ..color = shell == OsHomeShell.oneUi
              ? const Color(0xFFFF4557)
              : const Color(0xFFFF6D00),
      );
      return;
    }

    if (shell == OsHomeShell.hyperOs || _isApple) {
      // iOS 26 / iPadOS 26 / macOS 26 & Xiaomi HyperOS 3:
      // single large centered multi-ring optical glass lens on metallic silver-grey (or Apple Dark) squircle!
      if (_appleDark) {
        _fillAppleDarkBase(canvas, s);
      } else {
        _fillGrad(canvas, s, const Color(0xFFE2E6EE), const Color(0xFFB4BCC9));
      }

      // Outer gunmetal camera barrel ring
      canvas.drawCircle(
        c,
        w * 0.37,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF565E6E), Color(0xFF1A1E26)],
          ).createShader(Rect.fromCircle(center: c, radius: w * 0.37)),
      );
      // Fine metallic inner bezel ring
      canvas.drawCircle(
        c,
        w * 0.30,
        Paint()
          ..color = const Color(0xFF8A94A6).withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.02,
      );
      // Deep optical glass lens with cobalt/violet refraction
      canvas.drawCircle(
        c,
        w * 0.265,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(-0.28, -0.28),
            colors: [
              Color(0xFF3B82F6),
              Color(0xFF1E1B4B),
              Color(0xFF050814),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: w * 0.265)),
      );
      canvas.drawCircle(c, w * 0.135, Paint()..color = const Color(0xFF090D16));
      // Specular optical glass glints
      canvas.drawCircle(
        Offset(w * 0.41, w * 0.40),
        w * 0.056,
        Paint()..color = const Color(0xCC93C5FD),
      );
      canvas.drawCircle(
        Offset(w * 0.59, w * 0.59),
        w * 0.028,
        Paint()..color = const Color(0x99A78BFA),
      );
      if (shell == OsHomeShell.hyperOs) {
        canvas.drawCircle(
          Offset(w * 0.78, w * 0.22),
          w * 0.036,
          Paint()..color = const Color(0xFFFACC15),
        );
      }
      return;
    }

    // Pixel Android 17 & HarmonyOS 6: white/silver base + dark camera body.
    if (shell == OsHomeShell.pixel) {
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    } else {
      _fillGrad(canvas, s, const Color(0xFFF5F7FB), const Color(0xFFDCE2EC));
    }
    const bodyColor = Color(0xFF232833);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.17, w * 0.31, w * 0.66, w * 0.44),
        Radius.circular(w * 0.09),
      ),
      Paint()..color = bodyColor,
    );
    final hump = Path()
      ..moveTo(w * 0.34, w * 0.32)
      ..lineTo(w * 0.40, w * 0.22)
      ..lineTo(w * 0.60, w * 0.22)
      ..lineTo(w * 0.66, w * 0.32)
      ..close();
    canvas.drawPath(hump, Paint()..color = bodyColor);
    final lensCenter = Offset(w * 0.50, w * 0.53);
    canvas.drawCircle(
      lensCenter,
      w * 0.155,
      Paint()..color = const Color(0xFF475569),
    );
    canvas.drawCircle(
      lensCenter,
      w * 0.115,
      Paint()..color = const Color(0xFF0F172A),
    );
    canvas.drawCircle(
      Offset(w * 0.46, w * 0.49),
      w * 0.032,
      Paint()..color = const Color(0xAA7DD3FC),
    );
  }

  void _paintPhotos(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);

    if (shell == OsHomeShell.oneUi) {
      // Samsung One UI 8.5 Gallery: coral-red-to-magenta gradient + 6-petal flower.
      _fillGrad(
        canvas,
        s,
        const Color(0xFFFF5A79),
        const Color(0xFFD91E5B),
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
      for (int i = 0; i < 6; i++) {
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate((i / 6.0) * math.pi * 2);
        canvas.drawOval(
          Rect.fromLTWH(-w * 0.10, -w * 0.36, w * 0.20, w * 0.30),
          Paint()
            ..color = i.isEven
                ? Colors.white.withValues(alpha: 0.96)
                : const Color(0xFFFFD1DF),
        );
        canvas.restore();
      }
      canvas.drawCircle(c, w * 0.08, Paint()..color = const Color(0xFFFFB4C8));
      return;
    }

    if (shell == OsHomeShell.colorOs) {
      // ColorOS 16 Photos: sky-blue gradient + bright yellow sun top-left + two smooth rounded hills.
      _fillGrad(canvas, s, const Color(0xFF42C3FF), const Color(0xFF1A7DF5));
      canvas.drawCircle(
        Offset(w * 0.30, w * 0.30),
        w * 0.105,
        Paint()..color = const Color(0xFFFFE24D),
      );
      final hillBack = Path()
        ..moveTo(w * 0.26, w)
        ..quadraticBezierTo(w * 0.68, w * 0.30, w * 1.06, w)
        ..close();
      canvas.drawPath(
        hillBack,
        Paint()..color = const Color(0xFFD9F2FF).withValues(alpha: 0.85),
      );
      final hillFront = Path()
        ..moveTo(-w * 0.06, w)
        ..quadraticBezierTo(w * 0.34, w * 0.38, w * 0.78, w)
        ..close();
      canvas.drawPath(hillFront, Paint()..color = Colors.white);
      return;
    }

    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
    } else {
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    }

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

    // HyperOS 3 Gallery uses 6 rainbow petals; Apple Photos & HarmonyOS 6 Gallery use 8 petals.
    final int petals = shell == OsHomeShell.hyperOs ? 6 : 8;
    const petalColors = [
      Color(0xDDFF9F0A),
      Color(0xDDFFD60A),
      Color(0xDD30D158),
      Color(0xDD32ADE6),
      Color(0xDD0A84FF),
      Color(0xDD5E5CE6),
      Color(0xDDBF5AF2),
      Color(0xDDFF375F),
    ];
    for (int i = 0; i < petals; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate((i / petals) * math.pi * 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(-w * 0.095, -w * 0.38, w * 0.19, w * 0.31),
          Radius.circular(w * 0.095),
        ),
        Paint()..color = petalColors[i % petalColors.length],
      );
      canvas.restore();
    }
  }

  void _paintMaps(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.harmonyOs) {
      // Huawei Petal Maps (HarmonyOS 6): white squircle with soft pastel map + crimson-red & blue 3D pin.
      canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFFFDFBF6));
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w * 0.45, w * 0.46),
        Paint()..color = const Color(0xFFCFF2D6),
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.56, w * 0.54, w * 0.44, w * 0.46),
        Paint()..color = const Color(0xFFD3ECFF),
      );
      canvas.drawLine(
        Offset(0, w * 0.54),
        Offset(w, w * 0.40),
        Paint()
          ..color = const Color(0xFFFFE599)
          ..strokeWidth = w * 0.08,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w * 0.50, w * 0.82),
          width: w * 0.26,
          height: w * 0.075,
        ),
        Paint()..color = const Color(0x301E3A8A),
      );
      final pin = Path()
        ..moveTo(w * 0.50, w * 0.81)
        ..cubicTo(w * 0.25, w * 0.57, w * 0.23, w * 0.24, w * 0.50, w * 0.20)
        ..cubicTo(w * 0.77, w * 0.24, w * 0.75, w * 0.57, w * 0.50, w * 0.81)
        ..close();
      canvas.drawPath(
        pin,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFF3B6B), Color(0xFFD81B5B), Color(0xFF2563EB)],
            stops: [0.0, 0.58, 1.0],
          ).createShader(Offset.zero & s),
      );
      canvas.drawCircle(
        Offset(w * 0.50, w * 0.43),
        w * 0.115,
        Paint()..color = Colors.white,
      );
      return;
    }

    if (shell == OsHomeShell.pixel) {
      // Google Maps (Pixel Android 17): crisp white circle + iconic 4-color teardrop pin.
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
      final pin = Path()
        ..moveTo(w * 0.50, w * 0.84)
        ..cubicTo(w * 0.42, w * 0.71, w * 0.25, w * 0.57, w * 0.25, w * 0.42)
        ..arcToPoint(
          Offset(w * 0.75, w * 0.42),
          radius: Radius.circular(w * 0.25),
        )
        ..cubicTo(w * 0.75, w * 0.57, w * 0.58, w * 0.71, w * 0.50, w * 0.84)
        ..close();
      canvas.save();
      canvas.clipPath(pin);
      canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF34A853));
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.47, w * 0.12)
          ..lineTo(w * 0.85, w * 0.12)
          ..lineTo(w * 0.85, w * 0.50)
          ..lineTo(w * 0.50, w * 0.42)
          ..close(),
        Paint()..color = const Color(0xFF4285F4),
      );
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.15, w * 0.12)
          ..lineTo(w * 0.58, w * 0.12)
          ..lineTo(w * 0.50, w * 0.42)
          ..lineTo(w * 0.15, w * 0.36)
          ..close(),
        Paint()..color = const Color(0xFFEA4335),
      );
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.15, w * 0.33)
          ..lineTo(w * 0.50, w * 0.42)
          ..lineTo(w * 0.42, w * 0.70)
          ..lineTo(w * 0.15, w * 0.62)
          ..close(),
        Paint()..color = const Color(0xFFFBBC04),
      );
      canvas.restore();
      canvas.drawCircle(
        Offset(w * 0.50, w * 0.42),
        w * 0.108,
        Paint()..color = Colors.white,
      );
      return;
    }

    // Apple Maps (iOS 26 / iPadOS 26 / macOS 26 Light & Dark)
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..color = _appleDark ? const Color(0xFF1F242C) : const Color(0xFFF3EFE6),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(-w * 0.08, -w * 0.08, w * 0.56, w * 0.58),
        Radius.circular(w * 0.12),
      ),
      Paint()
        ..color = _appleDark ? const Color(0xFF1D4D33) : const Color(0xFF7BE082),
    );
    canvas.drawRect(
      Rect.fromLTWH(w * 0.54, 0, w * 0.46, w * 0.46),
      Paint()
        ..color = _appleDark ? const Color(0xFF253242) : const Color(0xFFEAE5DA),
    );
    canvas.drawCircle(
      Offset(w * 0.78, w * 0.74),
      w * 0.18,
      Paint()
        ..color = _appleDark ? const Color(0xFF235238) : const Color(0xFF8BE28E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.075,
    );
    canvas.drawLine(
      Offset(0, w * 0.74),
      Offset(w, w * 0.74),
      Paint()
        ..color = _appleDark ? const Color(0xFF333944) : Colors.white
        ..strokeWidth = w * 0.055,
    );
    canvas.drawLine(
      Offset(0, w * 0.50),
      Offset(w, w * 0.50),
      Paint()
        ..color = _appleDark ? const Color(0xFFD69F1D) : const Color(0xFFFFCA28)
        ..strokeWidth = w * 0.105,
    );
    canvas.drawLine(
      Offset(w * 0.52, 0),
      Offset(w * 0.52, w),
      Paint()
        ..color = _appleDark ? const Color(0xFF17202C) : Colors.white
        ..strokeWidth = w * 0.16,
    );
    canvas.drawLine(
      Offset(w * 0.52, 0),
      Offset(w * 0.52, w),
      Paint()
        ..color = const Color(0xFF1D8BFF)
        ..strokeWidth = w * 0.115,
    );
    final badgeC = Offset(w * 0.31, w * 0.68);
    canvas.drawCircle(
      badgeC,
      w * 0.185,
      Paint()..color = _appleDark ? const Color(0xFF2B313B) : Colors.white,
    );
    canvas.drawCircle(
      badgeC,
      w * 0.150,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF38A6FF), Color(0xFF0A6EF5)],
        ).createShader(Rect.fromCircle(center: badgeC, radius: w * 0.15)),
    );
    final arrow = Path()
      ..moveTo(badgeC.dx, badgeC.dy - w * 0.088)
      ..lineTo(badgeC.dx + w * 0.070, badgeC.dy + w * 0.068)
      ..lineTo(badgeC.dx, badgeC.dy + w * 0.028)
      ..lineTo(badgeC.dx - w * 0.070, badgeC.dy + w * 0.068)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);
  }

  String _calendarWeekdayLabel(DateTime now, {bool titleCase = false}) {
    if (titleCase) {
      const ru = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
      const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return isRu ? ru[now.weekday - 1] : en[now.weekday - 1];
    }
    const ru = ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ', 'ВС'];
    const en = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return isRu ? ru[now.weekday - 1] : en[now.weekday - 1];
  }

  void _paintCalendar(Canvas canvas, Size s) {
    final w = s.width;
    final now = DateTime.now();
    final dayStr = '${now.day}';

    if (shell == OsHomeShell.pixel) {
      // Google Calendar (Pixel Android 17): white circle + 4-color rounded square frame + blue day numeral.
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
      final frameRect = Rect.fromLTWH(w * 0.21, w * 0.21, w * 0.58, w * 0.58);
      final frameRRect = RRect.fromRectAndRadius(
        frameRect,
        Radius.circular(w * 0.09),
      );
      canvas.save();
      canvas.clipRRect(frameRRect);
      canvas.drawRect(frameRect, Paint()..color = const Color(0xFF4285F4));
      canvas.drawRect(
        Rect.fromLTWH(w * 0.67, w * 0.21, w * 0.14, w * 0.46),
        Paint()..color = const Color(0xFF34A853),
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.21, w * 0.67, w * 0.46, w * 0.14),
        Paint()..color = const Color(0xFFFBBC04),
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.67, w * 0.21, w * 0.14, w * 0.12),
        Paint()..color = const Color(0xFF1967D2),
      );
      canvas.drawRect(
        Rect.fromLTWH(w * 0.21, w * 0.67, w * 0.12, w * 0.14),
        Paint()..color = const Color(0xFF188038),
      );
      final fold = Path()
        ..moveTo(w * 0.67, w * 0.67)
        ..lineTo(w * 0.80, w * 0.67)
        ..lineTo(w * 0.67, w * 0.80)
        ..close();
      canvas.drawPath(fold, Paint()..color = const Color(0xFFEA4335));
      final cut = Path()
        ..moveTo(w * 0.80, w * 0.67)
        ..lineTo(w * 0.80, w * 0.80)
        ..lineTo(w * 0.67, w * 0.80)
        ..close();
      canvas.drawPath(cut, Paint()..color = Colors.white);
      canvas.drawRect(
        Rect.fromLTWH(w * 0.32, w * 0.32, w * 0.36, w * 0.36),
        Paint()..color = Colors.white,
      );
      canvas.restore();

      final dayPainter = TextPainter(
        text: TextSpan(
          text: dayStr,
          style: TextStyle(
            fontFamily: fontFamily,
            color: const Color(0xFF1A73E8),
            fontSize: w * 0.27,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      dayPainter.paint(
        canvas,
        Offset(
          (w - dayPainter.width) / 2,
          (w - dayPainter.height) / 2 + w * 0.01,
        ),
      );
      return;
    }

    if (_isApple) {
      // Apple iOS 26 / iPadOS 26 / macOS 26 Calendar: NO red bar!
      // Clean white/charcoal tile + red Title-Case weekday ("Вт" / "Tue") + sleek large date numeral.
      if (_appleDark) {
        _fillAppleDarkBase(canvas, s);
      } else {
        _fillGrad(canvas, s, const Color(0xFFFFFFFF), const Color(0xFFF6F7FA));
      }
      final wdPainter = TextPainter(
        text: TextSpan(
          text: _calendarWeekdayLabel(now, titleCase: true),
          style: TextStyle(
            fontFamily: fontFamily,
            color: _appleDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30),
            fontSize: w * 0.20,
            fontWeight: FontWeight.w700,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      wdPainter.paint(
        canvas,
        Offset((w - wdPainter.width) / 2, w * 0.14),
      );

      final dayPainter = TextPainter(
        text: TextSpan(
          text: dayStr,
          style: TextStyle(
            fontFamily: fontFamily,
            color: _appleDark ? Colors.white : const Color(0xFF1C1C1E),
            fontSize: w * 0.50,
            fontWeight: FontWeight.w400,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      dayPainter.paint(
        canvas,
        Offset(
          (w - dayPainter.width) / 2,
          w * 0.35 + (w * 0.54 - dayPainter.height) / 2,
        ),
      );
      return;
    }

    // Android OEMs:
    // - One UI 8.5: white squircle + teal-green top pill/header bar + bold black numeral
    // - HyperOS / HarmonyOS / ColorOS: white squircle + crimson/coral top header + bold black numeral
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    final (Color hTop, Color hBot) = switch (shell) {
      OsHomeShell.oneUi => (const Color(0xFF14C29B), const Color(0xFF0A9D7C)),
      OsHomeShell.harmonyOs => (const Color(0xFFE53935), const Color(0xFFC62828)),
      OsHomeShell.colorOs => (const Color(0xFFFF5E6C), const Color(0xFFE11D48)),
      _ => (const Color(0xFFFF5747), const Color(0xFFE53935)),
    };
    if (shell == OsHomeShell.oneUi) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.16, w * 0.13, w * 0.68, w * 0.22),
          Radius.circular(w * 0.11),
        ),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [hTop, hBot],
          ).createShader(Rect.fromLTWH(w * 0.16, w * 0.13, w * 0.68, w * 0.22)),
      );
    } else {
      _fillGrad(canvas, Size(w, w * 0.30), hTop, hBot);
    }

    final wdPainter = TextPainter(
      text: TextSpan(
        text: _calendarWeekdayLabel(now),
        style: TextStyle(
          fontFamily: fontFamily,
          color: Colors.white.withValues(alpha: 0.96),
          fontSize: w * (shell == OsHomeShell.oneUi ? 0.145 : 0.155),
          fontWeight: FontWeight.w700,
          letterSpacing: w * 0.008,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    wdPainter.paint(
      canvas,
      Offset(
        (w - wdPainter.width) / 2,
        shell == OsHomeShell.oneUi
            ? w * 0.13 + (w * 0.22 - wdPainter.height) / 2
            : (w * 0.30 - wdPainter.height) / 2 + w * 0.01,
      ),
    );

    final dayPainter = TextPainter(
      text: TextSpan(
        text: dayStr,
        style: TextStyle(
          fontFamily: fontFamily,
          color: const Color(0xFF1D2028),
          fontSize: w * 0.45,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    dayPainter.paint(
      canvas,
      Offset(
        (w - dayPainter.width) / 2,
        w * 0.36 + (w * 0.54 - dayPainter.height) / 2,
      ),
    );
  }

  void _paintClock(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.oneUi ||
        shell == OsHomeShell.hyperOs ||
        shell == OsHomeShell.colorOs) {
      // One UI 8.5, HyperOS 3, ColorOS 16 all use a clean WHITE squircle base for Clock.
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    } else {
      canvas.drawRect(
        Offset.zero & s,
        Paint()..color = const Color(0xFF17181E),
      );
    }
    final c = Offset(w * 0.5, w * 0.5);
    final r = w * 0.405;
    final bool darkDial = _appleDark || shell == OsHomeShell.hyperOs;
    final Color dialBg = darkDial
        ? const Color(0xFF20232C)
        : shell == OsHomeShell.oneUi
            ? const Color(0xFFE7E6F8)
            : Colors.white;
    canvas.drawCircle(c, r, Paint()..color = dialBg);
    if (shell == OsHomeShell.colorOs) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = const Color(0xFFE2E6EE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.025,
      );
    }

    final tickColor = darkDial ? Colors.white70 : const Color(0xFF1E2028);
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
    final Color secColor = shell == OsHomeShell.oneUi
        ? const Color(0xFF6C5CE7)
        : shell == OsHomeShell.colorOs
            ? const Color(0xFFE53935)
            : const Color(0xFFFF6B00);
    canvas.drawLine(
      c,
      Offset(c.dx + r * 0.08, c.dy + r * 0.64),
      Paint()
        ..color = secColor
        ..strokeWidth = w * 0.022
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(c, w * 0.04, Paint()..color = secColor);
  }

  void _paintWeather(Canvas canvas, Size s) {
    final w = s.width;
    if (_appleDark) {
      _fillGrad(canvas, s, const Color(0xFF1B2B4A), const Color(0xFF0E1626));
    } else if (shell == OsHomeShell.harmonyOs) {
      _fillGrad(canvas, s, const Color(0xFF2C85FF), const Color(0xFF165CD8));
    } else {
      _fillGrad(canvas, s, const Color(0xFF1D78E8), const Color(0xFF5FC3FF));
    }
    canvas.drawCircle(
      Offset(w * 0.62, w * 0.39),
      w * 0.175,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFFFEA70), Color(0xFFFFB300)],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.62, w * 0.39), radius: w * 0.175),
        ),
    );
    final cloudPaint = Paint()..color = Colors.white.withValues(alpha: 0.96);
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
    if (shell == OsHomeShell.oneUi) {
      // Samsung Notes (One UI 8.5): vibrant coral-orange squircle + white lined page with folded corner + pen.
      _fillGrad(canvas, s, const Color(0xFFFF7A45), const Color(0xFFF04E23));
      final page = Path()
        ..moveTo(w * 0.24, w * 0.20)
        ..lineTo(w * 0.72, w * 0.20)
        ..quadraticBezierTo(w * 0.76, w * 0.20, w * 0.76, w * 0.25)
        ..lineTo(w * 0.76, w * 0.65)
        ..lineTo(w * 0.62, w * 0.80)
        ..lineTo(w * 0.25, w * 0.80)
        ..quadraticBezierTo(w * 0.20, w * 0.80, w * 0.20, w * 0.75)
        ..lineTo(w * 0.20, w * 0.25)
        ..quadraticBezierTo(w * 0.20, w * 0.20, w * 0.24, w * 0.20)
        ..close();
      canvas.drawPath(page, Paint()..color = Colors.white);
      // Folded bottom-right dog-ear
      final fold = Path()
        ..moveTo(w * 0.62, w * 0.80)
        ..lineTo(w * 0.62, w * 0.66)
        ..lineTo(w * 0.76, w * 0.65)
        ..close();
      canvas.drawPath(fold, Paint()..color = const Color(0xFFFFC5AD));
      final lineP = Paint()
        ..color = const Color(0xFFFF9A70)
        ..strokeWidth = w * 0.036
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(w * 0.30, w * 0.36), Offset(w * 0.64, w * 0.36), lineP);
      canvas.drawLine(Offset(w * 0.30, w * 0.49), Offset(w * 0.60, w * 0.49), lineP);
      canvas.drawLine(Offset(w * 0.30, w * 0.62), Offset(w * 0.50, w * 0.62), lineP);
      return;
    }

    if (shell == OsHomeShell.hyperOs || shell == OsHomeShell.colorOs) {
      // HyperOS 3 / ColorOS 16 Notes: amber-yellow squircle + ruled lines + sharp sculpted pen.
      _fillGrad(canvas, s, const Color(0xFFFFCA3A), const Color(0xFFF59E0B));
      final lineP = Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..strokeWidth = w * 0.052
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(w * 0.22, w * 0.33), Offset(w * 0.58, w * 0.33), lineP);
      canvas.drawLine(Offset(w * 0.22, w * 0.50), Offset(w * 0.50, w * 0.50), lineP);
      canvas.drawLine(Offset(w * 0.22, w * 0.67), Offset(w * 0.42, w * 0.67), lineP);

      canvas.save();
      canvas.translate(w * 0.65, w * 0.54);
      canvas.rotate(math.pi / 5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(0, -w * 0.03), width: w * 0.115, height: w * 0.30),
          Radius.circular(w * 0.025),
        ),
        Paint()..color = Colors.white,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(0, -w * 0.235), width: w * 0.115, height: w * 0.075),
          Radius.circular(w * 0.03),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.88),
      );
      final nib = Path()
        ..moveTo(-w * 0.057, w * 0.135)
        ..lineTo(w * 0.057, w * 0.135)
        ..lineTo(0, w * 0.255)
        ..close();
      canvas.drawPath(nib, Paint()..color = Colors.white);
      canvas.restore();
      return;
    }

    // Apple iOS 26 / iPadOS 26 / macOS 26 Notes: bright yellow frosted header + perforated dot line + 2 ruled lines.
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..color = _appleDark ? const Color(0xFF1F2127) : const Color(0xFFFFFEFA),
    );
    _fillGrad(
      canvas,
      Size(w, w * 0.28),
      const Color(0xFFFFD63D),
      const Color(0xFFF5B700),
    );
    // Subtle perforated tear dots under header
    final dotP = Paint()
      ..color = _appleDark ? Colors.white24 : const Color(0xFFD0D4DE);
    for (int i = 0; i < 9; i++) {
      canvas.drawCircle(
        Offset(w * (0.14 + i * 0.09), w * 0.345),
        w * 0.012,
        dotP,
      );
    }
    // Two clean horizontal ruled lines (iOS 26 Notes redesign)
    final linePaint = Paint()
      ..color = _appleDark ? Colors.white12 : const Color(0xFFE0E3EB)
      ..strokeWidth = w * 0.024;
    canvas.drawLine(Offset(w * 0.12, w * 0.56), Offset(w * 0.88, w * 0.56), linePaint);
    canvas.drawLine(Offset(w * 0.12, w * 0.76), Offset(w * 0.88, w * 0.76), linePaint);
  }

  void _paintMail(Canvas canvas, Size s) {
    final w = s.width;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
    } else {
      _fillGrad(canvas, s, const Color(0xFF1A84FF), const Color(0xFF47C5FF));
    }
    final envRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.17, w * 0.29, w * 0.66, w * 0.42),
      Radius.circular(w * 0.06),
    );
    canvas.drawRRect(
      envRect,
      Paint()..color = _appleDark ? const Color(0xFF38A9FF) : Colors.white,
    );
    final flap = Path()
      ..moveTo(w * 0.19, w * 0.31)
      ..lineTo(w * 0.50, w * 0.54)
      ..lineTo(w * 0.81, w * 0.31);
    canvas.drawPath(
      flap,
      Paint()
        ..color = _appleDark ? const Color(0xFF15161B) : const Color(0xFF2B99FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.044
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintGmail(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    final stroke = w * 0.11;
    canvas.drawLine(
      Offset(w * 0.25, w * 0.70),
      Offset(w * 0.25, w * 0.34),
      Paint()
        ..color = const Color(0xFF4285F4)
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(w * 0.75, w * 0.70),
      Offset(w * 0.75, w * 0.34),
      Paint()
        ..color = const Color(0xFF34A853)
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(w * 0.25, w * 0.34),
      Offset(w * 0.50, w * 0.55),
      Paint()
        ..color = const Color(0xFFEA4335)
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(w * 0.50, w * 0.55),
      Offset(w * 0.75, w * 0.34),
      Paint()
        ..color = const Color(0xFFFBBC05)
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawSculptedDoubleNote(Canvas canvas, Rect b, Color color) {
    final ox = b.left;
    final oy = b.top;
    final u = b.width;
    final p = Paint()..color = color;

    final beamAndStems = Path()
      ..moveTo(ox + u * 0.32, oy + u * 0.75)
      ..lineTo(ox + u * 0.32, oy + u * 0.25)
      ..quadraticBezierTo(ox + u * 0.32, oy + u * 0.19, ox + u * 0.38, oy + u * 0.18)
      ..lineTo(ox + u * 0.85, oy + u * 0.085)
      ..quadraticBezierTo(ox + u * 0.91, oy + u * 0.073, ox + u * 0.91, oy + u * 0.135)
      ..lineTo(ox + u * 0.91, oy + u * 0.65)
      ..lineTo(ox + u * 0.81, oy + u * 0.65)
      ..lineTo(ox + u * 0.81, oy + u * 0.285)
      ..lineTo(ox + u * 0.42, oy + u * 0.365)
      ..lineTo(ox + u * 0.42, oy + u * 0.75)
      ..close();
    canvas.drawPath(beamAndStems, p);

    canvas.save();
    canvas.translate(ox + u * 0.275, oy + u * 0.775);
    canvas.rotate(-0.34);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: u * 0.31, height: u * 0.225),
      p,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(ox + u * 0.765, oy + u * 0.675);
    canvas.rotate(-0.34);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: u * 0.31, height: u * 0.225),
      p,
    );
    canvas.restore();
  }

  void _paintMusic(Canvas canvas, Size s) {
    final w = s.width;
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
      _drawSculptedDoubleNote(
        canvas,
        Rect.fromLTWH(w * 0.16, w * 0.18, w * 0.64, w * 0.64),
        const Color(0xFFFA2D48),
      );
      return;
    }
    if (shell == OsHomeShell.harmonyOs) {
      // Huawei HarmonyOS 6 Music: royal-to-sky blue squircle + soft translucent white halo + white double-note.
      _fillGrad(canvas, s, const Color(0xFF3399FF), const Color(0xFF1552E6));
      canvas.drawCircle(
        Offset(w * 0.50, w * 0.50),
        w * 0.35,
        Paint()..color = Colors.white.withValues(alpha: 0.22),
      );
      canvas.drawCircle(
        Offset(w * 0.50, w * 0.50),
        w * 0.35,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.025,
      );
      _drawSculptedDoubleNote(
        canvas,
        Rect.fromLTWH(w * 0.24, w * 0.26, w * 0.49, w * 0.49),
        Colors.white,
      );
      return;
    }
    // Apple Music Light: vibrant coral-pink-to-crimson gradient + crisp white double note.
    _fillGrad(canvas, s, const Color(0xFFFA586A), const Color(0xFFFA1F3C));
    _drawSculptedDoubleNote(
      canvas,
      Rect.fromLTWH(w * 0.16, w * 0.18, w * 0.64, w * 0.64),
      Colors.white,
    );
  }

  void _paintSettings(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);

    if (shell == OsHomeShell.windows11) {
      // Windows 11 Settings: flat front-facing cool metallic-grey 8-tooth blunt gear + light-blue inner ring.
      _drawBluntGear(
        canvas,
        c,
        outerR: w * 0.43,
        innerR: w * 0.325,
        teeth: 8,
        top: const Color(0xFFD4DCE6),
        bottom: const Color(0xFF6E7B8C),
      );
      canvas.drawCircle(
        c,
        w * 0.20,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF56CCF2), Color(0xFF0078D4)],
          ).createShader(Rect.fromCircle(center: c, radius: w * 0.20)),
      );
      canvas.drawCircle(
        c,
        w * 0.115,
        Paint()..color = isDark ? const Color(0xFF1A1E28) : const Color(0xFF334155),
      );
      return;
    }

    if (shell == OsHomeShell.pixel) {
      // Pixel Android 17 Settings: slate-blue/steel-blue filled circle + crisp white 8-tooth blunt gear.
      _fillGrad(canvas, s, const Color(0xFF5E7E9C), const Color(0xFF425E7A));
      _drawBluntGear(
        canvas,
        c,
        outerR: w * 0.345,
        innerR: w * 0.255,
        teeth: 8,
        top: Colors.white,
        bottom: const Color(0xFFEBF1F7),
      );
      canvas.drawCircle(c, w * 0.125, Paint()..color = const Color(0xFF4D6B88));
      return;
    }

    if (_isApple) {
      // Apple iOS 26 / iPadOS 26 / macOS 26 Settings:
      // Brushed silver-grey (or dark charcoal) squircle + 3 concentric metallic elements:
      // 1) finely notched 24-tooth outer gear ring, 2) 6-spoked wheel, 3) central hub!
      if (_appleDark) {
        _fillAppleDarkBase(canvas, s);
      } else {
        _fillGrad(canvas, s, const Color(0xFFE6EAF0), const Color(0xFFB3BBC7));
      }
      final Color ringBg = _appleDark ? const Color(0xFF1B1D23) : const Color(0xFFD5DBE4);
      final Color metalHi = _appleDark ? const Color(0xFFD0D8E4) : const Color(0xFF606876);
      final Color metalLo = _appleDark ? const Color(0xFF818A9A) : const Color(0xFF2D323D);

      // 1. Outer 24-tooth precision gear ring
      _drawBluntGear(
        canvas,
        c,
        outerR: w * 0.425,
        innerR: w * 0.375,
        teeth: 24,
        top: metalHi,
        bottom: metalLo,
      );
      // Hollow inner track between outer ring and 6-spoked wheel
      canvas.drawCircle(c, w * 0.305, Paint()..color = ringBg);

      // 2. Inner 6-spoked mechanical wheel
      final spokePaint = Paint()
        ..color = _appleDark ? const Color(0xFFB5BECC) : const Color(0xFF4A5260)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.042
        ..strokeCap = StrokeCap.round;
      canvas.drawCircle(
        c,
        w * 0.275,
        Paint()
          ..color = _appleDark ? const Color(0xFFC2CBD9) : const Color(0xFF434A57)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.044,
      );
      for (int i = 0; i < 6; i++) {
        final a = (i / 6.0) * math.pi * 2;
        canvas.drawLine(
          Offset(c.dx + math.cos(a) * w * 0.11, c.dy + math.sin(a) * w * 0.11),
          Offset(c.dx + math.cos(a) * w * 0.265, c.dy + math.sin(a) * w * 0.265),
          spokePaint,
        );
      }
      // 3. Central metallic hub + axle opening
      canvas.drawCircle(
        c,
        w * 0.125,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [metalHi, metalLo],
          ).createShader(Rect.fromCircle(center: c, radius: w * 0.125)),
      );
      canvas.drawCircle(c, w * 0.062, Paint()..color = ringBg);
      return;
    }

    if (shell == OsHomeShell.hyperOs) {
      // Xiaomi HyperOS 3 Settings: dark silver-slate metallic squircle + white/silver 6-spoke wheel inside smooth ring!
      _fillGrad(canvas, s, const Color(0xFF7B8594), const Color(0xFF434B59));
      const wheelColor = Color(0xFFF3F6FA);
      // Outer metallic ring
      canvas.drawCircle(
        c,
        w * 0.355,
        Paint()
          ..color = wheelColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.072,
      );
      // 6 smooth radial steering-wheel spokes
      final spokeP = Paint()
        ..color = wheelColor
        ..strokeWidth = w * 0.055
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 6; i++) {
        final a = (i / 6.0) * math.pi * 2 - math.pi / 2;
        canvas.drawLine(
          Offset(c.dx + math.cos(a) * w * 0.13, c.dy + math.sin(a) * w * 0.13),
          Offset(c.dx + math.cos(a) * w * 0.33, c.dy + math.sin(a) * w * 0.33),
          spokeP,
        );
      }
      // Central machined hub ring
      canvas.drawCircle(c, w * 0.145, Paint()..color = wheelColor);
      canvas.drawCircle(c, w * 0.075, Paint()..color = const Color(0xFF566070));
      return;
    }

    if (shell == OsHomeShell.harmonyOs) {
      // Huawei HarmonyOS 6 Settings: deep indigo/slate-blue metallic squircle + bright silver-white 8-tooth gear + inner hub ring.
      _fillGrad(canvas, s, const Color(0xFF445D91), const Color(0xFF213259));
      _drawBluntGear(
        canvas,
        c,
        outerR: w * 0.37,
        innerR: w * 0.28,
        teeth: 8,
        top: const Color(0xFFFFFFFF),
        bottom: const Color(0xFFD0DCF0),
      );
      canvas.drawCircle(c, w * 0.185, Paint()..color = const Color(0xFF2D416E));
      canvas.drawCircle(
        c,
        w * 0.125,
        Paint()
          ..color = const Color(0xFFE6EEFA)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.042,
      );
      return;
    }

    if (shell == OsHomeShell.colorOs) {
      // OPPO ColorOS 16 Settings: silver/charcoal-grey squircle + metallic white/silver 12-tooth spoked gear.
      _fillGrad(canvas, s, const Color(0xFF7D8696), const Color(0xFF4A5261));
      _drawBluntGear(
        canvas,
        c,
        outerR: w * 0.375,
        innerR: w * 0.30,
        teeth: 12,
        top: const Color(0xFFFFFFFF),
        bottom: const Color(0xFFD2D8E4),
      );
      canvas.drawCircle(c, w * 0.21, Paint()..color = const Color(0xFF5C6575));
      final sp = Paint()
        ..color = const Color(0xFFE8ECF4)
        ..strokeWidth = w * 0.040;
      for (int i = 0; i < 6; i++) {
        final a = (i / 6.0) * math.pi * 2;
        canvas.drawLine(
          Offset(c.dx + math.cos(a) * w * 0.09, c.dy + math.sin(a) * w * 0.09),
          Offset(c.dx + math.cos(a) * w * 0.22, c.dy + math.sin(a) * w * 0.22),
          sp,
        );
      }
      canvas.drawCircle(c, w * 0.115, Paint()..color = const Color(0xFFF3F5FA));
      canvas.drawCircle(c, w * 0.055, Paint()..color = const Color(0xFF5C6575));
      return;
    }

    // Samsung One UI 8.5 Settings: dark charcoal-grey squircle + white/light-silver 8-tooth 3D bevel gear.
    _fillGrad(canvas, s, const Color(0xFF5C6372), const Color(0xFF333843));
    _drawBluntGear(
      canvas,
      c,
      outerR: w * 0.375,
      innerR: w * 0.275,
      teeth: 8,
      top: const Color(0xFFFFFFFF),
      bottom: const Color(0xFFD2D8E4),
    );
    // Subtle 4-ridge radial 3D bevel accents
    final bevelP = Paint()
      ..color = const Color(0x22475569)
      ..strokeWidth = w * 0.025
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 4; i++) {
      final a = (i / 4.0) * math.pi * 2 + math.pi / 4;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * w * 0.145, c.dy + math.sin(a) * w * 0.145),
        Offset(c.dx + math.cos(a) * w * 0.27, c.dy + math.sin(a) * w * 0.27),
        bevelP,
      );
    }
    canvas.drawCircle(c, w * 0.138, Paint()..color = const Color(0xFF424856));
  }

  /// Draws an authentic industrial gear with flat/blunt trapezoidal teeth
  /// (never sharp triangular saw-teeth).
  void _drawBluntGear(
    Canvas canvas,
    Offset c, {
    required double outerR,
    required double innerR,
    required int teeth,
    required Color top,
    required Color bottom,
  }) {
    final path = Path();
    final step = (math.pi * 2) / teeth;
    final topHalf = step * 0.17;
    final baseHalf = step * 0.26;

    for (int i = 0; i < teeth; i++) {
      final a = i * step - math.pi / 2;
      final p1 = Offset(
        c.dx + math.cos(a - baseHalf) * innerR,
        c.dy + math.sin(a - baseHalf) * innerR,
      );
      final p2 = Offset(
        c.dx + math.cos(a - topHalf) * outerR,
        c.dy + math.sin(a - topHalf) * outerR,
      );
      final p3 = Offset(
        c.dx + math.cos(a + topHalf) * outerR,
        c.dy + math.sin(a + topHalf) * outerR,
      );
      final p4 = Offset(
        c.dx + math.cos(a + baseHalf) * innerR,
        c.dy + math.sin(a + baseHalf) * innerR,
      );
      if (i == 0) {
        path.moveTo(p1.dx, p1.dy);
      } else {
        path.lineTo(p1.dx, p1.dy);
      }
      path
        ..lineTo(p2.dx, p2.dy)
        ..lineTo(p3.dx, p3.dy)
        ..lineTo(p4.dx, p4.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(Rect.fromCircle(center: c, radius: outerR)),
    );
  }

  void _paintFiles(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.windows11) {
      // Windows 11 File Explorer: layered golden Fluent folder + white paper peek + cobalt-blue U-stand!
      // 1. Back amber folder body + rounded top-left tab
      final backFolder = Path()
        ..moveTo(w * 0.14, w * 0.20)
        ..lineTo(w * 0.39, w * 0.20)
        ..quadraticBezierTo(w * 0.44, w * 0.20, w * 0.47, w * 0.25)
        ..lineTo(w * 0.51, w * 0.30)
        ..lineTo(w * 0.86, w * 0.30)
        ..quadraticBezierTo(w * 0.92, w * 0.30, w * 0.92, w * 0.36)
        ..lineTo(w * 0.92, w * 0.78)
        ..quadraticBezierTo(w * 0.92, w * 0.83, w * 0.86, w * 0.83)
        ..lineTo(w * 0.14, w * 0.83)
        ..quadraticBezierTo(w * 0.08, w * 0.83, w * 0.08, w * 0.78)
        ..lineTo(w * 0.08, w * 0.26)
        ..quadraticBezierTo(w * 0.08, w * 0.20, w * 0.14, w * 0.20)
        ..close();
      canvas.drawPath(
        backFolder,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFE79D1B), Color(0xFFC87C0A)],
          ).createShader(Offset.zero & s),
      );
      // 2. Subtle white paper document sheet peeking between flaps
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.15, w * 0.33, w * 0.70, w * 0.16),
          Radius.circular(w * 0.03),
        ),
        Paint()..color = const Color(0xFFFDFEFE),
      );
      // 3. Front vibrant warm-gold rounded flap
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.08, w * 0.38, w * 0.84, w * 0.45),
          Radius.circular(w * 0.065),
        ),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFE36E), Color(0xFFF7B924)],
          ).createShader(Rect.fromLTWH(w * 0.08, w * 0.38, w * 0.84, w * 0.45)),
      );
      // 4. Iconic cobalt-blue U-shaped bottom organizer stand wrapping lower center
      final standOuter = Path()
        ..moveTo(w * 0.28, w * 0.71)
        ..lineTo(w * 0.72, w * 0.71)
        ..quadraticBezierTo(w * 0.76, w * 0.71, w * 0.76, w * 0.75)
        ..lineTo(w * 0.76, w * 0.84)
        ..quadraticBezierTo(w * 0.76, w * 0.88, w * 0.71, w * 0.88)
        ..lineTo(w * 0.29, w * 0.88)
        ..quadraticBezierTo(w * 0.24, w * 0.88, w * 0.24, w * 0.84)
        ..lineTo(w * 0.24, w * 0.75)
        ..quadraticBezierTo(w * 0.24, w * 0.71, w * 0.28, w * 0.71)
        ..close();
      canvas.drawPath(
        standOuter,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1589EB), Color(0xFF005EA6)],
          ).createShader(Rect.fromLTWH(w * 0.24, w * 0.71, w * 0.52, w * 0.17)),
      );
      // Subtle top cutout notch giving the stand its crisp U-bracket feel
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.32, w * 0.71, w * 0.36, w * 0.075),
          Radius.circular(w * 0.03),
        ),
        Paint()..color = const Color(0xFFF6B722),
      );
      return;
    }

    if (shell == OsHomeShell.ubuntu) {
      // Ubuntu 26.04 Yaru Files (Nautilus dock icon): dark slate-grey vertical filing cabinet
      // with Yaru-orange top header bar and a crisp light-grey horizontal drawer handle!
      _fillGrad(canvas, s, const Color(0xFF4A4A52), const Color(0xFF2D2D33));
      // Warm Yaru-orange top drawer header
      _fillGrad(
        canvas,
        Size(w, w * 0.30),
        const Color(0xFFF47B38),
        const Color(0xFFD9531E),
      );
      // Subtle recess divider below header
      canvas.drawLine(
        Offset(0, w * 0.30),
        Offset(w, w * 0.30),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.35)
          ..strokeWidth = w * 0.025,
      );
      // Light-grey horizontal cabinet drawer handle
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(w * 0.50, w * 0.58),
            width: w * 0.42,
            height: w * 0.10,
          ),
          Radius.circular(w * 0.05),
        ),
        Paint()..color = const Color(0xFFDCE1E9),
      );
      return;
    }

    if (shell == OsHomeShell.oneUi) {
      // Samsung One UI 8.5 My Files: golden-yellow gradient squircle + crisp WHITE rounded 2-layer folder!
      _fillGrad(
        canvas,
        s,
        const Color(0xFFFFCF40),
        const Color(0xFFF59E0B),
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
      _drawLayeredRoundedFolder(
        canvas,
        w,
        backTop: const Color(0xFFEFF2F7),
        backBot: const Color(0xFFDCE2EC),
        frontTop: Colors.white,
        frontBot: const Color(0xFFF5F7FB),
        creaseColor: const Color(0x28D97706),
      );
      return;
    }

    // Apple iOS 26 / iPadOS 26 Files & OPPO ColorOS 16 Files:
    // White (or Apple Dark charcoal) squircle + crisp 2-layer frosted sky-blue rounded folder!
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
    } else {
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
    }
    _drawLayeredRoundedFolder(
      canvas,
      w,
      backTop: const Color(0xFF1576F0),
      backBot: const Color(0xFF0A54C2),
      frontTop: const Color(0xFF5EC2FF),
      frontBot: const Color(0xFF1A84F8),
      creaseColor: const Color(0x280A3E99),
    );
  }

  void _drawLayeredRoundedFolder(
    Canvas canvas,
    double w, {
    required Color backTop,
    required Color backBot,
    required Color frontTop,
    required Color frontBot,
    required Color creaseColor,
  }) {
    final back = Path()
      ..moveTo(w * 0.21, w * 0.25)
      ..lineTo(w * 0.41, w * 0.25)
      ..quadraticBezierTo(w * 0.46, w * 0.25, w * 0.49, w * 0.30)
      ..lineTo(w * 0.52, w * 0.34)
      ..lineTo(w * 0.79, w * 0.34)
      ..quadraticBezierTo(w * 0.84, w * 0.34, w * 0.84, w * 0.39)
      ..lineTo(w * 0.84, w * 0.72)
      ..quadraticBezierTo(w * 0.84, w * 0.77, w * 0.79, w * 0.77)
      ..lineTo(w * 0.21, w * 0.77)
      ..quadraticBezierTo(w * 0.16, w * 0.77, w * 0.16, w * 0.72)
      ..lineTo(w * 0.16, w * 0.30)
      ..quadraticBezierTo(w * 0.16, w * 0.25, w * 0.21, w * 0.25)
      ..close();
    canvas.drawPath(
      back,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [backTop, backBot],
        ).createShader(Rect.fromLTWH(w * 0.16, w * 0.25, w * 0.68, w * 0.52)),
    );
    // Soft shadow crease separating back tab from front flap
    canvas.drawLine(
      Offset(w * 0.18, w * 0.405),
      Offset(w * 0.82, w * 0.405),
      Paint()
        ..color = creaseColor
        ..strokeWidth = w * 0.025,
    );
    // Front rounded flap
    final frontRect = Rect.fromLTWH(w * 0.16, w * 0.40, w * 0.68, w * 0.37);
    canvas.drawRRect(
      RRect.fromRectAndRadius(frontRect, Radius.circular(w * 0.06)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [frontTop, frontBot],
        ).createShader(frontRect),
    );
  }

  void _paintStore(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.harmonyOs) {
      // Huawei AppGallery: coral-red squircle + white U-shaped bag handle & smile/wordmark bar.
      _fillGrad(canvas, s, const Color(0xFFEF3B39), const Color(0xFFC61A22));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.16, w * 0.20, w * 0.68, w * 0.64),
          Radius.circular(w * 0.14),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.14),
      );
      canvas.drawArc(
        Rect.fromLTWH(w * 0.32, w * 0.20, w * 0.36, w * 0.34),
        0,
        math.pi,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.068
          ..strokeCap = StrokeCap.round,
      );
      final dotP = Paint()..color = Colors.white.withValues(alpha: 0.90);
      canvas.drawCircle(Offset(w * 0.32, w * 0.34), w * 0.032, dotP);
      canvas.drawCircle(Offset(w * 0.68, w * 0.34), w * 0.032, dotP);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(w * 0.50, w * 0.69),
            width: w * 0.34,
            height: w * 0.055,
          ),
          Radius.circular(w * 0.03),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.82),
      );
      return;
    }
    if (shell == OsHomeShell.ubuntu) {
      // Ubuntu 26.04 App Center: Yaru-orange shopping bag + curved strap handle + bold white 'A'.
      _fillGrad(canvas, s, const Color(0xFFFF7A29), const Color(0xFFE95420));
      canvas.drawArc(
        Rect.fromLTWH(w * 0.34, w * 0.14, w * 0.32, w * 0.22),
        math.pi,
        math.pi,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.06
          ..strokeCap = StrokeCap.round,
      );
      final aStroke = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.082
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final aLegs = Path()
        ..moveTo(w * 0.32, w * 0.77)
        ..lineTo(w * 0.50, w * 0.38)
        ..lineTo(w * 0.68, w * 0.77);
      canvas.drawPath(aLegs, aStroke);
      canvas.drawLine(
        Offset(w * 0.38, w * 0.65),
        Offset(w * 0.62, w * 0.65),
        aStroke,
      );
      return;
    }
    if (shell == OsHomeShell.colorOs) {
      // OPPO App Market (ColorOS 16): emerald-green gradient squircle + white shopping bag with
      // top U-handle and crisp 2x2 grid of 4 rounded squares!
      _fillGrad(canvas, s, const Color(0xFF34D399), const Color(0xFF10B981));
      canvas.drawArc(
        Rect.fromLTWH(w * 0.34, w * 0.15, w * 0.32, w * 0.22),
        0,
        math.pi,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.066
          ..strokeCap = StrokeCap.round,
      );
      final sqP = Paint()..color = Colors.white.withValues(alpha: 0.96);
      final sz = w * 0.155;
      final gap = w * 0.06;
      final startX = (w - (sz * 2 + gap)) / 2;
      final startY = w * 0.45;
      for (int row = 0; row < 2; row++) {
        for (int col = 0; col < 2; col++) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                startX + col * (sz + gap),
                startY + row * (sz + gap),
                sz,
                sz,
              ),
              Radius.circular(w * 0.04),
            ),
            sqP,
          );
        }
      }
      return;
    }
    if (shell == OsHomeShell.pixel ||
        shell == OsHomeShell.oneUi ||
        shell == OsHomeShell.hyperOs) {
      // Authentic 4-shard interlocking Google Play prism triangle on white background.
      canvas.drawRect(Offset.zero & s, Paint()..color = Colors.white);
      final playClip = Path()
        ..moveTo(w * 0.31, w * 0.21)
        ..lineTo(w * 0.77, w * 0.47)
        ..quadraticBezierTo(w * 0.82, w * 0.50, w * 0.77, w * 0.53)
        ..lineTo(w * 0.31, w * 0.79)
        ..quadraticBezierTo(w * 0.26, w * 0.82, w * 0.26, w * 0.76)
        ..lineTo(w * 0.26, w * 0.24)
        ..quadraticBezierTo(w * 0.26, w * 0.18, w * 0.31, w * 0.21)
        ..close();

      canvas.save();
      canvas.clipPath(playClip);
      final mid = Offset(w * 0.565, w * 0.50);
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.22, w * 0.15)
          ..lineTo(mid.dx, mid.dy)
          ..lineTo(w * 0.22, w * 0.85)
          ..close(),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF00C8FF), Color(0xFF0091FF)],
          ).createShader(Offset.zero & s),
      );
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.22, w * 0.15)
          ..lineTo(w * 0.72, w * 0.38)
          ..lineTo(mid.dx, mid.dy)
          ..close(),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xFF00E676), Color(0xFF00C853)],
          ).createShader(Offset.zero & s),
      );
      canvas.drawPath(
        Path()
          ..moveTo(w * 0.22, w * 0.85)
          ..lineTo(mid.dx, mid.dy)
          ..lineTo(w * 0.72, w * 0.62)
          ..close(),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xFFFF3A44), Color(0xFFE53935)],
          ).createShader(Offset.zero & s),
      );
      canvas.drawPath(
        Path()
          ..moveTo(mid.dx, mid.dy)
          ..lineTo(w * 0.72, w * 0.38)
          ..lineTo(w * 0.86, w * 0.50)
          ..lineTo(w * 0.72, w * 0.62)
          ..close(),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFD54F), Color(0xFFFFB300)],
          ).createShader(Offset.zero & s),
      );
      canvas.restore();
      return;
    }
    // Apple App Store blue A-frame
    if (_appleDark) {
      _fillAppleDarkBase(canvas, s);
    } else {
      _fillGrad(canvas, s, const Color(0xFF21B6FF), const Color(0xFF1565F5));
    }
    final stroke = Paint()
      ..color = _appleDark ? const Color(0xFF29A8FF) : Colors.white
      ..strokeWidth = w * 0.075
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.50, w * 0.23), Offset(w * 0.27, w * 0.74), stroke);
    canvas.drawLine(Offset(w * 0.50, w * 0.23), Offset(w * 0.73, w * 0.74), stroke);
    canvas.drawLine(Offset(w * 0.24, w * 0.60), Offset(w * 0.76, w * 0.60), stroke);
  }

  void _paintThemes(Canvas canvas, Size s) {
    final w = s.width;
    final bool isHuawei = shell == OsHomeShell.harmonyOs;
    // Both HyperOS 3 Themes (magenta-purple brush) & HarmonyOS 6 Themes (rainbow-striped brush)
    // sit on crisp WHITE squircles!
    _fillGrad(canvas, s, const Color(0xFFFFFFFF), const Color(0xFFF3F5FA));

    canvas.save();
    canvas.translate(w * 0.50, w * 0.51);
    canvas.rotate(math.pi / 4);

    // 1. Flared bristle head
    final bristles = Path()
      ..moveTo(-w * 0.14, -w * 0.03)
      ..lineTo(w * 0.14, -w * 0.03)
      ..quadraticBezierTo(w * 0.20, -w * 0.16, w * 0.185, -w * 0.29)
      ..quadraticBezierTo(w * 0.06, -w * 0.35, -w * 0.02, -w * 0.31)
      ..quadraticBezierTo(-w * 0.11, -w * 0.35, -w * 0.185, -w * 0.28)
      ..quadraticBezierTo(-w * 0.20, -w * 0.16, -w * 0.14, -w * 0.03)
      ..close();
    canvas.drawPath(
      bristles,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: isHuawei
              ? const [
                  Color(0xFF3A86FF),
                  Color(0xFF06D6A0),
                  Color(0xFFFFBE0B),
                  Color(0xFFFF4D6D),
                ]
              : const [
                  Color(0xFF9333EA),
                  Color(0xFFEC4899),
                  Color(0xFFF43F5E),
                ],
        ).createShader(Rect.fromLTWH(-w * 0.20, -w * 0.35, w * 0.40, w * 0.35)),
    );

    final grooveP = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..strokeWidth = w * 0.022
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(-w * 0.06, -w * 0.26), Offset(-w * 0.06, -w * 0.12), grooveP);
    canvas.drawLine(Offset(w * 0.06, -w * 0.27), Offset(w * 0.06, -w * 0.12), grooveP);

    // 2. Metallic ferrule collar band
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(-w * 0.148, -w * 0.025, w * 0.296, w * 0.095),
        Radius.circular(w * 0.025),
      ),
      Paint()..color = const Color(0xFFCBD5E1),
    );

    // 3. Tapered handle with eyelet
    final handle = Path()
      ..moveTo(-w * 0.068, w * 0.075)
      ..lineTo(w * 0.068, w * 0.075)
      ..quadraticBezierTo(w * 0.048, w * 0.22, w * 0.078, w * 0.32)
      ..arcToPoint(
        Offset(-w * 0.078, w * 0.32),
        radius: Radius.circular(w * 0.082),
      )
      ..quadraticBezierTo(-w * 0.048, w * 0.22, -w * 0.068, w * 0.075)
      ..close();
    canvas.drawPath(
      handle,
      Paint()
        ..color = isHuawei ? const Color(0xFF334155) : const Color(0xFFA855F7),
    );
    canvas.drawCircle(
      Offset(0, w * 0.315),
      w * 0.024,
      Paint()..color = Colors.white,
    );
    canvas.restore();
  }

  void _paintSecurity(Canvas canvas, Size s) {
    final w = s.width;
    // Both HyperOS 3 Security & ColorOS 16 Phone Manager use bright emerald-green gradient squircles
    // with a white shield containing a green lightning bolt!
    _fillGrad(canvas, s, const Color(0xFF34D399), const Color(0xFF10B981));
    final shield = Path()
      ..moveTo(w * 0.50, w * 0.18)
      ..lineTo(w * 0.78, w * 0.28)
      ..lineTo(w * 0.76, w * 0.54)
      ..quadraticBezierTo(w * 0.72, w * 0.74, w * 0.50, w * 0.84)
      ..quadraticBezierTo(w * 0.28, w * 0.74, w * 0.24, w * 0.54)
      ..lineTo(w * 0.22, w * 0.28)
      ..close();
    canvas.drawPath(shield, Paint()..color = Colors.white);
    final bolt = Path()
      ..moveTo(w * 0.54, w * 0.30)
      ..lineTo(w * 0.40, w * 0.52)
      ..lineTo(w * 0.50, w * 0.52)
      ..lineTo(w * 0.46, w * 0.70)
      ..lineTo(w * 0.62, w * 0.47)
      ..lineTo(w * 0.52, w * 0.47)
      ..close();
    canvas.drawPath(bolt, Paint()..color = const Color(0xFF10B981));
  }

  void _paintYouTube(Canvas canvas, Size s) {
    final w = s.width;
    canvas.drawRect(
      Offset.zero & s,
      Paint()..color = _appleDark ? const Color(0xFF1F2127) : Colors.white,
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
      canvas.drawCircle(
        Offset(w * cx, w * cy),
        w * 0.082,
        Paint()..color = color,
      );
    }
  }

  void _paintFinder(Canvas canvas, Size s) {
    final w = s.width;
    _fillGrad(
      canvas,
      s,
      _appleDark ? const Color(0xFF288AF0) : const Color(0xFF42B2FF),
      _appleDark ? const Color(0xFF0E4EB8) : const Color(0xFF1468E6),
    );
    // Iconic curved S-profile Finder nose & right half
    final rightHalf = Path()
      ..moveTo(w * 0.56, 0)
      ..cubicTo(w * 0.45, w * 0.24, w * 0.44, w * 0.46, w * 0.48, w * 0.54)
      ..lineTo(w * 0.57, w * 0.55)
      ..quadraticBezierTo(w * 0.52, w * 0.78, w * 0.55, w)
      ..lineTo(w, w)
      ..lineTo(w, 0)
      ..close();
    canvas.drawPath(
      rightHalf,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: _appleDark
              ? const [Color(0xFFE6F1FF), Color(0xFFC5DCF7)]
              : const [Color(0xFFF6FBFF), Color(0xFFD9ECFF)],
        ).createShader(Offset.zero & s),
    );
    // Subtle nose divider crease shadow
    final noseCrease = Path()
      ..moveTo(w * 0.56, 0)
      ..cubicTo(w * 0.45, w * 0.24, w * 0.44, w * 0.46, w * 0.48, w * 0.54)
      ..lineTo(w * 0.57, w * 0.55);
    canvas.drawPath(
      noseCrease,
      Paint()
        ..color = const Color(0x280B3B8C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.024
        ..strokeJoin = StrokeJoin.round,
    );
    final eyePaint = Paint()
      ..color = const Color(0xFF142744)
      ..strokeWidth = w * 0.056
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.29, w * 0.29),
      Offset(w * 0.29, w * 0.40),
      eyePaint,
    );
    canvas.drawLine(
      Offset(w * 0.72, w * 0.29),
      Offset(w * 0.72, w * 0.40),
      eyePaint,
    );
    canvas.drawArc(
      Rect.fromLTWH(w * 0.21, w * 0.44, w * 0.58, w * 0.30),
      0.16 * math.pi,
      0.68 * math.pi,
      false,
      Paint()
        ..color = const Color(0xFF142744)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.050
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawRecycleTriangle(Canvas canvas, Offset c, double r, Color color) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.30
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (int i = 0; i < 3; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(i * (2 * math.pi / 3));
      // One side of the 3-arrow recycling triangle with small directional arrowhead
      canvas.drawLine(
        Offset(-r * 0.62, -r * 0.42),
        Offset(r * 0.52, -r * 0.42),
        p,
      );
      final tip = Path()
        ..moveTo(r * 0.24, -r * 0.72)
        ..lineTo(r * 0.64, -r * 0.42)
        ..lineTo(r * 0.24, -r * 0.12)
        ..close();
      canvas.drawPath(tip, Paint()..color = color);
      canvas.restore();
    }
  }

  void _paintTrash(Canvas canvas, Size s) {
    final w = s.width;
    if (shell == OsHomeShell.windows11) {
      // Windows 11 Recycle Bin: straight front-facing tapered frosted-white/ice-grey bin
      // with wide top lip and green 3-arrow recycling symbol on the front!
      canvas.drawOval(
        Rect.fromLTWH(w * 0.16, w * 0.14, w * 0.68, w * 0.13),
        Paint()..color = const Color(0xFF9FB8CE),
      );
      final body = Path()
        ..moveTo(w * 0.17, w * 0.21)
        ..lineTo(w * 0.83, w * 0.21)
        ..lineTo(w * 0.74, w * 0.86)
        ..quadraticBezierTo(w * 0.50, w * 0.91, w * 0.26, w * 0.86)
        ..close();
      canvas.drawPath(
        body,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Color(0xFFE6EFF7),
              Color(0xFFF6FAFD),
              Color(0xFFC2D4E6),
            ],
          ).createShader(Offset.zero & s),
      );
      // Wide crisp frosted-white top lip
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.14, w * 0.16, w * 0.72, w * 0.085),
          Radius.circular(w * 0.042),
        ),
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFFFFF), Color(0xFFD2E0EE)],
          ).createShader(Rect.fromLTWH(w * 0.14, w * 0.16, w * 0.72, w * 0.085)),
      );
      // Iconic green 3-arrow recycling triangle centered on front
      _drawRecycleTriangle(
        canvas,
        Offset(w * 0.50, w * 0.56),
        w * 0.145,
        const Color(0xFF16A34A),
      );
      return;
    }

    if (shell == OsHomeShell.ubuntu) {
      // Ubuntu 26.04 Yaru Trash: light-grey tapered faceted/folded bin (vertical center crease)
      // with green 3-arrow recycling triangle on the front!
      final body = Path()
        ..moveTo(w * 0.19, w * 0.20)
        ..lineTo(w * 0.81, w * 0.20)
        ..lineTo(w * 0.72, w * 0.87)
        ..quadraticBezierTo(w * 0.50, w * 0.91, w * 0.28, w * 0.87)
        ..close();
      canvas.drawPath(body, Paint()..color = const Color(0xFFD6DCE5));
      // Subtle right-half facet shading for Yaru origami crease
      final rightFacet = Path()
        ..moveTo(w * 0.50, w * 0.20)
        ..lineTo(w * 0.81, w * 0.20)
        ..lineTo(w * 0.72, w * 0.87)
        ..lineTo(w * 0.50, w * 0.895)
        ..close();
      canvas.drawPath(rightFacet, Paint()..color = const Color(0xFFB8C2D0));
      // Top rim highlight
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.16, w * 0.16, w * 0.68, w * 0.075),
          Radius.circular(w * 0.036),
        ),
        Paint()..color = const Color(0xFFEBF0F6),
      );
      _drawRecycleTriangle(
        canvas,
        Offset(w * 0.50, w * 0.56),
        w * 0.145,
        const Color(0xFF22A055),
      );
      return;
    }

    // macOS 26 Tahoe Trash: solid frosted-white translucent glass wastebasket with subtle vertical ribs!
    final body = Path()
      ..moveTo(w * 0.20, w * 0.22)
      ..lineTo(w * 0.80, w * 0.22)
      ..lineTo(w * 0.72, w * 0.86)
      ..quadraticBezierTo(w * 0.50, w * 0.92, w * 0.28, w * 0.86)
      ..close();
    canvas.drawOval(
      Rect.fromLTWH(w * 0.20, w * 0.15, w * 0.60, w * 0.13),
      Paint()..color = const Color(0xFF94A3B8),
    );
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFFE6ECF4),
            Color(0xFFFFFFFF),
            Color(0xFFD0D8E4),
          ],
        ).createShader(Offset.zero & s),
    );
    // Subtle vertical frosted-glass flutes
    final ribP = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.34)
      ..strokeWidth = w * 0.022
      ..strokeCap = StrokeCap.round;
    for (final fx in const [0.33, 0.44, 0.56, 0.67]) {
      final bx = 0.50 + (fx - 0.50) * 0.74;
      canvas.drawLine(
        Offset(w * fx, w * 0.30),
        Offset(w * bx, w * 0.81),
        ribP,
      );
    }
    canvas.drawOval(
      Rect.fromLTWH(w * 0.20, w * 0.15, w * 0.60, w * 0.13),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.036,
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
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(start, start, cell, cell), r),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(start + cell + gap, start, cell, cell),
        r,
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(start, start + cell + gap, cell, cell),
        r,
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(start + cell + gap, start + cell + gap, cell, cell),
        r,
      ),
      paint,
    );
  }

  void _paintEdge(Canvas canvas, Size s) {
    final w = s.width;

    // Authentic Microsoft Edge swirling Fluent 'e' wave built from 3 organic ocean-wave paths
    // so both the inner spiral eye and the lower-right curved opening are naturally smooth!

    // 1. Deep cobalt-blue bottom & lower-right curling ocean tail
    final bottomCurl = Path()
      ..moveTo(w * 0.10, w * 0.46)
      ..cubicTo(w * 0.06, w * 0.74, w * 0.28, w * 0.94, w * 0.56, w * 0.92)
      ..cubicTo(w * 0.70, w * 0.91, w * 0.81, w * 0.84, w * 0.85, w * 0.76)
      ..cubicTo(w * 0.87, w * 0.72, w * 0.82, w * 0.69, w * 0.76, w * 0.72)
      ..cubicTo(w * 0.60, w * 0.79, w * 0.36, w * 0.74, w * 0.33, w * 0.55)
      ..cubicTo(w * 0.32, w * 0.45, w * 0.38, w * 0.37, w * 0.48, w * 0.35)
      ..cubicTo(w * 0.28, w * 0.32, w * 0.13, w * 0.38, w * 0.10, w * 0.46)
      ..close();
    canvas.drawPath(
      bottomCurl,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xFF0A4396), Color(0xFF0078D4), Color(0xFF149CE8)],
        ).createShader(Offset.zero & s),
    );

    // 2. Electric azure left belly wrapping up from lower-left toward the crown
    final leftWave = Path()
      ..moveTo(w * 0.10, w * 0.58)
      ..cubicTo(w * 0.05, w * 0.34, w * 0.22, w * 0.10, w * 0.50, w * 0.08)
      ..cubicTo(w * 0.60, w * 0.08, w * 0.66, w * 0.14, w * 0.60, w * 0.22)
      ..cubicTo(w * 0.42, w * 0.24, w * 0.31, w * 0.39, w * 0.33, w * 0.56)
      ..cubicTo(w * 0.34, w * 0.66, w * 0.42, w * 0.74, w * 0.54, w * 0.76)
      ..cubicTo(w * 0.28, w * 0.80, w * 0.13, w * 0.70, w * 0.10, w * 0.58)
      ..close();
    canvas.drawPath(
      leftWave,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF22C5EE), Color(0xFF0078D4), Color(0xFF0C4FA6)],
        ).createShader(Offset.zero & s),
    );

    // 3. Signature mint-green-to-teal-to-cyan cresting top wave curling into the horizontal 'e' lip
    final topCrest = Path()
      ..moveTo(w * 0.16, w * 0.31)
      ..cubicTo(w * 0.28, w * 0.07, w * 0.66, w * 0.03, w * 0.85, w * 0.22)
      ..cubicTo(w * 0.95, w * 0.33, w * 0.95, w * 0.51, w * 0.84, w * 0.59)
      ..cubicTo(w * 0.73, w * 0.66, w * 0.55, w * 0.65, w * 0.43, w * 0.60)
      ..cubicTo(w * 0.55, w * 0.57, w * 0.62, w * 0.48, w * 0.58, w * 0.38)
      ..cubicTo(w * 0.53, w * 0.27, w * 0.33, w * 0.25, w * 0.16, w * 0.31)
      ..close();
    canvas.drawPath(
      topCrest,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF5CEB9B),
            Color(0xFF28D4E6),
            Color(0xFF1294E8),
          ],
        ).createShader(Offset.zero & s),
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
    final globeC = Offset(w * 0.51, w * 0.52);

    // 1. Purple-to-magenta glowing inner globe
    canvas.drawCircle(
      globeC,
      w * 0.29,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.25, -0.30),
          colors: [Color(0xFFC084FC), Color(0xFF7C3AED), Color(0xFF3B1378)],
        ).createShader(Rect.fromCircle(center: globeC, radius: w * 0.29)),
    );

    // 2. Fiery orange-to-yellow fox body & bushy tail curling smoothly clockwise around the globe
    final foxSwirl = Path()
      ..moveTo(w * 0.31, w * 0.22)
      ..cubicTo(w * 0.14, w * 0.32, w * 0.10, w * 0.62, w * 0.24, w * 0.78)
      ..cubicTo(w * 0.42, w * 0.96, w * 0.74, w * 0.92, w * 0.86, w * 0.69)
      ..cubicTo(w * 0.95, w * 0.50, w * 0.90, w * 0.23, w * 0.72, w * 0.12)
      ..cubicTo(w * 0.77, w * 0.25, w * 0.73, w * 0.36, w * 0.64, w * 0.39)
      ..cubicTo(w * 0.76, w * 0.47, w * 0.76, w * 0.65, w * 0.62, w * 0.73)
      ..cubicTo(w * 0.47, w * 0.82, w * 0.28, w * 0.70, w * 0.29, w * 0.51)
      ..cubicTo(w * 0.29, w * 0.40, w * 0.35, w * 0.33, w * 0.44, w * 0.31)
      ..close();
    canvas.drawPath(
      foxSwirl,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [
            Color(0xFFE11D48),
            Color(0xFFFF5500),
            Color(0xFFFF980E),
            Color(0xFFFFE14D),
          ],
          stops: [0.0, 0.36, 0.72, 1.0],
        ).createShader(Offset.zero & s),
    );

    // 3. Integrated organic fox head, subtle ear & glowing golden snout (blended cleanly into body)
    final foxHead = Path()
      ..moveTo(w * 0.22, w * 0.42)
      ..quadraticBezierTo(w * 0.21, w * 0.27, w * 0.29, w * 0.19)
      ..quadraticBezierTo(w * 0.36, w * 0.24, w * 0.43, w * 0.29)
      ..quadraticBezierTo(w * 0.52, w * 0.32, w * 0.55, w * 0.38)
      ..quadraticBezierTo(w * 0.44, w * 0.42, w * 0.35, w * 0.39)
      ..quadraticBezierTo(w * 0.29, w * 0.46, w * 0.24, w * 0.54)
      ..close();
    canvas.drawPath(
      foxHead,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xFFFF5722), Color(0xFFFFA726), Color(0xFFFFEA61)],
        ).createShader(Rect.fromLTWH(w * 0.20, w * 0.18, w * 0.38, w * 0.38)),
    );
  }

  void _paintThunderbird(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawCircle(
      c,
      w * 0.40,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF38BDF8), Color(0xFF1D4ED8)],
        ).createShader(Rect.fromCircle(center: c, radius: w * 0.40)),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.26, w * 0.43, w * 0.48, w * 0.31),
        Radius.circular(w * 0.05),
      ),
      Paint()..color = Colors.white,
    );
    final v = Path()
      ..moveTo(w * 0.28, w * 0.45)
      ..lineTo(w * 0.50, w * 0.60)
      ..lineTo(w * 0.72, w * 0.45);
    canvas.drawPath(
      v,
      Paint()
        ..color = const Color(0xFF2563EB)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.038
        ..strokeJoin = StrokeJoin.round,
    );
    final wing = Path()
      ..moveTo(w * 0.15, w * 0.48)
      ..cubicTo(w * 0.18, w * 0.16, w * 0.52, w * 0.08, w * 0.74, w * 0.24)
      ..cubicTo(w * 0.62, w * 0.24, w * 0.54, w * 0.29, w * 0.56, w * 0.35)
      ..cubicTo(w * 0.46, w * 0.32, w * 0.36, w * 0.38, w * 0.32, w * 0.48)
      ..cubicTo(w * 0.28, w * 0.60, w * 0.34, w * 0.72, w * 0.46, w * 0.79)
      ..cubicTo(w * 0.25, w * 0.78, w * 0.12, w * 0.64, w * 0.15, w * 0.48)
      ..close();
    canvas.drawPath(
      wing,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF7DD3FC), Color(0xFF0284C7), Color(0xFF1E3A8A)],
        ).createShader(Offset.zero & s),
    );
  }

  void _paintRhythmbox(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.17, w * 0.10, w * 0.66, w * 0.80),
        Radius.circular(w * 0.11),
      ),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF5B6678), Color(0xFF2D3542)],
        ).createShader(Offset.zero & s),
    );
    canvas.drawCircle(
      Offset(c.dx, w * 0.27),
      w * 0.095,
      Paint()..color = const Color(0xFF1E293B),
    );
    canvas.drawCircle(
      Offset(c.dx, w * 0.27),
      w * 0.055,
      Paint()..color = const Color(0xFF94A3B8),
    );
    final wooferC = Offset(c.dx, w * 0.61);
    canvas.drawCircle(wooferC, w * 0.235, Paint()..color = const Color(0xFF1E293B));
    canvas.drawCircle(
      wooferC,
      w * 0.195,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.2, -0.2),
          colors: [Color(0xFFFCD34D), Color(0xFFF59E0B), Color(0xFFB45309)],
        ).createShader(Rect.fromCircle(center: wooferC, radius: w * 0.195)),
    );
    canvas.drawCircle(wooferC, w * 0.082, Paint()..color = const Color(0xFF181D26));
    canvas.drawCircle(
      Offset(c.dx - w * 0.024, w * 0.585),
      w * 0.022,
      Paint()..color = Colors.white.withValues(alpha: 0.42),
    );
    final screwP = Paint()..color = const Color(0xFFCBD5E1).withValues(alpha: 0.72);
    for (final pt in [
      Offset(w * 0.25, w * 0.18),
      Offset(w * 0.75, w * 0.18),
      Offset(w * 0.25, w * 0.82),
      Offset(w * 0.75, w * 0.82),
    ]) {
      canvas.drawCircle(pt, w * 0.022, screwP);
    }
  }

  void _paintLibreOffice(Canvas canvas, Size s) {
    final w = s.width;
    // Ubuntu 26.04 Yaru LibreOffice Writer: rich royal/cobalt blue notched page + white lines + upper-right image box.
    final page = Path()
      ..moveTo(w * 0.18, w * 0.10)
      ..lineTo(w * 0.62, w * 0.10)
      ..lineTo(w * 0.82, w * 0.30)
      ..lineTo(w * 0.82, w * 0.90)
      ..lineTo(w * 0.18, w * 0.90)
      ..close();
    canvas.drawPath(
      page,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2B88F0), Color(0xFF1553B8)],
        ).createShader(Offset.zero & s),
    );
    // Folded dog-ear corner flap
    final fold = Path()
      ..moveTo(w * 0.62, w * 0.10)
      ..lineTo(w * 0.62, w * 0.30)
      ..lineTo(w * 0.82, w * 0.30)
      ..close();
    canvas.drawPath(fold, Paint()..color = const Color(0xFF60B5FF));

    // Upper-right white landscape image thumbnail box
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.50, w * 0.38, w * 0.21, w * 0.16),
        Radius.circular(w * 0.025),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.94),
    );
    final lineP = Paint()
      ..color = Colors.white.withValues(alpha: 0.90)
      ..strokeWidth = w * 0.042
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.28, w * 0.42), Offset(w * 0.44, w * 0.42), lineP);
    canvas.drawLine(Offset(w * 0.28, w * 0.52), Offset(w * 0.44, w * 0.52), lineP);
    canvas.drawLine(Offset(w * 0.28, w * 0.64), Offset(w * 0.71, w * 0.64), lineP);
    canvas.drawLine(Offset(w * 0.28, w * 0.75), Offset(w * 0.63, w * 0.75), lineP);
  }

  void _paintUbuntuHelp(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawCircle(
      c,
      w * 0.39,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF60A5FA), Color(0xFF2563EB)],
        ).createShader(Rect.fromCircle(center: c, radius: w * 0.39)),
    );
    final qPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.088
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final qHook = Path()
      ..moveTo(w * 0.38, w * 0.38)
      ..cubicTo(w * 0.38, w * 0.26, w * 0.62, w * 0.26, w * 0.62, w * 0.39)
      ..cubicTo(w * 0.62, w * 0.48, w * 0.50, w * 0.49, w * 0.50, w * 0.57);
    canvas.drawPath(qHook, qPaint);
    canvas.drawCircle(
      Offset(w * 0.50, w * 0.695),
      w * 0.048,
      Paint()..color = Colors.white,
    );
  }

  void _paintUbuntuApps(Canvas canvas, Size s) {
    final w = s.width;
    final c = Offset(w * 0.5, w * 0.5);
    canvas.drawCircle(
      c,
      w * 0.28,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.085,
    );
    for (int i = 0; i < 3; i++) {
      final a = (i / 3.0) * math.pi * 2 - math.pi / 2;
      canvas.drawCircle(
        Offset(c.dx + math.cos(a) * w * 0.29, c.dy + math.sin(a) * w * 0.29),
        w * 0.085,
        Paint()..color = Colors.white,
      );
    }
  }

  void _paintUbuntuHome(Canvas canvas, Size s) {
    final w = s.width;
    // Ubuntu 26.04 Desktop "Home" folder: frameless warm Yaru-orange horizontal folder
    // (darker top-left tab) with an engraved dark-brown minimalist house outline centered on front!
    final back = Path()
      ..moveTo(w * 0.14, w * 0.20)
      ..lineTo(w * 0.40, w * 0.20)
      ..quadraticBezierTo(w * 0.45, w * 0.20, w * 0.48, w * 0.25)
      ..lineTo(w * 0.52, w * 0.30)
      ..lineTo(w * 0.86, w * 0.30)
      ..quadraticBezierTo(w * 0.92, w * 0.30, w * 0.92, w * 0.36)
      ..lineTo(w * 0.92, w * 0.78)
      ..quadraticBezierTo(w * 0.92, w * 0.84, w * 0.86, w * 0.84)
      ..lineTo(w * 0.14, w * 0.84)
      ..quadraticBezierTo(w * 0.08, w * 0.84, w * 0.08, w * 0.78)
      ..lineTo(w * 0.08, w * 0.26)
      ..quadraticBezierTo(w * 0.08, w * 0.20, w * 0.14, w * 0.20)
      ..close();
    canvas.drawPath(back, Paint()..color = const Color(0xFFD14B18));

    final frontRect = Rect.fromLTWH(w * 0.08, w * 0.36, w * 0.84, w * 0.48);
    canvas.drawRRect(
      RRect.fromRectAndRadius(frontRect, Radius.circular(w * 0.07)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF6823C), Color(0xFFE95420)],
        ).createShader(frontRect),
    );

    // Engraved dark-brown house outline on front flap
    final houseP = Paint()
      ..color = const Color(0xFF5A1D08).withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.040
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final roof = Path()
      ..moveTo(w * 0.34, w * 0.58)
      ..lineTo(w * 0.50, w * 0.45)
      ..lineTo(w * 0.66, w * 0.58);
    canvas.drawPath(roof, houseP);
    final walls = Path()
      ..moveTo(w * 0.39, w * 0.56)
      ..lineTo(w * 0.39, w * 0.72)
      ..lineTo(w * 0.61, w * 0.72)
      ..lineTo(w * 0.61, w * 0.56);
    canvas.drawPath(walls, houseP);
  }

  void _paintMsStore(Canvas canvas, Size s) {
    final w = s.width;
    // Windows 11 Microsoft Store: dark frosted-slate Fluent shopping bag + curved handle + 4-color MS grid.
    canvas.drawArc(
      Rect.fromLTWH(w * 0.34, w * 0.11, w * 0.32, w * 0.26),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = const Color(0xFF94A3B8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.068
        ..strokeCap = StrokeCap.round,
    );
    final bagRect = Rect.fromLTWH(w * 0.14, w * 0.25, w * 0.72, w * 0.62);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bagRect, Radius.circular(w * 0.09)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF475060), Color(0xFF282E3A)]
              : const [Color(0xFFEBF0F6), Color(0xFFCFD8E4)],
        ).createShader(bagRect),
    );
    final sq = w * 0.155;
    final g = w * 0.032;
    final ox = (w - (sq * 2 + g)) / 2;
    final oy = w * 0.405;
    canvas.drawRect(
      Rect.fromLTWH(ox, oy, sq, sq),
      Paint()..color = const Color(0xFFF25022),
    );
    canvas.drawRect(
      Rect.fromLTWH(ox + sq + g, oy, sq, sq),
      Paint()..color = const Color(0xFF7FBA00),
    );
    canvas.drawRect(
      Rect.fromLTWH(ox, oy + sq + g, sq, sq),
      Paint()..color = const Color(0xFF00A4EF),
    );
    canvas.drawRect(
      Rect.fromLTWH(ox + sq + g, oy + sq + g, sq, sq),
      Paint()..color = const Color(0xFFFFB900),
    );
  }

  @override
  bool shouldRepaint(covariant _OsStandardAppPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.shell != shell ||
      oldDelegate.isDark != isDark ||
      oldDelegate.fontFamily != fontFamily ||
      oldDelegate.isRu != isRu;
}
