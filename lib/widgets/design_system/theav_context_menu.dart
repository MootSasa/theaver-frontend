import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:theav_blur/theav_blur.dart';

import '../../utils/blur_utils.dart';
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
/// [anchorPosition] (touch point on mobile or cursor on desktop right-click),
/// matching Theaver's [MessageContextMenu] and [TheavDialog] visual grammar:
/// - In Liquid Glass modes (`full` / `lite`): renders a real [LiquidGlassLens]
///   driven by its native `opacity` uniform (never wrapped in `FadeTransition`
///   or `Opacity`) so refraction and specular edges stay crisp through the
///   entire entrance/exit animation.
/// - In Material 3 / Matte modes: renders a single-pass [FrostedBlurSurface]
///   (or opaque M3 card when blur is disabled) with a hairline border and soft
///   floating elevation shadow.
Future<T?> showTheavContextMenu<T>({
  required BuildContext context,
  required Offset anchorPosition,
  required List<TheavContextMenuItem<T>> items,
  String? headerTitle,
  String? headerSubtitle,
  double minWidth = 224.0,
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

/// Opens a custom-content floating context popover anchored near [anchorPosition],
/// using the exact same Liquid Glass / Frosted Blur surface, scale-from-anchor
/// animation, and viewport clamping as [showTheavContextMenu].
Future<T?> showTheavContextPopover<T>({
  required BuildContext context,
  required Offset anchorPosition,
  required Widget Function(
    BuildContext popoverContext,
    void Function([T? result]) close,
  ) builder,
  String? headerTitle,
  String? headerSubtitle,
  double minWidth = 240.0,
  double maxWidth = 312.0,
  double maxHeight = 360.0,
  bool useRootNavigator = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final bool forceMatte = TheavMatteScope.isActive(context, listen: false);
  final CapturedThemes capturedThemes = InheritedTheme.capture(
    from: context,
    to: navigator.context,
  );
  return navigator.push<T>(
    _TheavContextMenuRoute<T>(
      anchorPosition: anchorPosition,
      items: const [],
      customBuilder: builder,
      headerTitle: headerTitle,
      headerSubtitle: headerSubtitle,
      minWidth: minWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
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
  final Widget Function(
    BuildContext popoverContext,
    void Function([T? result]) close,
  )? customBuilder;
  final String? headerTitle;
  final String? headerSubtitle;
  final double minWidth;
  final double maxWidth;
  final double? maxHeight;
  final bool forceMatte;
  final CapturedThemes capturedThemes;
  final String _barrierLabel;

  _TheavContextMenuRoute({
    required this.anchorPosition,
    required this.items,
    this.customBuilder,
    this.headerTitle,
    this.headerSubtitle,
    required this.minWidth,
    required this.maxWidth,
    this.maxHeight,
    required this.forceMatte,
    required this.capturedThemes,
    required String barrierLabel,
  }) : _barrierLabel = barrierLabel;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => _barrierLabel;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 185);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 125);

  double _estimateMenuHeight() {
    if (customBuilder != null) {
      return maxHeight ?? 320.0;
    }
    final bool hasHeader =
        (headerTitle != null && headerTitle!.trim().isNotEmpty) ||
            (headerSubtitle != null && headerSubtitle!.trim().isNotEmpty);
    int dividers = 0;
    for (int i = 1; i < items.length; i++) {
      if (items[i].dividerBefore) dividers++;
    }
    return 12.0 +
        (hasHeader ? 48.0 : 0.0) +
        items.length * 44.0 +
        dividers * 7.0;
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final screenSize = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    const double safeMargin = 10.0;
    final double usableTop = math.max(safePadding.top, safeMargin);
    final double usableBottom = math.max(safePadding.bottom, safeMargin);
    final double spaceBelow =
        (screenSize.height - usableBottom) - anchorPosition.dy - 8.0;
    final double spaceAbove = anchorPosition.dy - usableTop - 8.0;
    final double estimatedH = _estimateMenuHeight();

    final bool opensLeft = anchorPosition.dx > screenSize.width * 0.54;
    final bool opensUp = spaceBelow < estimatedH && spaceAbove > spaceBelow;
    final Alignment scaleOrigin = Alignment(
      opensLeft ? 1.0 : -1.0,
      opensUp ? 1.0 : -1.0,
    );

    Widget buildScene(BuildContext sceneCtx) {
      final surfaceStyle = TheavSurfaceStyle.of(sceneCtx);
      final bool isGlass =
          surfaceStyle.isGlass && surfaceStyle.glassProvider != null;
      final bool disableAnim =
          MediaQuery.maybeDisableAnimationsOf(sceneCtx) ?? false;
      final double maxScrimAlpha = surfaceStyle.isDark ? 0.22 : 0.10;

      void dismiss() {
        final nav = Navigator.of(sceneCtx);
        if (nav.canPop()) nav.pop();
      }

      Widget buildCard(double op) => _TheavContextMenuCard<T>(
            items: items,
            customBuilder: customBuilder,
            headerTitle: headerTitle,
            headerSubtitle: headerSubtitle,
            minWidth: minWidth,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            opacity: op,
            onSelected: (value) {
              HapticUtils.selection();
              Navigator.of(sceneCtx).pop<T>(value);
            },
            onCloseCustom: ([T? result]) {
              final nav = Navigator.of(sceneCtx);
              if (nav.canPop()) nav.pop<T>(result);
            },
          );

      final Widget animatedMenu = disableAnim
          ? buildCard(1.0)
          : AnimatedBuilder(
              animation: animation,
              builder: (animCtx, _) {
                final bool isReversing =
                    animation.status == AnimationStatus.reverse;
                final double t = (isReversing
                        ? Curves.easeInCubic
                        : Curves.easeOutCubic)
                    .transform(animation.value.clamp(0.0, 1.0));
                final double scale = 0.88 + 0.12 * t;
                final Widget card = buildCard(isGlass ? t : 1.0);
                final Widget scaled = Transform.scale(
                  scale: scale,
                  alignment: scaleOrigin,
                  child: card,
                );
                if (isGlass) return scaled;
                return FadeTransition(
                  opacity: AlwaysStoppedAnimation<double>(t),
                  child: scaled,
                );
              },
            );

      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: dismiss,
              onSecondaryTap: dismiss,
              child: disableAnim
                  ? ColoredBox(
                      color: Colors.black.withValues(alpha: maxScrimAlpha),
                    )
                  : AnimatedBuilder(
                      animation: animation,
                      builder: (_, __) {
                        final double t = Curves.easeOutCubic
                            .transform(animation.value.clamp(0.0, 1.0));
                        return ColoredBox(
                          color: Colors.black
                              .withValues(alpha: maxScrimAlpha * t),
                        );
                      },
                    ),
            ),
          ),
          SafeArea(
            minimum: const EdgeInsets.all(safeMargin),
            child: CustomSingleChildLayout(
              delegate: _TheavContextMenuLayoutDelegate(
                anchorPosition: anchorPosition,
                safePadding: safePadding,
                safeMargin: safeMargin,
                opensLeft: opensLeft,
                opensUp: opensUp,
              ),
              child: animatedMenu,
            ),
          ),
        ],
      );
    }

    Widget content = Builder(builder: buildScene);
    if (forceMatte) {
      content = TheavMatteScope(enabled: true, child: content);
    }

    return capturedThemes.wrap(
      Material(
        type: MaterialType.transparency,
        child: content,
      ),
    );
  }
}

