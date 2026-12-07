import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:motor/motor.dart';

import '../../services/power_saving_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import 'theav_design_system.dart';

/// Measures each tab's natural label (+ optional extra width such as an icon)
/// and computes proportional slot widths summing to [innerWidth], giving equal
/// visual breathing room around every label so the selection pill hugs the
/// active option cleanly without overlapping adjacent labels.
List<double> computeAdaptiveTabSlotWidths(
  BuildContext context,
  List<String> labels,
  double innerWidth, {
  double fontSize = 13.5,
  FontWeight fontWeight = FontWeight.w700,
  double letterSpacing = 0.0,
  double? horizontalPadding,
  double minSlotWidth = 36.0,
  List<double>? extraItemWidths,
}) {
  final int n = labels.length;
  if (n == 0 || innerWidth <= 0) return const <double>[];
  if (n == 1) return <double>[innerWidth];

  final TextDirection textDirection = Directionality.of(context);
  final TextScaler textScaler = MediaQuery.textScalerOf(context);
  final String? fontFamily = Theme.of(context).textTheme.titleMedium?.fontFamily;
  final TextStyle measureStyle = TextStyle(
    fontFamily: fontFamily,
    fontSize: fontSize,
    fontWeight: fontWeight,
    letterSpacing: letterSpacing,
  );

  final double basePad = horizontalPadding ?? (n >= 4 ? 14.0 : 20.0);
  final natural = <double>[];
  double totalNatural = 0.0;
  for (int i = 0; i < n; i++) {
    final painter = TextPainter(
      text: TextSpan(text: labels[i], style: measureStyle),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final double extraW =
        (extraItemWidths != null && i < extraItemWidths.length)
            ? extraItemWidths[i]
            : 0.0;
    final double w = math.max(
      minSlotWidth,
      painter.width.ceilToDouble() + extraW + basePad,
    );
    natural.add(w);
    totalNatural += w;
  }

  if (totalNatural <= 0) {
    return List<double>.filled(n, innerWidth / n);
  }

  if (totalNatural <= innerWidth) {
    final double extraPerTab = (innerWidth - totalNatural) / n;
    return [for (final w in natural) w + extraPerTab];
  }

  final double scale = innerWidth / totalNatural;
  return [for (final w in natural) w * scale];
}

/// Interpolates the horizontal `left` and `width` of a sliding selection pill
/// across variable-width [slotWidths] inside [innerWidth] at fractional tab
/// position [frac].
({double left, double width}) interpolateAdaptiveTabPill(
  List<double> slotWidths,
  double innerWidth,
  double frac,
) {
  if (slotWidths.isEmpty) {
    return (left: 0.0, width: innerWidth);
  }
  if (slotWidths.length == 1) {
    return (left: 0.0, width: slotWidths.first);
  }
  final last = slotWidths.length - 1;
  final clamped = frac.clamp(0.0, last.toDouble());
  final i0 = clamped.floor().clamp(0, last);
  final i1 = (i0 + 1).clamp(0, last);
  final t = clamped - i0;
  final w = slotWidths[i0] + (slotWidths[i1] - slotWidths[i0]) * t;
  double left0 = 0.0;
  for (int k = 0; k < i0; k++) {
    left0 += slotWidths[k];
  }
  final double left1 = i1 == i0 ? left0 : left0 + slotWidths[i0];
  final c0 = left0 + slotWidths[i0] / 2;
  final c1 = left1 + slotWidths[i1] / 2;
  final center = c0 + (c1 - c0) * t;
  return (
    left: (center - w / 2).clamp(0.0, math.max(0.0, innerWidth - w)),
    width: w.clamp(12.0, innerWidth),
  );
}

/// Descriptor for one option inside [TheavSegmentedControl].
class TheavSegmentOption<T> {
  final T value;
  final String label;
  final Widget? icon;

  const TheavSegmentOption({
    required this.value,
    required this.label,
    this.icon,
  });
}

/// Sliding pill segmented control matching the main screen's
/// [LiquidGlassTabBar] (dual-pipeline living morphing pill with under-pill
/// magnification and dual-layer reveal, zero clipping) in Liquid Glass mode,
/// and crisp Material Matte mode when glass is disabled.
class TheavSegmentedControl<T> extends StatelessWidget {
  final List<TheavSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final double height;
  final EdgeInsetsGeometry margin;
  final bool expand;
  final bool useGlass;

  const TheavSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.height = 38.0,
    this.margin = EdgeInsets.zero,
    this.expand = false,
    this.useGlass = true,
  });

  int _selectedIndex() {
    final int idx = options.indexWhere((o) => o.value == selected);
    return idx < 0 ? 0 : idx;
  }

  double _measureCompactWidth(BuildContext context, double maxWidth) {
    final double usableMax = math.max(96.0, maxWidth - 12.0);
    if (expand || options.isEmpty) {
      return usableMax;
    }
    final bool denseSegments = options.length >= 4;
    final double fontSize = denseSegments ? 13.0 : 14.0;
    final double basePad = denseSegments ? 16.0 : 24.0;
    final TextDirection textDirection = Directionality.of(context);
    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    final String? fontFamily = Theme.of(context).textTheme.titleMedium?.fontFamily;
    final TextStyle measureStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
    );

    double totalNatural = 0.0;
    for (final opt in options) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: opt.label, style: measureStyle),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final double cellW = math.max(
        40.0,
        painter.width.ceilToDouble() + (opt.icon != null ? 21.0 : 0.0) + basePad,
      );
      totalNatural += cellW;
    }

    final double idealWidth = totalNatural + 6.0;
    final double minCompact = math.min(140.0, maxWidth);
    return idealWidth.clamp(minCompact, usableMax).toDouble();
  }

  List<double> _computeSlotWidths(
    BuildContext context,
    double innerWidth, {
    required double fontSize,
  }) {
    return computeAdaptiveTabSlotWidths(
      context,
      [for (final opt in options) opt.label],
      innerWidth,
      fontSize: fontSize,
      extraItemWidths: [
        for (final opt in options) opt.icon != null ? 21.0 : 0.0,
      ],
    );
  }

  static Color _resolveSelectedIconColor(
    TheavPalette palette, {
    required bool isDark,
    required Color fallbackColor,
  }) {
    final double bgLum = isDark ? 0.12 : 0.88;
    final double contrastDelta = (palette.primary.computeLuminance() - bgLum).abs();
    return contrastDelta > 0.14 ? palette.primary : fallbackColor;
  }

  Widget _buildSegmentRow(
    TheavPalette palette, {
    required bool isDark,
    required double pad,
    required double cellH,
    required List<double> slotWidths,
  }) {
    final int selectedIdx = _selectedIndex();
    final bool denseSegments = options.length >= 4;
    final double hPad = denseSegments ? 4.0 : 8.0;
    final double fontSize = denseSegments ? 12.5 : 13.5;

    return Padding(
      padding: EdgeInsets.all(pad),
      child: Row(
        children: [
          for (int i = 0; i < options.length; i++)
            SizedBox(
              width: i < slotWidths.length ? slotWidths[i] : null,
              height: cellH,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (options[i].value != selected) {
                    HapticUtils.selection();
                    onChanged(options[i].value);
                  }
                },
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPad),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (options[i].icon != null) ...[
                          Builder(
                            builder: (_) {
                              final Color iconColor = i == selectedIdx
                                  ? _resolveSelectedIconColor(
                                      palette,
                                      isDark: isDark,
                                      fallbackColor: palette.onSurface,
                                    )
                                  : palette.subtext;
                              return ColorFiltered(
                                colorFilter: ColorFilter.mode(
                                  iconColor,
                                  BlendMode.srcIn,
                                ),
                                child: IconTheme(
                                  data: IconThemeData(
                                    size: 16,
                                    color: iconColor,
                                  ),
                                  child: options[i].icon!,
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 160),
                            style: TextStyle(
                              color: i == selectedIdx
                                  ? palette.onSurface
                                  : palette.subtext,
                              fontSize: fontSize,
                              fontWeight: i == selectedIdx
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                            child: Text(
                              options[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final int n = options.length;
    final int activeIdx = _selectedIndex();

    if (useGlass && style.isGlass && style.glassProvider != null) {
      return SwipeBackBlocker(
        child: Padding(
          padding: margin,
          child: SizedBox(
          height: height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final double availW = constraints.maxWidth.isFinite &&
                      constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 280.0;
              final double barW = _measureCompactWidth(context, availW);
              const double itemPad = 3.0;
              final double innerW = math.max(12.0, barW - itemPad * 2);
              final bool denseSegments = n >= 4;
              final double labelFontSize = denseSegments ? 12.5 : 13.5;
              final double underGlassFontSize = denseSegments ? 13.0 : 14.0;
              final List<double> slotWidths = _computeSlotWidths(
                context,
                innerW,
                fontSize: underGlassFontSize,
              );
              final double cellH = math.max(12.0, height - itemPad * 2);
              final double activePillW = slotWidths.isNotEmpty
                  ? slotWidths[activeIdx.clamp(0, slotWidths.length - 1)]
                  : math.max(12.0, innerW / n);
              final double sideRoom = (availW - barW) * 0.5 + 20.0;
              final double maxLiftedW = activePillW + 2.0 * sideRoom;
              final double maxGrowH =
                  (maxLiftedW * (cellH / math.max(12.0, activePillW))) - height;
              final double effectiveGrowHeight = maxGrowH.clamp(2.5, 6.0);

              final barStyle = style.glassProvider!.createStyle(
                context: context,
                cornerRadius: height / 2,
                refractionIndex: 1.1,
                refractionWidth: 24.0,
                color: style.isDark
                    ? const Color(0x38202025)
                    : const Color(0x66FFFFFF),
              );

              final Color selectedLabelColor =
                  style.isDark ? Colors.white : const Color(0xFF1C1C1E);
              final Color unselectedLabelColor = style.isDark
                  ? Colors.white.withValues(alpha: 0.68)
                  : const Color(0xFF1C1C1E).withValues(alpha: 0.58);

              final tabBar = LiquidGlassTabBar(
                items: [
                  for (final opt in options)
                    LiquidGlassTabBarItem(
                      label: opt.label,
                      iconBuilder: (_, __) => const SizedBox.shrink(),
                      labelBuilder: (ctx, meta) => Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: denseSegments ? 4 : 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (opt.icon != null) ...[
                                Builder(
                                  builder: (_) {
                                    final Color iconColor = meta.selected
                                        ? _resolveSelectedIconColor(
                                            palette,
                                            isDark: style.isDark,
                                            fallbackColor: meta.color,
                                          )
                                        : meta.color;
                                    return ColorFiltered(
                                      colorFilter: ColorFilter.mode(
                                        iconColor,
                                        BlendMode.srcIn,
                                      ),
                                      child: IconTheme(
                                        data: IconThemeData(
                                          size: meta.underGlass ? 16.5 : 15.5,
                                          color: iconColor,
                                        ),
                                        child: opt.icon!,
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(width: 5),
                              ],
                              Flexible(
                                child: Text(
                                  opt.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: meta.textStyle,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
                selectedIndex: activeIdx,
                onChanged: (idx) {
                  if (idx >= 0 &&
                      idx < options.length &&
                      options[idx].value != selected) {
                    onChanged(options[idx].value);
                  }
                },
                width: barW,
                height: height,
                alignment: Alignment.center,
                margin: EdgeInsets.zero,
                itemPadding: itemPad,
                itemWidths: slotWidths,
                swell: null,
                style: barStyle,
                itemStyle: LiquidGlassTabItemStyle(
                  selectedColor: selectedLabelColor,
                  unselectedColor: unselectedLabelColor,
                  iconSize: 0,
                  underGlassIconSize: 0,
                  iconLabelGap: 0,
                  labelFontSize: labelFontSize,
                  underGlassLabelFontSize: underGlassFontSize,
                  selectedFontWeight: FontWeight.w700,
                  unselectedFontWeight: FontWeight.w600,
                ),
                pillStyle: LiquidGlassTabPillStyle(
                  mode: LiquidGlassPillMode.both,
                  show: true,
                  animated: true,
                  widthFactor: 1.0,
                  confineToBar: true,
                  growHeight: style.isLite ? 0.0 : effectiveGrowHeight,
                  rest: LiquidGlassStyle(
                    shape: const LiquidGlassShape.continuousRoundedRectangle(
                      cornerRadius: 28,
                      clipQuality: LiquidGlassClipQuality.roundedRectangle,
                    ),
                    color: style.isDark
                        ? const Color(0x38FFFFFF)
                        : const Color(0x2EAEAEB2),
                    liteGlass: style.isLite,
                  ),
                ),
              );

              const double hBleed = 32.0;
              const double vBleed = 20.0;
              return Stack(
                key: ValueKey<String>(
                  'seg_glass_${style.mode.name}_${style.isDark}_${palette.primary.toARGB32()}_$n',
                ),
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: -hBleed,
                    right: -hBleed,
                    top: -vBleed,
                    bottom: -vBleed,
                    child: tabBar.buildGlassPillBar(
                      body: const SizedBox.expand(),
                      bottomInset: 0,
                      pixelRatio: 1.0,
                      useSync: true,
                      batch: false,
                      realTimeCapture: false,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    }

    const double mattePad = 3.0;
    return SwipeBackBlocker(
      child: Padding(
        padding: margin,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final double availW = constraints.maxWidth.isFinite &&
                      constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 280.0;
              final double barW =
                  expand ? availW : _measureCompactWidth(context, availW);
              final double innerW = math.max(12.0, barW - mattePad * 2);
              final double cellH = math.max(12.0, height - mattePad * 2);
              final bool denseSegments = n >= 4;
              final List<double> slotWidths = _computeSlotWidths(
                context,
                innerW,
                fontSize: denseSegments ? 12.5 : 13.5,
              );

              return Center(
                child: SizedBox(
                  width: barW,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: style.trackFill,
                      borderRadius: BorderRadius.circular(height / 2),
                    ),
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(mattePad),
                          child: SingleMotionBuilder(
                            value: activeIdx.toDouble(),
                            motion: const Motion.snappySpring(snapToEnd: true),
                            builder: (context, animFrac, pill) {
                              final rect = interpolateAdaptiveTabPill(
                                slotWidths,
                                innerW,
                                animFrac,
                              );
                              return Stack(
                                children: [
                                  Positioned(
                                    left: rect.left,
                                    top: 0,
                                    bottom: 0,
                                    width: rect.width,
                                    child: pill!,
                                  ),
                                ],
                              );
                            },
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: BorderRadius.circular(cellH / 2),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: style.isDark ? 0.24 : 0.07,
                                    ),
                                    blurRadius: 6,
                                    offset: const Offset(0, 1.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        _buildSegmentRow(
                          palette,
                          isDark: style.isDark,
                          pad: mattePad,
                          cellH: cellH,
                          slotWidths: slotWidths,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Tactile Theaver pill toggle switch working consistently in both
/// Liquid Glass and Material Matte modes without depending on [LiquidGlassProvider].
class TheavSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final Color? inactiveColor;
  final Color? thumbColor;
  final String? semanticLabel;

  const TheavSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final bool enabled = onChanged != null;

    if (style.isGlass) {
      final Color resolvedActive = activeColor ?? palette.primary;
      final Color resolvedInactive =
          inactiveColor ?? (style.isDark ? Colors.white24 : Colors.black12);
      final Color resolvedThumb = thumbColor ?? palette.onPrimary;

      Widget glassToggle = LiquidGlassSwitch(
        value: value,
        onChanged: enabled
            ? (next) {
                HapticUtils.selection();
                onChanged!(next);
              }
            : (_) {},
        activeColor:
            enabled ? resolvedActive : resolvedActive.withValues(alpha: 0.38),
        inactiveColor: enabled
            ? resolvedInactive
            : (style.isDark ? Colors.white : Colors.black)
                .withValues(alpha: style.isDark ? 0.10 : 0.06),
        thumbColor: enabled
            ? resolvedThumb
            : (thumbColor ?? Colors.white)
                .withValues(alpha: style.isDark ? 0.42 : 0.68),
      );
      if (!enabled) {
        glassToggle = IgnorePointer(
          ignoring: true,
          child: glassToggle,
        );
      }
      if (semanticLabel != null) {
        glassToggle = Semantics(
          label: semanticLabel,
          toggled: value,
          enabled: enabled,
          child: glassToggle,
        );
      }
      return SwipeBackBlocker(
        child: Center(
          widthFactor: 1.0,
          heightFactor: 1.0,
          child: glassToggle,
        ),
      );
    }

    final Color activeTrack = activeColor ?? palette.primary;
    final Color inactiveTrack = inactiveColor ??
        Color.alphaBlend(
          palette.onSurface.withValues(alpha: style.isDark ? 0.22 : 0.16),
          palette.surface,
        );
    final Color trackColor = value ? activeTrack : inactiveTrack;
    final Color resolvedThumbColor = thumbColor ??
        (value
            ? palette.onPrimary
            : (style.isDark ? palette.onSurface : Colors.white));

    Widget toggle = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: 48,
      height: 28,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: enabled ? trackColor : trackColor.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: value
              ? activeTrack.withValues(alpha: 0.25)
              : palette.divider,
          width: 0.5,
        ),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: enabled
                ? resolvedThumbColor
                : resolvedThumbColor.withValues(alpha: 0.72),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: style.isDark ? 0.30 : 0.16),
                blurRadius: 4,
                offset: const Offset(0, 1.5),
              ),
            ],
          ),
        ),
      ),
    );

    if (semanticLabel != null) {
      toggle = Semantics(
        label: semanticLabel,
        toggled: value,
        enabled: enabled,
        child: toggle,
      );
    }

    return SwipeBackBlocker(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticUtils.selection();
                onChanged!(!value);
              }
            : null,
        child: toggle,
      ),
    );
  }
}

/// Animated circular multi-select / radio-check badge supporting a smooth
/// Telegram-style spring pop + stroke-drawn checkmark or numbered (`1..N`)
/// selection badge for chats, settings, and media pickers.
class TheavCheckCircle extends StatefulWidget {
  final bool selected;
  final int? index;
  final double size;
  final Color? activeColor;
  final Color? inactiveBorderColor;
  final VoidCallback? onTap;

  const TheavCheckCircle({
    super.key,
    required this.selected,
    this.index,
    this.size = 22.0,
    this.activeColor,
    this.inactiveBorderColor,
    this.onTap,
  });

  @override
  State<TheavCheckCircle> createState() => _TheavCheckCircleState();
}

class _TheavCheckCircleState extends State<TheavCheckCircle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fillAnim;
  late final Animation<double> _checkAnim;
  late final Animation<double> _bounceAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 190),
      value: widget.selected ? 1.0 : 0.0,
    );
    _fillAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.58, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.22, 1.0, curve: Curves.easeInCubic),
    );
    _checkAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.28, 1.0, curve: Curves.easeOutCubic),
      reverseCurve: const Interval(0.0, 0.55, curve: Curves.easeInCubic),
    );
    _bounceAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.86)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 22,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.86, end: 1.12)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.12, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 36,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(covariant TheavCheckCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      final bool reduceMotion =
          (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
              !PowerSavingProvider.instance.allowAnimations;
      if (reduceMotion) {
        _controller.value = widget.selected ? 1.0 : 0.0;
      } else if (widget.selected) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final fillColor = widget.activeColor ?? palette.primary;
    final borderColor = widget.inactiveBorderColor ??
        palette.onSurface.withValues(alpha: 0.34);
    final checkColor = palette.onPrimary;
    final size = widget.size;

    final badge = AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final double fillT = _fillAnim.value.clamp(0.0, 1.0);
        final double checkT = _checkAnim.value.clamp(0.0, 1.0);
        final double scale = _controller.status == AnimationStatus.forward
            ? _bounceAnim.value
            : (1.0 - 0.06 * math.sin(_controller.value * math.pi));

        return Transform.scale(
          scale: scale,
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size.square(size),
                  painter: _TheavCheckCirclePainter(
                    fillProgress: fillT,
                    checkProgress: widget.index == null ? checkT : 0.0,
                    fillColor: fillColor,
                    borderColor: borderColor,
                    checkColor: checkColor,
                  ),
                ),
                if (widget.index != null && checkT > 0.01)
                  Opacity(
                    opacity: checkT,
                    child: Transform.scale(
                      scale: 0.55 + 0.45 * checkT,
                      child: Text(
                        '${widget.index!}',
                        style: TextStyle(
                          color: checkColor,
                          fontSize: size * 0.54,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (widget.onTap == null) return badge;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticUtils.selection();
        widget.onTap!();
      },
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: badge,
      ),
    );
  }
}

class _TheavCheckCirclePainter extends CustomPainter {
  final double fillProgress;
  final double checkProgress;
  final Color fillColor;
  final Color borderColor;
  final Color checkColor;

  const _TheavCheckCirclePainter({
    required this.fillProgress,
    required this.checkProgress,
    required this.fillColor,
    required this.borderColor,
    required this.checkColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final Offset center = Offset(w / 2, h / 2);
    final double strokeWidth = (w * 0.072).clamp(1.4, 2.0);
    final double outerRadius = (w / 2) - strokeWidth / 2;

    // Outer ring (smoothly blends from inactive border -> fillColor)
    final Color ringColor =
        Color.lerp(borderColor, fillColor, fillProgress) ?? fillColor;
    final Paint ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, outerRadius, ringPaint);

    // Expanding radial fill circle from center
    if (fillProgress > 0.001) {
      final Paint fillPaint = Paint()
        ..color = fillColor.withValues(
          alpha: (fillColor.a * fillProgress.clamp(0.0, 1.0)).clamp(0.0, 1.0),
        )
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, (w / 2) * fillProgress, fillPaint);
    }

    // Animated stroke-drawn checkmark (PathMetric extractPath)
    if (checkProgress > 0.001) {
      final Path fullPath = Path()
        ..moveTo(w * 0.275, h * 0.515)
        ..lineTo(w * 0.435, h * 0.675)
        ..lineTo(w * 0.735, h * 0.355);

      final Paint checkPaint = Paint()
        ..color = checkColor.withValues(
          alpha: (checkColor.a * (checkProgress * 2.2).clamp(0.0, 1.0))
              .clamp(0.0, 1.0),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.105).clamp(1.8, 2.8)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final metrics = fullPath.computeMetrics();
      for (final metric in metrics) {
        final double drawLen = metric.length * checkProgress;
        if (drawLen > 0) {
          canvas.drawPath(metric.extractPath(0.0, drawLen), checkPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TheavCheckCirclePainter oldDelegate) {
    return oldDelegate.fillProgress != fillProgress ||
        oldDelegate.checkProgress != checkProgress ||
        oldDelegate.fillColor != fillColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.checkColor != checkColor;
  }
}

/// Discrete stepped slider with header value readout and tactile ticks
/// (e.g. Theaver slowmode interval & storage limit selectors).
class TheavSteppedSlider extends StatelessWidget {
  final int selectedIndex;
  final List<String> labels;
  final List<String>? tickLabels;
  final ValueChanged<int>? onChanged;
  final String? title;
  final Color? activeColor;

  const TheavSteppedSlider({
    super.key,
    required this.selectedIndex,
    required this.labels,
    this.tickLabels,
    required this.onChanged,
    this.title,
    this.activeColor,
  });

  Widget _buildTickLabelsRow(
    BuildContext context, {
    required double totalWidth,
    required int safeIndex,
    required List<String> displayTicks,
    required Color accent,
    required Color subtext,
    required bool enabled,
  }) {
    final int count = displayTicks.length;
    if (count == 0) return const SizedBox.shrink();

    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final fontFamily = Theme.of(context).textTheme.bodySmall?.fontFamily;
    final measureStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
    );

    final widths = <double>[];
    double sumWidth = 0.0;
    for (final text in displayTicks) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: measureStyle),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      widths.add(tp.width.ceilToDouble());
      sumWidth += tp.width.ceilToDouble();
    }

    const double minGap = 6.0;
    final bool fitsAllNaturally =
        sumWidth + math.max(0, count - 1) * minGap <= totalWidth;

    Widget buildLabelChip(int i, {required double fontSize}) {
      final bool active = i == safeIndex;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                if (i != safeIndex) {
                  HapticUtils.selection();
                  onChanged!(i);
                }
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            displayTicks[i],
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textAlign: i == 0
                ? TextAlign.left
                : (i == count - 1 ? TextAlign.right : TextAlign.center),
            style: TextStyle(
              color: active ? accent : subtext,
              fontSize: fontSize,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      );
    }

    if (fitsAllNaturally) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: List.generate(
          count,
          (i) => buildLabelChip(i, fontSize: 11.5),
        ),
      );
    }

    // If slightly crowded (e.g. narrow screen or 1.3x OS font scale), shrink
    // labels gently inside bounded equal slots with FittedBox(scaleDown), or
    // fall back to sparse anchor indices (first, active, last) when extreme.
    final bool fitsScaled =
        sumWidth * 0.78 + math.max(0, count - 1) * 4.0 <= totalWidth;
    if (fitsScaled) {
      return Row(
        children: List.generate(count, (i) {
          return Expanded(
            child: Align(
              alignment: i == 0
                  ? Alignment.centerLeft
                  : (i == count - 1
                      ? Alignment.centerRight
                      : Alignment.center),
              child: Padding(
                padding: EdgeInsets.only(
                  left: i == 0 ? 0 : 2,
                  right: i == count - 1 ? 0 : 2,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: buildLabelChip(i, fontSize: 11.0),
                ),
              ),
            ),
          );
        }),
      );
    }

    // Extreme crowding (e.g., 7+ long localized strings): keep clean anchors
    // (first, middle/active, last) so labels NEVER clip or collide.
    final anchorIndices = <int>{0, count - 1};
    if (safeIndex > 0 && safeIndex < count - 1) {
      anchorIndices.add(safeIndex);
    } else if (count >= 3) {
      anchorIndices.add(count ~/ 2);
    }
    final sortedAnchors = anchorIndices.toList()..sort();

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (int k = 0; k < sortedAnchors.length; k++)
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(
                left: k == 0 ? 0 : 4,
                right: k == sortedAnchors.length - 1 ? 0 : 4,
              ),
              child: buildLabelChip(sortedAnchors[k], fontSize: 11.0),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final int safeIndex = selectedIndex.clamp(0, labels.length - 1);
    final Color accent = activeColor ?? palette.primary;
    final int maxIdx = labels.length - 1;
    final bool enabled = onChanged != null;
    final List<String> displayTicks =
        (tickLabels != null && tickLabels!.length == labels.length)
            ? tickLabels!
            : labels;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (title != null && title!.isNotEmpty) ...[
                Expanded(
                  flex: 3,
                  child: Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                flex: 2,
                child: Align(
                  alignment: title != null && title!.isNotEmpty
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      child: Text(
                        labels[safeIndex],
                        key: ValueKey<int>(safeIndex),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: enabled
                              ? accent
                              : accent.withValues(alpha: 0.45),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final double totalWidth = constraints.maxWidth.clamp(48.0, 2000.0);
              final Widget trackWidget;
              if (style.isGlass && maxIdx > 0) {
                Widget glassSlider = LiquidGlassSlider(
                  value: safeIndex.toDouble(),
                  minimumValue: 0.0,
                  maximumValue: maxIdx.toDouble(),
                  width: totalWidth,
                  activeColor:
                      enabled ? accent : accent.withValues(alpha: 0.38),
                  inactiveColor: enabled
                      ? (style.isDark ? Colors.white24 : Colors.black12)
                      : (style.isDark ? Colors.white : Colors.black)
                          .withValues(alpha: style.isDark ? 0.10 : 0.06),
                  thumbColor: enabled
                      ? Colors.white
                      : Colors.white
                          .withValues(alpha: style.isDark ? 0.45 : 0.70),
                  onChanged: enabled
                      ? (v) {
                          final int nextIdx = v.round().clamp(0, maxIdx);
                          if (nextIdx != safeIndex) {
                            HapticUtils.selection();
                            onChanged!(nextIdx);
                          }
                        }
                      : (_) {},
                );
                if (!enabled) {
                  glassSlider = IgnorePointer(
                    ignoring: true,
                    child: glassSlider,
                  );
                }
                trackWidget = SwipeBackBlocker(child: glassSlider);
              } else {
                final double usableWidth =
                    (totalWidth - 20.0).clamp(1.0, totalWidth);
                final double fraction = maxIdx > 0 ? safeIndex / maxIdx : 0.0;
                final double activeWidth = usableWidth * fraction;

                void pickFromDx(double dx) {
                  if (!enabled || maxIdx <= 0) return;
                  final double clamped =
                      ((dx - 10.0) / usableWidth).clamp(0.0, 1.0);
                  final int nextIdx =
                      (clamped * maxIdx).round().clamp(0, maxIdx);
                  if (nextIdx != safeIndex) {
                    HapticUtils.selection();
                    onChanged!(nextIdx);
                  }
                }

                trackWidget = SwipeBackBlocker(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown:
                        enabled ? (d) => pickFromDx(d.localPosition.dx) : null,
                    onHorizontalDragUpdate:
                        enabled ? (d) => pickFromDx(d.localPosition.dx) : null,
                    child: SizedBox(
                      height: 30,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          // Track
                          Positioned(
                            left: 10,
                            right: 10,
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color:
                                    palette.onSurface.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          // Active track
                          Positioned(
                            left: 10,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              curve: Curves.easeOutCubic,
                              width: activeWidth,
                              height: 4,
                              decoration: BoxDecoration(
                                color: enabled
                                    ? accent
                                    : accent.withValues(alpha: 0.42),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          // Tick dots
                          if (maxIdx > 0)
                            for (int i = 0; i <= maxIdx; i++)
                              Positioned(
                                left: 10 + usableWidth * (i / maxIdx) - 3,
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: i <= safeIndex
                                        ? (enabled
                                            ? accent
                                            : accent.withValues(alpha: 0.42))
                                        : palette.onSurface
                                            .withValues(alpha: 0.28),
                                  ),
                                ),
                              ),
                          // Thumb
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 140),
                            curve: Curves.easeOutCubic,
                            left: activeWidth,
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: palette.surface,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: enabled
                                      ? accent
                                      : accent.withValues(alpha: 0.42),
                                  width: 2.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color:
                                        Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 5,
                                    offset: const Offset(0, 1.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  trackWidget,
                  const SizedBox(height: 4),
                  _buildTickLabelsRow(
                    context,
                    totalWidth: totalWidth,
                    safeIndex: safeIndex,
                    displayTicks: displayTicks,
                    accent: accent,
                    subtext: palette.subtext,
                    enabled: enabled,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
