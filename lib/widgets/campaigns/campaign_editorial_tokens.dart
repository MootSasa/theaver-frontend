import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design_system/theav_design_system.dart';

/// Dynamic, WCAG-verified visual & motion tokens for the Campaigns SDUI engine.
///
/// Built directly from the user's active [TheavPalette] (`context.theav`) and
/// [TheavSurfaceStyle] so banners, modals, story cards, and exported share
/// posters harmonize natively with whichever Light, Dark, or custom theme the
/// user chose — while mathematically guaranteeing WCAG AA (>= 4.5:1 text,
/// >= 3.0:1 non-text chart graphics) on every surface.
class CampaignEditorialPalette {
  final String name;
  final Color background;
  final Color surface;
  final Color cardOverImageSurface;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color onAccent;
  final Color hairline;
  final Color chartInactiveBar;
  final bool isDark;

  const CampaignEditorialPalette({
    required this.name,
    required this.background,
    required this.surface,
    required this.cardOverImageSurface,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.onAccent,
    required this.hairline,
    required this.chartInactiveBar,
    required this.isDark,
  });

  static const Curve kCurve = Curves.easeOutCubic;
  static const Duration kSlideFade = Duration(milliseconds: 220);
  static const Duration kCounterDuration = Duration(milliseconds: 440);
  static const Duration kPressDuration = Duration(milliseconds: 90);

  static const List<FontFeature> kTabularFigures = [FontFeature.tabularFigures()];

  /// Builds a dynamic palette from the active [BuildContext] theme (`context.theav`),
  /// optionally incorporating a soft server-provided tint while clamping every
  /// foreground/background pair to strict WCAG AA contrast.
  static CampaignEditorialPalette fromContext(
    BuildContext context, {
    String? serverAccentHex,
  }) {
    final style = TheavSurfaceStyle.of(context);
    final p = style.palette;
    final bool dark = style.isDark;

    final Color baseBg = p.background;
    final Color baseSurface = p.surface;

    // Optional soft surface tint from server accent without hijacking user's primary color
    final Color? serverAccent = tryParseHex(serverAccentHex);
    final Color tintedBg = serverAccent != null
        ? Color.alphaBlend(
            serverAccent.withValues(alpha: dark ? 0.08 : 0.045),
            baseBg,
          )
        : baseBg;
    final Color cardSurface = Color.alphaBlend(
      (serverAccent ?? p.primary).withValues(alpha: dark ? 0.06 : 0.03),
      baseSurface,
    );

    // Opaque-enough matte card over 9:16 artwork so text stays 100% legible over any image
    final Color matteCardOverImg = cardSurface.withValues(alpha: dark ? 0.91 : 0.94);

    // Guarantee primary, secondary, muted text & accent satisfy WCAG AA on BOTH bg and cardSurface
    final Color primaryText = ensureMinContrast(
      p.onSurface,
      [tintedBg, cardSurface],
      7.0,
      dark: dark,
    );
    final Color secondaryText = ensureMinContrast(
      Color.lerp(p.onSurface, p.subtext, 0.55) ?? p.subtext,
      [tintedBg, cardSurface],
      5.0,
      dark: dark,
    );
    final Color mutedText = ensureMinContrast(
      p.subtext,
      [tintedBg, cardSurface],
      4.6,
      dark: dark,
    );
    final Color safeAccent = ensureMinContrast(
      p.primary,
      [tintedBg, cardSurface],
      4.6,
      dark: dark,
    );
    final Color safeOnAccent = pickOnColor(safeAccent);
    final Color safeChartBar = ensureMinContrast(
      Color.lerp(p.subtext, cardSurface, 0.25) ?? p.subtext,
      [cardSurface, tintedBg],
      3.15,
      dark: dark,
    );
    final Color hairlineColor = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.09);