class _TheavContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  final Offset anchorPosition;
  final EdgeInsets safePadding;
  final double safeMargin;
  final bool opensLeft;
  final bool opensUp;

  const _TheavContextMenuLayoutDelegate({
    required this.anchorPosition,
    required this.safePadding,
    required this.safeMargin,
    required this.opensLeft,
    required this.opensUp,
  });

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(
      Size(
        math.max(0.0, constraints.maxWidth - 4.0),
        math.max(0.0, constraints.maxHeight - 4.0),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // Convert global anchor into SafeArea-local coordinates.
    final double localX =
        anchorPosition.dx - math.max(safePadding.left, safeMargin);
    final double localY =
        anchorPosition.dy - math.max(safePadding.top, safeMargin);

    double dx = opensLeft ? localX - childSize.width : localX;
    double dy = opensUp ? localY - childSize.height - 8.0 : localY + 8.0;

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
        oldDelegate.safeMargin != safeMargin ||
        oldDelegate.opensLeft != opensLeft ||
        oldDelegate.opensUp != opensUp;
  }
}

class _TheavContextMenuCard<T> extends StatelessWidget {
  final List<TheavContextMenuItem<T>> items;
  final Widget Function(
    BuildContext popoverContext,
    void Function([T? result]) close,
  )? customBuilder;
  final String? headerTitle;
  final String? headerSubtitle;
  final double minWidth;
  final double maxWidth;
  final double? maxHeight;
  final double opacity;
  final ValueChanged<T> onSelected;
  final void Function([T? result])? onCloseCustom;

