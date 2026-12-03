import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:theav_blur/theav_blur.dart';

import '../../utils/blur_utils.dart';
import '../design_system/theav_design_system.dart';

/// Inherited scope propagating the active profile backdrop & accent colors to
/// all Material-mode profile controls (`<`, `•••`, action buttons, music pill,
/// info card, admin/bot cards, section switcher pill, and menus) so every
/// element shares a single cohesive tonal palette with the profile background.
///
/// When [backdropColor] is `null` (neutral profile without a colored cover or
/// adaptive photo), [ProfileMaterialStyle] falls back to the active app theme.
class ProfileMaterialBackdropScope extends InheritedWidget {
  final Color? backdropColor;
  final Color? accentColor;

  const ProfileMaterialBackdropScope({
    super.key,
    required this.backdropColor,
    this.accentColor,
    required super.child,
  });

  static ProfileMaterialBackdropScope? maybeOf(
    BuildContext context, {
    bool listen = true,
  }) {
    if (listen) {
      return context
          .dependOnInheritedWidgetOfExactType<ProfileMaterialBackdropScope>();
    }
    final element = context.getElementForInheritedWidgetOfExactType<
        ProfileMaterialBackdropScope>();
    return element?.widget as ProfileMaterialBackdropScope?;
  }

  @override
  bool updateShouldNotify(ProfileMaterialBackdropScope oldWidget) {
    return backdropColor != oldWidget.backdropColor ||
        accentColor != oldWidget.accentColor;
  }
}

/// Shared Material-mode surface, text, accent, and conditional blur tokens for
/// profile buttons, floating pills, info cards, and menus.
///
/// When inside a [ProfileMaterialBackdropScope] with a non-null `backdropColor`,
/// derives harmonious tonal surfaces in the exact hue of the profile background
/// with WCAG-AA+ white foreground contrast. Otherwise follows
/// [Theme.of(context).brightness] and [context.theav].
class ProfileMaterialStyle {
  final bool isDark;
  final TheavPalette palette;
  final bool allowBlur;
  final Color? backdropColor;
  final Color? accentColor;

  const ProfileMaterialStyle._({
    required this.isDark,
    required this.palette,
    required this.allowBlur,
    this.backdropColor,
    this.accentColor,
  });

  bool get hasTonalBackdrop => backdropColor != null;

  /// Resolves active Material-mode palette, tonal profile backdrop, and blur
  /// permission from [context].
  factory ProfileMaterialStyle.of(BuildContext context, {bool listen = true}) {
    final theme = Theme.of(context);
    final scope = ProfileMaterialBackdropScope.maybeOf(context, listen: listen);
    final Color? backdrop = scope?.backdropColor;
    final bool isDark =
        theme.brightness == Brightness.dark || backdrop != null;
    final TheavPalette palette = context.theav;
    final bool allowBlur = !TheavMatteScope.isActive(context, listen: listen) &&
        BlurUtils.shouldBlurMaterialHud(context, listen: listen);
    return ProfileMaterialStyle._(
      isDark: isDark,
      palette: palette,
      allowBlur: allowBlur,
      backdropColor: backdrop,
      accentColor: scope?.accentColor,
    );
  }

  static Color _deriveTonalSurface(
    Color backdrop, {
    required bool isButton,
  }) {
    final HSLColor hsl = HSLColor.fromColor(backdrop);
    // Slight saturation dampening keeps tonal cards refined instead of neon.
    final double sat = (hsl.saturation * 0.88).clamp(0.0, 0.72);
    final double liftDelta = isButton ? 0.085 : 0.055;
    final Color lifted = hsl
        .withSaturation(sat)
        .withLightness((hsl.lightness + liftDelta).clamp(0.14, 0.42))
        .toColor();

    // On deeper backdrops (dark & adaptive photo), elevate slightly lighter so
    // surfaces read like physical lifted cards. On already vivid/bright presets
    // (Blue, Green, Orange, Purple, Gold, etc.), step deeper in the exact same
    // hue to preserve clear separation and >= 5.5:1 contrast with white text.
    if (backdrop.computeLuminance() > 0.13 || lifted.computeLuminance() > 0.17) {
      final double dropDelta = isButton ? 0.10 : 0.14;
      final double maxL = isButton ? 0.34 : 0.30;
      final double maxLum = isButton ? 0.16 : 0.13;
      double targetL = (hsl.lightness - dropDelta).clamp(0.14, maxL);
      Color deepened = hsl
          .withSaturation((hsl.saturation * 0.92).clamp(0.0, 0.76))
          .withLightness(targetL)
          .toColor();
      while (deepened.computeLuminance() > maxLum && targetL > 0.14) {
        targetL = (targetL - 0.03).clamp(0.14, maxL);
        deepened = HSLColor.fromColor(deepened).withLightness(targetL).toColor();
      }
      return deepened;
    }

    return lifted;
  }

