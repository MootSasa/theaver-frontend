import 'package:flutter/material.dart';

/// Visual animation mode for skeleton bones inside a [SkeletonScope].
enum SkeletonEffect {
  /// Synchronized world-space diagonal light sweep across all bones in scope.
  shimmer,

  /// Gentle opacity/color breathing without gradient shaders.
  pulse,

  /// Static solid bone fill (zero animation ticks).
  none,
}

/// Visual and timing configuration for [theav_skeleton] widgets.
@immutable
class SkeletonThemeData {
  /// Base bone fill color.
  final Color baseColor;

  /// Highlight sheen color used at the peak of [SkeletonEffect.shimmer] or
  /// [SkeletonEffect.pulse].
  final Color highlightColor;

  /// Animation mode (`shimmer`, `pulse`, or `none`).
  final SkeletonEffect effect;

  /// Full cycle duration of one shimmer wave or pulse breath.
  final Duration duration;

  /// Tilt angle in radians for the diagonal shimmer band (negative tilts top-right).
  final double angleRadians;

  /// Width of the shimmer sheen relative to the scope width (`0.15..0.85`).
  final double bandWidthFraction;

  /// Cross-fade duration when transitioning between skeleton and real content.
  final Duration transitionDuration;

  /// Anti-flash grace delay before showing the skeleton on non-initial reloads.
  final Duration showDelay;

  /// Default corner radius for [SkeletonBox] and [SkeletonLeaf].
  final double defaultBorderRadius;

  /// Master animation switch (set `false` for power-saving / reduced motion).
  final bool animate;

  const SkeletonThemeData({
    required this.baseColor,
    required this.highlightColor,
    this.effect = SkeletonEffect.shimmer,
    this.duration = const Duration(milliseconds: 1350),
    this.angleRadians = -0.32,
    this.bandWidthFraction = 0.44,
    this.transitionDuration = const Duration(milliseconds: 220),
    this.showDelay = const Duration(milliseconds: 120),
    this.defaultBorderRadius = 8.0,
    this.animate = true,
  });

  /// Derives a balanced light or dark skeleton theme from [ThemeData].
  factory SkeletonThemeData.fromTheme(
    ThemeData theme, {
    SkeletonEffect effect = SkeletonEffect.shimmer,
    bool animate = true,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final primary = theme.colorScheme.primary;
    final base = isDark
        ? Color.alphaBlend(
            primary.withValues(alpha: 0.045),
            onSurface.withValues(alpha: 0.085),
          )
        : Color.alphaBlend(
            primary.withValues(alpha: 0.03),
            onSurface.withValues(alpha: 0.075),
          );
    final highlight = isDark
        ? Color.alphaBlend(
            primary.withValues(alpha: 0.07),
            onSurface.withValues(alpha: 0.165),
          )
        : Color.alphaBlend(
            primary.withValues(alpha: 0.04),
            onSurface.withValues(alpha: 0.145),
          );
    return SkeletonThemeData(
      baseColor: base,
      highlightColor: highlight,
      effect: effect,
      animate: animate,
    );
  }

  SkeletonThemeData copyWith({
    Color? baseColor,
    Color? highlightColor,
    SkeletonEffect? effect,
    Duration? duration,
    double? angleRadians,
    double? bandWidthFraction,
    Duration? transitionDuration,
    Duration? showDelay,
    double? defaultBorderRadius,
    bool? animate,
  }) {
    return SkeletonThemeData(
      baseColor: baseColor ?? this.baseColor,
      highlightColor: highlightColor ?? this.highlightColor,
      effect: effect ?? this.effect,
      duration: duration ?? this.duration,
      angleRadians: angleRadians ?? this.angleRadians,
      bandWidthFraction: bandWidthFraction ?? this.bandWidthFraction,
      transitionDuration: transitionDuration ?? this.transitionDuration,
      showDelay: showDelay ?? this.showDelay,
      defaultBorderRadius: defaultBorderRadius ?? this.defaultBorderRadius,
      animate: animate ?? this.animate,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SkeletonThemeData &&
            other.baseColor == baseColor &&
            other.highlightColor == highlightColor &&
            other.effect == effect &&
            other.duration == duration &&
            other.angleRadians == angleRadians &&
            other.bandWidthFraction == bandWidthFraction &&
            other.transitionDuration == transitionDuration &&
            other.showDelay == showDelay &&
            other.defaultBorderRadius == defaultBorderRadius &&
            other.animate == animate;
  }

  @override
  int get hashCode => Object.hash(
        baseColor,
        highlightColor,
        effect,
        duration,
        angleRadians,
        bandWidthFraction,
        transitionDuration,
        showDelay,
        defaultBorderRadius,
        animate,
      );
}

/// Inherited theme providing [SkeletonThemeData] to descendant skeleton scopes
/// and bones.
class SkeletonTheme extends InheritedWidget {
  final SkeletonThemeData data;

  const SkeletonTheme({
    super.key,
    required this.data,
    required super.child,
  });

  /// Returns the nearest [SkeletonThemeData], or derives clean defaults from
  /// [Theme.of(context)] when no explicit [SkeletonTheme] is mounted.
  static SkeletonThemeData of(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<SkeletonTheme>();
    if (inherited != null) return inherited.data;
    return SkeletonThemeData.fromTheme(Theme.of(context));
  }

  @override
  bool updateShouldNotify(covariant SkeletonTheme oldWidget) =>
      oldWidget.data != data;
}
