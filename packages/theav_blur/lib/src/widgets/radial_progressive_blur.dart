import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/blur_batch.dart';
import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import '../render/render_backdrop_blur.dart';
import '../render/render_widget_blur.dart';

/// Progressive radial (focus-vignette or center-spotlight) blur widget.
///
/// - When [invert] is `false` (default), pixels within [innerRadius] of
///   [focalPoint] remain completely sharp (1-tap early-out), while blur
///   smoothly increases toward [sigma] at [outerRadius] and beyond.
/// - When [invert] is `true`, blur is strongest at [focalPoint] and fades to
///   sharp at [outerRadius].
/// - Set [blurChildDirectly] to `true` to blur [child] directly via
///   `ImageFilterLayer` (**zero** backdrop readbacks), or `false` (default) to
///   blur live content behind this widget.
class RadialProgressiveBlur extends StatefulWidget {
  final Alignment focalPoint;
  final double innerRadius;
  final double outerRadius;
  final bool invert;
  final double sigma;
  final double progress;
  final Curve curve;
  final Color tintColor;
  final double saturation;
  final BlurQuality? quality;
  final bool blurChildDirectly;
  final bool enabled;
  final bool joinLiquidGlassBatch;
  final int? backdropId;
  final Widget? child;

  const RadialProgressiveBlur({
    super.key,
    this.focalPoint = Alignment.center,
    this.innerRadius = 0.25,
    this.outerRadius = 0.75,
    this.invert = false,
    this.sigma = 8.0,
    this.progress = 1.0,
    this.curve = Curves.easeInOut,
    this.tintColor = const Color(0x00000000),
    this.saturation = 1.0,
    this.quality,
    this.blurChildDirectly = false,
    this.enabled = true,
    this.joinLiquidGlassBatch = true,
    this.backdropId,
    this.child,
  }) : assert(innerRadius >= 0.0 && outerRadius > innerRadius);

  @override
  State<RadialProgressiveBlur> createState() => _RadialProgressiveBlurState();
}