  static Color _deriveTonalAccent(Color backdrop, Color? presetAccent) {
    final Color seed = presetAccent ?? backdrop;
    final HSLColor hsl = HSLColor.fromColor(seed);
    final double targetSat = hsl.saturation < 0.08
        ? 0.08
        : hsl.saturation.clamp(0.28, 0.78);
    return hsl.withSaturation(targetSat).withLightness(0.82).toColor();
  }

  static Color _deriveOnTonalAccent(Color backdrop) {
    final HSLColor hsl = HSLColor.fromColor(backdrop);
    return hsl
        .withSaturation((hsl.saturation * 0.75).clamp(0.0, 0.65))
        .withLightness(0.14)
        .toColor();
  }

  Color get buttonFill {
    if (backdropColor != null) {
      final base = _deriveTonalSurface(backdropColor!, isButton: true);
      return base.withValues(alpha: allowBlur ? 0.78 : 0.94);
    }
    return BlurUtils.resolveMaterialHudColor(
      Color.alphaBlend(
        palette.primary.withValues(alpha: isDark ? 0.08 : 0.05),
        palette.surface,
      ),
      isDark: isDark,
      blurEnabled: allowBlur,
      darkAlpha: 0.88,
      lightAlpha: 0.92,
    );
  }

  Color get panelFill {
    if (backdropColor != null) {
      final base = _deriveTonalSurface(backdropColor!, isButton: false);
      return base.withValues(alpha: allowBlur ? 0.86 : 0.96);
    }
    return BlurUtils.resolveMaterialHudColor(
      Color.alphaBlend(
        palette.primary.withValues(alpha: isDark ? 0.06 : 0.04),
        palette.surface,
      ),
      isDark: isDark,
      blurEnabled: allowBlur,
      darkAlpha: 0.92,
      lightAlpha: 0.94,
    );
  }

  Color get borderColor => backdropColor != null
      ? Colors.white.withValues(alpha: 0.15)
      : palette.divider;

  Color get foreground =>
      backdropColor != null ? Colors.white : palette.onSurface;

  Color get subtext => backdropColor != null
      ? Colors.white.withValues(alpha: 0.70)
      : palette.subtext;

  Color get primary => backdropColor != null
      ? _deriveTonalAccent(backdropColor!, accentColor)
      : palette.primary;

  Color get onPrimary => backdropColor != null
      ? _deriveOnTonalAccent(backdropColor!)
      : palette.onPrimary;

  Color get destructive => backdropColor != null
      ? const Color(0xFFFF6B6B)
      : palette.error;

  ui.ImageFilter? blurFilter({double sigma = 14.0}) =>
      allowBlur ? BlurUtils.createMaterialHudBlur(sigma: sigma) : null;

  /// Wraps [child] with [FrostedBlurSurface] only when Material blur is enabled.
  Widget wrapBlur({required Widget child, double sigma = 14.0}) {
    if (!allowBlur || sigma <= 0.05) return child;
    return FrostedBlurSurface(
      sigma: sigma.clamp(1.0, 16.0),
      tintColor: Colors.transparent,
      matteFallbackColor: Colors.transparent,
      enabled: allowBlur,
      child: child,
    );
  }
}