  const _TheavContextMenuCard({
    required this.items,
    this.customBuilder,
    this.headerTitle,
    this.headerSubtitle,
    required this.minWidth,
    required this.maxWidth,
    this.maxHeight,
    required this.opacity,
    required this.onSelected,
    this.onCloseCustom,
  });

  static const double _kBorderRadius = 20.0;

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final double op = opacity.clamp(0.0, 1.0);
    final bool hasHeader =
        (headerTitle != null && headerTitle!.trim().isNotEmpty) ||
            (headerSubtitle != null && headerSubtitle!.trim().isNotEmpty);

    final Widget bodyColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasHeader) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (headerTitle != null && headerTitle!.trim().isNotEmpty)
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
                  const SizedBox(height: 1.5),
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
        if (customBuilder != null)
          Flexible(
            child: customBuilder!(
              context,
              onCloseCustom ?? ([_]) {},
            ),
          )
        else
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
    );

    final Widget innerContent = Material(
      type: MaterialType.transparency,
      child: customBuilder != null
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: bodyColumn,
            )
          : IntrinsicWidth(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: bodyColumn,
              ),
            ),
    );

    Widget surface;
    if (style.isGlass && style.glassProvider != null) {
      final bool disableAnim =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      final baseGlassStyle = style.glassProvider!.createStyle(
        context: context,
        cornerRadius: _kBorderRadius,
        refractionIndex: 1.09,
        refractionWidth: 18.0,
        borderWidth: 1.1,
        color: style.hudFill.withValues(alpha: style.isDark ? 0.80 : 0.86),
      );
      surface = LiquidGlassLens(
        opacity: op,
        style: style.glassProvider!.scaleStyleForLensOpacity(
          baseGlassStyle,
          op,
        ),
        touch: (!disableAnim && op > 0.95)
            ? const LiquidGlassTouch.flexing(
                LiquidGlassFlex(
                  stretch: 4,
                  squeeze: 0.78,
                  lean: 0.18,
                  grip: 0.45,
                ),
              )
            : null,
        child: op < 0.999
            ? Opacity(opacity: op, child: innerContent)
            : innerContent,
      );
    } else {
      final bool blurActive = style.allowMaterialBlur;
      final Color bg = blurActive
          ? BlurUtils.resolveMaterialHudColor(
              style.overlayFill,
              isDark: style.isDark,
              blurEnabled: true,
              darkAlpha: 0.86,
              lightAlpha: 0.90,
            )
          : style.overlayFill;
      surface = FrostedBlurSurface(
        sigma: 14.0,
        enabled: blurActive,
        tintColor: bg,
        matteFallbackColor: style.overlayFill,
        borderRadius: BorderRadius.circular(_kBorderRadius),
        border: Border.all(
          color: style.hudBorder,
          width: blurActive ? 0.6 : 0.5,
        ),
        boxShadow: style.floatingShadow,
        child: innerContent,
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minWidth,
        maxWidth: maxWidth,
        maxHeight: maxHeight ?? double.infinity,
      ),
      child: surface,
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
        item.isDestructive ? palette.error : palette.onSurface;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        splashColor: (item.isDestructive ? palette.error : palette.primary)
            .withValues(alpha: 0.10),
        highlightColor: (item.isDestructive ? palette.error : palette.onSurface)
            .withValues(alpha: 0.06),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.icon != null) ...[
                ColorFiltered(
                  colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
                  child: IconTheme(
                    data: IconThemeData(color: iconColor, size: 19),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: Center(child: item.icon),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Flexible(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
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
