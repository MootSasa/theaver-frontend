import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:motor/motor.dart';

import '../../utils/haptic_utils.dart';
import '../chat/chat_snow_shelf.dart';
import 'theav_design_system.dart';

typedef TheavMorphMenuBuilder<T> = Widget Function(
  BuildContext context,
  void Function([T? result]) close,
);

/// Opens a compact morphing popover expanding smoothly from the anchor widget's
/// global [Rect] using [LiquidGlassMorph] in glass modes or a spring-eased
/// [TheavFloatingSurface] in Material mode.
///
/// Designed to replace heavy bottom sheets for menus like language selection,
/// country dial pickers, and compact help popovers without hurting Liquid Glass
/// shader performance.
Future<T?> openTheavMorphPopover<T>({
  required BuildContext anchorContext,
  required double menuWidth,
  required double menuHeight,
  required TheavMorphMenuBuilder<T> menuBuilder,
  Widget Function(BuildContext context)? collapsedBuilder,
  VoidCallback? onSeeded,
  ValueChanged<T?>? onWillClose,
  Color? startSurfaceColor,
  Color? startBorderColor,
  double? startCornerRadius,
  double cornerRadius = 22.0,
  double screenMargin = 12.0,
}) {
  final renderObj = anchorContext.findRenderObject();
  final overlayState = Overlay.of(anchorContext, rootOverlay: false);
  final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
  final snowController = ChatSnowShelfScope.maybeOf(anchorContext);

  Rect anchorRect;
  if (renderObj is RenderBox &&
      renderObj.hasSize &&
      overlayBox != null &&
      overlayBox.hasSize) {
    final topLeft =
        renderObj.localToGlobal(Offset.zero, ancestor: overlayBox);
    anchorRect = topLeft & renderObj.size;
  } else {
    final size = overlayBox?.size ?? MediaQuery.sizeOf(anchorContext);
    anchorRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: 44,
      height: 44,
    );
  }

  final completer = Completer<T?>();
  late OverlayEntry entry;

  entry = OverlayEntry(
    builder: (overlayCtx) {
      return _TheavMorphPopoverOverlay<T>(
        anchorRect: anchorRect,
        requestedWidth: menuWidth,
        requestedHeight: menuHeight,
        cornerRadius: cornerRadius,
        screenMargin: screenMargin,
        collapsedBuilder: collapsedBuilder,
        menuBuilder: menuBuilder,
        onSeeded: onSeeded,
        onWillClose: onWillClose,
        startSurfaceColor: startSurfaceColor,
        startBorderColor: startBorderColor,
        startCornerRadius: startCornerRadius,
        snowController: snowController,
        overlayBox: overlayBox,
        onDisposed: ([T? result]) {
          if (entry.mounted) {
            entry.remove();
          }
          if (!completer.isCompleted) {
            completer.complete(result);
          }
        },
      );
    },
  );

  overlayState.insert(entry);
  return completer.future;
}

/// Interactive wrapper that renders a Layer 2 floating pill/circle button and
/// morphs it directly into a compact floating popover menu when tapped.
class TheavMorphMenuButton<T> extends StatefulWidget {
  final Widget child;
  final double menuWidth;
  final double menuHeight;
  final TheavMorphMenuBuilder<T> menuBuilder;
  final Widget Function(BuildContext context)? collapsedBuilder;
  final ValueChanged<T?>? onResult;
  final double cornerRadius;
  final double height;
  final double? width;
  final EdgeInsetsGeometry padding;
  final bool renderSurface;
  final bool enabled;

  const TheavMorphMenuButton({
    super.key,
    required this.child,
    required this.menuWidth,
    required this.menuHeight,
    required this.menuBuilder,
    this.collapsedBuilder,
    this.onResult,
    this.cornerRadius = 22.0,
    this.height = 40.0,
    this.width,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.renderSurface = true,
    this.enabled = true,
  });

  @override
  State<TheavMorphMenuButton<T>> createState() => _TheavMorphMenuButtonState<T>();
}

class _TheavMorphMenuButtonState<T> extends State<TheavMorphMenuButton<T>> {
  final GlobalKey _anchorKey = GlobalKey();
  bool _opening = false;
  bool _isOpen = false;

