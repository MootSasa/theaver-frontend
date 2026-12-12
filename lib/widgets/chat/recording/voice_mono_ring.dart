import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Immutable visual configuration for [VoiceMonoRingPainter].
@immutable
class VoiceMonoRingScene {
  const VoiceMonoRingScene({
    required this.frontColor,
    required this.midColor,
    required this.backColor,
    required this.baseRadius,
    required this.maxRadius,
    required this.reducedMotion,
  });

  final Color frontColor;
  final Color midColor;
  final Color backColor;
  final double baseRadius;
  final double maxRadius;
  final bool reducedMotion;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is VoiceMonoRingScene &&
            other.frontColor == frontColor &&
            other.midColor == midColor &&
            other.backColor == backColor &&
            other.baseRadius == baseRadius &&
            other.maxRadius == maxRadius &&
            other.reducedMotion == reducedMotion);
  }

  @override
  int get hashCode => Object.hash(
        frontColor,
        midColor,
        backColor,
        baseRadius,
        maxRadius,
        reducedMotion,
      );
}

/// Frame-by-frame motion state driving [VoiceMonoRingPainter] directly via
/// [ChangeNotifier] (`repaint:`) without rebuilding the widget tree.
class VoiceMonoRingMotion extends ChangeNotifier {
  double _phase = 0.0;
  double _smoothedAmplitude = 0.0;
  double _presence = 0.0;
  double _modeScale = 1.0;

  double get phase => _phase;
  double get smoothedAmplitude => _smoothedAmplitude;
  double get presence => _presence;
  double get modeScale => _modeScale;

  /// Advances one animation frame. Returns `true` while further frames are needed.
  bool step(
    double dtSeconds, {
    required double rawAmplitude,
    required bool active,
    required double targetScale,
  }) {
    final dt = dtSeconds.clamp(0.0, 0.05);
    if (dt <= 0.0) {
      return active || _presence > 0.005 || (_modeScale - targetScale).abs() > 0.005;
    }

    final clampedAmp = rawAmplitude.clamp(0.0, 1.0);
    // Asymmetric voice envelope: brisk attack (~0.30 @ 60fps), smooth release (~0.085 @ 60fps).
    final double baseAlpha = clampedAmp > _smoothedAmplitude ? 0.30 : 0.085;
    final double factor = 1.0 - math.pow(1.0 - baseAlpha, dt * 60.0);
    _smoothedAmplitude += (clampedAmp - _smoothedAmplitude) * factor;

    final double targetPresence = active ? 1.0 : 0.0;
    final double presenceRate = active ? (1.0 / 0.22) : (1.0 / 0.18);
    if (_presence < targetPresence) {
      _presence = math.min(targetPresence, _presence + dt * presenceRate);
    } else if (_presence > targetPresence) {
      _presence = math.max(targetPresence, _presence - dt * presenceRate);
    }

    final double scaleAlpha = 1.0 - math.pow(1.0 - 0.18, dt * 60.0);
    _modeScale += (targetScale - _modeScale) * scaleAlpha;

    if (_presence > 0.001) {
      _phase += dt * (1.15 + _smoothedAmplitude * 1.55);
    }

    notifyListeners();

    return active ||
        _presence > 0.005 ||
        (_modeScale - targetScale).abs() > 0.005;
  }

  /// Immediate static update used when reduced motion disables continuous animation.
  void setReducedState({
    required bool active,
    required double targetScale,
    required double amplitude,
  }) {
    final nextPresence = active ? 1.0 : 0.0;
    final nextScale = targetScale;
    final nextAmp = active ? amplitude.clamp(0.0, 1.0) : 0.0;
    if ((_presence - nextPresence).abs() > 0.001 ||
        (_modeScale - nextScale).abs() > 0.001 ||
        (_smoothedAmplitude - nextAmp).abs() > 0.001) {
      _presence = nextPresence;
      _modeScale = nextScale;
      _smoothedAmplitude = nextAmp;
      notifyListeners();
    }
  }
}

