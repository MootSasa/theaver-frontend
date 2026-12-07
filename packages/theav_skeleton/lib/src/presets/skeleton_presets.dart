import 'package:flutter/material.dart';

import '../widgets/skeleton_primitives.dart';

/// Leading shape style for [SkeletonListTile].
enum SkeletonLeadingStyle {
  none,
  circle,
  iconBox,
}

/// Reusable list row skeleton matching settings tiles, user lists, and chat rows.
class SkeletonListTile extends StatelessWidget {
  final SkeletonLeadingStyle leadingStyle;
  final double leadingSize;
  final double titleWidthFactor;
  final bool showSubtitle;
  final double subtitleWidthFactor;
  final bool showTrailingValue;
  final double trailingWidth;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  const SkeletonListTile({
    super.key,
    this.leadingStyle = SkeletonLeadingStyle.iconBox,
    this.leadingSize = 24.0,
    this.titleWidthFactor = 0.56,
    this.showSubtitle = false,
    this.subtitleWidthFactor = 0.36,
    this.showTrailingValue = false,
    this.trailingWidth = 44.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
    this.minHeight = 48.0,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            if (leadingStyle != SkeletonLeadingStyle.none) ...[
              if (leadingStyle == SkeletonLeadingStyle.circle)
                SkeletonCircle(size: leadingSize)
              else
                SkeletonBox(
                  width: leadingSize,
                  height: leadingSize,
                  borderRadius: leadingSize * 0.28,
                ),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FractionallySizedBox(
                    widthFactor: titleWidthFactor.clamp(0.2, 1.0),
                    child: const SkeletonBox(height: 14.5, borderRadius: 6.5),
                  ),
                  if (showSubtitle) ...[
                    const SizedBox(height: 7),
                    FractionallySizedBox(
                      widthFactor: subtitleWidthFactor.clamp(0.15, 1.0),
                      child: const SkeletonBox(height: 11.5, borderRadius: 5.5),
                    ),
                  ],
                ],
              ),
            ),
            if (showTrailingValue) ...[
              const SizedBox(width: 12),
              SkeletonBox(
                width: trailingWidth,
                height: 13.0,
                borderRadius: 6.0,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Generic rounded inset card skeleton with optional section header bone and
/// rhythmically varied row title widths.
class SkeletonCardGroup extends StatelessWidget {
  final int itemCount;
  final bool showHeader;
  final double headerWidth;
  final SkeletonLeadingStyle leadingStyle;
  final double leadingSize;
  final bool showSubtitle;
  final bool showTrailingValue;
  final Color? cardColor;
  final Color? dividerColor;
  final double borderRadius;
  final double dividerIndent;
  final EdgeInsetsGeometry margin;

  const SkeletonCardGroup({
    super.key,
    this.itemCount = 4,
    this.showHeader = true,
    this.headerWidth = 104.0,
    this.leadingStyle = SkeletonLeadingStyle.iconBox,
    this.leadingSize = 24.0,
    this.showSubtitle = false,
    this.showTrailingValue = true,
    this.cardColor,
    this.dividerColor,
    this.borderRadius = 18.0,
    this.dividerIndent = 54.0,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  static const List<double> _titleFactors = [0.58, 0.46, 0.64, 0.52, 0.68, 0.44];
  static const List<double> _subFactors = [0.36, 0.44, 0.32, 0.40, 0.35, 0.42];
  static const List<double> _trailingWidths = [42.0, 56.0, 36.0, 52.0, 48.0, 40.0];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolvedCard = cardColor ?? theme.colorScheme.surface;
    final resolvedDivider =
        dividerColor ?? theme.dividerColor.withValues(alpha: 0.35);

    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SkeletonBox(
                  width: headerWidth,
                  height: 12.0,
                  borderRadius: 6.0,
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: resolvedCard,
              borderRadius: BorderRadius.circular(borderRadius),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < itemCount; i++) ...[
                    SkeletonListTile(
                      leadingStyle: leadingStyle,
                      leadingSize: leadingSize,
                      titleWidthFactor: _titleFactors[i % _titleFactors.length],
                      showSubtitle: showSubtitle,
                      subtitleWidthFactor: _subFactors[i % _subFactors.length],
                      showTrailingValue: showTrailingValue,
                      trailingWidth:
                          _trailingWidths[i % _trailingWidths.length],
                    ),
                    if (i < itemCount - 1)
                      Divider(
                        height: 0.5,
                        thickness: 0.5,
                        indent: leadingStyle == SkeletonLeadingStyle.none
                            ? 16.0
                            : dividerIndent,
                        endIndent: 16.0,
                        color: resolvedDivider,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered profile header skeleton (avatar + name + subtitle + action pills).
class SkeletonProfileHeader extends StatelessWidget {
  final double avatarSize;
  final int actionCount;

  const SkeletonProfileHeader({
    super.key,
    this.avatarSize = 84.0,
    this.actionCount = 3,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SkeletonCircle(size: avatarSize),
          const SizedBox(height: 14),
          const SkeletonBox(width: 152, height: 17, borderRadius: 7),
          const SizedBox(height: 8),
          const SkeletonBox(width: 104, height: 12.5, borderRadius: 6),
          if (actionCount > 0) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < actionCount; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  const Expanded(child: SkeletonPill(height: 36)),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Multi-column rounded tile grid skeleton for shared media, stickers, or GIFs.
class SkeletonMediaGrid extends StatelessWidget {
  final int itemCount;
  final int crossAxisCount;
  final double spacing;
  final double childAspectRatio;
  final double itemBorderRadius;
  final EdgeInsetsGeometry padding;

  const SkeletonMediaGrid({
    super.key,
    this.itemCount = 12,
    this.crossAxisCount = 3,
    this.spacing = 6.0,
    this.childAspectRatio = 1.0,
    this.itemBorderRadius = 12.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: itemCount,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
        childAspectRatio: childAspectRatio,
      ),
      itemBuilder: (_, __) => SkeletonBox(borderRadius: itemBorderRadius),
    );
  }
}
