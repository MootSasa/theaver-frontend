import 'package:flutter/material.dart';

/// Human-crafted editorial palette & motion tokens for the Campaigns SDUI engine.
///
/// Follows strict anti-slop rules:
/// - Flat matte editorial paper/ink surfaces (zero multi-hue neon gradients or glowing blobs)
/// - WCAG AA/AAA text contrast (>= 4.5:1)
/// - Tabular numerals for every figure & folio counter
/// - One calm motion curve (`Curves.easeOutCubic`), zero bounce or looping pulse
class CampaignEditorialPalette {
  final String name;
  final Color background;
  final Color surface;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color onAccent;
  final Color hairline;
  final bool isDark;

  const CampaignEditorialPalette({
    required this.name,
    required this.background,
    required this.surface,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.onAccent,
    required this.hairline,
    required this.isDark,
  });

  static const Curve kCurve = Curves.easeOutCubic;
  static const Duration kSlideFade = Duration(milliseconds: 220);
  static const Duration kCounterDuration = Duration(milliseconds: 440);
  static const Duration kPressDuration = Duration(milliseconds: 90);

  static const List<FontFeature> kTabularFigures = [FontFeature.tabularFigures()];

  static const CampaignEditorialPalette paper = CampaignEditorialPalette(
    name: 'paper',
    background: Color(0xFFF4F1EA),
    surface: Color(0xFFECE7DC),
    textPrimary: Color(0xFF16171A),
    textSecondary: Color(0xFF4D5057),
    textMuted: Color(0xFF6B6F78),
    accent: Color(0xFFC84B31),
    onAccent: Color(0xFFF9F7F3),
    hairline: Color(0x1F16171A),
    isDark: false,
  );

  static const CampaignEditorialPalette ink = CampaignEditorialPalette(
    name: 'ink',
    background: Color(0xFF141619),
    surface: Color(0xFF1E2025),
    textPrimary: Color(0xFFF2EFE9),
    textSecondary: Color(0xFFB5B9C2),
    textMuted: Color(0xFF8B909C),
    accent: Color(0xFFE09F3E),
    onAccent: Color(0xFF141619),
    hairline: Color(0x1FF2EFE9),
    isDark: true,
  );

  static const CampaignEditorialPalette sage = CampaignEditorialPalette(
    name: 'sage',
    background: Color(0xFF1B332C),
    surface: Color(0xFF234038),
    textPrimary: Color(0xFFF2EFE9),
    textSecondary: Color(0xFFBCCEC7),
    textMuted: Color(0xFF93ABA2),
    accent: Color(0xFFDFB88C),
    onAccent: Color(0xFF1B332C),
    hairline: Color(0x22F2EFE9),
    isDark: true,
  );

  static const CampaignEditorialPalette cobalt = CampaignEditorialPalette(
    name: 'cobalt',
    background: Color(0xFF1A2E4C),
    surface: Color(0xFF233B5E),
    textPrimary: Color(0xFFF4F2EC),
    textSecondary: Color(0xFFBAC9DF),
    textMuted: Color(0xFF91A6C4),
    accent: Color(0xFFE2A857),
    onAccent: Color(0xFF16243B),
    hairline: Color(0x22F4F2EC),
    isDark: true,
  );

  static const CampaignEditorialPalette terracotta = CampaignEditorialPalette(
    name: 'terracotta',
    background: Color(0xFF7D3327),
    surface: Color(0xFF8F3E30),
    textPrimary: Color(0xFFF6F2EA),
    textSecondary: Color(0xFFE6C8C1),
    textMuted: Color(0xFFD5A99F),
    accent: Color(0xFFF3D9B1),
    onAccent: Color(0xFF561F17),
    hairline: Color(0x24F6F2EA),
    isDark: true,
  );

  static const CampaignEditorialPalette slate = CampaignEditorialPalette(
    name: 'slate',
    background: Color(0xFF21242A),
    surface: Color(0xFF2A2E36),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFFBAC0CB),
    textMuted: Color(0xFF8F96A3),
    accent: Color(0xFF72A7E8),
    onAccent: Color(0xFF141921),
    hairline: Color(0x1FF3F4F6),
    isDark: true,
  );

  static CampaignEditorialPalette resolve(String? rawName) {
    switch ((rawName ?? '').trim().toLowerCase()) {
      case 'ink':
        return ink;
      case 'sage':
        return sage;
      case 'cobalt':
        return cobalt;
      case 'terracotta':
        return terracotta;
      case 'slate':
        return slate;
      case 'paper':
      default:
        return paper;
    }
  }

  static Color parseAccentHex(String? rawHex, Color fallback) {
    final clean = (rawHex ?? '').trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (clean.length == 8) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }

  TextStyle folioStyle(BuildContext context) {
    return (Theme.of(context).textTheme.labelSmall ?? const TextStyle()).copyWith(
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.4,
      color: textMuted,
      fontFeatures: kTabularFigures,
      decoration: TextDecoration.none,
    );
  }

  TextStyle kickerStyle(BuildContext context) {
    return (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      color: accent,
      height: 1.3,
      decoration: TextDecoration.none,
    );
  }

  TextStyle displayNumberStyle(BuildContext context, {double size = 64}) {
    return (Theme.of(context).textTheme.displayLarge ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w600,
      letterSpacing: -1.6,
      height: 1.0,
      color: textPrimary,
      fontFeatures: kTabularFigures,
      decoration: TextDecoration.none,
    );
  }

  TextStyle titleStyle(BuildContext context, {double size = 28}) {
    return (Theme.of(context).textTheme.headlineSmall ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.4,
      height: 1.2,
      color: textPrimary,
      decoration: TextDecoration.none,
    );
  }

  TextStyle bodyStyle(BuildContext context, {double size = 15.5, Color? color}) {
    return (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w400,
      height: 1.48,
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
