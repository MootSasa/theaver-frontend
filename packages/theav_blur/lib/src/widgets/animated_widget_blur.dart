import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import '../render/render_widget_blur.dart';

/// Direct, animated blur applied to [child] via `ImageFilterLayer` with
/// **zero `BackdropFilter` readbacks** and a **spoiler-safe opaque fallback**.
///
/// Replaces `Opacity(child: BackdropFilter(...))` patterns (such as
/// `MediaSpoilerOverlay`):
/// - At `progress <= 0.001`, returns bare [child] with zero extra layers.
/// - On Impeller (`enabled && BlurConfig.enabled`), runs `theav_blur`'s shader
///   directly over [child] (automatically promoting large radii to 2-pass
///   separable Gaussian in `BlurQuality.balanced`) while smoothly animating
///   `progress` (`1.0 -> 0.0`).
/// - On Web/Skia (when enabled), uses `ImageFiltered(ui.ImageFilter.blur)` —
///   still zero `BackdropFilter` readbacks.
/// - When blur is disabled (Power Saving / `enabled: false`), covers [child]
///   with [disabledCoverColor] scaled by [progress] so spoiler media is **never
///   accidentally revealed**.
class AnimatedWidgetBlur extends StatefulWidget {
  /// Peak blur sigma in logical pixels when `progress == 1.0`.
  final double sigma;

  /// Blur/cover intensity in `[0.0, 1.0]` (`1.0` = fully obscured, `0.0` = clear).
  final double progress;

  /// Semi-transparent tint blended over the blurred [child].
  final Color overlayTint;

  /// Opaque (or near-opaque) cover color used when blur is disabled by
  /// [enabled] or [BlurConfig.enabled], ensuring spoilers stay concealed.
  final Color disabledCoverColor;

  /// Optional rounded clip around the blurred widget and [overlayChild].
  final BorderRadiusGeometry? borderRadius;

  final BlurQuality? quality;
  final bool enabled;
  final Widget child;

  /// Optional unblurred overlay drawn above the blurred [child] (e.g. spoiler
  /// dust particles and tap-to-reveal badge).
  final Widget? overlayChild;

  const AnimatedWidgetBlur({
    super.key,
    this.sigma = 24.0,
    this.progress = 1.0,
    this.overlayTint = const Color(0x47000000),
    this.disabledCoverColor = const Color(0xF51A1A20),
    this.borderRadius,
    this.quality,
    this.enabled = true,
    required this.child,
    this.overlayChild,
  });

  @override
  State<AnimatedWidgetBlur> createState() => _AnimatedWidgetBlurState();
}

class _AnimatedWidgetBlurState extends State<AnimatedWidgetBlur> {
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

    final bool blurEnabled =
        widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;

    Widget blurredChild;
    if (!blurEnabled) {
      // Spoiler-safe cover: never leak obscured content when blur is off.
      blurredChild = Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          widget.child,
          Positioned.fill(
            child: ColoredBox(
              color: widget.disabledCoverColor.withValues(
                alpha: (widget.disabledCoverColor.a * progress).clamp(0.0, 1.0),
              ),
            ),
          ),
        ],
      );
    } else if (BlurShaders.supportsBackdropShader) {
      if (!BlurShaders.isLoaded) {
        BlurShaders.scheduleEnsureLoaded();
      }
      if (BlurShaders.isLoaded) {
        final BlurPassSpec spec = BlurPassSpec(
          mode: BlurMaskMode.uniform,
          maxSigma: widget.sigma,
          progress: progress,
          tintColor: widget.overlayTint,
          tintProgress: progress,
        );
        blurredChild = TheavWidgetBlurBox(
          spec: spec,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          quality: widget.quality,
          child: widget.child,
        );
      } else {
        blurredChild = _buildEngineWidgetBlur(progress);
      }
    } else {
      // Web / Skia fallback: ImageFiltered (0 BackdropFilter readbacks).
      blurredChild = _buildEngineWidgetBlur(progress);
    }

    Widget result = widget.overlayChild == null
        ? blurredChild
        : Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              blurredChild,
              Positioned.fill(child: widget.overlayChild!),
            ],
          );

    if (widget.borderRadius != null) {
      final BorderRadius resolved =
          widget.borderRadius!.resolve(Directionality.of(context));
      if (resolved != BorderRadius.zero) {
        result = ClipRRect(
          borderRadius: resolved,
          child: result,
        );
      }
    }

    return result;
  }

  Widget _buildEngineWidgetBlur(double progress) {
    final double effectiveSigma = (widget.sigma * progress).clamp(0.0, 24.0);
    Widget node = effectiveSigma > 0.35
        ? ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: effectiveSigma,
              sigmaY: effectiveSigma,
              tileMode: ui.TileMode.clamp,
            ),
            child: widget.child,
          )
        : widget.child;

    final double tintAlpha = (widget.overlayTint.a * progress).clamp(0.0, 1.0);
    if (tintAlpha > 0.001) {
      node = Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          node,
          Positioned.fill(
            child: ColoredBox(
              color: widget.overlayTint.withValues(alpha: tintAlpha),
            ),
          ),
        ],
      );
    }
    return node;
  }
}
