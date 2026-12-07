import 'package:flutter/material.dart';

import '../../services/power_saving_provider.dart';
import 'theav_design_system.dart';

/// Mounts [SkeletonTheme] driven automatically by Theaver's active [TheavPalette],
/// brightness, glass/matte mode, and [PowerSavingProvider].
class TheavSkeletonThemeAdapter extends StatelessWidget {
  final Widget child;
  final SkeletonEffect effect;

  const TheavSkeletonThemeAdapter({
    super.key,
    required this.child,
    this.effect = SkeletonEffect.shimmer,
  });

  static SkeletonThemeData resolveData(
    BuildContext context, {
    SkeletonEffect effect = SkeletonEffect.shimmer,
  }) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final allowMotion = PowerSavingProvider.instance.allowAnimations;

    final base = isDark
        ? Color.alphaBlend(
            palette.primary.withValues(alpha: 0.045),
            palette.onSurface.withValues(alpha: 0.085),
          )
        : Color.alphaBlend(
            palette.primary.withValues(alpha: 0.03),
            palette.onSurface.withValues(alpha: 0.075),
          );
    final highlight = isDark
        ? Color.alphaBlend(
            palette.primary.withValues(alpha: 0.08),
            palette.onSurface.withValues(alpha: 0.17),
          )
        : Color.alphaBlend(
            palette.primary.withValues(alpha: 0.045),
            palette.onSurface.withValues(alpha: 0.15),
          );

    return SkeletonThemeData(
      baseColor: base,
      highlightColor: highlight,
      effect: effect,
      animate: allowMotion,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PowerSavingProvider.instance,
      builder: (context, _) {
        return SkeletonTheme(
          data: resolveData(context, effect: effect),
          child: child,
        );
      },
    );
  }
}

/// Theaver-native inset card group skeleton matching [TheavInsetGroup] + [TheavListRow].
class TheavSettingsGroupSkeleton extends StatelessWidget {
  final int itemCount;
  final bool showHeader;
  final double headerWidth;
  final SkeletonLeadingStyle leadingStyle;
  final double leadingSize;
  final bool showSubtitle;
  final bool showTrailingValue;
  final EdgeInsetsGeometry margin;

  const TheavSettingsGroupSkeleton({
    super.key,
    this.itemCount = 4,
    this.showHeader = true,
    this.headerWidth = 106.0,
    this.leadingStyle = SkeletonLeadingStyle.iconBox,
    this.leadingSize = 22.0,
    this.showSubtitle = false,
    this.showTrailingValue = true,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  static const List<double> _titleFactors = [0.56, 0.44, 0.64, 0.50, 0.66, 0.42];
  static const List<double> _subFactors = [0.36, 0.44, 0.30, 0.38, 0.34, 0.40];
  static const List<double> _trailingWidths = [42.0, 56.0, 36.0, 48.0, 52.0, 38.0];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 12, 32, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SkeletonBox(
                width: headerWidth,
                height: 12.0,
                borderRadius: 6.0,
              ),
            ),
          ),
        TheavInsetGroup(
          margin: margin,
          showBorder: false,
          showShadow: false,
          dividerIndent:
              leadingStyle == SkeletonLeadingStyle.none ? 16.0 : 54.0,
          children: [
            for (int i = 0; i < itemCount; i++)
              SkeletonListTile(
                leadingStyle: leadingStyle,
                leadingSize: leadingSize,
                titleWidthFactor: _titleFactors[i % _titleFactors.length],
                showSubtitle: showSubtitle,
                subtitleWidthFactor: _subFactors[i % _subFactors.length],
                showTrailingValue: showTrailingValue,
                trailingWidth: _trailingWidths[i % _trailingWidths.length],
              ),
          ],
        ),
      ],
    );
  }
}

/// Reusable user list skeleton (avatar + name + `@username`), supporting both
/// full-screen [TheavInsetGroup] lists and flat modal/search lists.
class TheavUserListSkeleton extends StatelessWidget {
  final int itemCount;
  final bool inInsetGroup;
  final bool showHeader;
  final bool showTrailingPill;
  final double topPadding;
  final double avatarSize;

  const TheavUserListSkeleton({
    super.key,
    this.itemCount = 5,
    this.inInsetGroup = true,
    this.showHeader = true,
    this.showTrailingPill = false,
    this.topPadding = 0.0,
    this.avatarSize = 38.0,
  });

