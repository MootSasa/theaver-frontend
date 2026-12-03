import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Which edge a linear [ProgressiveEdgeBlur], [WidgetEdgeBlur], or
/// [ImageEdgeBlur] hugs.
///
/// The blur and tint are strongest at the hugged edge and smoothly fade to
/// zero toward the content.
enum BlurEdge {
  top,
  bottom,
  left,
  right,
}

/// Internal shader mask mode encoding matching `blur_progressive_1pass.frag`,
/// `blur_separable_h.frag`, `blur_separable_v.frag`, and `blur_image_edge.frag`.
enum BlurMaskMode {
  top(0.0),
  bottom(1.0),
  left(2.0),
  right(3.0),
  radialOut(4.0),
  radialIn(5.0),
  uniform(6.0);

  const BlurMaskMode(this.shaderValue);
  final double shaderValue;

  static BlurMaskMode fromEdge(BlurEdge edge) {
    switch (edge) {
      case BlurEdge.top:
        return BlurMaskMode.top;
      case BlurEdge.bottom:
        return BlurMaskMode.bottom;
      case BlurEdge.left:
        return BlurMaskMode.left;
      case BlurEdge.right:
        return BlurMaskMode.right;
    }
  }
}

/// Immutable 8-sample lookup table encoding an inverted Flutter [Curve]
/// (`weight(d) = 1.0 - curve.transform(d)` for `d in [0, 1]`).
///
/// - `d = 0.0` (at the hugged edge) → `weight = 1.0` (full blur/tint)
/// - `d = 1.0` (at/beyond inner boundary) → `weight = 0.0` (sharp/transparent)
@immutable
class BlurCurveLut {
  final double v0;
  final double v1;
  final double v2;
  final double v3;
  final double v4;
  final double v5;
  final double v6;
  final double v7;

  const BlurCurveLut._(
    this.v0,
    this.v1,
    this.v2,
    this.v3,
    this.v4,
    this.v5,
    this.v6,
    this.v7,
  );

  /// Constant 1.0 LUT (used for uniform frosted / spoiler blur).
  static const BlurCurveLut flatOne =
      BlurCurveLut._(1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0);

  static final Expando<BlurCurveLut> _cache = Expando<BlurCurveLut>();

  /// Samples [curve] into an 8-point inverted falloff LUT, cached per [Curve]
  /// instance so repeated paints allocate nothing.
  factory BlurCurveLut.fromCurve(Curve curve) {
    final BlurCurveLut? existing = _cache[curve];
    if (existing != null) return existing;

    double sample(int i) =>
        (1.0 - curve.transform(i / 7.0)).clamp(0.0, 1.0);

    final BlurCurveLut lut = BlurCurveLut._(
      sample(0),
      sample(1),
      sample(2),
      sample(3),
      sample(4),
      sample(5),
      sample(6),
      sample(7),
    );
    _cache[curve] = lut;
    return lut;
  }

  /// Evaluates the piecewise-linear LUT at normalized distance `d in [0, 1]`
  /// (exact Dart mirror of GLSL `evalCurve` for unit tests and fallbacks).
  double evaluate(double d) {
    final double x = d.clamp(0.0, 1.0) * 7.0;
    final int i0 = x.floor().clamp(0, 7);
    final int i1 = (i0 + 1).clamp(0, 7);
    final double f = x - i0;
    return _at(i0) + (_at(i1) - _at(i0)) * f;
  }

