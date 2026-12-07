import 'package:flutter/material.dart';

/// Стиль полоски цитирования/ответа в фирменном стиле
enum ReplyStripStyle {
  /// Одноцветная классическая линия
  solid,

  /// Двухцветный градиент/сплит
  dualColor,

  /// Трёхцветная диагональная полоса ("карамельная палочка")
  candyCane,

  /// Пунктирная/сегментированная линия
  segmented,
}

/// Модель пресета цвета имени и полоски ответа
class NameColorPreset {
  final String id;
  final String nameKey;
  final Color primaryColor;
  final Color? secondaryColor;
  final Color? tertiaryColor;

  const NameColorPreset({
    required this.id,
    required this.nameKey,
    required this.primaryColor,
    this.secondaryColor,
    this.tertiaryColor,
  });

  Color get effectiveSecondary => secondaryColor ?? primaryColor;
  Color get effectiveTertiary => tertiaryColor ?? secondaryColor ?? primaryColor;

  /// Возвращает мягкую Telegram-подобную полупрозрачную подложку для карточек
  /// ответов, цитат и превью ссылок, адаптированную под тёмную или светлую тему.
  Color getReplyCardBackgroundColor({required bool isDark}) {
    final hsl = HSLColor.fromColor(primaryColor.withValues(alpha: 1.0));
    if (isDark) {
      // On dark surfaces, lift overly dark accents so the tint stays visible
      // while remaining soft and harmonious over dark/OLED/tinted bubbles.
      final double l = hsl.lightness < 0.35
          ? 0.52
          : (hsl.lightness > 0.85 ? 0.78 : hsl.lightness);
      final double s = hsl.saturation < 0.08
          ? hsl.saturation
          : hsl.saturation.clamp(0.45, 0.90);
      return hsl.withLightness(l).withSaturation(s).toColor().withValues(
            alpha: 0.18,
          );
    } else {
      // On light surfaces, deepen pale accents slightly so the pastel tint
      // reads cleanly without washing out.
      final double l = hsl.lightness > 0.78
          ? 0.52
          : (hsl.lightness < 0.22 ? 0.35 : hsl.lightness);
      final double s = hsl.saturation < 0.08
          ? hsl.saturation
          : hsl.saturation.clamp(0.45, 0.90);
      return hsl.withLightness(l).withSaturation(s).toColor().withValues(
            alpha: 0.12,
          );
    }
  }

  /// Совместимый алиас для [getReplyCardBackgroundColor].
  Color getOpaqueCardBackgroundColor([bool? isDark]) =>
      getReplyCardBackgroundColor(isDark: isDark ?? false);

  /// Вычисляет реальный итоговый непрозрачный цвет подложки карточки ответа/цитаты,
  /// скомпозированный поверх [bubbleSurface], для точного расчёта WCAG-контраста.
  Color resolveEffectiveCardSurface({
    required bool isDark,
    Color? bubbleSurface,
  }) {
    final Color tint = getReplyCardBackgroundColor(isDark: isDark);
    final Color under = (bubbleSurface ??
            (isDark ? const Color(0xFF1F232A) : const Color(0xFFFFFFFF)))
        .withValues(alpha: 1.0);
    return Color.alphaBlend(tint, under);
  }

  static double contrastRatio(Color a, Color b) {
    final l1 = a.withValues(alpha: 1.0).computeLuminance();
    final l2 = b.withValues(alpha: 1.0).computeLuminance();
    final bright = l1 > l2 ? l1 : l2;
    final dark = l1 > l2 ? l2 : l1;
    return (bright + 0.05) / (dark + 0.05);
  }

  /// Подбирает контрастный читаемый цвет текста для подложки [bgColor] (WCAG >= 4.5).
  /// Если [configuredColor] задан и имеет достаточный контраст против [bgColor],
  /// используется он; иначе выбирается тёмный или светлый цвет в зависимости от яркости [bgColor].
  static Color resolveReadableTextColor(
    Color bgColor, {
    Color? configuredColor,
    bool isExplicitCustom = false,
  }) {
    final opaqueBg = bgColor.withValues(alpha: 1.0);
    final bool isLightBg = opaqueBg.computeLuminance() > 0.42;
    if (configuredColor != null) {
      final candidate = Color.alphaBlend(configuredColor, opaqueBg);
      final minContrast = isExplicitCustom ? 3.5 : 4.5;
      if (contrastRatio(opaqueBg, candidate) >= minContrast) {
        return configuredColor;
      }
    }
    return isLightBg ? const Color(0xFF1C2530) : const Color(0xFFF1F5F9);
  }

  /// Подбирает контрастный акцентный цвет (имя отправителя, заголовок цитаты,
  /// иконка, ссылка) на фоне [bgColor] в стиле Telegram (целевой контраст >= 4.2).
  static Color resolveReadableAccentColor(Color bgColor, Color accentColor) {
    final opaqueBg = bgColor.withValues(alpha: 1.0);
    final opaqueAccent = accentColor.withValues(alpha: 1.0);
    if (contrastRatio(opaqueBg, opaqueAccent) >= 4.2) {
      return opaqueAccent;
    }
    final bool isLightBg = opaqueBg.computeLuminance() > 0.42;
    final hsl = HSLColor.fromColor(opaqueAccent);
    final bool isAchromatic = hsl.saturation < 0.08;
    final double targetSat =
        isAchromatic ? hsl.saturation : hsl.saturation.clamp(0.55, 0.95);

    // Step lightness toward the high-contrast direction until contrast >= 4.2.
    double l = hsl.lightness;
    for (int step = 0; step < 18; step++) {
      l = isLightBg ? (l - 0.045).clamp(0.10, 0.95) : (l + 0.045).clamp(0.10, 0.95);
      final candidate = hsl.withLightness(l).withSaturation(targetSat).toColor();
      if (contrastRatio(opaqueBg, candidate) >= 4.2) {
        return candidate;
      }
      if ((isLightBg && l <= 0.10) || (!isLightBg && l >= 0.95)) {
        break;
      }
    }
    return isLightBg ? const Color(0xFF1C2530) : const Color(0xFFF1F5F9);
  }

