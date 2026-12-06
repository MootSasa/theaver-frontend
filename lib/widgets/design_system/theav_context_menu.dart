import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../utils/haptic_utils.dart';
import 'theav_design_system.dart';

/// Descriptor for a single action inside [showTheavContextMenu].
class TheavContextMenuItem<T> {
  final T value;
  final String label;
  final Widget? icon;
  final bool isDestructive;
  final bool dividerBefore;

  const TheavContextMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.isDestructive = false,
    this.dividerBefore = false,
  });
}

/// Opens a compact, viewport-clamped floating context menu anchored near
/// [anchorPosition] (touch point on mobile long-press or cursor on desktop
/// right-click), matching Theaver's active Material 3 or Liquid Glass surface
/// without a full-screen blur overlay.
Future<T?> showTheavContextMenu<T>({
  required BuildContext context,
  required Offset anchorPosition,
  required List<TheavContextMenuItem<T>> items,
  String? headerTitle,
  String? headerSubtitle,
  double minWidth = 216.0,
  double maxWidth = 268.0,
  bool useRootNavigator = true,
}) {
  if (items.isEmpty) return Future<T?>.value(null);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final bool forceMatte = TheavMatteScope.isActive(context, listen: false);
  final CapturedThemes capturedThemes = InheritedTheme.capture(
    from: context,
    to: navigator.context,
  );
  return navigator.push<T>(
    _TheavContextMenuRoute<T>(
      anchorPosition: anchorPosition,
      items: items,
      headerTitle: headerTitle,
      headerSubtitle: headerSubtitle,
      minWidth: minWidth,
      maxWidth: maxWidth,
      forceMatte: forceMatte,
      capturedThemes: capturedThemes,
      barrierLabel: Localizations.of<MaterialLocalizations>(
            context,
            MaterialLocalizations,
          )?.modalBarrierDismissLabel ??
          'Dismiss',
    ),
  );
}

class _TheavContextMenuRoute<T> extends PopupRoute<T> {
  final Offset anchorPosition;
  final List<TheavContextMenuItem<T>> items;
  final String? headerTitle;
  final String? headerSubtitle;
  final double minWidth;
  final double maxWidth;
  final bool forceMatte;
  final CapturedThemes capturedThemes;
  final String _barrierLabel;

  _TheavContextMenuRoute({
    required this.anchorPosition,
    required this.items,
    this.headerTitle,
    this.headerSubtitle,
    required this.minWidth,
    required this.maxWidth,
    required this.forceMatte,
    required this.capturedThemes,
    required String barrierLabel,
  }) : _barrierLabel = barrierLabel;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.08);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => _barrierLabel;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 170);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 120);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final screenSize = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    final bool opensLeft = anchorPosition.dx > screenSize.width * 0.56;
    final bool opensUp = anchorPosition.dy > screenSize.height * 0.62;
    final Alignment scaleOrigin = Alignment(
      opensLeft ? 1.0 : -1.0,
      opensUp ? 1.0 : -1.0,
    );

    final Widget menuCard = _TheavContextMenuCard<T>(
      items: items,
      headerTitle: headerTitle,
      headerSubtitle: headerSubtitle,
      minWidth: minWidth,
      maxWidth: maxWidth,
      onSelected: (value) {
        HapticUtils.selection();
        Navigator.of(context).pop<T>(value);
      },
    );

    final Widget animatedCard = AnimatedBuilder(
      animation: animation,
      child: menuCard,
      builder: (ctx, child) {
        final disableAnim = MediaQuery.maybeDisableAnimationsOf(ctx) ?? false;
        if (disableAnim) return child!;
        final double t = Curves.easeOutCubic.transform(
          animation.value.clamp(0.0, 1.0),
        );
        final double scale = 0.90 + 0.10 * t;
        return FadeTransition(
          opacity: AlwaysStoppedAnimation<double>(t),
          child: Transform.scale(
            scale: scale,
            alignment: scaleOrigin,
            child: child,
          ),
        );
      },
    );

    Widget positioned = SafeArea(
      minimum: const EdgeInsets.all(8),
      child: CustomSingleChildLayout(
        delegate: _TheavContextMenuLayoutDelegate(
          anchorPosition: anchorPosition,
          safePadding: safePadding,
          opensLeft: opensLeft,
          opensUp: opensUp,
        ),
        child: animatedCard,
      ),
    );

    if (forceMatte) {
      positioned = TheavMatteScope(enabled: true, child: positioned);
    }

    return capturedThemes.wrap(
      Material(
        type: MaterialType.transparency,
        child: positioned,
      ),
    );
  }
}

