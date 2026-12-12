import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../services/power_saving_provider.dart';
import '../design_system/theav_design_system.dart';

/// Shared [MetaData] tag recognized by `ScopedDoubleTapReactionDetector`
/// so interactive controls inside message bubbles (play, transcribe, speed,
/// stickers, etc.) fire on frame 0 without waiting 300ms for double-tap.
const String kNoDoubleTapReactionMeta = 'no_double_tap_reaction';

/// Central motion policy for chat bubble morphing, crossfades, and shimmer
/// placeholders. Respects both [PowerSavingProvider] and platform reduced-motion
/// accessibility settings so every animated transition degrades cleanly to an
/// instant, readable end state.
class TheavBubbleMotion {
  TheavBubbleMotion._();

  static const Duration _resizeBase = Duration(milliseconds: 240);
  static const Duration _crossfadeBase = Duration(milliseconds: 190);
  static const Curve resizeCurve = Curves.easeOutCubic;
  static const Curve crossfadeCurve = Curves.easeOutCubic;

  static bool isEnabled(BuildContext context) {
    if (!PowerSavingProvider.instance.allowAnimations) return false;
    return !MediaQuery.disableAnimationsOf(context);
  }

  static Duration resizeDuration(BuildContext context) =>
      isEnabled(context) ? _resizeBase : Duration.zero;

  static Duration crossfadeDuration(BuildContext context) =>
      isEnabled(context) ? _crossfadeBase : Duration.zero;
}

/// Smooth width + height container morph anchored to the bubble's own edge
/// (`Alignment.topRight` for outgoing, `Alignment.topLeft` for incoming/posts).
/// Does not animate on initial mount (safe during list scrolling).
class TheavBubbleAnimatedSize extends StatelessWidget {
  final AlignmentGeometry alignment;
  final Widget child;
  final Clip clipBehavior;

  const TheavBubbleAnimatedSize({
    super.key,
    required this.alignment,
    required this.child,
    this.clipBehavior = Clip.hardEdge,
  });

  @override
  Widget build(BuildContext context) {
    final duration = TheavBubbleMotion.resizeDuration(context);
    if (duration == Duration.zero) {
      return child;
    }
    return AnimatedSize(
      duration: duration,
      reverseDuration: duration,
      curve: TheavBubbleMotion.resizeCurve,
      alignment: alignment,
      clipBehavior: clipBehavior,
      child: child,
    );
  }
}

/// Telegram-style pending clock indicator replacing indeterminate micro-spinners
/// when a message is currently being sent (`sendStatus == 0`).
class TheavPendingClockIcon extends StatelessWidget {
  final Color color;
  final double size;

  const TheavPendingClockIcon({
    super.key,
    required this.color,
    this.size = 11.0,
  });

  @override
  Widget build(BuildContext context) {
    return iconoir.Clock(
      width: size,
      height: size,
      color: color,
    );
  }
}

/// Multi-line tinted text skeleton rendered inside message bubbles and channel
/// posts while a manual translation or voice/video-note transcription is loading.
class TheavBubbleTextSkeleton extends StatelessWidget {
  final Color tintColor;
  final int lineCount;
  final double minWidth;
  final double maxWidth;
  final double lineHeight;
  final double lineSpacing;
  final String? semanticLabel;

  const TheavBubbleTextSkeleton({
    super.key,
    required this.tintColor,
    this.lineCount = 2,
    this.minWidth = 116.0,
    this.maxWidth = 216.0,
    this.lineHeight = 11.5,
    this.lineSpacing = 6.5,
    this.semanticLabel,
  });

  static const List<double> _widthFactors = [1.0, 0.78, 0.56];

  @override
  Widget build(BuildContext context) {
    final bool animate = TheavBubbleMotion.isEnabled(context);
    final baseColor = tintColor.withValues(alpha: 0.16);
    final highlightColor = tintColor.withValues(alpha: 0.36);

    final int clampedLines = lineCount.clamp(1, _widthFactors.length);
    final double targetWidth = maxWidth < minWidth ? minWidth : maxWidth;
    final content = SizedBox(
      width: targetWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < clampedLines; i++) ...[
            if (i > 0) SizedBox(height: lineSpacing),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: _widthFactors[i],
              child: SkeletonBox(
                height: lineHeight,
                borderRadius: lineHeight / 2,
                baseColor: baseColor,
                highlightColor: highlightColor,
              ),
            ),
          ],
        ],
      ),
    );

    final themed = SkeletonTheme(
      data: SkeletonThemeData(
        baseColor: baseColor,
        highlightColor: highlightColor,
        effect: SkeletonEffect.shimmer,
        animate: animate,
      ),
      child: SkeletonScope(child: content),
    );

    if (semanticLabel == null || semanticLabel!.isEmpty) {
      return themed;
    }
    return Semantics(
      label: semanticLabel,
      liveRegion: true,
      child: themed,
    );
  }
}

