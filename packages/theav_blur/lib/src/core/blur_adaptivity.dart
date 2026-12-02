import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' show Theme;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassAdaptiveArea, LiquidGlassAdaptiveAreaScope, LiquidGlassAdaptivityLink;

/// Optional luminance-driven tint and foreground color adaptivity for
/// `ProgressiveEdgeBlur` and `FrostedBlurSurface`.
///
/// When omitted (`null`), adaptivity allocates zero controllers, zero timers,
/// and performs zero background captures.
@immutable
class BlurAdaptivity {
  /// Tint applied when the background behind the blur is dark.
  final Color tintOnDark;

  /// Tint applied when the background behind the blur is light.
  final Color tintOnLight;

  /// Optional foreground icon/text color over a dark background.
  final Color? contentOnDark;

  /// Optional foreground icon/text color over a light background.
  final Color? contentOnLight;

  /// Transition duration between dark and light palettes.
  final Duration duration;

  /// Optional explicit link from `liquid_glass_easy` (reuses an existing
  /// `LiquidGlassAdaptiveArea` sampler with zero extra captures).
  final LiquidGlassAdaptivityLink? link;

  /// Optional [GlobalKey] pointing to an ancestor/sibling [RepaintBoundary]
  /// for standalone low-res luminance sampling outside a `LiquidGlassView`.
  final GlobalKey? repaintBoundaryKey;

  /// Manual override bypassing sampling and theme fallback.
  final Brightness? permanentBrightness;

  /// Normalized CIE L* threshold below which the background becomes dark.
  final double darkThreshold;

  /// Normalized CIE L* threshold above which the background becomes light.
  final double lightThreshold;

  /// Sampling interval when using [repaintBoundaryKey].
  final Duration sampleInterval;

  const BlurAdaptivity({
    required this.tintOnDark,
    required this.tintOnLight,
    this.contentOnDark,
    this.contentOnLight,
    this.duration = const Duration(milliseconds: 240),
    this.link,
    this.repaintBoundaryKey,
    this.permanentBrightness,
    this.darkThreshold = 0.45,
    this.lightThreshold = 0.55,
    this.sampleInterval = const Duration(milliseconds: 180),
  }) : assert(darkThreshold <= lightThreshold);

  /// Pure perceptual lightness hysteresis classifier (0.0 = black, 1.0 = white).
  Brightness classify(double perceptualLightness, Brightness current) {
    if (perceptualLightness <= darkThreshold) return Brightness.dark;
    if (perceptualLightness >= lightThreshold) return Brightness.light;
    return current;
  }
}

/// Converts an 8-bit sRGB pixel to normalized CIE L* perceptual lightness
/// (`0.0` = black, `1.0` = white, `0.5` = neutral split).
double computePerceptualLightnessFromSrgb8(int r, int g, int b) {
  double linearize(int channel) {
    final double v = channel / 255.0;
    return v <= 0.04045
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  final double relLum =
      (0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b))
          .clamp(0.0, 1.0);
  const double epsilon = 216.0 / 24389.0;
  const double kappa = 24389.0 / 27.0;
  final double lStar = relLum <= epsilon
      ? kappa * relLum
      : 116.0 * math.pow(relLum, 1.0 / 3.0).toDouble() - 16.0;
  return (lStar / 100.0).clamp(0.0, 1.0);
}

/// Computes mean CIE L* across an RGBA8888 byte buffer.
double computeMeanPerceptualLightnessRgba(Uint8List rgbaBytes) {
  final int pixelCount = rgbaBytes.length ~/ 4;
  if (pixelCount <= 0) return 0.5;
  double sum = 0.0;
  int counted = 0;
  for (int i = 0; i + 3 < rgbaBytes.length; i += 4) {
    if (rgbaBytes[i + 3] == 0) continue;
    sum += computePerceptualLightnessFromSrgb8(
      rgbaBytes[i],
      rgbaBytes[i + 1],
      rgbaBytes[i + 2],
    );
    counted++;
  }
  return counted > 0 ? (sum / counted).clamp(0.0, 1.0) : 0.5;
}

