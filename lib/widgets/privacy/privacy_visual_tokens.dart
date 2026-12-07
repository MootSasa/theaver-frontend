import 'package:flutter/material.dart';

import '../../services/power_saving_provider.dart';
import '../design_system/theav_design_system.dart';

/// Semantic pastel tone used across Privacy & Security icon badges, emblems,
/// and live preview cards without borders or harsh outlines.
enum PrivacyTone {
  /// App lock / passcode / shield accent.
  lavender,

  /// Two-step verification / cloud password.
  peach,

  /// Verified email / healthy protection state.
  mint,

  /// Active devices / calls / communication.
  sky,

  /// Blocked users / destructive or warning states.
  rose,

  /// Auto-delete / forwarded messages / ephemerality.
  lilac,

  /// Profile visibility / presence / groups.
  sage,

  /// Harmonizes directly with the active [TheavPalette.primary].
  primary,
}

/// Resolves soft pastel foreground & fill tones for both light and dark modes.
class PrivacyPastelPalette {
  final Color foreground;
  final Color surface;
  final Color softFill;

  const PrivacyPastelPalette({
    required this.foreground,
    required this.surface,
    required this.softFill,
  });

  static PrivacyPastelPalette resolve(BuildContext context, PrivacyTone tone) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color base = switch (tone) {
      PrivacyTone.lavender =>
        isDark ? const Color(0xFFC2C4FF) : const Color(0xFF5A5FD0),
      PrivacyTone.peach =>
        isDark ? const Color(0xFFFFC89E) : const Color(0xFFD07532),
      PrivacyTone.mint =>
        isDark ? const Color(0xFF8CE6BC) : const Color(0xFF268F62),
      PrivacyTone.sky =>
        isDark ? const Color(0xFF96D2FF) : const Color(0xFF2F7CC2),
      PrivacyTone.rose =>
        isDark ? const Color(0xFFFFA3B1) : const Color(0xFFCC4B5E),
      PrivacyTone.lilac =>
        isDark ? const Color(0xFFDCB6FA) : const Color(0xFF8653B5),
      PrivacyTone.sage =>
        isDark ? const Color(0xFFAADEC0) : const Color(0xFF3E8A5E),
      PrivacyTone.primary => palette.primary,
    };

    return PrivacyPastelPalette(
      foreground: base,
      surface: base.withValues(alpha: isDark ? 0.20 : 0.13),
      softFill: base.withValues(alpha: isDark ? 0.12 : 0.08),
    );
  }

  /// Respects both system reduced-motion and Theaver's [PowerSavingProvider].
  static bool animationsEnabled(BuildContext context) {
    final disableMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return !disableMotion && PowerSavingProvider.instance.allowAnimations;
  }

  /// Standard animation duration that collapses cleanly to zero when motion is disabled.
  static Duration motionDuration(
    BuildContext context, {
    int milliseconds = 320,
  }) {
    return animationsEnabled(context)
        ? Duration(milliseconds: milliseconds)
        : Duration.zero;
  }
}

/// Classic Theaver settings icon matching the main Settings screen:
/// crisp 22x22 bare iconoir glyph in [TheavPalette.primary] (or
/// [TheavPalette.error] when [isDestructive] is true), without colored boxes.
class PrivacyIconBadge extends StatelessWidget {
  final Widget icon;
  final PrivacyTone tone;
  final bool isDestructive;
  final double size;
  final double iconSize;

  const PrivacyIconBadge({
    super.key,
    required this.icon,
    this.tone = PrivacyTone.primary,
    this.isDestructive = false,
    this.size = 24.0,
    this.iconSize = 22.0,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final color = isDestructive ? palette.error : palette.primary;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
          child: IconTheme(
            data: IconThemeData(color: color, size: iconSize),
            child: SizedBox(
              width: iconSize,
              height: iconSize,
              child: Center(child: icon),
            ),
          ),
        ),
      ),
    );
  }
}

/// Borderless tactile capsule button tailored for Privacy & Security flows
/// (supports soft pastel tones and destructive actions without heavy outlines).
class PrivacyActionButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final bool isDestructive;
  final bool tonal;
  final PrivacyTone? tone;

  const PrivacyActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.isDestructive = false,
    this.tonal = false,
    this.tone,
  });

  @override
  State<PrivacyActionButton> createState() => _PrivacyActionButtonState();
}

class _PrivacyActionButtonState extends State<PrivacyActionButton> {
  bool _pressed = false;

  bool get _interactive => !widget.isLoading && widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final resolvedTone = PrivacyPastelPalette.resolve(
      context,
      widget.tone ??
          (widget.isDestructive ? PrivacyTone.rose : PrivacyTone.primary),
    );

    final Color bg;
    final Color fg;
    if (widget.tonal) {
      bg = resolvedTone.surface;
      fg = resolvedTone.foreground;
    } else if (widget.isDestructive) {
      bg = palette.error;
      fg = Colors.white;
    } else {
      bg = palette.primary;
      fg = palette.onPrimary;
    }

    return GestureDetector(
      onTapDown: _interactive ? (_) => setState(() => _pressed = true) : null,
      onTapUp: _interactive
          ? (_) {
              setState(() => _pressed = false);
              widget.onPressed?.call();
            }
          : null,
      onTapCancel: () {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration:
            PrivacyPastelPalette.motionDuration(context, milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _interactive ? 1.0 : 0.55,
          duration:
              PrivacyPastelPalette.motionDuration(context, milliseconds: 140),
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(24),
            ),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: widget.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(fg),
                    ),
                  )
                : Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