class _TheavContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  final Offset anchorPosition;
  final EdgeInsets safePadding;
  final bool opensLeft;
  final bool opensUp;

  const _TheavContextMenuLayoutDelegate({
    required this.anchorPosition,
    required this.safePadding,
    required this.opensLeft,
    required this.opensUp,
  });

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(
      Size(
        math.max(0.0, constraints.maxWidth - 8.0),
        math.max(0.0, constraints.maxHeight - 8.0),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // Convert global anchor into SafeArea-local coordinates.
    final double localX =
        anchorPosition.dx - math.max(safePadding.left, 8.0);
    final double localY =
        anchorPosition.dy - math.max(safePadding.top, 8.0);

    double dx = opensLeft ? localX - childSize.width : localX;
    double dy = opensUp ? localY - childSize.height - 6.0 : localY + 6.0;

    final double maxDx = math.max(0.0, size.width - childSize.width);
    final double maxDy = math.max(0.0, size.height - childSize.height);
    dx = dx.clamp(0.0, maxDx);
    dy = dy.clamp(0.0, maxDy);
    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(covariant _TheavContextMenuLayoutDelegate oldDelegate) {
    return oldDelegate.anchorPosition != anchorPosition ||
        oldDelegate.safePadding != safePadding ||
        oldDelegate.opensLeft != opensLeft ||
        oldDelegate.opensUp != opensUp;
  }
}

class _TheavContextMenuCard<T> extends StatelessWidget {
  final List<TheavContextMenuItem<T>> items;
  final String? headerTitle;
  final String? headerSubtitle;
  final double minWidth;
  final double maxWidth;
  final ValueChanged<T> onSelected;

  const _TheavContextMenuCard({
    required this.items,
    this.headerTitle,
    this.headerSubtitle,
    required this.minWidth,
    required this.maxWidth,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final hasHeader =
        (headerTitle != null && headerTitle!.trim().isNotEmpty) ||
            (headerSubtitle != null && headerSubtitle!.trim().isNotEmpty);

    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minWidth,
        maxWidth: maxWidth,
      ),
      child: TheavFloatingSurface(
        borderRadius: 16.0,
        enableFlex: false,
        colorOverride: style.isGlass
            ? palette.surface.withValues(alpha: style.isDark ? 0.84 : 0.90)
            : Color.alphaBlend(
                palette.primary.withValues(alpha: style.isDark ? 0.05 : 0.025),
                palette.surface,
              ),
        child: IntrinsicWidth(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasHeader) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (headerTitle != null &&
                            headerTitle!.trim().isNotEmpty)
                          Text(
                            headerTitle!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: palette.onSurface,
                            ),
                          ),
                        if (headerSubtitle != null &&
                            headerSubtitle!.trim().isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            headerSubtitle!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.subtext,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    color: palette.divider,
                  ),
                ],
                for (int i = 0; i < items.length; i++) ...[
                  if (items[i].dividerBefore && i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Divider(
                        height: 1,
                        thickness: 0.5,
                        color: palette.divider,
                      ),
                    ),
                  _TheavContextMenuRow<T>(
                    item: items[i],
                    onTap: () => onSelected(items[i].value),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TheavContextMenuRow<T> extends StatelessWidget {
  final TheavContextMenuItem<T> item;
  final VoidCallback onTap;

  const _TheavContextMenuRow({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final Color fg = item.isDestructive ? palette.error : palette.onSurface;
    final Color iconColor =
        item.isDestructive ? palette.error : palette.onSurface.withValues(alpha: 0.84);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        splashColor: (item.isDestructive ? palette.error : palette.primary)
            .withValues(alpha: 0.10),
        highlightColor: (item.isDestructive ? palette.error : palette.onSurface)
            .withValues(alpha: 0.06),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.icon != null) ...[
                IconTheme(
                  data: IconThemeData(color: iconColor, size: 18),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: Center(child: item.icon),
                  ),
                ),
                const SizedBox(width: 11),
              ],
              Flexible(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: fg,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
