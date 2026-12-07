import 'package:flutter/material.dart';

import '../core/skeleton_scope.dart';
import '../core/skeleton_theme.dart';

/// Rounded rectangular skeleton bone.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double? height;
  final double? borderRadius;
  final BorderRadiusGeometry? customBorderRadius;
  final Color? baseColor;
  final Color? highlightColor;

  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius,
    this.customBorderRadius,
    this.baseColor,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    final radius = customBorderRadius ??
        (borderRadius != null ? BorderRadius.circular(borderRadius!) : null);
    return SkeletonBoneRenderWidget(
      width: width,
      height: height,
      borderRadius: radius,
      baseColor: baseColor,
      highlightColor: highlightColor,
    );
  }
}

/// Circular skeleton bone ideal for avatars, icons, and badges.
class SkeletonCircle extends StatelessWidget {
  final double size;
  final Color? baseColor;
  final Color? highlightColor;

  const SkeletonCircle({
    super.key,
    required this.size,
    this.baseColor,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonBoneRenderWidget(
      width: size,
      height: size,
      isCircle: true,
      baseColor: baseColor,
      highlightColor: highlightColor,
    );
  }
}

/// Full-radius capsule skeleton bone ideal for chips, pills, and buttons.
class SkeletonPill extends StatelessWidget {
  final double? width;
  final double height;
  final Color? baseColor;
  final Color? highlightColor;

  const SkeletonPill({
    super.key,
    this.width,
    this.height = 32.0,
    this.baseColor,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonBoneRenderWidget(
      width: width,
      height: height,
      borderRadius: BorderRadius.circular(height / 2.0),
      baseColor: baseColor,
      highlightColor: highlightColor,
    );
  }
}

/// Multi-line text skeleton with organic line-width rhythm.
class SkeletonText extends StatelessWidget {
  final int lines;
  final double lineHeight;
  final double spacing;
  final double? width;
  final double lastLineWidthFactor;
  final double? borderRadius;
  final CrossAxisAlignment alignment;

  const SkeletonText({
    super.key,
    this.lines = 1,
    this.lineHeight = 13.0,
    this.spacing = 8.0,
    this.width,
    this.lastLineWidthFactor = 0.64,
    this.borderRadius,
    this.alignment = CrossAxisAlignment.start,
  }) : assert(lines >= 1);

  static const List<double> _naturalFactors = [1.0, 0.92, 0.84, 0.96];

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? (lineHeight * 0.45);
    if (lines == 1) {
      return SkeletonBox(
        width: width,
        height: lineHeight,
        borderRadius: radius,
      );
    }

    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: alignment,
        children: List.generate(lines, (index) {
          final isLast = index == lines - 1;
          final factor = isLast
              ? lastLineWidthFactor.clamp(0.2, 1.0)
              : _naturalFactors[index % _naturalFactors.length];
          return Padding(
            padding: EdgeInsets.only(bottom: isLast ? 0 : spacing),
            child: FractionallySizedBox(
              widthFactor: factor,
              child: SkeletonBox(
                height: lineHeight,
                borderRadius: radius,
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Convenience alias mirroring [SkeletonTheme.of] inside custom compositions.
SkeletonThemeData skeletonThemeOf(BuildContext context) =>
    SkeletonTheme.of(context);