/// Lightweight animated driver for [BlurAdaptivity].
///
/// Lazily created only when a widget actually supplies a non-null
/// [BlurAdaptivity].
class BlurAdaptivityDriver {
  BlurAdaptivityDriver({required TickerProvider vsync}) : _vsync = vsync;

  final TickerProvider _vsync;
  AnimationController? _controller;
  LiquidGlassAdaptivityLink? _boundLink;
  Timer? _sampleTimer;
  bool _samplingInFlight = false;
  bool _disposed = false;

  Brightness _verdict = Brightness.dark;
  BlurAdaptivity? _config;

  /// Animated blend position: `0.0` = light backdrop, `1.0` = dark backdrop.
  double get darkBlend =>
      _controller?.value ?? (_verdict == Brightness.dark ? 1.0 : 0.0);

  /// Current discrete brightness verdict.
  Brightness get verdict => _verdict;

  Listenable? get listenable => _controller;

  Color resolveTint(BlurAdaptivity config) =>
      Color.lerp(config.tintOnLight, config.tintOnDark, darkBlend)!;

  Color? resolveContentColor(BlurAdaptivity config) {
    if (config.contentOnLight == null && config.contentOnDark == null) {
      return null;
    }
    final Color onLight = config.contentOnLight ?? const Color(0xFF111111);
    final Color onDark = config.contentOnDark ?? const Color(0xFFFFFFFF);
    return Color.lerp(onLight, onDark, darkBlend);
  }

  /// Synchronizes subscriptions and sampling timers with [config] and [context].
  void sync(
    BuildContext context,
    BlurAdaptivity? config, {
    required RenderObject? Function() targetRenderObject,
  }) {
    if (_disposed) return;
    _config = config;
    if (config == null) {
      _unbindLink();
      _stopTimer();
      return;
    }

    final AnimationController ctrl = _controller ??= AnimationController(
      vsync: _vsync,
      duration: config.duration,
      value: _initialBrightness(context, config) == Brightness.dark ? 1.0 : 0.0,
    );
    if (ctrl.duration != config.duration) {
      ctrl.duration = config.duration;
    }

    if (config.permanentBrightness != null) {
      _unbindLink();
      _stopTimer();
      _applyVerdict(config.permanentBrightness!, animate: false);
      return;
    }

    final LiquidGlassAdaptiveAreaScope? areaScope =
        LiquidGlassAdaptiveArea.maybeOf(context);
    final LiquidGlassAdaptivityLink? effectiveLink =
        config.link ?? areaScope?.link;

    if (effectiveLink != null) {
      _stopTimer();
      _bindLink(effectiveLink);
      final Brightness? linkVal = effectiveLink.value;
      if (linkVal != null) {
        _applyVerdict(linkVal, animate: true);
      } else {
        _applyVerdict(Theme.of(context).brightness, animate: false);
      }
      return;
    }

    _unbindLink();
    if (config.repaintBoundaryKey != null) {
      _ensureTimer(config, targetRenderObject);
    } else {
      _stopTimer();
      _applyVerdict(Theme.of(context).brightness, animate: true);
    }
  }

  Brightness _initialBrightness(BuildContext context, BlurAdaptivity config) {
    if (config.permanentBrightness != null) return config.permanentBrightness!;
    final LiquidGlassAdaptivityLink? link =
        config.link ?? LiquidGlassAdaptiveArea.maybeOf(context)?.link;
    if (link?.value != null) return link!.value!;
    return Theme.of(context).brightness;
  }

  void _bindLink(LiquidGlassAdaptivityLink link) {
    if (identical(_boundLink, link)) return;
    _unbindLink();
    _boundLink = link;
    link.addListener(_onLinkChanged);
  }

  void _unbindLink() {
    _boundLink?.removeListener(_onLinkChanged);
    _boundLink = null;
  }

  void _onLinkChanged() {
    if (_disposed) return;
    final Brightness? next = _boundLink?.value;
    if (next != null) {
      _applyVerdict(next, animate: true);
    }
  }

  void _ensureTimer(
    BlurAdaptivity config,
    RenderObject? Function() targetRenderObject,
  ) {
    if (_sampleTimer != null) return;
    _sampleTimer = Timer.periodic(config.sampleInterval, (_) {
      _sampleBoundary(targetRenderObject);
    });
  }

