import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/blur_adaptivity.dart';
import '../core/blur_batch.dart';
import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import '../render/render_backdrop_blur.dart';

/// High-performance progressive edge blur over live scrolling content.
///
/// - **Impeller (Android, iOS, macOS):** runs a true variable-radius GPU shader
///   (`sigma` ramps smoothly from `0` at the inner boundary to [sigma] at the
///   hugged [edge], with 1-tap early-out and built-in tint gradient).
/// - **Skia / Web (Windows, Linux, CanvasKit, Skwasm):** renders a calibrated
///   multi-step cascading `BackdropFilter` progressive blur whose variance
///   profile matches [blurCurve] (with smooth [tintColor] overlay and
///   progressive [saturation]).
/// - **Power Saving / disabled (`enabled: false` or `!BlurConfig.enabled`):**
///   renders only the pure gradient scrim fallback with zero `BackdropFilter`.
///
/// To animate smoothly without Impeller texture reallocation churn, keep
/// [extent] (or the parent `Positioned` height/width) fixed and animate
/// [progress] from `0.0` to `1.0`. At `progress <= 0.001`, zero backdrop layers
/// are pushed.
class ProgressiveEdgeBlur extends StatefulWidget {
  /// Which edge of the band the blur and tint hug (strongest there, fading to
  /// zero toward the opposite side).
  final BlurEdge edge;

  /// Optional fixed thickness in logical pixels (height for `top`/`bottom`,
  /// width for `left`/`right`). When `null`, expands to parent constraints.
  final double? extent;

  /// Peak Gaussian blur sigma in logical pixels at the hugged [edge].
  final double sigma;

  /// Animation progress in `[0.0, 1.0]`. Drives both blur radius and tint via
  /// shader uniforms without resizing the `ClipRect`.
  final double progress;

  /// Falloff curve for blur radius (inverted: `Curves.easeInQuart` holds strong
  /// blur near the edge and releases smoothly toward the content).
  final Curve blurCurve;

  /// Falloff curve for [tintColor] opacity.
  final Curve tintCurve;

  /// Peak tint color at the hugged [edge].
  final Color tintColor;

  /// Optional fallback tint color used when blur is disabled (Power Saving /
  /// Web/Skia scrim fallback). Defaults to [tintColor].
  final Color? fallbackTintColor;

  /// Color saturation multiplier applied inside the blur shader (`1.0` = neutral).
  final double saturation;

  /// Optional per-widget quality override; defaults to [BlurConfig.quality].
  final BlurQuality? quality;

  /// Optional background-luminance adaptivity. When `null`, allocates zero
  /// controllers or samplers.
  final BlurAdaptivity? adaptivity;

  /// Per-widget enable flag (combined with [BlurConfig.enabled]). When `false`,
  /// renders only the pure gradient scrim fallback with zero `BackdropFilter`.
  final bool enabled;

  /// Whether to join an enclosing `LiquidGlassBatch` when no [BlurBatch] sits
  /// between them.
  final bool joinLiquidGlassBatch;

  /// Optional explicit shared backdrop ID override.
  final int? backdropId;

  /// Optional interactive content placed inside the edge band (hit-testable,
  /// while the blur/scrim itself passes all touches through).
  final Widget? child;

  const ProgressiveEdgeBlur({
    super.key,
    this.edge = BlurEdge.bottom,
    this.extent,
    this.sigma = 6.0,
    this.progress = 1.0,
    this.blurCurve = Curves.easeInQuart,
    this.tintCurve = Curves.easeInOut,
    this.tintColor = const Color(0x00000000),
    this.fallbackTintColor,
    this.saturation = 1.0,
    this.quality,
    this.adaptivity,
    this.enabled = true,
    this.joinLiquidGlassBatch = true,
    this.backdropId,
    this.child,
  });

  @override
  State<ProgressiveEdgeBlur> createState() => _ProgressiveEdgeBlurState();
}