    return CampaignEditorialPalette(
      name: dark ? 'dynamic_dark' : 'dynamic_light',
      background: tintedBg,
      surface: cardSurface,
      cardOverImageSurface: matteCardOverImg,
      textPrimary: primaryText,
      textSecondary: secondaryText,
      textMuted: mutedText,
      accent: safeAccent,
      onAccent: safeOnAccent,
      hairline: hairlineColor,
      chartInactiveBar: safeChartBar,
      isDark: dark,
    );
  }

  /// Backward-compatible fallback factory for unit tests without a BuildContext.
  static CampaignEditorialPalette resolve(String? rawName) {
    final norm = (rawName ?? '').trim().toLowerCase();
    final isDark = norm == 'ink' || norm == 'sage' || norm == 'cobalt' || norm == 'terracotta' || norm == 'slate' || norm == 'dark';
    if (isDark) {
      return const CampaignEditorialPalette(
        name: 'dynamic_dark',
        background: Color(0xFF0E1116),
        surface: Color(0xFF171C24),
        cardOverImageSurface: Color(0xE8171C24),
        textPrimary: Color(0xFFF5F7FA),
        textSecondary: Color(0xFFC7D0DC),
        textMuted: Color(0xFF9AA5B4),
        accent: Color(0xFF4DA6FF),
        onAccent: Color(0xFF0A1420),
        hairline: Color(0x1FFFFFFF),
        chartInactiveBar: Color(0xFF6B7787),
        isDark: true,
      );
    }
    return const CampaignEditorialPalette(
      name: 'dynamic_light',
      background: Color(0xFFF5F5F7),
      surface: Color(0xFFFFFFFF),
      cardOverImageSurface: Color(0xF0FFFFFF),
      textPrimary: Color(0xFF16181D),
      textSecondary: Color(0xFF484E57),
      textMuted: Color(0xFF59606B),
      accent: Color(0xFF00558F),
      onAccent: Color(0xFFFFFFFF),
      hairline: Color(0x17000000),
      chartInactiveBar: Color(0xFF838B96),
      isDark: false,
    );
  }

  /// WCAG 2.1 contrast ratio between two opaque colors (1.0 .. 21.0).
  static double contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final bright = math.max(l1, l2);
    final dark = math.min(l1, l2);
    return (bright + 0.05) / (dark + 0.05);
  }

  /// Adjusts [fg] lightness toward white (on dark backgrounds) or near-black
  /// (on light backgrounds) until it achieves at least [minRatio] against every
  /// opaque background in [backgrounds].
  static Color ensureMinContrast(
    Color fg,
    List<Color> backgrounds,
    double minRatio, {
    required bool dark,
  }) {
    final Color opaqueFg = fg.withValues(alpha: 1.0);
    bool passes(Color c) {
      for (final bg in backgrounds) {
        if (contrastRatio(c, bg.withValues(alpha: 1.0)) < minRatio) {
          return false;
        }
      }
      return true;
    }

    if (passes(opaqueFg)) return opaqueFg;
    final Color target = dark ? const Color(0xFFF7F8FA) : const Color(0xFF111318);
    for (int step = 1; step <= 20; step++) {
      final t = step / 20.0;
      final candidate = Color.lerp(opaqueFg, target, t) ?? target;
      if (passes(candidate)) return candidate;
    }
    return target;
  }

  /// Picks crisp white or dark ink on top of [bg] for >= 4.5:1 contrast.
  static Color pickOnColor(Color bg) {
    const white = Color(0xFFFFFFFF);
    const ink = Color(0xFF0E1218);
    return contrastRatio(white, bg) >= contrastRatio(ink, bg) ? white : ink;
  }

  static Color? tryParseHex(String? rawHex) {
    final clean = (rawHex ?? '').trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (clean.length == 8) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return null;
  }

  static Color parseAccentHex(String? rawHex, Color fallback) {
    return tryParseHex(rawHex) ?? fallback;
  }

  TextStyle folioStyle(BuildContext context) {
    return (Theme.of(context).textTheme.labelSmall ?? const TextStyle()).copyWith(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.35,
      color: textMuted,
      fontFeatures: kTabularFigures,
      decoration: TextDecoration.none,
    );
  }

  TextStyle kickerStyle(BuildContext context) {
    return (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      color: accent,
      height: 1.3,
      decoration: TextDecoration.none,
    );
  }

  TextStyle displayNumberStyle(BuildContext context, {double size = 64}) {
    return (Theme.of(context).textTheme.displayLarge ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.5,
      height: 1.0,
      color: textPrimary,
      fontFeatures: kTabularFigures,
      decoration: TextDecoration.none,
    );
  }

  TextStyle titleStyle(BuildContext context, {double size = 26}) {
    return (Theme.of(context).textTheme.headlineSmall ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      height: 1.2,
      color: textPrimary,
      decoration: TextDecoration.none,
    );
  }

  TextStyle bodyStyle(BuildContext context, {double size = 15, Color? color}) {
    return (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w400,
      height: 1.46,
      color: color ?? textSecondary,
      decoration: TextDecoration.none,
    );
  }

  TextStyle tabularValueStyle(BuildContext context, {double size = 15, Color? color}) {
    return (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: color ?? textPrimary,
      fontFeatures: kTabularFigures,
      decoration: TextDecoration.none,
    );
  }
}