  factory NameColorPreset.fromCustomColor(Color color) {
    final opaque = color.withValues(alpha: 1.0);
    final hsl = HSLColor.fromColor(opaque);
    final sec = hsl.withHue((hsl.hue + 35) % 360).toColor();
    final tert = hsl.withHue((hsl.hue + 70) % 360).toColor();
    return NameColorPreset(
      id: 'custom_name_${opaque.toARGB32()}',
      nameKey: 'name_color_custom',
      primaryColor: opaque,
      secondaryColor: sec,
      tertiaryColor: tert,
    );
  }

  factory NameColorPreset.fromCustomGradient(Color color1, Color color2) {
    final c1 = color1.withValues(alpha: 1.0);
    final c2 = color2.withValues(alpha: 1.0);
    final hsl = HSLColor.fromColor(c1);
    final c3 = hsl.withHue((hsl.hue + 60) % 360).toColor();
    return NameColorPreset(
      id: 'custom_name_dual_${c1.toARGB32()}_${c2.toARGB32()}',
      nameKey: 'name_color_custom',
      primaryColor: c1,
      secondaryColor: c2,
      tertiaryColor: c3,
    );
  }

  factory NameColorPreset.fromCustomTriple(Color color1, Color color2, Color color3) {
    final c1 = color1.withValues(alpha: 1.0);
    final c2 = color2.withValues(alpha: 1.0);
    final c3 = color3.withValues(alpha: 1.0);
    return NameColorPreset(
      id: 'custom_name_triple_${c1.toARGB32()}_${c2.toARGB32()}_${c3.toARGB32()}',
      nameKey: 'name_color_custom',
      primaryColor: c1,
      secondaryColor: c2,
      tertiaryColor: c3,
    );
  }
}

/// Набор классических пресетов цвета имени Theaver
class NameColorPresets {
  static const red = NameColorPreset(
    id: 'name_red',
    nameKey: 'name_color_red',
    primaryColor: Color(0xFFE53935),
    secondaryColor: Color(0xFFFF7043),
    tertiaryColor: Color(0xFFFFB74D),
  );

  static const orange = NameColorPreset(
    id: 'name_orange',
    nameKey: 'name_color_orange',
    primaryColor: Color(0xFFFB8C00),
    secondaryColor: Color(0xFFFFB300),
    tertiaryColor: Color(0xFF81C784),
  );

  static const violet = NameColorPreset(
    id: 'name_violet',
    nameKey: 'name_color_violet',
    primaryColor: Color(0xFF8E24AA),
    secondaryColor: Color(0xFFBA68C8),
    tertiaryColor: Color(0xFF4DD0E1),
  );

  static const green = NameColorPreset(
    id: 'name_green',
    nameKey: 'name_color_green',
    primaryColor: Color(0xFF43A047),
    secondaryColor: Color(0xFF7CB342),
    tertiaryColor: Color(0xFFFFD54F),
  );

  static const cyan = NameColorPreset(
    id: 'name_cyan',
    nameKey: 'name_color_cyan',
    primaryColor: Color(0xFF00ACC1),
    secondaryColor: Color(0xFF26A69A),
    tertiaryColor: Color(0xFF80CBC4),
  );

  static const blue = NameColorPreset(
    id: 'name_blue',
    nameKey: 'name_color_blue',
    primaryColor: Color(0xFF1E88E5),
    secondaryColor: Color(0xFF42A5F5),
    tertiaryColor: Color(0xFF26C6DA),
  );

  static const pink = NameColorPreset(
    id: 'name_pink',
    nameKey: 'name_color_pink',
    primaryColor: Color(0xFFD81B60),
    secondaryColor: Color(0xFFEC407A),
    tertiaryColor: Color(0xFFAB47BC),
  );

  static const List<NameColorPreset> defaults = [
    red,
    orange,
    violet,
    green,
    cyan,
    blue,
    pink,
  ];

  static NameColorPreset getById(String id) {
    if (id.startsWith('custom_name_triple_')) {
      final parts = id.replaceFirst('custom_name_triple_', '').split('_');
      if (parts.length == 3) {
        final v1 = int.tryParse(parts[0]);
        final v2 = int.tryParse(parts[1]);
        final v3 = int.tryParse(parts[2]);
        if (v1 != null && v2 != null && v3 != null) {
          return NameColorPreset.fromCustomTriple(Color(v1), Color(v2), Color(v3));
        }
      }
    } else if (id.startsWith('custom_name_dual_')) {
      final parts = id.replaceFirst('custom_name_dual_', '').split('_');
      if (parts.length == 2) {
        final v1 = int.tryParse(parts[0]);
        final v2 = int.tryParse(parts[1]);
        if (v1 != null && v2 != null) {
          return NameColorPreset.fromCustomGradient(Color(v1), Color(v2));
        }
      }
    } else if (id.startsWith('custom_name_')) {
      final valStr = id.replaceFirst('custom_name_', '');
      final val = int.tryParse(valStr);
      if (val != null) {
        return NameColorPreset.fromCustomColor(Color(val));
      }
    }
    return defaults.firstWhere(
      (p) => p.id == id,
      orElse: () => red,
    );
  }
}