class _RadialProgressiveBlurState extends State<RadialProgressiveBlur> {
  late final Listenable _listenable = Listenable.merge(<Listenable>[
    BlurConfig.revision,
    BlurShaders.loadRevision,
  ]);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _listenable,
      builder: (BuildContext context, Widget? _) => _buildInner(context),
    );
  }

  Widget _buildInner(BuildContext context) {
    final double progress = widget.progress.clamp(0.0, 1.0);
    if (progress <= 0.001) {
      return widget.child ?? const SizedBox.shrink();
    }

    final bool blurEnabled =
        widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;
    final bool canUseBackdropShader =
        blurEnabled && BlurShaders.supportsBackdropShader;
    final bool canUseWidgetShader =
        blurEnabled && BlurShaders.supportsWidgetShader;

    final BlurCurveLut lut = BlurCurveLut.fromCurve(widget.curve);
    final BlurPassSpec spec = BlurPassSpec(
      mode: widget.invert ? BlurMaskMode.radialIn : BlurMaskMode.radialOut,
      maxSigma: widget.sigma,
      progress: progress,
      radialCenter: widget.focalPoint,
      radialInnerRadius: widget.innerRadius,
      radialOuterRadius: widget.outerRadius,
      tintColor: widget.tintColor,
      tintProgress: progress,
      saturation: widget.saturation,
      blurCurve: lut,
      tintCurve: lut,
    );

    if (widget.blurChildDirectly) {
      final Widget target = widget.child ?? const SizedBox.shrink();
      if (canUseWidgetShader && !BlurShaders.isLoaded) {
        BlurShaders.scheduleEnsureLoaded();
      }
      if (!canUseWidgetShader || !BlurShaders.isLoaded) {
        return target;
      }
      return TheavWidgetBlurBox(
        spec: spec,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        quality: widget.quality,
        child: target,
      );
    }

    if (canUseBackdropShader && !BlurShaders.isLoaded) {
      BlurShaders.scheduleEnsureLoaded();
    }

    Widget backdrop;
    if (canUseBackdropShader && BlurShaders.isLoaded) {
      backdrop = TheavBackdropBlurBox(
        spec: spec,
        screenSize: MediaQuery.sizeOf(context),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        backdropId: BlurBatch.resolveBackdropId(
          context,
          explicitBackdropId: widget.backdropId,
          joinLiquidGlassBatch: widget.joinLiquidGlassBatch,
        ),
        quality: widget.quality,
        child: const SizedBox.expand(),
      );
    } else if (blurEnabled) {
      backdrop = _buildSkiaRadialBackdropBlur(lut: lut, progress: progress);
    } else {
      backdrop = _buildRadialScrimFallback(progress);
    }

    if (widget.child == null) {
      return IgnorePointer(child: backdrop);
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        IgnorePointer(child: backdrop),
        widget.child!,
      ],
    );
  }

  Widget _buildSkiaRadialBackdropBlur({
    required BlurCurveLut lut,
    required double progress,
  }) {
    final double effectiveSigma = (widget.sigma * progress).clamp(0.0, 32.0);
    if (effectiveSigma < 0.25) {
      return _buildRadialScrimFallback(progress);
    }

    final BlurQuality resolvedQuality = widget.quality ?? BlurConfig.quality;
    int steps = switch (resolvedQuality) {
      BlurQuality.fast => 4,
      BlurQuality.balanced => 5,
      BlurQuality.smooth => 7,
    };
    if (effectiveSigma < 2.0) {
      steps = math.min(steps, 3);
    }

    final bool hasSaturation = (widget.saturation - 1.0).abs() > 0.001;
    final double stepSaturation = hasSaturation
        ? math.pow(widget.saturation.clamp(0.05, 4.0), 1.0 / steps).toDouble()
        : 1.0;
    final ColorFilter? satFilter = hasSaturation
        ? ColorFilter.matrix(
            BlurShaderUniforms.buildSaturationColorMatrix(stepSaturation),
          )
        : null;

    final double span = math.max(widget.outerRadius - widget.innerRadius, 0.001);
    final List<Widget> layers = <Widget>[];
    double accumVar = 0.0;

    for (int i = 0; i < steps; i++) {
      final double midWeight = (i + 0.5) / steps;
      final double d = lut.distanceForWeight(midWeight).clamp(0.0, 1.0);
      final double t = widget.invert ? d : (1.0 - d);
      final double radiusNorm = widget.innerRadius + t * span;

      final double targetSigma = effectiveSigma * ((i + 1) / steps);
      final double targetVar = targetSigma * targetSigma;
      final double deltaVar = targetVar - accumVar;
      if (deltaVar <= 0.02) continue;
      final double stepSigma = math.sqrt(deltaVar);
      accumVar = targetVar;

      ui.ImageFilter filter = ui.ImageFilter.blur(
        sigmaX: stepSigma,
        sigmaY: stepSigma,
        tileMode: ui.TileMode.clamp,
      );
      if (satFilter != null) {
        filter = ui.ImageFilter.compose(outer: satFilter, inner: filter);
      }

      layers.add(
        Positioned.fill(
          child: ClipPath(
            clipper: _RadialBlurBandClipper(
              focalPoint: widget.focalPoint,
              radiusNorm: radiusNorm,
              invert: widget.invert,
            ),
            child: BackdropFilter(
              filter: filter,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
    }

    if (widget.tintColor.a * progress > 0.001) {
      layers.add(Positioned.fill(child: _buildRadialScrimFallback(progress)));
    }

    if (layers.isEmpty) {
      return const SizedBox.expand();
    }
    return Stack(
      fit: StackFit.expand,
      children: layers,
    );
  }

  Widget _buildRadialScrimFallback(double progress) {
    if (widget.tintColor.a * progress <= 0.001) {
      return const SizedBox.expand();
    }
    final Color full = widget.tintColor.withValues(
      alpha: (widget.tintColor.a * progress).clamp(0.0, 1.0),
    );
    final Color clear = widget.tintColor.withValues(alpha: 0.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: widget.focalPoint,
          radius: widget.outerRadius.clamp(0.05, 1.5),
          stops: <double>[
            (widget.innerRadius / widget.outerRadius).clamp(0.0, 0.99),
            1.0,
          ],
          colors: widget.invert ? <Color>[full, clear] : <Color>[clear, full],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _RadialBlurBandClipper extends CustomClipper<Path> {
  final Alignment focalPoint;
  final double radiusNorm;
  final bool invert;

  const _RadialBlurBandClipper({
    required this.focalPoint,
    required this.radiusNorm,
    required this.invert,
  });

  @override
  Path getClip(Size size) {
    final Offset center = Offset(
      (focalPoint.x + 1.0) * 0.5 * size.width,
      (focalPoint.y + 1.0) * 0.5 * size.height,
    );
    final double radiusPx = math.max(1.0, radiusNorm * size.shortestSide);
    final Rect circleRect = Rect.fromCircle(center: center, radius: radiusPx);

    if (invert) {
      return Path()..addOval(circleRect);
    }
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(circleRect);
  }

  @override
  bool shouldReclip(covariant _RadialBlurBandClipper oldClipper) =>
      oldClipper.focalPoint != focalPoint ||
      oldClipper.radiusNorm != radiusNorm ||
      oldClipper.invert != invert;
}
