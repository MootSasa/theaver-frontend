import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../utils/haptic_utils.dart';
import 'chat_recording_bar_content.dart';

/// Minimum audio duration kept when dragging trim handles (in seconds).
const double kMinVoiceTrimDurationSec = 1.0;

/// Maximum pre-allocated particle pool for spoiler-style dissolving trim dust.
const int kMaxTrimDustParticles = 48;

/// Target horizontal pitch (bar + gap) for adaptive waveform bar density across
/// narrow mobile and wide desktop viewports.
const double kVoiceTrimWaveformBarPitch = 4.2;

/// Computes the adaptive number of waveform bars for a given [trackWidth] so
/// narrow and wide screens maintain identical crisp bar density.
@visibleForTesting
int computeAdaptiveTrimWaveformBarCount(double trackWidth) {
  if (trackWidth <= 0) return 10;
  return (trackWidth / kVoiceTrimWaveformBarPitch).floor().clamp(10, 220);
}

enum _TrimDragTarget { none, leftHandle, rightHandle, scrub }

/// Shared affine transform between logical `[0.0, 1.0]` time fractions and
/// canvas X coordinates, read by BOTH painter and gesture hit-tester.
@immutable
class VoiceTrimCanvasTransform {
  const VoiceTrimCanvasTransform({
    required this.width,
    required this.height,
    this.handleWidth = 14.0,
    this.horizontalInset = 2.0,
  });

  final double width;
  final double height;
  final double handleWidth;
  final double horizontalInset;

  double get trackLeft => horizontalInset + handleWidth;
  double get trackRight => math.max(trackLeft + 1.0, width - horizontalInset - handleWidth);
  double get trackWidth => math.max(1.0, trackRight - trackLeft);

  double toCanvasX(double frac) => trackLeft + frac.clamp(0.0, 1.0) * trackWidth;

  double toLogicalFrac(double dx) =>
      ((dx - trackLeft) / trackWidth).clamp(0.0, 1.0);
}

/// Immutable scene value type passed to [_VoiceTrimWaveformPainter].
@immutable
class VoiceTrimScene {
  const VoiceTrimScene({
    required this.waveform,
    required this.trimStartFrac,
    required this.trimEndFrac,
    required this.playbackProgress,
    required this.accentColor,
    required this.onAccentColor,
    required this.mutedBarColor,
    required this.trackBgColor,
    required this.isDark,
  });

  final List<int> waveform;
  final double trimStartFrac;
  final double trimEndFrac;
  final double playbackProgress;
  final Color accentColor;
  final Color onAccentColor;
  final Color mutedBarColor;
  final Color trackBgColor;
  final bool isDark;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceTrimScene &&
          listEquals(waveform, other.waveform) &&
          trimStartFrac == other.trimStartFrac &&
          trimEndFrac == other.trimEndFrac &&
          playbackProgress == other.playbackProgress &&
          accentColor == other.accentColor &&
          onAccentColor == other.onAccentColor &&
          mutedBarColor == other.mutedBarColor &&
          trackBgColor == other.trackBgColor &&
          isDark == other.isDark;

  @override
  int get hashCode => Object.hash(
        waveform.length,
        trimStartFrac,
        trimEndFrac,
        playbackProgress,
        accentColor,
        onAccentColor,
        mutedBarColor,
        trackBgColor,
        isDark,
      );
}

bool listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Mutable pre-allocated particle struct matching Theaver's `SpoilerParticle`
/// visual tiers (`1.15 / 1.45 / 1.75dp` + sinusoidal sparkle + smooth decay).
class _TrimDustParticle {
  bool alive = false;
  double x = 0.0;
  double y = 0.0;
  double vx = 0.0;
  double vy = 0.0;
  double ageSec = 0.0;
  double lifetimeSec = 0.45;
  double phase = 0.0;
  double phaseSpeed = 8.0;
  int sizeTier = 0;
}

/// Interactive Telegram-style paused voice waveform bar with draggable left/right
/// trim handles (`| ... |`), centered `▶ 0:07` playback pill, and zero-allocation
/// spoiler-style dissolving dust particles along the moving trim edge.
class VoiceTrimWaveformBar extends StatefulWidget {
  const VoiceTrimWaveformBar({
    super.key,
    required this.waveform,
    required this.totalDuration,
    required this.playbackPosition,
    required this.isPlaying,
    required this.trimStartFrac,
    required this.trimEndFrac,
    required this.accentColor,
    required this.textColor,
    required this.onTogglePlayPause,
    required this.onSeek,
    required this.onTrimChanged,
    this.onTrimDragEnd,
    this.semanticsPrefix = 'Аудиодорожка',
  });