/// Telegram-style diagonal shimmer wave sweeping over existing message text
/// while batch auto-translation is in flight for that specific message.
///
/// Enforces explicit stop conditions for inactive state, off-route TickerMode,
/// backgrounded app lifecycle, and reduced-motion / PowerSaving settings.
class TheavTextShimmerOverlay extends StatefulWidget {
  final bool active;
  final Widget child;
  final Color shimmerColor;

  const TheavTextShimmerOverlay({
    super.key,
    required this.active,
    required this.child,
    this.shimmerColor = Colors.white,
  });

  @override
  State<TheavTextShimmerOverlay> createState() =>
      _TheavTextShimmerOverlayState();
}

class _TheavTextShimmerOverlayState extends State<TheavTextShimmerOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _controller;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant TheavTextShimmerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncController();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed != resumed) {
      _appResumed = resumed;
      _syncController();
    }
  }

  bool _shouldAnimate(BuildContext context) {
    return widget.active &&
        _appResumed &&
        TickerMode.valuesOf(context).enabled &&
        TheavBubbleMotion.isEnabled(context);
  }

  void _syncController() {
    if (!mounted) return;
    if (_shouldAnimate(context)) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1250),
      );
      if (!_controller!.isAnimating) {
        _controller!.repeat();
      }
    } else {
      _controller?.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return widget.child;
    }
    if (!_shouldAnimate(context) || _controller == null) {
      return Opacity(
        opacity: 0.72,
        child: widget.child,
      );
    }

    return AnimatedBuilder(
      animation: _controller!,
      child: widget.child,
      builder: (context, child) {
        final double slide = -1.0 + _controller!.value * 3.0;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return LinearGradient(
              begin: Alignment(slide - 0.65, -0.25),
              end: Alignment(slide + 0.65, 0.25),
              colors: [
                Colors.transparent,
                widget.shimmerColor.withValues(alpha: 0.34),
                Colors.transparent,
              ],
              stops: const [0.15, 0.5, 0.85],
            ).createShader(bounds);
          },
          child: child,
        );
      },
    );
  }
}

/// Gentle opacity breathing animation for icons and pills during indeterminate
/// work (banner translating/searching/retrying, voice `→A` transcribing pill,
/// media play-button buffering), with explicit stop conditions.
class TheavShimmerPulse extends StatefulWidget {
  final bool active;
  final Widget child;
  final double minOpacity;

  const TheavShimmerPulse({
    super.key,
    required this.active,
    required this.child,
    this.minOpacity = 0.38,
  });

  @override
  State<TheavShimmerPulse> createState() => _TheavShimmerPulseState();
}

class _TheavShimmerPulseState extends State<TheavShimmerPulse>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _controller;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant TheavShimmerPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncController();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed != resumed) {
      _appResumed = resumed;
      _syncController();
    }
  }

  bool _shouldAnimate(BuildContext context) {
    return widget.active &&
        _appResumed &&
        TickerMode.valuesOf(context).enabled &&
        TheavBubbleMotion.isEnabled(context);
  }

  void _syncController() {
    if (!mounted) return;
    if (_shouldAnimate(context)) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 850),
      );
      if (!_controller!.isAnimating) {
        _controller!.repeat(reverse: true);
      }
    } else {
      _controller?.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return widget.child;
    }
    if (!_shouldAnimate(context) || _controller == null) {
      return Opacity(
        opacity: 0.65,
        child: widget.child,
      );
    }

    return AnimatedBuilder(
      animation: _controller!,
      child: widget.child,
      builder: (context, child) {
        final double t = Curves.easeInOut.transform(_controller!.value);
        final double opacity =
            widget.minOpacity + (1.0 - widget.minOpacity) * t;
        return Opacity(
          opacity: opacity,
          child: child,
        );
      },
    );
  }
}

