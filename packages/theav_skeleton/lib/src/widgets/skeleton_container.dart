import 'dart:async';

import 'package:flutter/material.dart';

import '../core/skeleton_scope.dart';
import '../core/skeleton_theme.dart';

/// Inherited flag propagated by [TheavSkeleton] in auto-skeleton mode so
/// [SkeletonLeaf], [SkeletonIgnore], and [SkeletonSwap] can morph in place.
class SkeletonModeScope extends InheritedWidget {
  final bool active;

  const SkeletonModeScope({
    super.key,
    required this.active,
    required super.child,
  });

  static bool isActive(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<SkeletonModeScope>()
            ?.active ??
        false;
  }

  @override
  bool updateShouldNotify(covariant SkeletonModeScope oldWidget) =>
      oldWidget.active != active;
}

/// Hybrid skeleton container with:
/// - Single synchronized [SkeletonScope] while loading
/// - Anti-flash grace delay ([showDelay]) on non-initial reloads
/// - Smooth cross-fade ([transitionDuration]) into real [child]
/// - Optional explicit [skeleton] widget (best for empty lists) OR automatic
///   in-place morphing via [SkeletonLeaf] / [SkeletonIgnore] / [SkeletonSwap]
///   when [skeleton] is omitted.
class TheavSkeleton extends StatefulWidget {
  /// Whether data is currently loading.
  final bool loading;

  /// Real loaded UI content (or auto-skeletonized content when [skeleton] is null).
  final Widget child;

  /// Optional explicit skeleton placeholder rendered while loading.
  final Widget? skeleton;

  /// Optional theme override for this skeleton subtree.
  final SkeletonThemeData? theme;

  /// Anti-flash grace delay before showing the skeleton on `false -> true` transitions.
  /// Defaults to [SkeletonThemeData.showDelay] (`120ms`).
  final Duration? showDelay;

  /// When `true` (default), if the widget mounts with `loading == true`, the
  /// skeleton is shown immediately without waiting [showDelay] (avoiding a blank frame).
  final bool skipInitialDelay;

  /// Cross-fade duration between skeleton and real content.
  /// Defaults to [SkeletonThemeData.transitionDuration] (`220ms`).
  final Duration? transitionDuration;

  /// Semantic label announced to screen readers while loading.
  final String? semanticsLabel;

  const TheavSkeleton({
    super.key,
    required this.loading,
    required this.child,
    this.skeleton,
    this.theme,
    this.showDelay,
    this.skipInitialDelay = true,
    this.transitionDuration,
    this.semanticsLabel,
  });

  @override
  State<TheavSkeleton> createState() => _TheavSkeletonState();
}

class _TheavSkeletonState extends State<TheavSkeleton> {
  Timer? _delayTimer;
  late bool _visibleSkeleton;