  static const List<double> _nameFactors = [0.52, 0.64, 0.44, 0.58, 0.48, 0.60];
  static const List<double> _handleFactors = [0.34, 0.28, 0.38, 0.30, 0.36, 0.32];

  List<Widget> _buildRows() {
    return List.generate(
      itemCount,
      (i) => SkeletonListTile(
        leadingStyle: SkeletonLeadingStyle.circle,
        leadingSize: avatarSize,
        titleWidthFactor: _nameFactors[i % _nameFactors.length],
        showSubtitle: true,
        subtitleWidthFactor: _handleFactors[i % _handleFactors.length],
        showTrailingValue: showTrailingPill,
        trailingWidth: 74.0,
        padding: EdgeInsets.symmetric(
          horizontal: inInsetGroup ? 16 : 6,
          vertical: 10,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!inInsetGroup) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: _buildRows(),
      );
    }

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 24),
      children: [
        if (showHeader)
          const Padding(
            padding: EdgeInsets.fromLTRB(32, 10, 32, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SkeletonBox(width: 120, height: 12, borderRadius: 6),
            ),
          ),
        TheavInsetGroup(
          showBorder: false,
          showShadow: false,
          dividerIndent: 68,
          children: _buildRows(),
        ),
      ],
    );
  }
}

/// Ready-to-use chat list skeleton for MainScreen / folder views.
class TheavChatListSkeleton extends StatelessWidget {
  final int itemCount;
  final double topPadding;

  const TheavChatListSkeleton({
    super.key,
    this.itemCount = 9,
    this.topPadding = 0.0,
  });

  static const List<double> _titleFactors = [0.46, 0.58, 0.38, 0.54, 0.62, 0.44];
  static const List<double> _previewFactors = [0.76, 0.64, 0.82, 0.58, 0.70, 0.68];

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 24),
      itemCount: itemCount,
      itemBuilder: (context, i) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              const SkeletonCircle(size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: _titleFactors[i % _titleFactors.length],
                              child: const SkeletonBox(height: 14.5, borderRadius: 6.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const SkeletonBox(width: 34, height: 11, borderRadius: 5),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FractionallySizedBox(
                      widthFactor: _previewFactors[i % _previewFactors.length],
                      child: const SkeletonBox(height: 12.5, borderRadius: 6),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Skeleton mirroring the exact geometry of the unified Privacy & Security hub:
/// interactive protection card + Security group + Privacy rules group.
class TheavPrivacyHubSkeleton extends StatelessWidget {
  final double topPadding;

  const TheavPrivacyHubSkeleton({
    super.key,
    this.topPadding = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final headerCardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
            palette.surface,
          );

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            decoration: BoxDecoration(
              color: headerCardFill,
              borderRadius: BorderRadius.circular(22),
            ),
            padding: const EdgeInsets.all(16),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SkeletonCircle(size: 60),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 132, height: 15.5, borderRadius: 7),
                          SizedBox(height: 8),
                          SkeletonText(lines: 2, lineHeight: 11.5, spacing: 6),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: SkeletonPill(height: 30)),
                    SizedBox(width: 7),
                    Expanded(child: SkeletonPill(height: 30)),
                    SizedBox(width: 7),
                    Expanded(child: SkeletonPill(height: 30)),
                  ],
                ),
                SizedBox(height: 12),
                SkeletonBox(height: 40, borderRadius: 14),
              ],
            ),
          ),
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 6,
          headerWidth: 96,
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 5,
          headerWidth: 110,
        ),
      ],
    );
  }
}

/// Skeleton mirroring [DevicesScreen]: Current device card + Link/TTL group +
/// Other sessions list.
class TheavDevicesSkeleton extends StatelessWidget {
  final double topPadding;

  const TheavDevicesSkeleton({
    super.key,
    this.topPadding = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 32),
      children: const [
        TheavSettingsGroupSkeleton(
          itemCount: 1,
          headerWidth: 118,
          leadingStyle: SkeletonLeadingStyle.iconBox,
          leadingSize: 26,
          showSubtitle: true,
          showTrailingValue: false,
        ),
        TheavSettingsGroupSkeleton(
          itemCount: 2,
          headerWidth: 134,
          leadingStyle: SkeletonLeadingStyle.iconBox,
          leadingSize: 22,
          showSubtitle: false,
          showTrailingValue: true,
        ),
        TheavSettingsGroupSkeleton(
          itemCount: 4,
          headerWidth: 124,
          leadingStyle: SkeletonLeadingStyle.iconBox,
          leadingSize: 26,
          showSubtitle: true,
          showTrailingValue: false,
        ),
      ],
    );
  }
}

