import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import '../render/render_widget_blur.dart';

/// Applies a progressive edge blur and/or smooth alpha dissolve directly to
/// [child] via a single GPU shader pass — with **zero `BackdropFilter`
/// readbacks**.
///
/// Designed for widgets such as `ExpandableAvatar`, profile banners, and media
/// headers where only the widget itself needs a soft blurred fade into the
/// page background.
///
/// - On Impeller (when enabled): combines progressive edge blur + alpha
///   dissolve in **one** `ImageFilter.shader` pass (replacing both a separate
///   `ShaderMask` and a `BackdropFilter` overlay). Pixels outside [blurExtent]
///   and [dissolveExtent] take a single-tap early-out.
/// - On Web/Skia or when blur is disabled in Power Saving mode: skips the blur
///   and cleanly preserves the smooth alpha dissolve via `ShaderMask(dstIn)`
///   when [dissolveExtent] > 0.
/// - When [progress] <= `0.001`: returns [child] directly with zero extra
///   compositing layers.
class WidgetEdgeBlur extends StatefulWidget {
  final BlurEdge edge;

  /// Extent of the progressive blur band in logical pixels from [edge].
  final double blurExtent;

  /// Extent of the alpha-dissolve fade band in logical pixels from [edge].
  /// Pass `0` to disable alpha dissolve and only blur the edge.
  final double dissolveExtent;

  /// Peak blur sigma at the hugged [edge] in logical pixels.
  final double sigma;

  /// Animation progress in `[0.0, 1.0]`.
  final double progress;

  /// Falloff curve for blur radius.
  final Curve blurCurve;

  /// Falloff curve for alpha dissolve (and optional [tintColor]).
  final Curve dissolveCurve;

  /// Optional tint blended across the dissolve zone.
  final Color tintColor;

  /// Optional saturation boost inside the widget pass (`1.0` = neutral).
  final double saturation;

  /// Optional quality override.
  final BlurQuality? quality;

  /// Enables/disables the blur effect (combined with [BlurConfig.enabled]).
  /// Alpha dissolve (when [dissolveExtent] > 0) stays active so visual edges
  /// remain seamless even in Power Saving mode.
  final bool enabled;

  final Widget child;

  const WidgetEdgeBlur({
    super.key,
    this.edge = BlurEdge.bottom,
    this.blurExtent = 36.0,
    this.dissolveExtent = 44.0,
    this.sigma = 6.0,
    this.progress = 1.0,
    this.blurCurve = Curves.easeInQuart,
    this.dissolveCurve = Curves.easeOutCubic,
    this.tintColor = const Color(0x00000000),
    this.saturation = 1.0,
    this.quality,
    this.enabled = true,
    required this.child,
  });

  @override
  State<WidgetEdgeBlur> createState() => _WidgetEdgeBlurState();
}

class _WidgetEdgeBlurState extends State<WidgetEdgeBlur> {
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
      return widget.child;
    }

    final bool hasDissolve = widget.dissolveExtent > 0.5;
    final bool blurEnabled =
        widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;
    final bool canUseShader = blurEnabled && BlurShaders.supportsBackdropShader;

    if (canUseShader && !BlurShaders.isLoaded) {
      BlurShaders.scheduleEnsureLoaded();
    }

    if (canUseShader && BlurShaders.isLoaded) {
      final double dpr = MediaQuery.devicePixelRatioOf(context);
      final BlurCurveLut blurLut = BlurCurveLut.fromCurve(widget.blurCurve);
      final BlurCurveLut dissolveLut =
          BlurCurveLut.fromCurve(widget.dissolveCurve);

      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool vertical =
              widget.edge == BlurEdge.top || widget.edge == BlurEdge.bottom;
          final double axisLen = vertical
              ? (constraints.maxHeight.isFinite && constraints.maxHeight > 1.0
                  ? constraints.maxHeight
                  : 360.0)
              : (constraints.maxWidth.isFinite && constraints.maxWidth > 1.0
                  ? constraints.maxWidth
                  : 360.0);

          final double blurFrac =
              (widget.blurExtent / math.max(1.0, axisLen)).clamp(0.0001, 1.0);
          final double dissolveFrac = hasDissolve
              ? (widget.dissolveExtent / math.max(1.0, axisLen))
                  .clamp(0.0001, 1.0)
              : 0.0001;

          final BlurPassSpec spec = BlurPassSpec(
            mode: BlurMaskMode.fromEdge(widget.edge),
            maxSigma: widget.sigma,
            progress: progress,
            blurExtentFraction: blurFrac,
            dissolveExtentFraction: dissolveFrac,
            tintColor: widget.tintColor,
            tintProgress: progress,
            saturation: widget.saturation,
            blurCurve: blurLut,
            tintCurve: dissolveLut,
            alphaDissolve: hasDissolve,
          );

          return TheavWidgetBlurBox(
            spec: spec,
            devicePixelRatio: dpr,
            quality: widget.quality,
            preferSinglePassForEdge: true,
            child: widget.child,
          );
        },
      );
    }

    // Fallback when blur is disabled or running on Web/Skia:
    // keep alpha dissolve seamless via ShaderMask if requested.
    if (!hasDissolve) {
      return widget.child;
    }

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) => _buildDissolveMaskGradient(
        bounds: bounds,
        progress: progress,
      ).createShader(bounds),
      child: widget.child,
    );
  }

  LinearGradient _buildDissolveMaskGradient({
    required Rect bounds,
    required double progress,
  }) {
    final bool vertical =
        widget.edge == BlurEdge.top || widget.edge == BlurEdge.bottom;
    final double axisLen =
        math.max(1.0, vertical ? bounds.height : bounds.width);
    final double extFrac = (widget.dissolveExtent / axisLen).clamp(0.001, 1.0);

    final Alignment begin;
    final Alignment end;
    switch (widget.edge) {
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

    final double midStop = extFrac * 0.45;
    return LinearGradient(
      begin: begin,
      end: end,
      stops: <double>[0.0, midStop, extFrac, 1.0],
      colors: <Color>[
        Colors.white.withValues(alpha: (1.0 - progress).clamp(0.0, 1.0)),
        Colors.white.withValues(alpha: (1.0 - 0.55 * progress).clamp(0.0, 1.0)),
        Colors.white,
        Colors.white,
      ],
    );
  }
}
