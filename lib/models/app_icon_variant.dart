import 'package:flutter/material.dart';

/// Immutable metadata descriptor for one of the 20 selectable Theaver weasel
/// app icons.
class AppIconVariant {
  /// Default icon identifier used on fresh installs.
  static const String defaultIconId = 'bordo_ivory';

  final String id;
  final String titleKey;
  final String fallbackTitle;
  final String noteKey;
  final String fallbackNote;

  /// Primary tint used for the top radial ambient glow behind the hero carousel.
  final Color glowPrimary;

  /// Secondary tint blended into highlights and ring accents.
  final Color glowSecondary;

  /// Selection ring and active indicator color.
  final Color accentColor;

  /// Rich high-contrast fill color for the primary apply capsule CTA (with white text).
  final Color buttonColor;

  const AppIconVariant({
    required this.id,
    required this.titleKey,
    required this.fallbackTitle,
    required this.noteKey,
    required this.fallbackNote,
    required this.glowPrimary,
    required this.glowSecondary,
    required this.accentColor,
    required this.buttonColor,
  });

  bool get isDefault => id == defaultIconId;

  /// Full-bleed 512x512 square PNG asset path (clipped to squircle in Flutter UI).
  String get assetPath => 'assets/icons/app_icons/$id.png';

  /// 256x256 squircle PNG asset path for tray icons (macOS/Linux) and Web favicons.
  String get squircleAssetPath => 'assets/icons/app_icons_squircle/$id.png';

  /// Multi-resolution Windows ICO asset path for native Win32 window and tray icons.
  String get icoAssetPath => 'assets/icons/app_icons_ico/$id.ico';

  /// Android `<activity-alias>` short component suffix declared in AndroidManifest.xml.
  String get androidAliasName => '.Launcher_$id';

  /// iOS alternate icon bundle name (`null` resets to the primary AppIcon).
  String? get iosAlternateIconName => isDefault ? null : 'AppIcon_$id';

