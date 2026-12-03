import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/blur_adaptivity.dart';
import '../core/blur_batch.dart';
import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import '../render/render_backdrop_blur.dart';

/// Uniform batched frosted HUD surface (drop-in replacement for
/// `BackdropFilter.grouped` + `BlurUtils.createMaterialHudBlur`).
///
/// - **Impeller:** runs `theav_blur`'s shader pass with `BlurBatch` /
///   `LiquidGlassBatch` shared backdrop readback + optional saturation boost
///   and tint in one pass.
/// - **Web/Skia:** falls back cleanly to `BackdropFilter.grouped` with
///   `ui.ImageFilter.blur`.
/// - **Power Saving / disabled:** renders a clean opaque/matte [DecoratedBox]
///   using [matteFallbackColor] with **zero** `BackdropFilter`.
class FrostedBlurSurface extends StatefulWidget {
  final double sigma;
  final Color tintColor;
  final Color? matteFallbackColor;
  final double saturation;
  final BorderRadiusGeometry borderRadius;
  final BoxBorder? border;
  final List<BoxShadow>? boxShadow;
  final BlurQuality? quality;
  final BlurAdaptivity? adaptivity;
  final bool enabled;
  final bool joinLiquidGlassBatch;
  final int? backdropId;
  final Widget child;

  const FrostedBlurSurface({
    super.key,
    this.sigma = 10.0,
    this.tintColor = const Color(0xCC1E1E24),
    this.matteFallbackColor,
    this.saturation = 1.0,
    this.borderRadius = BorderRadius.zero,
    this.border,
    this.boxShadow,
    this.quality,
    this.adaptivity,
    this.enabled = true,
    this.joinLiquidGlassBatch = true,
    this.backdropId,
    required this.child,
  });

  @override
  State<FrostedBlurSurface> createState() => _FrostedBlurSurfaceState();
}

class _FrostedBlurSurfaceState extends State<FrostedBlurSurface>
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
      builder: (BuildContext context, Widget? _) => _buildSurface(context),
    );
  }

  Widget _buildSurface(BuildContext context) {
    final BorderRadius resolvedRadius =
        widget.borderRadius.resolve(Directionality.of(context));
    final BlurAdaptivity? adapt = widget.adaptivity;
    final Color tint = adapt != null && _adaptivityDriver != null
        ? _adaptivityDriver!.resolveTint(adapt)
        : widget.tintColor;
    final Color? contentColor = adapt != null && _adaptivityDriver != null
        ? _adaptivityDriver!.resolveContentColor(adapt)
        : null;

    Widget content = widget.child;
    if (contentColor != null) {
      content = IconTheme(
        data: IconTheme.of(context).copyWith(color: contentColor),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: contentColor),
          child: content,
        ),
      );
    }

    final bool blurEnabled =
        widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;

    Widget surface;
    if (!blurEnabled) {
      final Color fallbackColor =
          widget.matteFallbackColor ?? tint.withValues(alpha: 1.0);
      surface = ClipRRect(
        borderRadius: resolvedRadius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fallbackColor,
            borderRadius: resolvedRadius,
            border: widget.border,
          ),
          child: content,
        ),
      );
    } else if (BlurShaders.supportsBackdropShader) {
      final bool needsSaturationShader = (widget.saturation - 1.0).abs() > 0.001;
      if (needsSaturationShader && !BlurShaders.isLoaded) {
        BlurShaders.scheduleEnsureLoaded();
      }

      if (!needsSaturationShader || BlurShaders.isLoaded) {
        // When saturation is neutral, paint tint on a lightweight DecoratedBox
        // so RenderTheavBackdropBlur takes Impeller's hardware-downsampled
        // batched ui.ImageFilter.blur fast path with zero full-res GLSL passes.
        final BlurPassSpec spec = BlurPassSpec(
          mode: BlurMaskMode.uniform,
          maxSigma: widget.sigma,
          progress: 1.0,
          tintColor: needsSaturationShader ? tint : Colors.transparent,
          tintProgress: needsSaturationShader ? 1.0 : 0.0,
          saturation: widget.saturation,
        );

        Widget inner = content;
        final bool paintBoxOverlay =
            (!needsSaturationShader && tint.a > 0.001) || widget.border != null;
        if (paintBoxOverlay) {
          inner = DecoratedBox(
            decoration: BoxDecoration(
              color: !needsSaturationShader && tint.a > 0.001 ? tint : null,
              borderRadius: resolvedRadius,
              border: widget.border,
            ),
            child: inner,
          );
        }

        surface = TheavBackdropBlurBox(
          spec: spec,
          screenSize: MediaQuery.sizeOf(context),
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          backdropId: BlurBatch.resolveBackdropId(
            context,
            explicitBackdropId: widget.backdropId,
            joinLiquidGlassBatch: widget.joinLiquidGlassBatch,
          ),
          quality: widget.quality ??
              (needsSaturationShader ? BlurQuality.fast : null),
          borderRadius: resolvedRadius,
          clipChild: resolvedRadius != BorderRadius.zero,
          child: inner,
        );
      } else {
        surface = _buildSkiaFallback(resolvedRadius, tint, content);
      }
    } else {
      // Web / Skia fallback: grouped engine BackdropFilter.
      surface = _buildSkiaFallback(resolvedRadius, tint, content);
    }

    if (widget.boxShadow != null && widget.boxShadow!.isNotEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: resolvedRadius,
          boxShadow: widget.boxShadow,
        ),
        child: surface,
      );
    }
    return surface;
  }

  Widget _buildSkiaFallback(
    BorderRadius resolvedRadius,
    Color tint,
    Widget content,
  ) {
    final double clampedSigma = widget.sigma.clamp(0.5, 24.0);
    ui.ImageFilter filter = ui.ImageFilter.blur(
      sigmaX: clampedSigma,
      sigmaY: clampedSigma,
      tileMode: ui.TileMode.clamp,
    );
    if ((widget.saturation - 1.0).abs() > 0.001) {
      filter = ui.ImageFilter.compose(
        outer: ColorFilter.matrix(
          BlurShaderUniforms.buildSaturationColorMatrix(widget.saturation),
        ),
        inner: filter,
      );
    }
    return ClipRRect(
      borderRadius: resolvedRadius,
      child: BackdropFilter.grouped(
        filter: filter,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tint,
            borderRadius: resolvedRadius,
            border: widget.border,
          ),
          child: content,
        ),
      ),
    );
  }
}