  Widget _buildInner(BuildContext ctx) {
    return Padding(
      padding: widget.padding,
      child: Center(
        widthFactor: widget.width == null ? 1.0 : null,
        child: widget.child,
      ),
    );
  }

  Future<void> _handleTap() async {
    if (!widget.enabled || _opening) return;
    _opening = true;
    HapticUtils.tap();
    try {
      final anchorCtx = _anchorKey.currentContext ?? context;
      final res = await openTheavMorphPopover<T>(
        anchorContext: anchorCtx,
        menuWidth: widget.menuWidth,
        menuHeight: widget.menuHeight,
        cornerRadius: widget.cornerRadius,
        collapsedBuilder: widget.collapsedBuilder ?? _buildInner,
        menuBuilder: widget.menuBuilder,
        onSeeded: () {
          if (mounted) {
            setState(() => _isOpen = true);
          }
        },
      );
      if (mounted) {
        widget.onResult?.call(res);
      }
    } finally {
      _opening = false;
      if (mounted) {
        setState(() => _isOpen = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final double effectiveRadius = widget.height / 2;
    final Widget inner = _buildInner(context);
    final Widget buttonVisual = widget.renderSurface
        ? SizedBox(
            width: widget.width,
            height: widget.height,
            child: TheavFloatingSurface(
              borderRadius: effectiveRadius,
              enableFlex: false,
              child: inner,
            ),
          )
        : SizedBox(
            width: widget.width,
            height: widget.height,
            child: inner,
          );

    return Visibility(
      key: _anchorKey,
      visible: !_isOpen,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _handleTap : null,
        child: buttonVisual,
      ),
    );
  }
}

class _TheavMorphPopoverOverlay<T> extends StatefulWidget {
  final Rect anchorRect;
  final double requestedWidth;
  final double requestedHeight;
  final double cornerRadius;
  final double screenMargin;
  final Widget Function(BuildContext context)? collapsedBuilder;
  final TheavMorphMenuBuilder<T> menuBuilder;
  final VoidCallback? onSeeded;
  final ValueChanged<T?>? onWillClose;
  final Color? startSurfaceColor;
  final Color? startBorderColor;
  final double? startCornerRadius;
  final ChatSnowShelfController? snowController;
  final RenderBox? overlayBox;
  final void Function([T? result]) onDisposed;

  const _TheavMorphPopoverOverlay({
    required this.anchorRect,
    required this.requestedWidth,
    required this.requestedHeight,
    required this.cornerRadius,
    required this.screenMargin,
    this.collapsedBuilder,
    required this.menuBuilder,
    this.onSeeded,
    this.onWillClose,
    this.startSurfaceColor,
    this.startBorderColor,
    this.startCornerRadius,
    this.snowController,
    this.overlayBox,
    required this.onDisposed,
  });

  @override
  State<_TheavMorphPopoverOverlay<T>> createState() =>
      _TheavMorphPopoverOverlayState<T>();
}

/// Critically-damped, zero-followDelay exit motion for morphing popovers.
/// Eliminates the 40ms initial anchor stall and 450ms spring tail of `.fluid`
/// so closing starts immediately on frame 0 and lands crisply in ~200ms.
final LiquidGlassMorphMotion _kPopoverCloseMotion =
    LiquidGlassMorphMotion.spring(
  duration: const Duration(milliseconds: 200),
  bounce: 0.0,
  stretch: 0.22,
  advanced: const LiquidGlassMorphAdvanced(
    leadBounce: 0,
    followDelay: 0,
    linger: 0,
    sourceFollows: true,
    contentOutEnd: 0.28,
    contentInStart: 0.14,
    contentInEnd: 0.60,
    contentBlur: 4.5,
  ),
);

/// Subtle tactile liquid-glass stretch on expanded morph popovers.
const LiquidGlassTouch _kPopoverExpandedTouch = LiquidGlassTouch.flexing(
  LiquidGlassFlex(stretch: 4, squeeze: 0.78, lean: 0.18, grip: 0.45),
);

/// Symmetric smooth motion for inline bubble language popovers (e.g. `RU ▾`
/// inside voice & round-video bubbles): identical 240ms easeOutCubic curve on
/// both opening (`0 -> 1`) and closing (`1 -> 0`) with zero overshoot or stretch.
const Motion _kInlineChipPopoverMotion = Motion.curved(
  Duration(milliseconds: 240),
  Curves.easeOutCubic,
);

class _TheavMorphPopoverOverlayState<T>
    extends State<_TheavMorphPopoverOverlay<T>> {
  bool _expanded = false;
  bool _closing = false;
  bool _disposedNotified = false;
  T? _pendingResult;
  Timer? _closeTimer;
  late final String _snowOccluderId =
      'theav_morph_popover_${identityHashCode(this)}';

  void _syncSnowOccluder({
    required RRect primary,
    RRect? secondary,
    required double clampedLeft,
    required double clampedTop,
  }) {
    final snow = widget.snowController;
    if (snow == null || !snow.activeListenable.value) return;
    final scopeBox = snow.scopeRenderBox;
    final overlayBox = widget.overlayBox;
    if (scopeBox == null ||
        !scopeBox.attached ||
        !scopeBox.hasSize ||
        overlayBox == null ||
        !overlayBox.attached) {
      return;
    }
    final Offset overlayOriginInScope =
        scopeBox.globalToLocal(overlayBox.localToGlobal(Offset.zero));
    final Offset shift = overlayOriginInScope + Offset(clampedLeft, clampedTop);
    snow.updateOccluder(
      _snowOccluderId,
      rrect: primary.shift(shift),
      secondaryRRect: secondary?.shift(shift),
      zIndex: 20,
      plowSnow: true,
      softBevel: true,
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.startSurfaceColor != null) {
      // Inline-chip single-entity morph renders the exact resting chip at t=0
      // immediately on Frame 0 (no LiquidGlassMorph seeding frame required),
      // so it begins expanding right on Frame 1 with zero delay or flash.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _closing) return;
        widget.onSeeded?.call();
        setState(() => _expanded = true);
      });
      return;
    }

    // Two-frame handshake matching GlassToastService for floating LiquidGlassMorph:
    // - Frame 0 mounts collapsed at anchorRect so LiquidGlassMorph's
    //   _RenderMorphMeasure measures & seeds `_seeded = true` at collapsed size.
    // - Frame 0 post-frame notifies `onSeeded` (seamless 1:1 handoff hiding the
    //   underlying trigger on Frame 1 with zero blank blink) and schedules Frame 1.
    // - Frame 1 paints the warmed collapsed glass pill; its post-frame callback
    //   then expands `_expanded = true` so Frame 2 begins the spring cleanly with
    //   zero swallowed frames.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing) return;
      widget.onSeeded?.call();
      final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (disableAnim) {
        setState(() => _expanded = true);
        return;
      }
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _closing || _expanded) return;
        setState(() => _expanded = true);
      });
      SchedulerBinding.instance.scheduleFrame();
    });
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    widget.snowController?.deactivateOccluder(_snowOccluderId);
    super.dispose();
  }

  void _finishDispose([T? result]) {
    if (_disposedNotified) return;
    _disposedNotified = true;
    _closeTimer?.cancel();
    widget.snowController?.deactivateOccluder(_snowOccluderId);
    widget.onDisposed(result);
  }

  void _close([T? result]) {
    if (_closing) return;
    _closing = true;
    _pendingResult = result;
    // Notify caller synchronously on the tap frame (0ms latency) so selections
    // take effect and collapsed pill content updates before the shrink plays.
    widget.onWillClose?.call(result);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnim || !_expanded) {
      _finishDispose(result);
      return;
    }
    setState(() => _expanded = false);
    _closeTimer?.cancel();
    final bool isInlineChipMorph = widget.startSurfaceColor != null;
    // Safety cap slightly above the close animation so onAnimationStatusChanged /
    // onEnd finishes naturally on the exact final frame without clipping the tail.
    _closeTimer = Timer(
      isInlineChipMorph
          ? const Duration(milliseconds: 280)
          : const Duration(milliseconds: 235),
      () {
        _finishDispose(_pendingResult);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final screenSize = mq.size;
    final safeTop = mq.padding.top + widget.screenMargin;
    final safeBottom =
        math.max(mq.padding.bottom, mq.viewInsets.bottom) + widget.screenMargin;
    final maxW = math.max(120.0, screenSize.width - widget.screenMargin * 2);
    final maxH = math.max(120.0, screenSize.height - safeTop - safeBottom);

    final double menuW = widget.requestedWidth.clamp(
      math.min(widget.anchorRect.width, maxW),
      maxW,
    );
    final double menuH = widget.requestedHeight.clamp(
      math.min(widget.anchorRect.height, maxH),
      maxH,
    );

    final double spaceBelow = screenSize.height - safeBottom - widget.anchorRect.top;
    final double spaceAbove = widget.anchorRect.bottom - safeTop;
    final bool openUpward = spaceBelow < menuH && spaceAbove > spaceBelow;

    final double centerRatio = screenSize.width > 0
        ? widget.anchorRect.center.dx / screenSize.width
        : 0.5;
    final double boxW = math.max(menuW, widget.anchorRect.width);
    final double boxH = math.max(menuH, widget.anchorRect.height);

    final double alignX;
    final double rawLeft;
    if (centerRatio > 0.64) {
      alignX = 1.0;
      rawLeft = widget.anchorRect.right - boxW;
    } else if (centerRatio < 0.36) {
      alignX = -1.0;
      rawLeft = widget.anchorRect.left;
    } else {
      alignX = 0.0;
      rawLeft = widget.anchorRect.center.dx - boxW / 2;
    }

    final double clampedLeft = rawLeft.clamp(
      widget.screenMargin,
      math.max(widget.screenMargin, screenSize.width - widget.screenMargin - boxW),
    );
    final double rawTop = openUpward
        ? (widget.anchorRect.bottom - boxH)
        : widget.anchorRect.top;
    final double clampedTop = rawTop.clamp(
      safeTop,
      math.max(safeTop, screenSize.height - safeBottom - boxH),
    );

    final Alignment morphAlignment = Alignment(alignX, openUpward ? 1.0 : -1.0);
    final surfaceStyle = TheavSurfaceStyle.of(context);
    final double collapsedRadius =
        math.min(widget.anchorRect.width, widget.anchorRect.height) / 2;

    final double collapsedW = math.min(widget.anchorRect.width, boxW);
    final double collapsedH = math.min(widget.anchorRect.height, boxH);
    final Widget collapsedChild = SizedBox(
      width: collapsedW,
      height: collapsedH,
      child: widget.collapsedBuilder != null
          ? widget.collapsedBuilder!(context)
          : const SizedBox.shrink(),
    );

    final Widget expandedContent = RepaintBoundary(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: menuW,
          height: menuH,
          child: OverflowBox(
            alignment: morphAlignment,
            minWidth: menuW,
            maxWidth: menuW,
            minHeight: menuH,
            maxHeight: menuH,
            child: Material(
              type: MaterialType.transparency,
              child: widget.menuBuilder(context, _close),
            ),
          ),
        ),
      ),
    );

    final bool disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bool isInlineChipMorph = widget.startSurfaceColor != null;
    final double effectiveStartRadius =
        widget.startCornerRadius ?? collapsedRadius;

    Widget morphBody;
    if (isInlineChipMorph) {
      // Unified single-entity morph for inline non-glass chips (e.g. RU ▾ inside
      // voice/video bubbles): starts at exact pixel-for-pixel chip geometry & tint
      // (t=0) and smoothly crystallizes into Theaver Liquid Glass / frosted surface
      // as it grows into the compact menu (t=1), with zero material pop or separate box.
      final double startW = widget.anchorRect.width.clamp(24.0, menuW);
      final double startH = widget.anchorRect.height.clamp(18.0, menuH);
      final Color startFill = widget.startSurfaceColor!;
      final Color? startBorder = widget.startBorderColor;
      final bool useGlass =
          surfaceStyle.isGlass && surfaceStyle.glassProvider != null;

      Widget buildInlineFrame(double rawT) {
        final double t = rawT.clamp(0.0, 1.0);
        final double curW = startW + (menuW - startW) * t;
        final double curH = startH + (menuH - startH) * t;
        final double curRadius =
            effectiveStartRadius + (widget.cornerRadius - effectiveStartRadius) * t;
        final Rect alignedRect = morphAlignment.inscribe(
          Size(curW, curH),
          Offset.zero & Size(boxW, boxH),
        );
        _syncSnowOccluder(
          primary: RRect.fromRectAndRadius(
            alignedRect,
            Radius.circular(curRadius),
          ),
          clampedLeft: clampedLeft,
          clampedTop: clampedTop,
        );

        final double collapsedOp = (1.0 - (t / 0.26)).clamp(0.0, 1.0);
        final double expandedOp = ((t - 0.14) / 0.44).clamp(0.0, 1.0);
        final double chipBgOp = (1.0 - (t / 0.42)).clamp(0.0, 1.0);
        final double glassOp = ((t - 0.04) / 0.62).clamp(0.0, 1.0);

        final Widget contentStack = ClipRRect(
          borderRadius: BorderRadius.circular(curRadius),
          child: Stack(
            alignment: morphAlignment,
            children: [
              if (collapsedOp > 0.01)
                IgnorePointer(
                  child: Opacity(
                    opacity: collapsedOp,
                    child: OverflowBox(
                      alignment: morphAlignment,
                      minWidth: startW,
                      maxWidth: startW,
                      minHeight: startH,
                      maxHeight: startH,
                      child: collapsedChild,
                    ),
                  ),
                ),
              IgnorePointer(
                ignoring: expandedOp < 0.25,
                child: Opacity(
                  opacity: expandedOp,
                  child: OverflowBox(
                    alignment: morphAlignment,
                    minWidth: menuW,
                    maxWidth: menuW,
                    minHeight: menuH,
                    maxHeight: menuH,
                    child: expandedContent,
                  ),
                ),
              ),
            ],
          ),
        );

        if (useGlass) {
          final baseGlassStyle = surfaceStyle.glassProvider!.createStyle(
            context: context,
            cornerRadius: curRadius,
            refractionIndex: 1.09,
            refractionWidth: 18.0,
            borderWidth: 1.0,
            color: surfaceStyle.hudFill.withValues(
              alpha: surfaceStyle.isDark ? 0.78 : 0.85,
            ),
          );
          return SizedBox(
            width: curW,
            height: curH,
            child: LiquidGlassBatch.exclude(
              child: LiquidGlassLens(
                opacity: glassOp,
                style: surfaceStyle.glassProvider!.scaleStyleForLensOpacity(
                  baseGlassStyle,
                  glassOp,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (chipBgOp > 0.01)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: startFill.withValues(
                            alpha: startFill.a * chipBgOp,
                          ),
                          borderRadius: BorderRadius.circular(curRadius),
                          border: startBorder != null
                              ? Border.all(
                                  color: startBorder.withValues(
                                    alpha: startBorder.a * chipBgOp,
                                  ),
                                  width: 0.6,
                                )
                              : null,
                        ),
                      ),
                    contentStack,
                  ],
                ),
              ),
            ),
          );
        }

        final Color endFill = surfaceStyle.overlayFill;
        final Color blendedFill = Color.lerp(startFill, endFill, t)!;
        final Color blendedBorder = Color.lerp(
          startBorder ?? Colors.transparent,
          surfaceStyle.hudBorder,
          t,
        )!;
        return SizedBox(
          width: curW,
          height: curH,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: blendedFill,
              borderRadius: BorderRadius.circular(curRadius),
              border: Border.all(color: blendedBorder, width: 0.6),
              boxShadow: t > 0.05
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: (surfaceStyle.isDark ? 0.28 : 0.10) * t,
                        ),
                        blurRadius: 16.0 * t,
                        offset: Offset(0, 4.0 * t),
                      ),
                    ]
                  : const [],
            ),
            child: contentStack,
          ),
        );
      }

      morphBody = SizedBox(
        width: boxW,
        height: boxH,
        child: Align(
          alignment: morphAlignment,
          child: disableAnim
              ? buildInlineFrame(_expanded ? 1.0 : 0.0)
              : SingleMotionBuilder(
                  key: const ValueKey<String>('inline_chip_morph_motion'),
                  value: _expanded ? 1.0 : 0.0,
                  motion: _kInlineChipPopoverMotion,
                  onAnimationStatusChanged: (status) {
                    if (_closing &&
                        !_expanded &&
                        status == AnimationStatus.completed) {
                      _finishDispose(_pendingResult);
                    }
                  },
                  builder: (ctx, rawT, _) => buildInlineFrame(rawT),
                ),
        ),
      );
    } else if (surfaceStyle.isGlass && surfaceStyle.glassProvider != null) {
      // Constant glass style matching FloatingGlassAppBar's three-dots morph:
      // never changes tint/radius mid-morph, preventing shader cache invalidation
      // and frame-2 stutters.
      final glassStyle = surfaceStyle.glassProvider!.createStyle(
        context: context,
        cornerRadius: widget.cornerRadius,
        refractionIndex: 1.1,
        refractionWidth: 24.0,
      );

      morphBody = SizedBox(
        width: boxW,
        height: boxH,
        child: LiquidGlassBatch.exclude(
          child: disableAnim
              ? Align(
                  alignment: morphAlignment,
                  child: LiquidGlassLens(
                    style: glassStyle,
                    child: _expanded ? expandedContent : collapsedChild,
                  ),
                )
              : LiquidGlassMorph(
                  width: _expanded ? menuW : collapsedW,
                  height: _expanded ? menuH : collapsedH,
                  alignment: morphAlignment,
                  motion: _closing
                      ? _kPopoverCloseMotion
                      : LiquidGlassMorphMotion.fluid,
                  smoothness: _closing ? 18 : 28,
                  style: glassStyle,
                  touch: (_expanded && !_closing) ? _kPopoverExpandedTouch : null,
                  onMorphFrame: (primary, secondary, _) {
                    _syncSnowOccluder(
                      primary: primary,
                      secondary: secondary,
                      clampedLeft: clampedLeft,
                      clampedTop: clampedTop,
                    );
                  },
                  onEnd: () {
                    if (_closing && !_expanded) {
                      _finishDispose(_pendingResult);
                    }
                  },
                  child: _expanded
                      ? KeyedSubtree(
                          key: const ValueKey<String>('morph_expanded'),
                          child: expandedContent,
                        )
                      : KeyedSubtree(
                          key: const ValueKey<String>('morph_collapsed'),
                          child: collapsedChild,
                        ),
                ),
        ),
      );
    } else {
      final startW = widget.anchorRect.width.clamp(28.0, menuW);
      final startH = widget.anchorRect.height.clamp(22.0, menuH);
      morphBody = SizedBox(
        width: boxW,
        height: boxH,
        child: Align(
          alignment: morphAlignment,
          child: disableAnim
              ? SizedBox(
                  width: _expanded ? menuW : startW,
                  height: _expanded ? menuH : startH,
                  child: TheavFloatingSurface(
                    borderRadius: _expanded ? widget.cornerRadius : collapsedRadius,
                    enableFlex: false,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        _expanded ? widget.cornerRadius : collapsedRadius,
                      ),
                      child: _expanded ? expandedContent : collapsedChild,
                    ),
                  ),
                )
              : SingleMotionBuilder(
                  value: _expanded ? 1.0 : 0.0,
                  motion: _closing
                      ? const Motion.interactiveSpring(snapToEnd: true)
                      : const Motion.snappySpring(snapToEnd: true),
                  onAnimationStatusChanged: (status) {
                    if (_closing &&
                        !_expanded &&
                        status == AnimationStatus.completed) {
                      _finishDispose(_pendingResult);
                    }
                  },
                  builder: (ctx, rawT, _) {
                    final t = rawT.clamp(0.0, 1.0);
                    final curW = startW + (menuW - startW) * t;
                    final curH = startH + (menuH - startH) * t;
                    final double curRadius = widget.cornerRadius +
                        ((math.min(startW, startH) / 2 - widget.cornerRadius) *
                            (1.0 - t));
                    final Rect alignedRect = morphAlignment.inscribe(
                      Size(curW, curH),
                      Offset.zero & Size(boxW, boxH),
                    );
                    _syncSnowOccluder(
                      primary: RRect.fromRectAndRadius(
                        alignedRect,
                        Radius.circular(curRadius),
                      ),
                      clampedLeft: clampedLeft,
                      clampedTop: clampedTop,
                    );
                    final double collapsedOp = (1.0 - (t / 0.28)).clamp(0.0, 1.0);
                    final double expandedOp = ((t - 0.14) / 0.45).clamp(0.0, 1.0);
                    return SizedBox(
                      width: curW,
                      height: curH,
                      child: TheavFloatingSurface(
                        borderRadius: curRadius,
                        enableFlex: false,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(curRadius),
                          child: Stack(
                            alignment: morphAlignment,
                            children: [
                              if (collapsedOp > 0.01)
                                IgnorePointer(
                                  child: Opacity(
                                    opacity: collapsedOp,
                                    child: OverflowBox(
                                      alignment: morphAlignment,
                                      minWidth: startW,
                                      maxWidth: startW,
                                      minHeight: startH,
                                      maxHeight: startH,
                                      child: collapsedChild,
                                    ),
                                  ),
                                ),
                              IgnorePointer(
                                ignoring: expandedOp < 0.25,
                                child: Opacity(
                                  opacity: expandedOp,
                                  child: OverflowBox(
                                    alignment: morphAlignment,
                                    minWidth: menuW,
                                    maxWidth: menuW,
                                    minHeight: menuH,
                                    maxHeight: menuH,
                                    child: expandedContent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      );
    }

    final stack = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: IgnorePointer(
        ignoring: _closing,
        child: Stack(
          children: [
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) => _close(),
              ),
            ),
            Positioned(
              left: clampedLeft,
              top: clampedTop,
              child: morphBody,
            ),
          ],
        ),
      ),
    );

    return BackdropGroup.of(context) == null
        ? BackdropGroup(child: stack)
        : stack;
  }
}

/// Presents a compact centered card inside [TheavMatteScope] for rare secondary
/// dialogs (e.g. OAuth 2FA or link confirmation) without full-screen glass blur.
Future<T?> showTheavCompactModalCard<T>({
  required BuildContext context,
  required String title,
  required Widget Function(BuildContext cardCtx) builder,
  double maxWidth = 356.0,
  bool barrierDismissible = true,
}) {
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: barrierDismissible,
      barrierColor: Colors.black54,
      barrierLabel: title,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 170),
      pageBuilder: (routeCtx, animation, secondaryAnimation) {
        return TheavMatteScope(
          child: Builder(
            builder: (matteCtx) {
              final palette = matteCtx.theav;
              final bottomInset = MediaQuery.viewInsetsOf(matteCtx).bottom;
              final maxH = MediaQuery.sizeOf(matteCtx).height * 0.78;
              return SafeArea(
                child: AnimatedPadding(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.fromLTRB(
                    20,
                    20,
                    20,
                    math.max(20.0, bottomInset + 16.0),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: maxWidth,
                        maxHeight: maxH,
                      ),
                      child: TheavSheetSurface(
                        cornerRadius: 24.0,
                        constraints: BoxConstraints(maxHeight: maxH),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.25,
                                        color: palette.onSurface,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      HapticUtils.tap();
                                      Navigator.of(matteCtx).maybePop();
                                    },
                                    child: Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: palette.onSurface
                                            .withValues(alpha: 0.08),
                                        shape: BoxShape.circle,
                                      ),
                                      alignment: Alignment.center,
                                      child: iconoir.Xmark(
                                        width: 17,
                                        height: 17,
                                        color: palette.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              color: palette.divider,
                            ),
                            Flexible(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  14,
                                  18,
                                  18,
                                ),
                                child: builder(matteCtx),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
      transitionsBuilder: (ctx, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
          reverseCurve: Curves.easeInCubic,
        );
        return ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        );
      },
    ),
  );
}