  final List<int> waveform;
  final Duration totalDuration;
  final Duration playbackPosition;
  final bool isPlaying;
  final double trimStartFrac;
  final double trimEndFrac;
  final Color accentColor;
  final Color textColor;
  final VoidCallback onTogglePlayPause;
  final ValueChanged<double> onSeek;
  final void Function(double startFrac, double endFrac) onTrimChanged;
  final VoidCallback? onTrimDragEnd;
  final String semanticsPrefix;

  @override
  State<VoiceTrimWaveformBar> createState() => _VoiceTrimWaveformBarState();
}

/// Strong ease-out curve for crisp tactile transitions (Emil Kowalski standard).
const Curve _kTrimEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

/// Subtle spring overshoot curve (~4% bloom) for the trim bar capsule & play pill.
const Curve _kTrimSpringIn = Cubic(0.22, 1.15, 0.36, 1.0);

/// Subtle spring curve for waveform bars cascading outward from center.
const Curve _kTrimBarSpring = Cubic(0.24, 1.18, 0.36, 1.0);

class _VoiceTrimWaveformBarState extends State<VoiceTrimWaveformBar>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _particleTicker;
  late final AnimationController _entranceController;
  late final AnimationController _handleFeedbackController;
  late final AnimationController _limitBounceController;
  late final Listenable _painterRepaint;
  final List<_TrimDustParticle> _pool = List<_TrimDustParticle>.generate(
    kMaxTrimDustParticles,
    (_) => _TrimDustParticle(),
    growable: false,
  );
  final math.Random _rng = math.Random();
  int _nextSpawnSlot = 0;
  int _aliveCount = 0;
  int _lastTickMicros = 0;

  _TrimDragTarget _dragTarget = _TrimDragTarget.none;
  _TrimDragTarget _activeVisualHandle = _TrimDragTarget.none;
  double _limitBounceDir = 1.0;
  bool _hitMinSpanLimit = false;
  bool _playPillPressed = false;
  bool _appForeground = true;
  bool _reducedMotion = false;
  bool _entranceStarted = false;
  double _lastHeight = 36.0;

  @visibleForTesting
  bool get isParticleTickerActive => _particleTicker.isAnimating;

  @visibleForTesting
  int get aliveParticleCount => _aliveCount;

  @visibleForTesting
  double get debugEntranceProgress => _entranceController.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _particleTicker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..addListener(_stepParticles);
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _handleFeedbackController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
    _limitBounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _painterRepaint = Listenable.merge(<Listenable>[
      _particleTicker,
      _entranceController,
      _handleFeedbackController,
      _limitBounceController,
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _clearParticlesAndStop();
      _entranceController.value = 1.0;
      _handleFeedbackController.value = 0.0;
      _limitBounceController.value = 0.0;
      _entranceStarted = true;
    } else if (!_entranceStarted) {
      _entranceStarted = true;
      _entranceController.forward(from: 0.0);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appForeground = state == AppLifecycleState.resumed;
    if (!_appForeground) {
      _clearParticlesAndStop();
    }
  }

  void _clearParticlesAndStop() {
    for (final p in _pool) {
      p.alive = false;
    }
    _aliveCount = 0;
    if (_particleTicker.isAnimating) {
      _particleTicker.stop();
    }
  }

  void _stepParticles() {
    if (!mounted || _reducedMotion || !_appForeground || !TickerMode.valuesOf(context).enabled) {
      _clearParticlesAndStop();
      return;
    }
    final elapsedMicros = _particleTicker.lastElapsedDuration?.inMicroseconds ?? 0;
    final double dt = (_lastTickMicros == 0 || elapsedMicros <= _lastTickMicros)
        ? 0.016
        : ((elapsedMicros - _lastTickMicros) / 1000000.0).clamp(0.004, 0.06);
    _lastTickMicros = elapsedMicros;

    int alive = 0;
    for (int i = 0; i < kMaxTrimDustParticles; i++) {
      final p = _pool[i];
      if (!p.alive) continue;
      p.ageSec += dt;
      if (p.ageSec >= p.lifetimeSec) {
        p.alive = false;
        continue;
      }
      // Subtle aerodynamic drag + gentle float so dust dissolves organically.
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vx *= 0.94;
      p.vy *= 0.94;
      p.phase += p.phaseSpeed * dt;
      alive++;
    }
    _aliveCount = alive;
    if (alive == 0 && _particleTicker.isAnimating) {
      _particleTicker.stop();
      _lastTickMicros = 0;
    }
  }

  void _spawnEdgeBurst({
    required double edgeX,
    required double height,
    required bool outwardLeft,
    required int count,
  }) {
    if (_reducedMotion || !_appForeground || height <= 0) return;
    final dir = outwardLeft ? -1.0 : 1.0;
    for (int i = 0; i < count; i++) {
      final p = _pool[_nextSpawnSlot];
      _nextSpawnSlot = (_nextSpawnSlot + 1) % kMaxTrimDustParticles;
      if (!p.alive) {
        _aliveCount++;
      }
      p.alive = true;
      p.x = edgeX + dir * (_rng.nextDouble() * 4.0);
      p.y = 4.0 + _rng.nextDouble() * math.max(4.0, height - 8.0);
      p.vx = dir * (18.0 + _rng.nextDouble() * 46.0);
      p.vy = (_rng.nextDouble() - 0.5) * 28.0;
      p.ageSec = 0.0;
      p.lifetimeSec = 0.30 + _rng.nextDouble() * 0.22;
      p.phase = _rng.nextDouble() * math.pi * 2.0;
      p.phaseSpeed = 9.0 + _rng.nextDouble() * 8.0;
      final r = _rng.nextDouble();
      p.sizeTier = r < 0.45 ? 0 : (r < 0.82 ? 1 : 2);
    }
    if (!_particleTicker.isAnimating && mounted && TickerMode.valuesOf(context).enabled) {
      _lastTickMicros = 0;
      _particleTicker.repeat();
    }
  }

  double get _minSpanFrac {
    final totalSec = widget.totalDuration.inMilliseconds / 1000.0;
    if (totalSec <= kMinVoiceTrimDurationSec) return 1.0;
    return (kMinVoiceTrimDurationSec / totalSec).clamp(0.05, 1.0);
  }

  _TrimDragTarget _hitTestHandle(double dx, VoiceTrimCanvasTransform xform) {
    final leftHandleCenter = xform.toCanvasX(widget.trimStartFrac) - xform.handleWidth * 0.5;
    final rightHandleCenter = xform.toCanvasX(widget.trimEndFrac) + xform.handleWidth * 0.5;
    final distLeft = (dx - leftHandleCenter).abs();
    final distRight = (dx - rightHandleCenter).abs();
    const double hitRadius = 22.0; // >= 44dp full touch width
    if (distLeft <= hitRadius && distLeft <= distRight) {
      return _TrimDragTarget.leftHandle;
    }
    if (distRight <= hitRadius) {
      return _TrimDragTarget.rightHandle;
    }
    return _TrimDragTarget.scrub;
  }

  void _handleDragStart(DragStartDetails details, VoiceTrimCanvasTransform xform) {
    _dragTarget = _hitTestHandle(details.localPosition.dx, xform);
    _hitMinSpanLimit = false;
    if (_dragTarget == _TrimDragTarget.leftHandle ||
        _dragTarget == _TrimDragTarget.rightHandle) {
      HapticUtils.selection();
      _activeVisualHandle = _dragTarget;
      if (!_reducedMotion) {
        _handleFeedbackController.animateTo(1.0, curve: _kTrimEaseOut);
      }
    }
  }

  void _triggerMinSpanBounce({required bool pushingRight}) {
    if (_reducedMotion) return;
    _limitBounceDir = pushingRight ? 1.0 : -1.0;
    _limitBounceController.forward(from: 0.0);
  }

  void _handleDragUpdate(DragUpdateDetails details, VoiceTrimCanvasTransform xform) {
    if (_dragTarget == _TrimDragTarget.none) return;
    final logicalFrac = xform.toLogicalFrac(details.localPosition.dx);
    final minSpan = _minSpanFrac;

    if (_dragTarget == _TrimDragTarget.leftHandle) {
      final maxStart = math.max(0.0, widget.trimEndFrac - minSpan);
      final clamped = logicalFrac.clamp(0.0, maxStart);
      final hitLimit = logicalFrac >= maxStart - 0.0005 && maxStart > 0.0;
      if (hitLimit && !_hitMinSpanLimit) {
        _hitMinSpanLimit = true;
        HapticUtils.selection();
        _triggerMinSpanBounce(pushingRight: true);
      } else if (!hitLimit) {
        _hitMinSpanLimit = false;
      }
      if ((clamped - widget.trimStartFrac).abs() > 0.001) {
        final edgeX = xform.toCanvasX(clamped);
        _spawnEdgeBurst(
          edgeX: edgeX,
          height: _lastHeight,
          outwardLeft: true,
          count: 4,
        );
        widget.onTrimChanged(clamped, widget.trimEndFrac);
      }
    } else if (_dragTarget == _TrimDragTarget.rightHandle) {
      final minEnd = math.min(1.0, widget.trimStartFrac + minSpan);
      final clamped = logicalFrac.clamp(minEnd, 1.0);
      final hitLimit = logicalFrac <= minEnd + 0.0005 && minEnd < 1.0;
      if (hitLimit && !_hitMinSpanLimit) {
        _hitMinSpanLimit = true;
        HapticUtils.selection();
        _triggerMinSpanBounce(pushingRight: false);
      } else if (!hitLimit) {
        _hitMinSpanLimit = false;
      }
      if ((clamped - widget.trimEndFrac).abs() > 0.001) {
        final edgeX = xform.toCanvasX(clamped);
        _spawnEdgeBurst(
          edgeX: edgeX,
          height: _lastHeight,
          outwardLeft: false,
          count: 4,
        );
        widget.onTrimChanged(widget.trimStartFrac, clamped);
      }
    } else if (_dragTarget == _TrimDragTarget.scrub) {
      final clamped = logicalFrac.clamp(widget.trimStartFrac, widget.trimEndFrac);
      widget.onSeek(clamped);
    }
  }

  void _releaseHandleFeedback() {
    final bool wasTrimming = _dragTarget == _TrimDragTarget.leftHandle ||
        _dragTarget == _TrimDragTarget.rightHandle;
    _dragTarget = _TrimDragTarget.none;
    _hitMinSpanLimit = false;
    if (wasTrimming) {
      widget.onTrimDragEnd?.call();
    }
    if (_handleFeedbackController.value > 0.001) {
      if (_reducedMotion) {
        _handleFeedbackController.value = 0.0;
        _activeVisualHandle = _TrimDragTarget.none;
      } else {
        _handleFeedbackController.animateTo(0.0, curve: _kTrimEaseOut);
      }
    } else {
      _activeVisualHandle = _TrimDragTarget.none;
    }
  }

  void _handleDragEnd(DragEndDetails _) {
    _releaseHandleFeedback();
  }

  void _handleTapDown(TapDownDetails details, VoiceTrimCanvasTransform xform) {
    final target = _hitTestHandle(details.localPosition.dx, xform);
    if (target == _TrimDragTarget.scrub) {
      final frac = xform
          .toLogicalFrac(details.localPosition.dx)
          .clamp(widget.trimStartFrac, widget.trimEndFrac);
      widget.onSeek(frac);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _particleTicker.removeListener(_stepParticles);
    _particleTicker.dispose();
    _entranceController.dispose();
    _handleFeedbackController.dispose();
    _limitBounceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onAccent =
        ThemeData.estimateBrightnessForColor(widget.accentColor) == Brightness.dark
            ? Colors.white
            : Colors.black87;
    final totalMs = widget.totalDuration.inMilliseconds;
    final trimmedMs =
        (totalMs * (widget.trimEndFrac - widget.trimStartFrac).clamp(0.0, 1.0)).round();
    final trimmedDuration = Duration(milliseconds: trimmedMs);
    final playbackProgress = totalMs > 0
        ? (widget.playbackPosition.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    final Duration displayDuration;
    if (widget.isPlaying) {
      final startMs = (totalMs * widget.trimStartFrac).round();
      final relMs = (widget.playbackPosition.inMilliseconds - startMs).clamp(0, trimmedMs);
      displayDuration = Duration(milliseconds: relMs);
    } else {
      displayDuration = trimmedDuration;
    }
    final durationText = formatRecordingDuration(displayDuration);

    final scene = VoiceTrimScene(
      waveform: widget.waveform,
      trimStartFrac: widget.trimStartFrac,
      trimEndFrac: widget.trimEndFrac,
      playbackProgress: playbackProgress,
      accentColor: widget.accentColor,
      onAccentColor: onAccent,
      mutedBarColor: widget.textColor.withValues(alpha: isDark ? 0.24 : 0.22),
      trackBgColor: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
      isDark: isDark,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 200.0;
        const h = 36.0;
        _lastHeight = h;
        final xform = VoiceTrimCanvasTransform(width: w, height: h);

        final Widget barStack = SizedBox(
          height: h,
          width: w,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey<String>('voice_trim_gesture_area'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapDown: (d) => _handleTapDown(d, xform),
                  onHorizontalDragStart: (d) => _handleDragStart(d, xform),
                  onHorizontalDragUpdate: (d) => _handleDragUpdate(d, xform),
                  onHorizontalDragEnd: _handleDragEnd,
                  onHorizontalDragCancel: _releaseHandleFeedback,
                  child: ExcludeSemantics(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: Size(w, h),
                        painter: _VoiceTrimWaveformPainter(
                          scene: scene,
                          transform: xform,
                          particles: _pool,
                          particleColor: widget.accentColor,
                          repaintListenable: _painterRepaint,
                          entranceAnimation: _entranceController,
                          handleFeedbackAnimation: _handleFeedbackController,
                          limitBounceAnimation: _limitBounceController,
                          activeHandleGetter: () => _activeVisualHandle,
                          limitBounceDirGetter: () => _limitBounceDir,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Play/Pause + Trimmed Duration pill centered dynamically within
              // the active trimmed selection segment (clamped safely inside track).
              Align(
                alignment: Alignment(
                  (((widget.trimStartFrac + widget.trimEndFrac) - 1.0))
                      .clamp(-0.90, 0.90),
                  0.0,
                ),
                child: AnimatedBuilder(
                  animation: _entranceController,
                  builder: (context, child) {
                    if (_reducedMotion || _entranceController.value >= 0.999) {
                      return child!;
                    }
                    final double pillLocal =
                        ((_entranceController.value - 0.14) / 0.86)
                            .clamp(0.0, 1.0);
                    final double pillScale =
                        0.78 + 0.22 * _kTrimSpringIn.transform(pillLocal);
                    final double pillOpacity =
                        (pillLocal / 0.45).clamp(0.0, 1.0);
                    return Opacity(
                      opacity: pillOpacity,
                      child: Transform.scale(
                        scale: pillScale,
                        child: child,
                      ),
                    );
                  },
                  child: Semantics(
                    button: true,
                    label: widget.isPlaying
                        ? 'Пауза $durationText'
                        : 'Воспроизвести $durationText',
                    child: GestureDetector(
                      key: const ValueKey<String>('voice_trim_play_pill'),
                      onTapDown: (_) {
                        if (!_playPillPressed) {
                          setState(() => _playPillPressed = true);
                        }
                      },
                      onTapUp: (_) {
                        if (_playPillPressed) {
                          setState(() => _playPillPressed = false);
                        }
                      },
                      onTapCancel: () {
                        if (_playPillPressed) {
                          setState(() => _playPillPressed = false);
                        }
                      },
                      onTap: widget.onTogglePlayPause,
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedScale(
                        scale: (!_reducedMotion && _playPillPressed) ? 0.93 : 1.0,
                        duration: _reducedMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 100),
                        curve: _kTrimEaseOut,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Color.lerp(
                              widget.accentColor,
                              isDark ? Colors.black : Colors.black87,
                              0.22,
                            )!
                                .withValues(alpha: 0.90),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.14),
                                blurRadius: 6,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedSwitcher(
                                duration: _reducedMotion
                                    ? Duration.zero
                                    : const Duration(milliseconds: 140),
                                switchInCurve: _kTrimEaseOut,
                                switchOutCurve: _kTrimEaseOut.flipped,
                                transitionBuilder: (child, anim) =>
                                    ScaleTransition(
                                  scale: Tween<double>(begin: 0.84, end: 1.0)
                                      .animate(anim),
                                  child: FadeTransition(
                                    opacity: anim,
                                    child: child,
                                  ),
                                ),
                                child: Icon(
                                  widget.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  key: ValueKey<bool>(widget.isPlaying),
                                  size: 16,
                                  color: onAccent,
                                ),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                durationText,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: onAccent,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        return Semantics(
          label: '${widget.semanticsPrefix} $durationText, обрезка '
              '${(widget.trimStartFrac * 100).round()}–${(widget.trimEndFrac * 100).round()}%',
          child: AnimatedBuilder(
            animation: _entranceController,
            builder: (context, child) {
              if (_reducedMotion || _entranceController.value >= 0.999) {
                return child!;
              }
              final double raw = _entranceController.value.clamp(0.0, 1.0);
              final double springT = _kTrimSpringIn.transform(raw);
              final double sx = 0.88 + 0.12 * springT;
              final double sy = 0.84 + 0.16 * springT;
              final double op = (raw / 0.38).clamp(0.0, 1.0);
              return Opacity(
                opacity: op,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.diagonal3Values(sx, sy, 1.0),
                  child: child,
                ),
              );
            },
            child: barStack,
          ),
        );
      },
    );
  }
}

class _VoiceTrimWaveformPainter extends CustomPainter {
  _VoiceTrimWaveformPainter({
    required this.scene,
    required this.transform,
    required this.particles,
    required this.particleColor,
    required Listenable repaintListenable,
    required this.entranceAnimation,
    required this.handleFeedbackAnimation,
    required this.limitBounceAnimation,
    required this.activeHandleGetter,
    required this.limitBounceDirGetter,
  }) : super(repaint: repaintListenable);

  final VoiceTrimScene scene;
  final VoiceTrimCanvasTransform transform;
  final List<_TrimDustParticle> particles;
  final Color particleColor;
  final Animation<double> entranceAnimation;
  final Animation<double> handleFeedbackAnimation;
  final Animation<double> limitBounceAnimation;
  final _TrimDragTarget Function() activeHandleGetter;
  final double Function() limitBounceDirGetter;

  // Pre-allocated Paints: ZERO allocations inside `paint()`.
  final Paint _trackBgPaint = Paint()..style = PaintingStyle.fill;
  final Paint _selectionFillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _handleBarPaint = Paint()
    ..style = PaintingStyle.fill
    ..strokeCap = StrokeCap.round;
  final Paint _wavePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _particlePaint = Paint()..style = PaintingStyle.fill;

  static const List<double> _tierRadii = <double>[1.15, 1.45, 1.75];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final double enterRaw = entranceAnimation.value.clamp(0.0, 1.0);
    final double handleGrabT = handleFeedbackAnimation.value.clamp(0.0, 1.0);
    final _TrimDragTarget activeHandle = activeHandleGetter();

    // Damped horizontal micro-nudge when user hits the 1.0s min-span stop.
    final double bounceRaw = limitBounceAnimation.value.clamp(0.0, 1.0);
    final double bounceDx = (bounceRaw > 0.001 && bounceRaw < 0.999)
        ? math.sin(bounceRaw * math.pi * 2.0) *
            (1.0 - bounceRaw) *
            2.6 *
            limitBounceDirGetter()
        : 0.0;

    final rOuter = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(16),
    );
    _trackBgPaint.color = scene.trackBgColor;
    canvas.drawRRect(rOuter, _trackBgPaint);

    // Selection capsule covering [leftHandleOuter .. rightHandleOuter]
    final double selLeft = (transform.toCanvasX(scene.trimStartFrac) -
            transform.handleWidth +
            bounceDx)
        .clamp(0.0, size.width);
    final double selRight = (transform.toCanvasX(scene.trimEndFrac) +
            transform.handleWidth +
            bounceDx)
        .clamp(selLeft + 4.0, size.width);
    final selRect = Rect.fromLTRB(selLeft, 1.0, selRight, size.height - 1.0);
    final rSel = RRect.fromRectAndRadius(selRect, const Radius.circular(14));

    _selectionFillPaint.color = scene.accentColor.withValues(alpha: 0.92);
    canvas.drawRRect(rSel, _selectionFillPaint);

    // Draw adaptive-density waveform bars with center-outward spring wave on mount.
    final bars = scene.waveform;
    if (bars.isNotEmpty) {
      final int barCount = computeAdaptiveTrimWaveformBarCount(transform.trackWidth);
      final double gap = transform.trackWidth / barCount;
      final double strokeW = (gap * 0.52).clamp(1.8, 2.4);
      final double centerY = size.height * 0.5;
      _wavePaint.strokeWidth = strokeW;

      for (int i = 0; i < barCount; i++) {
        final double frac = (i + 0.5) / barCount;
        final double x = transform.toCanvasX(frac);
        final double sample;
        if (bars.length == 1) {
          sample = bars[0].toDouble();
        } else {
          final double srcPos =
              (i / math.max(1, barCount - 1)) * (bars.length - 1);
          final int idx0 = srcPos.floor().clamp(0, bars.length - 1);
          final int idx1 = srcPos.ceil().clamp(0, bars.length - 1);
          final double t = srcPos - idx0;
          sample = bars[idx0] * (1.0 - t) + bars[idx1] * t;
        }
        final double norm = sample.clamp(2.0, 31.0) / 31.0;
        final double fullBarH = math.max(3.0, norm * (size.height - 12.0));
        final double barH;
        if (enterRaw >= 0.999) {
          barH = fullBarH;
        } else {
          final double distFromCenter = ((frac - 0.5).abs() * 2.0).clamp(0.0, 1.0);
          final double delay = distFromCenter * 0.24;
          final double local = ((enterRaw - delay) / 0.76).clamp(0.0, 1.0);
          final double waveScale =
              _kTrimBarSpring.transform(local).clamp(0.0, 1.15);
          barH = math.max(2.0, 2.0 + (fullBarH - 2.0) * waveScale);
        }
        final bool inRange =
            frac >= scene.trimStartFrac - 0.001 && frac <= scene.trimEndFrac + 0.001;
        if (inRange) {
          final bool played = frac <= scene.playbackProgress + 0.001;
          _wavePaint.color = scene.onAccentColor.withValues(alpha: played ? 0.95 : 0.52);
        } else {
          _wavePaint.color = scene.mutedBarColor;
        }
        canvas.drawLine(
          Offset(x, centerY - barH * 0.5),
          Offset(x, centerY + barH * 0.5),
          _wavePaint,
        );
      }
    }

    // Crisp left & right vertical `|` trim handle bars with spring slide-in and
    // tactile thicken/brighten feedback while actively dragged.
    final double handleEnterLocal = ((enterRaw - 0.10) / 0.90).clamp(0.0, 1.0);
    final double handleEnterT = _kTrimEaseOut.transform(handleEnterLocal);
    final double handleSlide = (1.0 - handleEnterT) * 5.0;

    final double leftGrab =
        activeHandle == _TrimDragTarget.leftHandle ? handleGrabT : 0.0;
    final double rightGrab =
        activeHandle == _TrimDragTarget.rightHandle ? handleGrabT : 0.0;

    final double leftW = 2.4 + leftGrab * 1.0;
    final double leftH = 14.0 + leftGrab * 4.0;
    final double leftTop = (size.height - leftH) * 0.5;
    final double leftBarX =
        selLeft + (transform.handleWidth - leftW) * 0.5 + handleSlide;
    _handleBarPaint.color = scene.onAccentColor
        .withValues(alpha: (0.92 + leftGrab * 0.08) * handleEnterT);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(leftBarX, leftTop, leftW, leftH),
        const Radius.circular(1.7),
      ),
      _handleBarPaint,
    );

    final double rightW = 2.4 + rightGrab * 1.0;
    final double rightH = 14.0 + rightGrab * 4.0;
    final double rightTop = (size.height - rightH) * 0.5;
    final double rightBarX =
        selRight - (transform.handleWidth + rightW) * 0.5 - handleSlide;
    _handleBarPaint.color = scene.onAccentColor
        .withValues(alpha: (0.92 + rightGrab * 0.08) * handleEnterT);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rightBarX, rightTop, rightW, rightH),
        const Radius.circular(1.7),
      ),
      _handleBarPaint,
    );

    // Paint dissolving spoiler-style edge dust particles (zero allocations)
    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      if (!p.alive) continue;
      final double lifeT = (p.ageSec / p.lifetimeSec).clamp(0.0, 1.0);
      final double fade = (1.0 - lifeT) * (1.0 - lifeT);
      final double twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(p.phase));
      final double alpha = (fade * twinkle * 0.95).clamp(0.0, 1.0);
      if (alpha <= 0.02) continue;
      _particlePaint.color = (p.sizeTier == 2 ? scene.onAccentColor : particleColor)
          .withValues(alpha: alpha);
      final double radius = _tierRadii[p.sizeTier.clamp(0, 2)] * (1.0 - lifeT * 0.35);
      canvas.drawCircle(Offset(p.x, p.y), radius, _particlePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceTrimWaveformPainter oldDelegate) {
    return oldDelegate.scene != scene ||
        oldDelegate.transform.width != transform.width ||
        oldDelegate.particleColor != particleColor;
  }
}