  @override
  void initState() {
    super.initState();
    if (widget.loading) {
      if (widget.skipInitialDelay) {
        _visibleSkeleton = true;
      } else {
        _visibleSkeleton = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.loading) {
            _scheduleShow();
          }
        });
      }
    } else {
      _visibleSkeleton = false;
    }
  }

  @override
  void didUpdateWidget(covariant TheavSkeleton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    if (widget.loading) {
      _scheduleShow();
    } else {
      _delayTimer?.cancel();
      _delayTimer = null;
      if (_visibleSkeleton) {
        setState(() => _visibleSkeleton = false);
      }
    }
  }

  void _scheduleShow() {
    _delayTimer?.cancel();
    final delay = widget.showDelay ??
        (widget.theme ?? SkeletonTheme.of(context)).showDelay;
    if (delay <= Duration.zero) {
      if (!_visibleSkeleton) {
        setState(() => _visibleSkeleton = true);
      }
      return;
    }
    _delayTimer = Timer(delay, () {
      if (mounted && widget.loading && !_visibleSkeleton) {
        setState(() => _visibleSkeleton = true);
      }
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTheme = widget.theme ?? SkeletonTheme.of(context);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final fadeDuration = (!resolvedTheme.animate || disableAnim)
        ? Duration.zero
        : (widget.transitionDuration ?? resolvedTheme.transitionDuration);

    // Explicit skeleton replacement mode (ideal for lists / empty states).
    if (widget.skeleton != null) {
      final existingScope =
          widget.theme == null ? SkeletonScope.maybeOf(context) : null;
      final bool hasReusableScope =
          existingScope != null && existingScope.active;
      final Widget skeletonInner = hasReusableScope
          ? widget.skeleton!
          : RepaintBoundary(
              child: SkeletonScope(
                theme: widget.theme,
                active: true,
                child: widget.skeleton!,
              ),
            );
      final Widget activeChild = _visibleSkeleton
          ? Semantics(
              key: const ValueKey<String>('theav_skeleton_active'),
              label: widget.semanticsLabel ?? 'Loading',
              liveRegion: true,
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: skeletonInner,
                ),
              ),
            )
          : KeyedSubtree(
              key: const ValueKey<String>('theav_skeleton_content'),
              child: widget.child,
            );

      // Skip AnimatedSwitcher/FadeTransition completely when fadeDuration is zero
      // so shader-backed Liquid Glass children never enter an Opacity layer.
      if (fadeDuration <= Duration.zero) {
        return activeChild;
      }

      return AnimatedSwitcher(
        duration: fadeDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topLeft,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        ),
        child: activeChild,
      );
    }

    // Auto-bone in-place mode: keeps exact real layout while SkeletonLeaf /
    // SkeletonIgnore / SkeletonSwap morph cleanly.
    return SkeletonScope(
      theme: widget.theme,
      active: _visibleSkeleton,
      child: SkeletonModeScope(
        active: _visibleSkeleton,
        child: IgnorePointer(
          ignoring: _visibleSkeleton,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Masks [child] with an exact-size shimmering bone when inside an active
/// [TheavSkeleton] (or when [enabled] is explicitly `true`), preserving exact
/// layout metrics without shifting geometry.
class SkeletonLeaf extends StatelessWidget {
  final Widget child;
  final bool? enabled;
  final double? borderRadius;
  final BorderRadiusGeometry? customBorderRadius;
  final bool isCircle;

  const SkeletonLeaf({
    super.key,
    required this.child,
    this.enabled,
    this.borderRadius,
    this.customBorderRadius,
    this.isCircle = false,
  });

  @override
  Widget build(BuildContext context) {
    final active = enabled ?? SkeletonModeScope.isActive(context);
    if (!active) return child;

    final radius = customBorderRadius ??
        (borderRadius != null ? BorderRadius.circular(borderRadius!) : null);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Opacity(opacity: 0.0, child: child),
        Positioned.fill(
          child: SkeletonBoneRenderWidget(
            borderRadius: radius,
            isCircle: isCircle,
          ),
        ),
      ],
    );
  }
}

/// Hides decorative children (chevrons, badges, dividers) while inside an
/// active [TheavSkeleton], preserving layout space when [maintainSize] is true.
class SkeletonIgnore extends StatelessWidget {
  final Widget child;
  final bool maintainSize;

  const SkeletonIgnore({
    super.key,
    required this.child,
    this.maintainSize = true,
  });

  @override
  Widget build(BuildContext context) {
    final active = SkeletonModeScope.isActive(context);
    if (!active) return child;
    if (maintainSize) {
      return Opacity(opacity: 0.0, child: child);
    }
    return const SizedBox.shrink();
  }
}

/// Swaps a complex custom widget (such as a [CustomPainter] or chart) for an
/// explicit [skeleton] substitute while inside an active [TheavSkeleton].
class SkeletonSwap extends StatelessWidget {
  final Widget skeleton;
  final Widget child;

  const SkeletonSwap({
    super.key,
    required this.skeleton,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonModeScope.isActive(context) ? skeleton : child;
  }
}