  /// Finds the normalized distance `d in [0, 1]` where [evaluate]`(d)` crosses
  /// [targetWeight] (assuming a standard monotonically non-increasing falloff
  /// from `d = 0 -> 1.0` to `d = 1 -> 0.0`). Used by Skia/Web cascading
  /// `BackdropFilter` bands to place steps densely where the curve is steepest.
  double distanceForWeight(double targetWeight) {
    final double w = targetWeight.clamp(0.0, 1.0);
    if (w >= v0) return 0.0;
    if (w <= v7) return 1.0;
    double lo = 0.0;
    double hi = 1.0;
    for (int iter = 0; iter < 10; iter++) {
      final double mid = (lo + hi) * 0.5;
      if (evaluate(mid) > w) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (lo + hi) * 0.5;
  }

  double _at(int i) {
    switch (i) {
      case 0:
        return v0;
      case 1:
        return v1;
      case 2:
        return v2;
      case 3:
        return v3;
      case 4:
        return v4;
      case 5:
        return v5;
      case 6:
        return v6;
      default:
        return v7;
    }
  }

  /// Builds a Flutter [LinearGradient] matching this LUT for scrim fallbacks
  /// on Web/Skia and Power Saving mode.
  LinearGradient toLinearGradient({
    required BlurEdge edge,
    required Color color,
    double opacityMultiplier = 1.0,
  }) {
    final Alignment begin;
    final Alignment end;
    switch (edge) {
      case BlurEdge.top:
        begin = Alignment.topCenter;
        end = Alignment.bottomCenter;
      case BlurEdge.bottom:
        begin = Alignment.bottomCenter;
        end = Alignment.topCenter;
      case BlurEdge.left:
        begin = Alignment.centerLeft;
        end = Alignment.centerRight;
      case BlurEdge.right:
        begin = Alignment.centerRight;
        end = Alignment.centerLeft;
    }
    final double baseAlpha = (color.a * opacityMultiplier).clamp(0.0, 1.0);
    return LinearGradient(
      begin: begin,
      end: end,
      stops: const <double>[
        0.0,
        1 / 7,
        2 / 7,
        3 / 7,
        4 / 7,
        5 / 7,
        6 / 7,
        1.0,
      ],
      colors: <Color>[
        color.withValues(alpha: baseAlpha * v0),
        color.withValues(alpha: baseAlpha * v1),
        color.withValues(alpha: baseAlpha * v2),
        color.withValues(alpha: baseAlpha * v3),
        color.withValues(alpha: baseAlpha * v4),
        color.withValues(alpha: baseAlpha * v5),
        color.withValues(alpha: baseAlpha * v6),
        color.withValues(alpha: baseAlpha * v7),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BlurCurveLut &&
          v0 == other.v0 &&
          v1 == other.v1 &&
          v2 == other.v2 &&
          v3 == other.v3 &&
          v4 == other.v4 &&
          v5 == other.v5 &&
          v6 == other.v6 &&
          v7 == other.v7;

  @override
  int get hashCode => Object.hash(v0, v1, v2, v3, v4, v5, v6, v7);
}

/// Complete mask + styling description passed into render objects and shaders.
@immutable
class BlurPassSpec {
  final BlurMaskMode mode;
  final double maxSigma;
  final double progress;
  final double blurExtentFraction;
  final double dissolveExtentFraction;
  final double mirrorSplitFraction;
  final Alignment radialCenter;
  final double radialInnerRadius;
  final double radialOuterRadius;
  final Color tintColor;
  final double tintProgress;
  final double saturation;
  final BlurCurveLut blurCurve;
  final BlurCurveLut tintCurve;
  final bool alphaDissolve;

  const BlurPassSpec({
    required this.mode,
    required this.maxSigma,
    this.progress = 1.0,
    this.blurExtentFraction = 1.0,
    this.dissolveExtentFraction = 1.0,
    this.mirrorSplitFraction = 0.0,
    this.radialCenter = Alignment.center,
    this.radialInnerRadius = 0.25,
    this.radialOuterRadius = 0.75,
    this.tintColor = const Color(0x00000000),
    this.tintProgress = 1.0,
    this.saturation = 1.0,
    this.blurCurve = BlurCurveLut.flatOne,
    this.tintCurve = BlurCurveLut.flatOne,
    this.alphaDissolve = false,
  });

  double get effectiveSigma => maxSigma * progress.clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BlurPassSpec &&
          mode == other.mode &&
          maxSigma == other.maxSigma &&
          progress == other.progress &&
          blurExtentFraction == other.blurExtentFraction &&
          dissolveExtentFraction == other.dissolveExtentFraction &&
          mirrorSplitFraction == other.mirrorSplitFraction &&
          radialCenter == other.radialCenter &&
          radialInnerRadius == other.radialInnerRadius &&
          radialOuterRadius == other.radialOuterRadius &&
          tintColor == other.tintColor &&
          tintProgress == other.tintProgress &&
          saturation == other.saturation &&
          blurCurve == other.blurCurve &&
          tintCurve == other.tintCurve &&
          alphaDissolve == other.alphaDissolve;

  @override
  int get hashCode => Object.hash(
        mode,
        maxSigma,
        progress,
        blurExtentFraction,
        dissolveExtentFraction,
        mirrorSplitFraction,
        radialCenter,
        radialInnerRadius,
        radialOuterRadius,
        tintColor,
        tintProgress,
        saturation,
        blurCurve,
        tintCurve,
        alphaDissolve,
      );
}

/// Single source of truth for packing uniforms into `theav_blur` shaders.
class BlurShaderUniforms {
  BlurShaderUniforms._();

  static void _packExtra(
    ui.FragmentShader shader,
    int startIndex,
    BlurPassSpec spec,
  ) {
    if (spec.mode == BlurMaskMode.radialOut ||
        spec.mode == BlurMaskMode.radialIn) {
      final double cx = (spec.radialCenter.x + 1.0) * 0.5;
      final double cy = (spec.radialCenter.y + 1.0) * 0.5;
      shader
        ..setFloat(startIndex, cx)
        ..setFloat(startIndex + 1, cy)
        ..setFloat(startIndex + 2, spec.radialInnerRadius.clamp(0.0, 2.0))
        ..setFloat(startIndex + 3, spec.radialOuterRadius.clamp(0.001, 2.5));
    } else {
      shader
        ..setFloat(startIndex, spec.blurExtentFraction.clamp(0.0001, 1.0))
        ..setFloat(
            startIndex + 1, spec.dissolveExtentFraction.clamp(0.0001, 1.0))
        ..setFloat(startIndex + 2, spec.mirrorSplitFraction.clamp(0.0, 1.0))
        ..setFloat(startIndex + 3, 0.0);
    }
  }

  static void _packLut(
    ui.FragmentShader shader,
    int startIndex,
    BlurCurveLut lut,
  ) {
    shader
      ..setFloat(startIndex, lut.v0)
      ..setFloat(startIndex + 1, lut.v1)
      ..setFloat(startIndex + 2, lut.v2)
      ..setFloat(startIndex + 3, lut.v3)
      ..setFloat(startIndex + 4, lut.v4)
      ..setFloat(startIndex + 5, lut.v5)
      ..setFloat(startIndex + 6, lut.v6)
      ..setFloat(startIndex + 7, lut.v7);
  }

  /// Packs uniforms for `blur_progressive_1pass.frag`.
  static void packOnePass(
    ui.FragmentShader shader, {
    required Size surfaceSize,
    required Rect rectLogical,
    required double dpr,
    required BlurPassSpec spec,
    required bool isLocal,
    required double maxTaps,
  }) {
    final double scale = dpr <= 0 ? 1.0 : dpr;
    final double flags =
        (isLocal ? 1.0 : 0.0) + (spec.alphaDissolve ? 2.0 : 0.0);

    // [0..1] u_size (overwritten by Impeller for ImageFilter.shader, seeded safely)
    shader
      ..setFloat(0, surfaceSize.width * scale)
      ..setFloat(1, surfaceSize.height * scale)
      // [2..5] u_rect
      ..setFloat(2, rectLogical.left * scale)
      ..setFloat(3, rectLogical.top * scale)
      ..setFloat(4, rectLogical.width * scale)
      ..setFloat(5, rectLogical.height * scale)
      // [6..9] u_params
      ..setFloat(6, spec.maxSigma * scale)
      ..setFloat(7, spec.progress.clamp(0.0, 1.0))
      ..setFloat(8, spec.mode.shaderValue)
      ..setFloat(9, flags);
    // [10..13] u_extra
    _packExtra(shader, 10, spec);
    // [14..17] u_tintColor
    shader
      ..setFloat(14, spec.tintColor.r)
      ..setFloat(15, spec.tintColor.g)
      ..setFloat(16, spec.tintColor.b)
      ..setFloat(17, spec.tintColor.a)
      // [18..21] u_style
      ..setFloat(18, spec.saturation)
      ..setFloat(19, maxTaps)
      ..setFloat(20, scale)
      ..setFloat(21, spec.tintProgress.clamp(0.0, 1.0));
    // [22..29] u_blurCurveA/B
    _packLut(shader, 22, spec.blurCurve);
    // [30..37] u_tintCurveA/B
    _packLut(shader, 30, spec.tintCurve);
  }

  /// Packs uniforms for `blur_separable_h.frag`.
  static void packSeparableH(
    ui.FragmentShader shader, {
    required Size surfaceSize,
    required Rect rectLogical,
    required Rect? clipRectLogical,
    required double dpr,
    required BlurPassSpec spec,
    required bool isLocal,
  }) {
    final double scale = dpr <= 0 ? 1.0 : dpr;
    final double flags = isLocal ? 1.0 : 0.0;

    shader
      ..setFloat(0, surfaceSize.width * scale)
      ..setFloat(1, surfaceSize.height * scale)
      ..setFloat(2, rectLogical.left * scale)
      ..setFloat(3, rectLogical.top * scale)
      ..setFloat(4, rectLogical.width * scale)
      ..setFloat(5, rectLogical.height * scale)
      ..setFloat(6, spec.maxSigma * scale)
      ..setFloat(7, spec.progress.clamp(0.0, 1.0))
      ..setFloat(8, spec.mode.shaderValue)
      ..setFloat(9, flags);
    _packExtra(shader, 10, spec);
    if (clipRectLogical != null) {
      shader
        ..setFloat(14, clipRectLogical.left * scale)
        ..setFloat(15, clipRectLogical.top * scale)
        ..setFloat(16, clipRectLogical.width * scale)
        ..setFloat(17, clipRectLogical.height * scale);
    } else {
      shader
        ..setFloat(14, 0.0)
        ..setFloat(15, 0.0)
        ..setFloat(16, 0.0)
        ..setFloat(17, 0.0);
    }
    _packLut(shader, 18, spec.blurCurve);
  }

  /// Packs uniforms for `blur_separable_v.frag`.
  static void packSeparableV(
    ui.FragmentShader shader, {
    required Size surfaceSize,
    required Rect rectLogical,
    required Rect? clipRectLogical,
    required double dpr,
    required BlurPassSpec spec,
    required bool isLocal,
  }) {
    final double scale = dpr <= 0 ? 1.0 : dpr;
    final double flags =
        (isLocal ? 1.0 : 0.0) + (spec.alphaDissolve ? 2.0 : 0.0);

    shader
      ..setFloat(0, surfaceSize.width * scale)
      ..setFloat(1, surfaceSize.height * scale)
      ..setFloat(2, rectLogical.left * scale)
      ..setFloat(3, rectLogical.top * scale)
      ..setFloat(4, rectLogical.width * scale)
      ..setFloat(5, rectLogical.height * scale)
      ..setFloat(6, spec.maxSigma * scale)
      ..setFloat(7, spec.progress.clamp(0.0, 1.0))
      ..setFloat(8, spec.mode.shaderValue)
      ..setFloat(9, flags);
    _packExtra(shader, 10, spec);
    if (clipRectLogical != null) {
      shader
        ..setFloat(14, clipRectLogical.left * scale)
        ..setFloat(15, clipRectLogical.top * scale)
        ..setFloat(16, clipRectLogical.width * scale)
        ..setFloat(17, clipRectLogical.height * scale);
    } else {
      shader
        ..setFloat(14, 0.0)
        ..setFloat(15, 0.0)
        ..setFloat(16, 0.0)
        ..setFloat(17, 0.0);
    }
    shader
      ..setFloat(18, spec.tintColor.r)
      ..setFloat(19, spec.tintColor.g)
      ..setFloat(20, spec.tintColor.b)
      ..setFloat(21, spec.tintColor.a)
      ..setFloat(22, spec.saturation)
      ..setFloat(23, 0.0)
      ..setFloat(24, scale)
      ..setFloat(25, spec.tintProgress.clamp(0.0, 1.0));
    _packLut(shader, 26, spec.blurCurve);
    _packLut(shader, 34, spec.tintCurve);
  }

  /// Packs uniforms for `blur_image_edge.frag` (direct `Paint.shader` over
  /// a resolved `ui.Image`, working on both Impeller and Skia/Web).
  static void packImageEdge(
    ui.FragmentShader shader, {
    required ui.Image image,
    required Size boxSize,
    required Rect normalizedSourceUvRect,
    required double dpr,
    required BlurPassSpec spec,
    required double maxTaps,
    Color topScrimColor = const Color(0x00000000),
    double topScrimExtentFraction = 0.0,
  }) {
    final double cx = (spec.radialCenter.x + 1.0) * 0.5;
    final double cy = (spec.radialCenter.y + 1.0) * 0.5;
    shader
      ..setFloat(0, boxSize.width)
      ..setFloat(1, boxSize.height)
      ..setFloat(2, normalizedSourceUvRect.left)
      ..setFloat(3, normalizedSourceUvRect.top)
      ..setFloat(4, normalizedSourceUvRect.width)
      ..setFloat(5, normalizedSourceUvRect.height)
      ..setFloat(6, spec.maxSigma)
      ..setFloat(7, spec.progress.clamp(0.0, 1.0))
      ..setFloat(8, spec.mode.shaderValue)
      ..setFloat(9, maxTaps)
      ..setFloat(10, spec.blurExtentFraction.clamp(0.0001, 1.0))
      ..setFloat(11, spec.dissolveExtentFraction.clamp(0.0001, 1.0))
      ..setFloat(12, topScrimExtentFraction.clamp(0.0, 1.0))
      ..setFloat(13, spec.saturation)
      ..setFloat(14, cx)
      ..setFloat(15, cy)
      ..setFloat(16, spec.radialInnerRadius.clamp(0.0, 2.0))
      ..setFloat(17, spec.radialOuterRadius.clamp(0.001, 2.5))
      ..setFloat(18, spec.tintColor.r)
      ..setFloat(19, spec.tintColor.g)
      ..setFloat(20, spec.tintColor.b)
      ..setFloat(21, spec.tintColor.a)
      ..setFloat(22, topScrimColor.r)
      ..setFloat(23, topScrimColor.g)
      ..setFloat(24, topScrimColor.b)
      ..setFloat(25, topScrimColor.a);
    _packLut(shader, 26, spec.blurCurve);
    _packLut(shader, 34, spec.tintCurve);
    shader
      ..setFloat(42, image.width.toDouble())
      ..setFloat(43, image.height.toDouble())
      ..setFloat(44, dpr <= 0 ? 1.0 : dpr)
      ..setFloat(45, spec.alphaDissolve ? 1.0 : 0.0)
      ..setImageSampler(0, image);
  }

  /// Builds a 4x5 Rec.601 color matrix matching GLSL `applySaturationPremul`
  /// (`luma = dot(rgb, vec3(0.299, 0.587, 0.114))`) for Skia/Web `ColorFilter`.
  static List<double> buildSaturationColorMatrix(double saturation) {
    final double s = saturation.clamp(0.0, 4.0);
    final double inv = 1.0 - s;
    const double rW = 0.299;
    const double gW = 0.587;
    const double bW = 0.114;
    final double r = inv * rW;
    final double g = inv * gW;
    final double b = inv * bW;
    return <double>[
      r + s, g,     b,     0.0, 0.0,
      r,     g + s, b,     0.0, 0.0,
      r,     g,     b + s, 0.0, 0.0,
      0.0,   0.0,   0.0,   1.0, 0.0,
    ];
  }
}
