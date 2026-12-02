import 'package:flutter/widgets.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' show LiquidGlassBatch;

import 'blur_shaders.dart';

/// Allocates non-colliding integer backdrop keys for [BlurBatch].
///
/// Namespace partitioning:
/// - Flutter's `BackdropKey` starts at `0`.
/// - `liquid_glass_easy`'s `LiquidGlassBatch` starts at `1 << 20` (1,048,576).
/// - `theav_blur`'s `BlurBatch` starts at `1 << 22` (4,194,304).
int _nextBlurBackdropId = 1 << 22;

/// Allocates a fresh unique backdrop ID for sharing one Impeller backdrop
/// readback across multiple non-overlapping blur surfaces.
int theavAllocateBlurBackdropId() => _nextBlurBackdropId++;

/// Groups descendant `theav_blur` backdrop widgets so Impeller takes **one**
/// backdrop readback for all of them instead of one per widget.
///
/// Typical use: wrap a `Stack` containing both top and bottom
/// `ProgressiveEdgeBlur` bands (or a row of `FrostedBlurSurface` HUD capsules)
/// so both bands share a single framebuffer readback.
///
/// Automatically interoperates with `liquid_glass_easy`'s [LiquidGlassBatch]:
/// when a `theav_blur` widget sits inside a [LiquidGlassBatch] without an
/// intervening [BlurBatch], it automatically joins that batch (unless opted out
/// via [BlurBatch.exclude] or `joinLiquidGlassBatch: false`).
class BlurBatch extends StatefulWidget {
  const BlurBatch({
    super.key,
    required this.child,
    this.enabled = true,
  });

  /// Opts [child] out of any enclosing [BlurBatch] and [LiquidGlassBatch],
  /// giving it its own fresh backdrop readback.
  const BlurBatch.exclude({
    super.key,
    required this.child,
  }) : enabled = false;

  final Widget child;
  final bool enabled;

  /// Resolves the shared Impeller `backdropId` for [context], or `null` when
  /// backdrop shader filtering is unsupported or batching is excluded.
  ///
  /// Resolution priority:
  /// 1. [explicitBackdropId] if provided.
  /// 2. Nearest enclosing [BlurBatch] (returns `null` if that batch is
  ///    [BlurBatch.exclude] / `enabled: false`).
  /// 3. Nearest enclosing [LiquidGlassBatch] when [joinLiquidGlassBatch] is
  ///    `true`.
  /// 4. `null` (standalone backdrop readback).
  static int? resolveBackdropId(
    BuildContext context, {
    int? explicitBackdropId,
    bool joinLiquidGlassBatch = true,
  }) {
    if (!BlurShaders.supportsBackdropShader) return null;
    if (explicitBackdropId != null) return explicitBackdropId;

    final BlurBatchScope? blurScope =
        context.dependOnInheritedWidgetOfExactType<BlurBatchScope>();
    if (blurScope != null) {
      return blurScope.backdropId;
    }

    if (joinLiquidGlassBatch) {
      return LiquidGlassBatch.backdropIdOf(context);
    }
    return null;
  }

  /// Returns the nearest [BlurBatchScope]'s ID directly (ignoring
  /// [LiquidGlassBatch] and engine capability checks).
  static int? ownBackdropIdOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<BlurBatchScope>()
        ?.backdropId;
  }

  @override
  State<BlurBatch> createState() => _BlurBatchState();
}

class _BlurBatchState extends State<BlurBatch> {
  late final int _backdropId = theavAllocateBlurBackdropId();

  @override
  Widget build(BuildContext context) {
    return BlurBatchScope(
      backdropId: widget.enabled ? _backdropId : null,
      child: widget.child,
    );
  }
}

/// Inherited scope publishing [BlurBatch]'s shared backdrop key.
class BlurBatchScope extends InheritedWidget {
  const BlurBatchScope({
    super.key,
    required this.backdropId,
    required super.child,
  });

  /// Shared backdrop ID, or `null` when batching is disabled via
  /// [BlurBatch.exclude].
  final int? backdropId;

  @override
  bool updateShouldNotify(covariant BlurBatchScope oldWidget) =>
      backdropId != oldWidget.backdropId;
}
