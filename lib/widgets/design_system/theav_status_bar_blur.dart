import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:theav_blur/theav_blur.dart';

import '../../services/liquid_glass_provider.dart';
import '../../utils/blur_utils.dart';
import '../tiling/tile_viewport_scope.dart';
import 'theav_design_system.dart';

/// Smooth progressive blur band underneath the system status bar for scrollable
/// edge-to-edge screens (matching [ChatScaffold]'s top scroll edge).
///
/// Automatically renders nothing (`SizedBox.shrink`) when:
/// - there is no top status bar (`MediaQuery.paddingOf(context).top <= 0`, e.g.
///   desktop/web/fullscreen),
/// - the viewport sits directly below another tiling pane
///   (`TileViewportScope.hasTopNeighborOf(context)`),
/// - blur is disabled by Power Saving (`!BlurUtils.shouldBlurMaterialHud`) or
///   [TheavMatteScope],
/// - [requireGlass] is `true` and Liquid Glass is disabled, or the configured
///   Liquid Glass blur strength is `0`.
///
/// Place as a `Positioned(top: 0, left: 0, right: 0, child: TheavStatusBarBlur())`
/// inside a `Stack` **above** the scrollable body and **below** any floating
/// header pills.
///
/// By default ([useSharedBatch] = `false`), this widget opts out of enclosing
/// [BlurBatch] / `LiquidGlassBatch` scopes via [BlurBatch.exclude] and
/// `joinLiquidGlassBatch: false` so nested blur surfaces inside scrollable
/// bodies (e.g. embedded chat previews or floating HUD pills at different paint
/// depths) can never steal or corrupt its Impeller backdrop readback. Set
/// [useSharedBatch] = `true` only when pairing with sibling edge blurs at the
/// exact same paint depth (such as [ChatScaffold]'s top/bottom edges).
class TheavStatusBarBlur extends StatelessWidget {
  final bool enabled;

  /// When `true`, only blurs while Liquid Glass is active (used by scaffolds
  /// whose non-glass mode already paints an opaque/frosted full-width AppBar).
  final bool requireGlass;

  /// Whether to join an enclosing [BlurBatch] / `LiquidGlassBatch`. Defaults
  /// to `false` to keep the status bar readback strictly isolated from
  /// scrollable descendants and floating header capsules.
  final bool useSharedBatch;

  /// Minimum peak Gaussian blur sigma in logical pixels at the top edge.
  final double minSigma;

  /// Optional extra height below the status bar for softer feathering.
  final double extraHeight;

  /// Optional subtle tint color blended toward the top edge.
  final Color tintColor;

  /// Falloff curve from peak blur at the top edge to zero at the bottom edge.
  final Curve blurCurve;

  const TheavStatusBarBlur({
    super.key,
    this.enabled = true,
    this.requireGlass = false,
    this.useSharedBatch = false,
    this.minSigma = 8.0,
    this.extraHeight = 0.0,
    this.tintColor = Colors.transparent,
    this.blurCurve = Curves.easeInQuart,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled ||
        TileViewportScope.hasTopNeighborOf(context) ||
        TheavMatteScope.isActive(context)) {
      return const SizedBox.shrink();
    }

    final double statusBarHeight = MediaQuery.paddingOf(context).top;
    // On desktop / web / fullscreen without a status bar, do not apply blur.
    if (statusBarHeight <= 0.0) {
      return const SizedBox.shrink();
    }

    if (!BlurUtils.shouldBlurMaterialHud(context)) {
      return const SizedBox.shrink();
    }

    final LiquidGlassProvider? glassProvider =
        LiquidGlassProvider.maybeOf(context);
    final bool isGlass = glassProvider?.enabled ?? false;
    if (requireGlass && !isGlass) {
      return const SizedBox.shrink();
    }

    final double effectiveSigma;
    if (isGlass) {
      final double rawBlur = glassProvider?.blur ?? minSigma;
      if (rawBlur <= 0.0) return const SizedBox.shrink();
      effectiveSigma = math.max(rawBlur, minSigma);
    } else {
      effectiveSigma = minSigma;
    }

    Widget blurBand = ProgressiveEdgeBlur(
      edge: BlurEdge.top,
      sigma: effectiveSigma,
      blurCurve: blurCurve,
      tintColor: tintColor,
      joinLiquidGlassBatch: useSharedBatch,
    );
    if (!useSharedBatch) {
      blurBand = BlurBatch.exclude(child: blurBand);
    }

    return IgnorePointer(
      child: SizedBox(
        width: double.infinity,
        height: statusBarHeight + extraHeight,
        child: blurBand,
      ),
    );
  }
}