class _ProgressiveEdgeBlurState extends State<ProgressiveEdgeBlur>
    with TickerProviderStateMixin {
  BlurAdaptivityDriver? _adaptivityDriver;
  late final Listenable _globalListenable = Listenable.merge(<Listenable>[
    BlurConfig.revision,
    BlurShaders.loadRevision,
  ]);

  @override
  void dispose() {
    _adaptivityDriver?.dispose();
    _adaptivityDriver = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.adaptivity != null) {
      _adaptivityDriver ??= BlurAdaptivityDriver(vsync: this);
      _adaptivityDriver!.sync(
        context,
        widget.adaptivity,
        targetRenderObject: () => mounted ? context.findRenderObject() : null,
      );
    } else if (_adaptivityDriver != null) {
      _adaptivityDriver!.dispose();
      _adaptivityDriver = null;
    }

    final Listenable listenable = _adaptivityDriver?.listenable != null
        ? Listenable.merge(
            <Listenable>[_globalListenable, _adaptivityDriver!.listenable!],
          )
        : _globalListenable;

    return AnimatedBuilder(
      animation: listenable,
      builder: (BuildContext context, Widget? _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final double progress = widget.progress.clamp(0.0, 1.0);
    final BlurAdaptivity? adapt = widget.adaptivity;
    final Color resolvedTint = adapt != null && _adaptivityDriver != null
        ? _adaptivityDriver!.resolveTint(adapt)
        : widget.tintColor;
    final Color? contentColor = adapt != null && _adaptivityDriver != null
        ? _adaptivityDriver!.resolveContentColor(adapt)
        : null;

    Widget? foreground = widget.child;
    if (foreground != null && contentColor != null) {
      foreground = IconTheme(
        data: IconTheme.of(context).copyWith(color: contentColor),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: contentColor),
          child: foreground,
        ),
      );
    }

    Widget band;
    if (progress <= 0.001) {
      band = foreground ?? const SizedBox.shrink();
    } else {
      final bool blurEnabled =
          widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;
      final bool useImpellerShader =
          blurEnabled && BlurShaders.supportsBackdropShader;

      final BlurCurveLut blurLut = BlurCurveLut.fromCurve(widget.blurCurve);
      final BlurCurveLut tintLut = BlurCurveLut.fromCurve(widget.tintCurve);

      Widget effectLayer;
      if (useImpellerShader) {
        if (!BlurShaders.isLoaded) {
          BlurShaders.scheduleEnsureLoaded();
        }
        final Size viewSize = MediaQuery.sizeOf(context);
        final double dpr = MediaQuery.devicePixelRatioOf(context);
        final int? resolvedBackdropId = BlurBatch.resolveBackdropId(
          context,
          explicitBackdropId: widget.backdropId,
          joinLiquidGlassBatch: widget.joinLiquidGlassBatch,
        );

        final BlurPassSpec spec = BlurPassSpec(
          mode: BlurMaskMode.fromEdge(widget.edge),
          maxSigma: widget.sigma,
          progress: progress,
          tintColor: resolvedTint,
          tintProgress: progress,
          saturation: widget.saturation,
          blurCurve: blurLut,
          tintCurve: tintLut,
        );

        if (BlurShaders.isLoaded) {
          effectLayer = TheavBackdropBlurBox(
            spec: spec,
            screenSize: viewSize,
            devicePixelRatio: dpr,
            backdropId: resolvedBackdropId,
            quality: widget.quality,
            preferSinglePassForEdge: true,
            child: const SizedBox.expand(),
          );
        } else {
          effectLayer = _buildScrimFallback(
            color: widget.fallbackTintColor ?? resolvedTint,
            lut: tintLut,
            progress: progress,
          );
        }
      } else if (blurEnabled) {
        effectLayer = _buildSkiaProgressiveBlur(
          blurLut: blurLut,
          tintLut: tintLut,
          tintColor: resolvedTint,
          progress: progress,
        );
      } else {
        effectLayer = _buildScrimFallback(
          color: widget.fallbackTintColor ?? resolvedTint,
          lut: tintLut,
          progress: progress,
        );
      }

      if (foreground == null) {
        band = IgnorePointer(child: effectLayer);
      } else {
        band = Stack(
          fit: StackFit.expand,
          children: <Widget>[
            IgnorePointer(child: effectLayer),
            foreground,
          ],
        );
      }
    }

    final double? ext = widget.extent;
    if (ext == null) return band;

    final bool vertical =
        widget.edge == BlurEdge.top || widget.edge == BlurEdge.bottom;
    return SizedBox(
      width: vertical ? double.infinity : ext,
      height: vertical ? ext : double.infinity,
      child: band,
    );
  }

  Widget _buildSkiaProgressiveBlur({
    required BlurCurveLut blurLut,
    required BlurCurveLut tintLut,
    required Color tintColor,
    required double progress,
  }) {
    final double effectiveSigma = (widget.sigma * progress).clamp(0.0, 32.0);
    if (effectiveSigma < 0.25) {
      return _buildScrimFallback(
        color: tintColor,
        lut: tintLut,
        progress: progress,
      );
    }

    final BlurQuality resolvedQuality = widget.quality ?? BlurConfig.quality;
    int steps = switch (resolvedQuality) {
      BlurQuality.fast => 4,
      BlurQuality.balanced => 6,
      BlurQuality.smooth => 8,
    };
    if (effectiveSigma < 2.0) {
      steps = math.min(steps, 3);
    }

    final bool vertical =
        widget.edge == BlurEdge.top || widget.edge == BlurEdge.bottom;
    final Alignment alignment = switch (widget.edge) {
      BlurEdge.top => Alignment.topCenter,
      BlurEdge.bottom => Alignment.bottomCenter,
      BlurEdge.left => Alignment.centerLeft,
      BlurEdge.right => Alignment.centerRight,
    };

    final bool hasSaturation = (widget.saturation - 1.0).abs() > 0.001;
    final double stepSaturation = hasSaturation
        ? math.pow(widget.saturation.clamp(0.05, 4.0), 1.0 / steps).toDouble()
        : 1.0;
    final ColorFilter? satFilter = hasSaturation
        ? ColorFilter.matrix(
            BlurShaderUniforms.buildSaturationColorMatrix(stepSaturation),
          )
        : null;

    final List<Widget> layers = <Widget>[];
    double accumVar = 0.0;
    for (int i = 0; i < steps; i++) {
      final double midWeight = (i + 0.5) / steps;
      final double coverage =
          blurLut.distanceForWeight(midWeight).clamp(0.08, 1.0);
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
          child: Align(
            alignment: alignment,
            child: FractionallySizedBox(
              widthFactor: vertical ? 1.0 : coverage,
              heightFactor: vertical ? coverage : 1.0,
              child: ClipRect(
                child: BackdropFilter(
                  filter: filter,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (tintColor.a * progress > 0.001) {
      layers.add(
        Positioned.fill(
          child: _buildScrimFallback(
            color: tintColor,
            lut: tintLut,
            progress: progress,
          ),
        ),
      );
    }

    if (layers.isEmpty) {
      return const SizedBox.expand();
    }

    return Stack(
      fit: StackFit.expand,
      children: layers,
    );
  }

  Widget _buildScrimFallback({
    required Color color,
    required BlurCurveLut lut,
    required double progress,
  }) {
    if (color.a * progress <= 0.001) {
      return const SizedBox.expand();
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: lut.toLinearGradient(
          edge: widget.edge,
          color: color,
          opacityMultiplier: progress,
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}