/// Compact 2px shimmer activity bar placed along the bottom edge of chat
/// banners while translating, searching, or retrying queued messages.
class TheavBannerShimmerStrip extends StatelessWidget {
  final bool active;
  final Color color;

  const TheavBannerShimmerStrip({
    super.key,
    required this.active,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (!active) return const SizedBox.shrink();
    final bool animate = TheavBubbleMotion.isEnabled(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SkeletonTheme(
        data: SkeletonThemeData(
          baseColor: color.withValues(alpha: 0.14),
          highlightColor: color.withValues(alpha: 0.45),
          effect: SkeletonEffect.shimmer,
          animate: animate,
        ),
        child: const SkeletonBox(
          width: double.infinity,
          height: 2.5,
          borderRadius: 2.0,
        ),
      ),
    );
  }
}

/// Compact chat-theme preview skeleton replacing the centered spinner inside
/// [ThemeLinkPreviewCard] while fetching shared theme metadata.
class TheavThemePreviewSkeleton extends StatelessWidget {
  final Color accentColor;
  final double height;

  const TheavThemePreviewSkeleton({
    super.key,
    required this.accentColor,
    this.height = 150.0,
  });

  @override
  Widget build(BuildContext context) {
    final bool animate = TheavBubbleMotion.isEnabled(context);
    final base = accentColor.withValues(alpha: 0.12);
    final highlight = accentColor.withValues(alpha: 0.28);

    return SkeletonTheme(
      data: SkeletonThemeData(
        baseColor: base,
        highlightColor: highlight,
        effect: SkeletonEffect.shimmer,
        animate: animate,
      ),
      child: SkeletonScope(
        child: SizedBox(
          height: height,
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SkeletonCircle(size: 26),
                    SizedBox(width: 10),
                    SkeletonBox(width: 96, height: 11, borderRadius: 6),
                  ],
                ),
                Spacer(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SkeletonBox(width: 136, height: 28, borderRadius: 12),
                ),
                SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: SkeletonBox(width: 118, height: 28, borderRadius: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Smoothly morphs the voice/video-note transcription pill between `'→A'`
/// (collapsed or actively transcribing) and a collapse chevron (`v`) when the
/// transcript block is expanded.
///
/// Honors [TheavBubbleMotion] reduced-motion / power-saving settings and keeps
/// a consistent compact minimum footprint so surrounding metadata rows never
/// jump horizontally during the transition.
class TheavTranscribePillContent extends StatelessWidget {
  final bool isExpanded;
  final bool isTranscribing;
  final Color foregroundColor;
  final double fontSize;
  final double iconSize;

  const TheavTranscribePillContent({
    super.key,
    required this.isExpanded,
    required this.isTranscribing,
    required this.foregroundColor,
    this.fontSize = 10.5,
    this.iconSize = 13.5,
  });

  static const ValueKey<String> labelKey =
      ValueKey<String>('transcribe_label_arrow_a');
  static const ValueKey<String> collapseIconKey =
      ValueKey<String>('transcribe_icon_collapse');

  @override
  Widget build(BuildContext context) {
    final bool showChevron = isExpanded && !isTranscribing;
    final duration = TheavBubbleMotion.crossfadeDuration(context);

    final Widget activeChild = showChevron
        ? iconoir.NavArrowDown(
            key: collapseIconKey,
            width: iconSize,
            height: iconSize,
            color: foregroundColor,
          )
        : TheavShimmerPulse(
            key: labelKey,
            active: isTranscribing,
            child: Text(
              '→A',
              style: TextStyle(
                fontSize: fontSize,
                height: 1.1,
                fontWeight: FontWeight.w700,
                color: foregroundColor,
              ),
            ),
          );

    final Widget body = duration == Duration.zero
        ? activeChild
        : AnimatedSwitcher(
            duration: duration,
            reverseDuration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.center,
              children: <Widget>[
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            transitionBuilder: (child, animation) {
              final bool isChevronChild = child.key == collapseIconKey;
              final turns = Tween<double>(
                begin: isChevronChild ? -0.14 : 0.08,
                end: 0.0,
              ).animate(animation);
              final scale = Tween<double>(
                begin: 0.72,
                end: 1.0,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: scale,
                  child: RotationTransition(
                    turns: turns,
                    child: child,
                  ),
                ),
              );
            },
            child: activeChild,
          );

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 15),
      child: Center(
        widthFactor: 1.0,
        heightFactor: 1.0,
        child: body,
      ),
    );
  }
}