/// Skeleton mirroring [NotificationsScreen]: compact status header card +
/// Chats, Calls, and Quiet Hours groups.
class TheavNotificationsHubSkeleton extends StatelessWidget {
  final double topPadding;

  const TheavNotificationsHubSkeleton({
    super.key,
    this.topPadding = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final headerCardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
            palette.surface,
          );

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            decoration: BoxDecoration(
              color: headerCardFill,
              borderRadius: BorderRadius.circular(20),
            ),
            padding: const EdgeInsets.all(16),
            child: const Row(
              children: [
                SkeletonCircle(size: 44),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SkeletonBox(width: 148, height: 15, borderRadius: 7),
                      SizedBox(height: 8),
                      SkeletonBox(width: 108, height: 12, borderRadius: 6),
                    ],
                  ),
                ),
                SizedBox(width: 12),
                SkeletonPill(width: 46, height: 28),
              ],
            ),
          ),
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 4,
          headerWidth: 128,
          showSubtitle: true,
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 3,
          headerWidth: 84,
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 2,
          headerWidth: 102,
        ),
      ],
    );
  }
}

/// Skeleton mirroring [StorageScreen] (Data & Storage hub): compact status card
/// + Disk & Network, Auto-Download, and Media groups.
class TheavStorageHubSkeleton extends StatelessWidget {
  final double topPadding;

  const TheavStorageHubSkeleton({
    super.key,
    this.topPadding = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final headerCardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
            palette.surface,
          );

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            decoration: BoxDecoration(
              color: headerCardFill,
              borderRadius: BorderRadius.circular(20),
            ),
            padding: const EdgeInsets.all(16),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SkeletonCircle(size: 44),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 140, height: 15, borderRadius: 7),
                          SizedBox(height: 8),
                          SkeletonBox(width: 96, height: 12, borderRadius: 6),
                        ],
                      ),
                    ),
                    SkeletonPill(width: 78, height: 30),
                  ],
                ),
                SizedBox(height: 14),
                SkeletonBox(height: 8, borderRadius: 4),
              ],
            ),
          ),
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 3,
          headerWidth: 112,
          showSubtitle: true,
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 4,
          headerWidth: 132,
          showSubtitle: true,
        ),
        const TheavSettingsGroupSkeleton(
          itemCount: 4,
          headerWidth: 120,
        ),
      ],
    );
  }
}

/// Skeleton mirroring [StorageUsageScreen]: segmented switch, circular donut,
/// disk bar, category rows, and tabbed chat/media list.
class TheavStorageUsageSkeleton extends StatelessWidget {
  final double topPadding;

  const TheavStorageUsageSkeleton({
    super.key,
    this.topPadding = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPadding, bottom: 32),
      children: const [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: SkeletonPill(height: 38),
        ),
        Center(child: SkeletonCircle(size: 184)),
        SizedBox(height: 18),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: SkeletonBox(height: 8, borderRadius: 4),
        ),
        SizedBox(height: 18),
        TheavSettingsGroupSkeleton(
          itemCount: 5,
          headerWidth: 104,
          showSubtitle: true,
          showTrailingValue: true,
        ),
        TheavSettingsGroupSkeleton(
          itemCount: 3,
          headerWidth: 136,
          showTrailingValue: true,
        ),
      ],
    );
  }
}

/// Compact inline shimmer pill for static settings rows whose label & icon are
/// immediately known while only the trailing value or subtitle loads async.
class TheavInlineValueSkeleton extends StatelessWidget {
  final bool loading;
  final Widget child;
  final double width;
  final double height;
  final Duration? transitionDuration;

  const TheavInlineValueSkeleton({
    super.key,
    required this.loading,
    required this.child,
    this.width = 56.0,
    this.height = 14.0,
    this.transitionDuration,
  });

  @override
  Widget build(BuildContext context) {
    return TheavSkeleton(
      loading: loading,
      showDelay: Duration.zero,
      transitionDuration: transitionDuration,
      skeleton: SkeletonPill(width: width, height: height),
      child: child,
    );
  }
}