  void _stopTimer() {
    _sampleTimer?.cancel();
    _sampleTimer = null;
  }

  Future<void> _sampleBoundary(
    RenderObject? Function() targetRenderObject,
  ) async {
    if (_disposed || _samplingInFlight) return;
    final BlurAdaptivity? config = _config;
    final GlobalKey? key = config?.repaintBoundaryKey;
    if (config == null || key == null) return;

    final RenderObject? boundaryRo = key.currentContext?.findRenderObject();
    final RenderObject? selfRo = targetRenderObject();
    if (boundaryRo is! RenderRepaintBoundary ||
        !boundaryRo.attached ||
        !boundaryRo.hasSize ||
        boundaryRo.debugNeedsPaint) {
      return;
    }

    _samplingInFlight = true;
    ui.Image? snapshot;
    try {
      snapshot = await boundaryRo.toImage(pixelRatio: 0.05);
      if (_disposed) return;
      final ByteData? data =
          await snapshot.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (_disposed || data == null) return;

      final Uint8List bytes = data.buffer.asUint8List();
      Uint8List regionBytes = bytes;
      if (selfRo is RenderBox && selfRo.attached && selfRo.hasSize) {
        final Offset topLeft =
            selfRo.localToGlobal(Offset.zero, ancestor: boundaryRo);
        final Rect selfRect = topLeft & selfRo.size;
        final Size bSize = boundaryRo.size;
        if (bSize.width > 0 && bSize.height > 0) {
          regionBytes = _cropRgbaRegion(
            bytes,
            snapshot.width,
            snapshot.height,
            leftFrac: (selfRect.left / bSize.width).clamp(0.0, 1.0),
            topFrac: (selfRect.top / bSize.height).clamp(0.0, 1.0),
            rightFrac: (selfRect.right / bSize.width).clamp(0.0, 1.0),
            bottomFrac: (selfRect.bottom / bSize.height).clamp(0.0, 1.0),
          );
        }
      }

      final double meanLightness =
          computeMeanPerceptualLightnessRgba(regionBytes);
      final Brightness next = config.classify(meanLightness, _verdict);
      _applyVerdict(next, animate: true);
    } catch (_) {
      // Ignore transient capture errors while routes transition.
    } finally {
      snapshot?.dispose();
      _samplingInFlight = false;
    }
  }

  static Uint8List _cropRgbaRegion(
    Uint8List full,
    int imgW,
    int imgH, {
    required double leftFrac,
    required double topFrac,
    required double rightFrac,
    required double bottomFrac,
  }) {
    if (imgW <= 0 || imgH <= 0) return full;
    final int x0 = (leftFrac * imgW).floor().clamp(0, imgW - 1);
    final int y0 = (topFrac * imgH).floor().clamp(0, imgH - 1);
    final int x1 = math.max(x0 + 1, (rightFrac * imgW).ceil().clamp(1, imgW));
    final int y1 = math.max(y0 + 1, (bottomFrac * imgH).ceil().clamp(1, imgH));
    final int rw = x1 - x0;
    final int rh = y1 - y0;
    final Uint8List out = Uint8List(rw * rh * 4);
    int dst = 0;
    for (int y = y0; y < y1; y++) {
      final int rowStart = (y * imgW + x0) * 4;
      final int rowEnd = rowStart + rw * 4;
      if (rowEnd <= full.length) {
        out.setRange(dst, dst + rw * 4, full, rowStart);
      }
      dst += rw * 4;
    }
    return out;
  }

  void _applyVerdict(Brightness next, {required bool animate}) {
    _verdict = next;
    final AnimationController? ctrl = _controller;
    if (ctrl == null) return;
    final double target = next == Brightness.dark ? 1.0 : 0.0;
    if (!animate) {
      ctrl.value = target;
    } else if ((ctrl.value - target).abs() > 0.001) {
      ctrl.animateTo(target, curve: Curves.easeInOutCubic);
    }
  }

  void dispose() {
    _disposed = true;
    _unbindLink();
    _stopTimer();
    _controller?.dispose();
    _controller = null;
  }
}