  /// Canonical ordered catalog of all 20 finalized weasel icons.
  static const List<AppIconVariant> all = [
    AppIconVariant(
      id: 'bordo_ivory',
      titleKey: 'app_icon_name_bordo_ivory',
      fallbackTitle: 'Бордо · Айвори',
      noteKey: 'app_icon_note_bordo_ivory',
      fallbackNote: 'Фирменный тёплый янтарь на глубоком бордовом с кремовой грудкой.',
      glowPrimary: Color(0xFF6B141D),
      glowSecondary: Color(0xFFD97E1A),
      accentColor: Color(0xFFF59E0B),
      buttonColor: Color(0xFFB8293D),
    ),
    AppIconVariant(
      id: 'graphite_copper',
      titleKey: 'app_icon_name_graphite_copper',
      fallbackTitle: 'Графит · Медь',
      noteKey: 'app_icon_note_graphite_copper',
      fallbackNote: 'Строгий нейтральный графит с медным акцентом — под любую тему ОС.',
      glowPrimary: Color(0xFF42302B),
      glowSecondary: Color(0xFFD46F38),
      accentColor: Color(0xFFE58852),
      buttonColor: Color(0xFFB44C1E),
    ),
    AppIconVariant(
      id: 'royal_crown',
      titleKey: 'app_icon_name_royal_crown',
      fallbackTitle: 'Королевская',
      noteKey: 'app_icon_note_royal_crown',
      fallbackNote: 'Королевский горностай на бархатном бордо с золотой короной.',
      glowPrimary: Color(0xFF5E163D),
      glowSecondary: Color(0xFFF59E0B),
      accentColor: Color(0xFFFBBF24),
      buttonColor: Color(0xFF9D2766),
    ),
    AppIconVariant(
      id: 'latte_crema',
      titleKey: 'app_icon_name_latte_crema',
      fallbackTitle: 'Латте-арт',
      noteKey: 'app_icon_note_latte_crema',
      fallbackNote: 'Молочная пенка на карамельном эспрессо в уютной чашке.',
      glowPrimary: Color(0xFF5C331D),
      glowSecondary: Color(0xFFB86B35),
      accentColor: Color(0xFFE09A5E),
      buttonColor: Color(0xFF984B20),
    ),
    AppIconVariant(
      id: 'honey_comb',
      titleKey: 'app_icon_name_honey_comb',
      fallbackTitle: 'Янтарные соты',
      noteKey: 'app_icon_note_honey_comb',
      fallbackNote: 'Гексагональная сетка сот и яркий перелив жидкого мёда.',
      glowPrimary: Color(0xFF5E390B),
      glowSecondary: Color(0xFFF59E0B),
      accentColor: Color(0xFFFBBF24),
      buttonColor: Color(0xFFB45309),
    ),
    AppIconVariant(
      id: 'gta6_vice',
      titleKey: 'app_icon_name_gta6_vice',
      fallbackTitle: 'GTA VI · Вайс',
      noteKey: 'app_icon_note_gta6_vice',
      fallbackNote: 'Тропические пальмы и закат с золотым контровым светом.',
      glowPrimary: Color(0xFF7D2E5E),
      glowSecondary: Color(0xFFE05A47),
      accentColor: Color(0xFFFF7A66),
      buttonColor: Color(0xFFC73860),
    ),
    AppIconVariant(
      id: 'gta6_ocean_drive',
      titleKey: 'app_icon_name_gta6_ocean_drive',
      fallbackTitle: 'GTA VI · Неон',
      noteKey: 'app_icon_note_gta6_ocean_drive',
      fallbackNote: 'Сумеречная сцена с неоново-розовым небом и циановым бликом.',
      glowPrimary: Color(0xFF831863),
      glowSecondary: Color(0xFFEC4899),
      accentColor: Color(0xFFF472B6),
      buttonColor: Color(0xFFBE185D),
    ),
    AppIconVariant(
      id: 'prism_glitch',
      titleKey: 'app_icon_name_prism_glitch',
      fallbackTitle: 'Хроматика RGB',
      noteKey: 'app_icon_note_prism_glitch',
      fallbackNote: 'Сдвинутые розово-голубые хроматические слои за белым силуэтом.',
      glowPrimary: Color(0xFF43183E),
      glowSecondary: Color(0xFF06B6D4),
      accentColor: Color(0xFF22D3EE),
      buttonColor: Color(0xFFBE185D),
    ),
    AppIconVariant(
      id: 'halftone_pop',
      titleKey: 'app_icon_name_halftone_pop',
      fallbackTitle: 'Поп-арт Комикс',
      noteKey: 'app_icon_note_halftone_pop',
      fallbackNote: 'Жирная тушевая обводка, жёсткая тень и растр комиксов.',
      glowPrimary: Color(0xFF664807),
      glowSecondary: Color(0xFFF97316),
      accentColor: Color(0xFFFACC15),
      buttonColor: Color(0xFFC2410C),
    ),
    AppIconVariant(
      id: 'origami_layers',
      titleKey: 'app_icon_name_origami_layers',
      fallbackTitle: 'Бумажные слои',
      noteKey: 'app_icon_note_origami_layers',
      fallbackNote: 'Многослойная бумажная аппликация с глубокими бирюзовыми террасами.',
      glowPrimary: Color(0xFF104961),
      glowSecondary: Color(0xFFF06543),
      accentColor: Color(0xFF38BDF8),
      buttonColor: Color(0xFF0369A1),
    ),
    AppIconVariant(
      id: 'stained_glass',
      titleKey: 'app_icon_name_stained_glass',
      fallbackTitle: 'Витраж',
      noteKey: 'app_icon_note_stained_glass',
      fallbackNote: 'Цветные стеклянные грани в чёткой свинцовой оплётке.',
      glowPrimary: Color(0xFF37286E),
      glowSecondary: Color(0xFFF59E0B),
      accentColor: Color(0xFFA78BFA),
      buttonColor: Color(0xFF6D28D9),
    ),
    AppIconVariant(
      id: 'holo_pearl',
      titleKey: 'app_icon_name_holo_pearl',
      fallbackTitle: 'Голографик',
      noteKey: 'app_icon_note_holo_pearl',
      fallbackNote: 'Перламутрово-пастельный перелив и призматические блики.',
      glowPrimary: Color(0xFF433866),
      glowSecondary: Color(0xFFEC4899),
      accentColor: Color(0xFFC4B5FD),
      buttonColor: Color(0xFF7C3AED),
    ),
    AppIconVariant(
      id: 'pixel_crt',
      titleKey: 'app_icon_name_pixel_crt',
      fallbackTitle: 'CRT Терминал',
      noteKey: 'app_icon_note_pixel_crt',
      fallbackNote: 'Люминофорный зелёный со строками развёртки и символом >_.',
      glowPrimary: Color(0xFF0C4720),
      glowSecondary: Color(0xFF22C55E),
      accentColor: Color(0xFF4ADE80),
      buttonColor: Color(0xFF15803D),
    ),
    AppIconVariant(
      id: 'constellation',
      titleKey: 'app_icon_name_constellation',
      fallbackTitle: 'Созвездие',
      noteKey: 'app_icon_note_constellation',
      fallbackNote: 'Карта звёздного неба с узлами-звёздами вдоль силуэта.',
      glowPrimary: Color(0xFF102A5C),
      glowSecondary: Color(0xFF38BDF8),
      accentColor: Color(0xFF38BDF8),
      buttonColor: Color(0xFF0369A1),
    ),
    AppIconVariant(
      id: 'sunrise_peaks',
      titleKey: 'app_icon_name_sunrise_peaks',
      fallbackTitle: 'Рассвет',
      noteKey: 'app_icon_note_sunrise_peaks',
      fallbackNote: 'Розовое предрассветное небо у горизонта, солнце и горный хребет.',
      glowPrimary: Color(0xFF6B2D52),
      glowSecondary: Color(0xFFFB7185),
      accentColor: Color(0xFFFB7185),
      buttonColor: Color(0xFFBE123C),
    ),
    AppIconVariant(
      id: 'spring_sakura',
      titleKey: 'app_icon_name_spring_sakura',
      fallbackTitle: 'Сакура',
      noteKey: 'app_icon_note_spring_sakura',
      fallbackNote: 'Лёгкие лепестки сакуры на тёмно-сливовом фоне весны.',
      glowPrimary: Color(0xFF5E224A),
      glowSecondary: Color(0xFFF472B6),
      accentColor: Color(0xFFF472B6),
      buttonColor: Color(0xFFBE185D),
    ),
    AppIconVariant(
      id: 'summer_meadow',
      titleKey: 'app_icon_name_summer_meadow',
      fallbackTitle: 'Летний луг',
      noteKey: 'app_icon_note_summer_meadow',
      fallbackNote: 'Полевые ромашки на глубокой летней зелени и тёплый янтарь.',
      glowPrimary: Color(0xFF11543E),
      glowSecondary: Color(0xFF10B981),
      accentColor: Color(0xFF34D399),
      buttonColor: Color(0xFF047857),
    ),
    AppIconVariant(
      id: 'autumn_leaves',
      titleKey: 'app_icon_name_autumn_leaves',
      fallbackTitle: 'Золотая осень',
      noteKey: 'app_icon_note_autumn_leaves',
      fallbackNote: 'Падающие осенние листья и тёплая рыжая классика.',
      glowPrimary: Color(0xFF662914),
      glowSecondary: Color(0xFFF59E0B),
      accentColor: Color(0xFFFB923C),
      buttonColor: Color(0xFFC2410C),
    ),
    AppIconVariant(
      id: 'winter_scarf',
      titleKey: 'app_icon_name_winter_scarf',
      fallbackTitle: 'Зимний шарф',
      noteKey: 'app_icon_note_winter_scarf',
      fallbackNote: 'Тёплый клюквенный шарф на белой шубке и мягкий снегопад.',
      glowPrimary: Color(0xFF1A435C),
      glowSecondary: Color(0xFF60A5FA),
      accentColor: Color(0xFF7DD3FC),
      buttonColor: Color(0xFF0369A1),
    ),
    AppIconVariant(
      id: 'northern_aurora',
      titleKey: 'app_icon_name_northern_aurora',
      fallbackTitle: 'Север. сияние',
      noteKey: 'app_icon_note_northern_aurora',
      fallbackNote: 'Мягкие волны полярного сияния и арктическая белая ласка.',
      glowPrimary: Color(0xFF104D48),
      glowSecondary: Color(0xFF2DD4BF),
      accentColor: Color(0xFF5EEAD4),
      buttonColor: Color(0xFF0F766E),
    ),
  ];

  static AppIconVariant get defaultVariant => all.first;

  static AppIconVariant byId(String? id) {
    if (id != null && id.isNotEmpty) {
      for (final variant in all) {
        if (variant.id == id) return variant;
      }
    }
    return defaultVariant;
  }

  static int indexOfId(String? id) {
    if (id == null) return 0;
    final idx = all.indexWhere((v) => v.id == id);
    return idx >= 0 ? idx : 0;
  }
}
