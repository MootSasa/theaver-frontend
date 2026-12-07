import 'package:flutter/material.dart';

import '../../services/liquid_glass_provider.dart';

/// App-wide [ScrollBehavior] that prevents Android's [StretchingOverscrollIndicator]
/// from isolating scrollable content into an [ImageFilterLayer] subpass whenever
/// Liquid Glass is enabled.
///
/// On Impeller, Android's stretch overscroll wraps the scrollable in an
/// `ImageFiltered` subpass whose background starts transparent (`rgba(0,0,0,0)`),
/// causing any [LiquidGlassLens] / `BackdropFilter` inside the scrollable to
/// lose access to the real page backdrop and render solid black at scroll edges.
/// In Liquid Glass mode (`full` / `lite`), we suppress the stretch shader and
/// provide smooth elastic [BouncingScrollPhysics] instead — preserving tactile
/// boundary feedback with zero glass blackening.
class TheavScrollBehavior extends MaterialScrollBehavior {
  const TheavScrollBehavior();

  static bool isGlassActive(BuildContext context, {bool listen = true}) {
    return LiquidGlassProvider.glassModeOf(context, listen: listen) !=
        GlassMode.disabled;
  }

  /// Recommended vertical [ScrollPhysics] for settings & content scrollables:
  /// elastic [BouncingScrollPhysics] in Liquid Glass mode (smooth edge feel
  /// without an `ImageFilterLayer` stretch pass), and crisp
  /// [ClampingScrollPhysics] in standard Material 3 mode.
  static ScrollPhysics settingsPhysicsOf(
    BuildContext context, {
    bool listen = true,
  }) {
    if (isGlassActive(context, listen: listen)) {
      return const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      );
    }
    return const ClampingScrollPhysics();
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (isGlassActive(context, listen: true)) {
      // Suppress Android's StretchingOverscrollIndicator while Liquid Glass is active
      // so nested LiquidGlassLens shaders never lose the backdrop and turn black.
      return child;
    }
    return super.buildOverscrollIndicator(context, child, details);
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (isGlassActive(context, listen: false)) {
      switch (getPlatform(context)) {
        case TargetPlatform.android:
        case TargetPlatform.fuchsia:
          return const BouncingScrollPhysics();
        default:
          break;
      }
    }
    return super.getScrollPhysics(context);
  }
}
