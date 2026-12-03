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
/// - On Impeller (Android, iOS, macOS): combines progressive edge blur + mirror
///   extension + alpha dissolve in one `ImageFilter.shader` pass.
/// - On Skia/Web (Windows, Linux, CanvasKit, Skwasm): runs the exact same
///   progressive / mirror / dissolve shaders via `TheavSkiaWidgetBlurLayer`
///   (`Scene.toImageSync` + `Paint.shader`, zero `BackdropFilter` readbacks).
/// - When blur is disabled in Power Saving mode (or before shaders finish
///   loading): skips the blur and cleanly preserves the smooth alpha dissolve
///   via `ShaderMask(dstIn)` when [dissolveExtent] > 0.
/// - When [progress] <= `0.001`: returns [child] directly with zero extra
///   compositing layers.
class WidgetEdgeBlur extends StatefulWidget {
  final BlurEdge edge;

  /// Extent of the progressive blur band in logical pixels from [edge].
  final double blurExtent;

  /// Extent of the alpha-dissolve fade band in logical pixels from [edge].
  /// Pass `0` to disable alpha dissolve and only blur the edge.
  final double dissolveExtent;

  /// Optional mirror-repeat extension band in logical pixels hugging [edge].
  ///
  /// When > `0`, the shader reflects the child's real content across the
  /// inner split boundary into this extension region in a single GPU pass —
  /// ideal for extending a 1:1 profile avatar behind overlaid text/buttons
  /// without duplicating a `PageView` or cropping the subject.
  final double mirrorExtension;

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
    this.mirrorExtension = 0.0,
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
    final bool canUseShader = blurEnabled && BlurShaders.supportsWidgetShader;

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

          double mirrorSplitFrac = 0.0;
          if (widget.mirrorExtension > 0.5 &&
              axisLen > widget.mirrorExtension + 1.0) {
            final bool mirrorAtStart =
                widget.edge == BlurEdge.top || widget.edge == BlurEdge.left;
            final double rawSplit = mirrorAtStart
                ? (widget.mirrorExtension / axisLen)
                : ((axisLen - widget.mirrorExtension) / axisLen);
            mirrorSplitFrac = rawSplit.clamp(0.02, 0.98);
          }

          final BlurPassSpec spec = BlurPassSpec(
            mode: BlurMaskMode.fromEdge(widget.edge),
            maxSigma: widget.sigma,
            progress: progress,
            blurExtentFraction: blurFrac,
            dissolveExtentFraction: dissolveFrac,
            mirrorSplitFraction: mirrorSplitFrac,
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
            preferSinglePassForEdge:
                widget.quality == null && widget.sigma <= 12.0,
            child: widget.child,
          );
        },
      );
    }

    // Fallback when blur is disabled or running on Web/Skia:
    // keep tint + alpha dissolve seamless via gradient overlay & ShaderMask.
    final bool hasTint = widget.tintColor.a * progress > 0.001;
    if (!hasDissolve && !hasTint) {
      return widget.child;
    }

    final BlurCurveLut dissolveLut =
        BlurCurveLut.fromCurve(widget.dissolveCurve);

    final Widget baseChild = widget.child;
    Widget result = baseChild;
    if (hasTint) {
      result = LayoutBuilder(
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
          final double tintExt = hasDissolve
              ? widget.dissolveExtent
              : math.max(widget.blurExtent, 1.0);
          final double extFrac =
              (tintExt / math.max(1.0, axisLen)).clamp(0.001, 1.0);
          return Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              baseChild,
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: _buildTintOverlayGradient(
                        extFrac: extFrac,
                        progress: progress,
                        lut: dissolveLut,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    if (!hasDissolve) {
      return result;
    }

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) => _buildDissolveMaskGradient(
        bounds: bounds,
        progress: progress,
        lut: dissolveLut,
      ).createShader(bounds),
      child: result,
    );
  }

  (Alignment, Alignment) _edgeAlignments() {
    switch (widget.edge) {
      case BlurEdge.top:
        return (Alignment.topCenter, Alignment.bottomCenter);
      case BlurEdge.bottom:
        return (Alignment.bottomCenter, Alignment.topCenter);
      case BlurEdge.left:
        return (Alignment.centerLeft, Alignment.centerRight);
      case BlurEdge.right:
        return (Alignment.centerRight, Alignment.centerLeft);
    }
  }

  LinearGradient _buildTintOverlayGradient({
    required double extFrac,
    required double progress,
    required BlurCurveLut lut,
  }) {
    final (Alignment begin, Alignment end) = _edgeAlignments();
    final double baseAlpha = (widget.tintColor.a * progress).clamp(0.0, 1.0);
    final List<double> stops = <double>[
      for (int i = 0; i < 8; i++) (i / 7.0) * extFrac,
      if (extFrac < 0.999) 1.0,
    ];
    final List<Color> colors = <Color>[
      for (int i = 0; i < 8; i++)
        widget.tintColor.withValues(
          alpha: (baseAlpha * lut.evaluate(i / 7.0)).clamp(0.0, 1.0),
        ),
      if (extFrac < 0.999) widget.tintColor.withValues(alpha: 0.0),
    ];
    return LinearGradient(
      begin: begin,
      end: end,
      stops: stops,
      colors: colors,
    );
  }

  LinearGradient _buildDissolveMaskGradient({
    required Rect bounds,
    required double progress,
    required BlurCurveLut lut,
  }) {
    final bool vertical =
        widget.edge == BlurEdge.top || widget.edge == BlurEdge.bottom;
    final double axisLen =
        math.max(1.0, vertical ? bounds.height : bounds.width);
    final double extFrac = (widget.dissolveExtent / axisLen).clamp(0.001, 1.0);
    final (Alignment begin, Alignment end) = _edgeAlignments();

    final List<double> stops = <double>[
      for (int i = 0; i < 8; i++) (i / 7.0) * extFrac,
      if (extFrac < 0.999) 1.0,
    ];
    final List<Color> colors = <Color>[
      for (int i = 0; i < 8; i++)
        Colors.white.withValues(
          alpha: (1.0 - lut.evaluate(i / 7.0) * progress).clamp(0.0, 1.0),
        ),
      if (extFrac < 0.999) Colors.white,
    ];
    return LinearGradient(
      begin: begin,
      end: end,
      stops: stops,
      colors: colors,
    );
  }
}
