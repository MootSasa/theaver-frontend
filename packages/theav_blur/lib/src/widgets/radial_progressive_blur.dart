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

    final bool shaderActive = widget.enabled &&
        BlurConfig.enabled &&
        widget.sigma > 0.05 &&
        BlurShaders.supportsBackdropShader;

    if (shaderActive && !BlurShaders.isLoaded) {
      BlurShaders.scheduleEnsureLoaded();
    }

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
      if (!shaderActive || !BlurShaders.isLoaded) {
        return target;
      }
      return TheavWidgetBlurBox(
        spec: spec,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        quality: widget.quality,
        child: target,
      );
    }

    Widget backdrop;
    if (shaderActive && BlurShaders.isLoaded) {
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