/// Audio-reactive 3D monochrome ring loops inspired by `libraries.dev/voice-ring` (`Mono`),
/// tinted in monochrome gradations of the active theme accent color.
class VoiceMonoRingView extends StatefulWidget {
  const VoiceMonoRingView({
    super.key,
    required this.amplitudeListenable,
    required this.accentColor,
    required this.isDark,
    required this.active,
    this.targetScale = 1.0,
    this.size = 112.0,
    this.baseRadius = 28.0,
    this.maxRadius = 48.0,
  });

  final ValueListenable<double> amplitudeListenable;
  final Color accentColor;
  final bool isDark;
  final bool active;
  final double targetScale;
  final double size;
  final double baseRadius;
  final double maxRadius;

  @override
  State<VoiceMonoRingView> createState() => VoiceMonoRingViewState();
}

@visibleForTesting
class VoiceMonoRingViewState extends State<VoiceMonoRingView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final VoiceMonoRingMotion _motion = VoiceMonoRingMotion();
  late final Ticker _ticker;
  Duration _lastTickElapsed = Duration.zero;
  bool _appForeground = true;
  bool _tickerModeEnabled = true;
  bool _reducedMotion = false;

  bool get debugIsTickerActive => _ticker.isActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
    widget.amplitudeListenable.addListener(_onAmplitudeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    final tickerMode = TickerMode.valuesOf(context).enabled;
    _reducedMotion = reduced;
    _tickerModeEnabled = tickerMode;
    _syncAnimationDriver();
  }

  @override
  void didUpdateWidget(covariant VoiceMonoRingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amplitudeListenable != widget.amplitudeListenable) {
      oldWidget.amplitudeListenable.removeListener(_onAmplitudeChanged);
      widget.amplitudeListenable.addListener(_onAmplitudeChanged);
    }
    if (oldWidget.active != widget.active ||
        (oldWidget.targetScale - widget.targetScale).abs() > 0.001) {
      _syncAnimationDriver();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool foreground = state == AppLifecycleState.resumed;
    if (_appForeground != foreground) {
      _appForeground = foreground;
      _syncAnimationDriver();
    }
  }

  void _onAmplitudeChanged() {
    if (_reducedMotion) {
      _motion.setReducedState(
        active: widget.active,
        targetScale: widget.targetScale,
        amplitude: widget.amplitudeListenable.value,
      );
    }
  }

  void _syncAnimationDriver() {
    if (_reducedMotion || !_appForeground || !_tickerModeEnabled) {
      if (_ticker.isActive) {
        _ticker.stop();
      }
      _lastTickElapsed = Duration.zero;
      _motion.setReducedState(
        active: widget.active && (_reducedMotion || !_appForeground),
        targetScale: widget.targetScale,
        amplitude: _reducedMotion ? widget.amplitudeListenable.value : 0.0,
      );
      return;
    }

    final bool shouldRun = widget.active ||
        _motion.presence > 0.005 ||
        (_motion.modeScale - widget.targetScale).abs() > 0.005;
    if (shouldRun && !_ticker.isActive) {
      _lastTickElapsed = Duration.zero;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = Duration.zero;
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) {
      _ticker.stop();
      return;
    }
    final double dt = _lastTickElapsed == Duration.zero
        ? 0.016
        : (elapsed - _lastTickElapsed).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;

    final bool keepGoing = _motion.step(
      dt,
      rawAmplitude: widget.amplitudeListenable.value,
      active: widget.active,
      targetScale: widget.targetScale,
    );
    if (!keepGoing && _ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = Duration.zero;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.amplitudeListenable.removeListener(_onAmplitudeChanged);
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frontColor = Color.lerp(
      widget.accentColor,
      Colors.white,
      widget.isDark ? 0.56 : 0.16,
    )!;
    final midColor = widget.accentColor;
    final backColor = Color.lerp(
      widget.accentColor,
      widget.isDark ? Colors.black : Colors.grey.shade500,
      widget.isDark ? 0.54 : 0.44,
    )!
        .withValues(alpha: 0.44);

    final scene = VoiceMonoRingScene(
      frontColor: frontColor,
      midColor: midColor,
      backColor: backColor,
      baseRadius: widget.baseRadius,
      maxRadius: widget.maxRadius,
      reducedMotion: _reducedMotion,
    );

    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: CustomPaint(
              isComplex: true,
              willChange: _ticker.isActive,
              painter: VoiceMonoRingPainter(
                scene: scene,
                motion: _motion,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Zero-allocation painter drawing 2-3 sharp closed 3D loops with subtle depth
/// shading (`backColor -> midColor -> frontColor`) and organic voice waves.
class VoiceMonoRingPainter extends CustomPainter {
  VoiceMonoRingPainter({
    required this.scene,
    required this.motion,
  }) : super(repaint: motion);

  final VoiceMonoRingScene scene;
  final VoiceMonoRingMotion motion;

  static const int _kSegments = 72;
  static const int _kMaxLoops = 3;
  static const double _kFov = 220.0;

  // Pre-allocated drawing resources & coordinate buffers (zero allocations in paint()).
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  final List<Float64List> _px =
      List<Float64List>.generate(_kMaxLoops, (_) => Float64List(_kSegments));
  final List<Float64List> _py =
      List<Float64List>.generate(_kMaxLoops, (_) => Float64List(_kSegments));
  final List<Float64List> _pz =
      List<Float64List>.generate(_kMaxLoops, (_) => Float64List(_kSegments));

  // Pre-computed trig table for theta in [0, 2*pi).
  static final Float64List _cosTheta = Float64List.fromList(
    List<double>.generate(
      _kSegments,
      (i) => math.cos((i / _kSegments) * math.pi * 2.0),
    ),
  );
  static final Float64List _sinTheta = Float64List.fromList(
    List<double>.generate(
      _kSegments,
      (i) => math.sin((i / _kSegments) * math.pi * 2.0),
    ),
  );
  static final Float64List _theta = Float64List.fromList(
    List<double>.generate(
      _kSegments,
      (i) => (i / _kSegments) * math.pi * 2.0,
    ),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final presence = motion.presence;
    if (presence <= 0.005 || size.isEmpty) return;

    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final amp = motion.smoothedAmplitude;
    final modeScale = motion.modeScale;

    if (scene.reducedMotion) {
      final double r1 =
          (scene.baseRadius + amp * 10.0) * modeScale * (0.8 + 0.2 * presence);
      final double r2 = r1 * 0.90;
      _strokePaint
        ..strokeWidth = 1.75
        ..color = scene.frontColor.withValues(alpha: presence * 0.92);
      canvas.drawCircle(Offset(cx, cy), r1, _strokePaint);

      _strokePaint
        ..strokeWidth = 1.35
        ..color = scene.midColor.withValues(alpha: presence * 0.55);
      canvas.drawCircle(Offset(cx, cy), r2, _strokePaint);
      return;
    }

    final t = motion.phase;
    final double rRange = scene.maxRadius - scene.baseRadius;
    final double baseR =
        (scene.baseRadius + rRange * (0.12 + 0.72 * amp)) *
            modeScale *
            (0.70 + 0.30 * presence);
    final double globeOpening = 0.28 + amp * 0.56;
    final double waveWeight = 0.045 + amp * 0.20;
    final double loop2Alpha = ((amp - 0.16) / 0.35).clamp(0.0, 0.72);

    // Compute 3D projected coordinates into pre-allocated buffers.
    for (int k = 0; k < _kMaxLoops; k++) {
      if (k == 2 && loop2Alpha <= 0.02) continue;

      final double loopRadiusScale = k == 0
          ? 1.0
          : (k == 1 ? 0.94 : 0.86);
      final double spinZ = k == 0
          ? t * 0.55
          : (k == 1 ? -t * 0.48 + 1.1 : t * 0.72 + 2.2);
      final double tiltX = k == 0
          ? math.sin(t * 0.65) * globeOpening
          : (k == 1
              ? math.cos(t * 0.58 + 0.9) * globeOpening
              : math.sin(t * 0.82 - 1.2) * (globeOpening * 1.15));
      final double tiltY = k == 0
          ? math.cos(t * 0.50) * (globeOpening * 0.92)
          : (k == 1
              ? -math.sin(t * 0.62 + 0.5) * (globeOpening * 0.92)
              : math.cos(t * 0.74 + 1.8) * (globeOpening * 1.05));

      final double cosX = math.cos(tiltX);
      final double sinX = math.sin(tiltX);
      final double cosY = math.cos(tiltY);
      final double sinY = math.sin(tiltY);
      final double cosZ = math.cos(spinZ);
      final double sinZ = math.sin(spinZ);

      final xs = _px[k];
      final ys = _py[k];
      final zs = _pz[k];

      final double p1 = t * 2.1 + k * 2.094;
      final double p2 = t * 2.8 - k * 1.45;
      final double p3 = t * 1.6 + k * 0.85;

      for (int i = 0; i < _kSegments; i++) {
        final double th = _theta[i];
        final double deform = math.sin(3.0 * th + p1) * 0.52 +
            math.cos(4.0 * th - p2) * 0.33 +
            math.sin(2.0 * th + p3) * 0.22;
        final double r = baseR * loopRadiusScale * (1.0 + waveWeight * deform);

        final double x0 = r * _cosTheta[i];
        final double y0 = r * _sinTheta[i];

        // 2D spin in XY plane
        final double x1 = x0 * cosZ - y0 * sinZ;
        final double y1 = x0 * sinZ + y0 * cosZ;

        // Tilt around X axis
        final double y2 = y1 * cosX;
        final double z2 = y1 * sinX;

        // Tilt around Y axis
        final double x3 = x1 * cosY + z2 * sinY;
        final double z3 = -x1 * sinY + z2 * cosY;

        final double persp = _kFov / (_kFov - z3);
        xs[i] = cx + x3 * persp;
        ys[i] = cy + y2 * persp;
        zs[i] = z3;
      }
    }

    // Pass 0: rear arcs (zMid < 0), Pass 1: front arcs (zMid >= 0) for crisp 3D crossing.
    for (int pass = 0; pass < 2; pass++) {
      final bool drawFront = pass == 1;
      for (int k = 0; k < _kMaxLoops; k++) {
        final double loopAlpha = k == 2 ? loop2Alpha : 1.0;
        if (loopAlpha <= 0.02) continue;
        final double combinedAlpha = (presence * loopAlpha).clamp(0.0, 1.0);

        final xs = _px[k];
        final ys = _py[k];
        final zs = _pz[k];
        final double maxZ = math.max(12.0, baseR * 0.85);

        for (int i = 0; i < _kSegments; i++) {
          final int next = (i + 1) % _kSegments;
          final double zMid = (zs[i] + zs[next]) * 0.5;
          if (drawFront ? (zMid < 0.0) : (zMid >= 0.0)) continue;

          // Map depth zMid in [-maxZ, +maxZ] -> [0.0, 1.0].
          final double depthT = ((zMid / maxZ) * 0.5 + 0.5).clamp(0.0, 1.0);
          final Color segBase = depthT < 0.5
              ? Color.lerp(scene.backColor, scene.midColor, depthT * 2.0)!
              : Color.lerp(scene.midColor, scene.frontColor, (depthT - 0.5) * 2.0)!;

          _strokePaint
            ..color = segBase.withValues(alpha: segBase.a * combinedAlpha)
            ..strokeWidth = (1.25 + depthT * 0.90) * (k == 2 ? 0.82 : 1.0);

          canvas.drawLine(
            Offset(xs[i], ys[i]),
            Offset(xs[next], ys[next]),
            _strokePaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant VoiceMonoRingPainter oldDelegate) {
    return oldDelegate.scene != scene;
  }
}