/// Localized card skeleton for top hub status headers (Privacy protection card,
/// Notification status header, Storage hub summary card).
class TheavHeaderBannerSkeleton extends StatelessWidget {
  final bool showBottomBar;
  final EdgeInsetsGeometry padding;

  const TheavHeaderBannerSkeleton({
    super.key,
    this.showBottomBar = true,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 10),
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final cardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
            palette.surface,
          );

    return Padding(
      padding: padding,
      child: Container(
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              children: [
                SkeletonCircle(size: 44),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 144, height: 15, borderRadius: 7),
                      SizedBox(height: 8),
                      SkeletonBox(width: 102, height: 12, borderRadius: 6),
                    ],
                  ),
                ),
                SizedBox(width: 10),
                SkeletonPill(width: 72, height: 30),
              ],
            ),
            if (showBottomBar) ...[
              const SizedBox(height: 14),
              const SkeletonBox(height: 8, borderRadius: 4),
            ],
          ],
        ),
      ),
    );
  }
}

/// Section skeleton matching the exact `196x196` hollow ring geometry of
/// [StorageDonutChart] without any border or layout height jump.
class TheavStorageDonutSectionSkeleton extends StatelessWidget {
  const TheavStorageDonutSectionSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final cutoutColor = Theme.of(context).scaffoldBackgroundColor;
    return Center(
      child: SizedBox(
        width: 196,
        height: 196,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const SkeletonCircle(size: 188),
            Container(
              width: 152,
              height: 152,
              decoration: BoxDecoration(
                color: cutoutColor,
                shape: BoxShape.circle,
              ),
            ),
            const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SkeletonPill(width: 78, height: 22),
                SizedBox(height: 7),
                SkeletonPill(width: 98, height: 11),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Section skeleton for [DeviceDiskBar].
class TheavStorageDiskBarSkeleton extends StatelessWidget {
  const TheavStorageDiskBarSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            SkeletonBox(width: 112, height: 12, borderRadius: 6),
            SkeletonBox(width: 84, height: 12, borderRadius: 6),
          ],
        ),
        SizedBox(height: 8),
        SkeletonBox(height: 8, borderRadius: 4),
      ],
    );
  }
}

/// Section skeleton matching the 3-column [CachedMediaThumbnailGrid].
class TheavStorageMediaGridSkeleton extends StatelessWidget {
  final int itemCount;

  const TheavStorageMediaGridSkeleton({
    super.key,
    this.itemCount = 9,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 16, 10),
          child: Row(
            children: [
              SkeletonBox(width: 118, height: 13, borderRadius: 6),
              Spacer(),
              SkeletonPill(width: 84, height: 24),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: itemCount,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
            ),
            itemBuilder: (_, __) => const SkeletonBox(borderRadius: 12),
          ),
        ),
      ],
    );
  }
}

/// Section skeleton matching [CachedFilesListSection] rows (square badge +
/// filename + metadata + trailing size).
class TheavStorageFilesListSkeleton extends StatelessWidget {
  final int itemCount;
  final bool showToolbar;

  const TheavStorageFilesListSkeleton({
    super.key,
    this.itemCount = 5,
    this.showToolbar = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showToolbar)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 16, 10),
            child: Row(
              children: [
                SkeletonBox(width: 118, height: 13, borderRadius: 6),
                Spacer(),
                SkeletonPill(width: 84, height: 24),
              ],
            ),
          ),
        TheavSettingsGroupSkeleton(
          itemCount: itemCount,
          showHeader: false,
          leadingStyle: SkeletonLeadingStyle.iconBox,
          leadingSize: 40,
          showSubtitle: true,
          showTrailingValue: true,
          margin: const EdgeInsets.symmetric(horizontal: 16),
        ),
      ],
    );
  }
}

/// Section skeleton matching the local/cloud Chats list rows in Storage Usage.
class TheavStorageChatsListSkeleton extends StatelessWidget {
  final int itemCount;
  final bool showHeader;

  const TheavStorageChatsListSkeleton({
    super.key,
    this.itemCount = 4,
    this.showHeader = false,
  });

  @override
  Widget build(BuildContext context) {
    return TheavSettingsGroupSkeleton(
      itemCount: itemCount,
      showHeader: showHeader,
      headerWidth: 76,
      leadingStyle: SkeletonLeadingStyle.circle,
      leadingSize: 38,
      showSubtitle: true,
      showTrailingValue: true,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
