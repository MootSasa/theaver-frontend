import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_icon_variant.dart';
import '../../models/theav_theme.dart';
import '../../services/app_icon_service.dart';
import '../../services/chat_effects_provider.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/theav_theme_service.dart';
import '../../services/wallpaper_provider.dart';
import '../../theme/theme_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/os_standard_app_icons.dart' show SquircleBorder;
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/theme/real_app_appearance_preview.dart';
import '../../widgets/theme/theme_carousel_strip.dart';
import 'app_icon_screen.dart';
import 'appearance_advanced_screen.dart';
import 'theme_editor_screen.dart';
import 'wallpaper_screen.dart';

/// Concise visual appearance hub:
/// - Real 1-to-1 interactive preview ([RealAppAppearancePreview]) driven by
///   lightweight [ValueNotifier]s during slider drags (zero full-screen rebuilds
///   and zero per-tick disk/cloud I/O)
/// - Themes carousel (with long-press management for custom themes)
/// - Light / Dark / System mode + schedule
/// - Chat wallpaper & App Icon entry
/// - Message font size & bubble corner radius sliders
/// - Single compact Liquid Glass selector (`Off | Lite | Full`)
/// - Entry to [AppearanceAdvancedScreen] for power-user colors, theme creation,
///   import/export, and optical Liquid Glass fine-tuning.
class AppearanceScreen extends StatefulWidget {
  const AppearanceScreen({super.key});

  @override
  State<AppearanceScreen> createState() => _AppearanceScreenState();
}

class _AppearanceScreenState extends State<AppearanceScreen> {
  final ValueNotifier<double> _draftBubbleRadius = ValueNotifier<double>(16.0);
  final ValueNotifier<double> _draftFontSize = ValueNotifier<double>(16.0);

  ThemeProvider? _themeProvider;
  bool _isDark = false;
  bool _isDraggingBubbleRadius = false;
  bool _isDraggingFontSize = false;
  bool _hasPendingBubbleCommit = false;
  bool _hasPendingFontCommit = false;
  Timer? _bubbleCommitTimer;
  Timer? _fontCommitTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isDark = Theme.of(context).brightness == Brightness.dark;
    final tp = Provider.of<ThemeProvider>(context, listen: false);
    if (!identical(_themeProvider, tp)) {
      _themeProvider?.removeListener(_syncDraftsFromProvider);
      _themeProvider = tp;
      _themeProvider!.addListener(_syncDraftsFromProvider);
    }
    _syncDraftsFromProvider();
  }

  @override
  void dispose() {
    _bubbleCommitTimer?.cancel();
    _fontCommitTimer?.cancel();
    if (_hasPendingBubbleCommit) {
      _commitBubbleRadius(_draftBubbleRadius.value);
    }
    if (_hasPendingFontCommit) {
      _commitFontSize(_draftFontSize.value);
    }
    _themeProvider?.removeListener(_syncDraftsFromProvider);
    _draftBubbleRadius.dispose();
    _draftFontSize.dispose();
    super.dispose();
  }

  void _syncDraftsFromProvider() {
    final tp = _themeProvider;
    if (tp == null) return;
    final activeTheme = _isDark ? tp.activeDarkTheme : tp.activeLightTheme;
    if (!_isDraggingBubbleRadius && !_hasPendingBubbleCommit) {
      final radius = activeTheme.bubbleRadius.clamp(0.0, 24.0).toDouble();
      if ((_draftBubbleRadius.value - radius).abs() >= 0.01) {
        _draftBubbleRadius.value = radius;
      }
    }
    if (!_isDraggingFontSize && !_hasPendingFontCommit) {
      final fontSize = tp.messageFontSize.clamp(12.0, 24.0).toDouble();
      if ((_draftFontSize.value - fontSize).abs() >= 0.01) {
        _draftFontSize.value = fontSize;
      }
    }
  }

  void _onBubbleRadiusChanged(double val) {
    final snapped = val.roundToDouble().clamp(0.0, 24.0);
    _isDraggingBubbleRadius = true;
    _hasPendingBubbleCommit = true;
    if ((_draftBubbleRadius.value - snapped).abs() >= 0.01) {
      _draftBubbleRadius.value = snapped;
    }
    _bubbleCommitTimer?.cancel();
    _bubbleCommitTimer = Timer(const Duration(milliseconds: 260), () {
      _isDraggingBubbleRadius = false;
      _commitBubbleRadius(_draftBubbleRadius.value);
    });
  }

  void _onBubbleRadiusChangeEnd(double val) {
    _bubbleCommitTimer?.cancel();
    final snapped = val.roundToDouble().clamp(0.0, 24.0);
    _draftBubbleRadius.value = snapped;
    _isDraggingBubbleRadius = false;
    _commitBubbleRadius(snapped);
  }

  void _commitBubbleRadius(double val) {
    _hasPendingBubbleCommit = false;
    final tp = _themeProvider;
    if (tp == null) return;
    final activeTheme = _isDark ? tp.activeDarkTheme : tp.activeLightTheme;
    if ((activeTheme.bubbleRadius - val).abs() < 0.01) return;
    final updated = activeTheme.copyWith(bubbleRadius: val);
    tp.setActiveTheme(
      updated,
      preserveSystemMode: true,
    );
    TheavThemeService().saveTheme(
      updated,
      saveToCloud: !activeTheme.isBuiltIn || activeTheme.isCloudSaved,
    );
  }

  void _onFontSizeChanged(double val) {
    final snapped = val.roundToDouble().clamp(12.0, 24.0);
    _isDraggingFontSize = true;
    _hasPendingFontCommit = true;
    if ((_draftFontSize.value - snapped).abs() >= 0.01) {
      _draftFontSize.value = snapped;
    }
    _fontCommitTimer?.cancel();
    _fontCommitTimer = Timer(const Duration(milliseconds: 260), () {
      _isDraggingFontSize = false;
      _commitFontSize(_draftFontSize.value);
    });
  }

  void _onFontSizeChangeEnd(double val) {
    _fontCommitTimer?.cancel();
    final snapped = val.roundToDouble().clamp(12.0, 24.0);
    _draftFontSize.value = snapped;
    _isDraggingFontSize = false;
    _commitFontSize(snapped);
  }

  void _commitFontSize(double val) {
    _hasPendingFontCommit = false;
    final tp = _themeProvider;
    if (tp == null) return;
    if ((tp.messageFontSize - val).abs() < 0.01) return;
    tp.setMessageFontSize(val, persist: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final hasGlassProvider =
        LiquidGlassProvider.maybeOf(context, listen: false) != null;

    return SettingsFloatingScaffold(
      title: l10n.trOr('settings_appearance', 'Оформление'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          // 1. Live Interactive UI Preview ([Dialog | Main Screen])
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: RealAppAppearancePreview(
              height: 312,
              bubbleRadiusListenable: _draftBubbleRadius,
              messageFontSizeListenable: _draftFontSize,
            ),
          ),

          // 2. Themes Carousel
          const _ThemeCarouselSection(),

          const SizedBox(height: 6),

          // 3. Light / Dark / System Mode + Dark Schedule
          const _ThemeModeAndScheduleSection(),

          // 4. Chat Wallpaper & App Icon
          const _ChatsAndIconSection(),

          // 5. Message Font Size & Bubble Corner Radius
          _TextAndBubblesSection(
            fontSizeListenable: _draftFontSize,
            bubbleRadiusListenable: _draftBubbleRadius,
            onFontSizeChanged: _onFontSizeChanged,
            onFontSizeChangeEnd: _onFontSizeChangeEnd,
            onBubbleRadiusChanged: _onBubbleRadiusChanged,
            onBubbleRadiusChangeEnd: _onBubbleRadiusChangeEnd,
          ),

          // 6. Compact Liquid Glass Mode selector (Off | Lite | Full)
          if (hasGlassProvider) const _LiquidGlassSection(),

          // 6b. Seasonal & event chat animations toggle
          const _SeasonalEffectsSection(),

          // 7. Advanced Appearance Settings entry
          TheavInsetGroup(
            children: [
              TheavListRow(
                key: const ValueKey<String>('appearance_advanced_entry_tile'),
                leading: iconoir.Settings(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.trOr(
                  'appearance_advanced_title',
                  'Расширенные настройки',
                ),
                subtitle: l10n.trOr(
                  'appearance_advanced_subtitle',
                  'Цвета, создание и импорт тем, тонкая настройка стекла',
                ),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.push(
                    context,
                    SwipeBackPageRoute<void>(
                      builder: (_) => const AppearanceAdvancedScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeCarouselSection extends StatelessWidget {
  const _ThemeCarouselSection();

  WallpaperProvider? _maybeWallpaperProvider(BuildContext context) {
    try {
      return Provider.of<WallpaperProvider?>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  void _showThemeOptionsModal(BuildContext context, TheavTheme t) {
    final l10n = context.l10n;
    final palette = context.theav;
    showTheavModalSheet<void>(
      context: context,
      title: t.name,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      builder: (ctx) => TheavInsetGroup(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          TheavListRow(
            leading: iconoir.EditPencil(
              width: 20,
              height: 20,
              color: palette.primary,
            ),
            title: l10n.translate('theme_edit'),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                SwipeBackPageRoute<void>(
                  builder: (_) => ThemeEditorScreen(themeToEdit: t),
                ),
              );
            },
          ),
          TheavListRow(
            leading: iconoir.ShareAndroid(
              width: 20,
              height: 20,
              color: palette.primary,
            ),
            title: l10n.translate('theme_export'),
            onTap: () {
              Navigator.pop(ctx);
              AppearanceAdvancedScreen.exportTheme(context, t);
            },
          ),
          TheavListRow(
            leading: iconoir.Trash(
              width: 20,
              height: 20,
              color: palette.error,
            ),
            title: l10n.translate('theme_delete'),
            isDestructive: true,
            onTap: () async {
              Navigator.pop(ctx);
              final confirm = await showTheavDialog<bool>(
                    context: context,
                    title: l10n.translate('theme_delete'),
                    message: l10n.translate('theme_delete_confirm'),
                    actions: [
                      TheavDialogAction<bool>(
                        label: l10n.translate('cancel'),
                        result: false,
                      ),
                      TheavDialogAction<bool>(
                        label: l10n.translate('common_delete'),
                        result: true,
                        isDestructive: true,
                      ),
                    ],
                  ) ??
                  false;
              if (confirm) {
                await TheavThemeService().deleteTheme(t.id);
                if (context.mounted) {
                  GlassToastService().show(
                    context,
                    l10n.translate('theme_delete'),
                    icon: Icons.check_rounded,
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final slice = context.select<ThemeProvider, (TheavTheme, int)>(
      (tp) => (
        isDark ? tp.activeDarkTheme : tp.activeLightTheme,
        TheavThemeService().customThemes.length,
      ),
    );
    final activeTheme = slice.$1;
    final activePrimary = activeTheme.palette.primary;
    final allThemes = TheavThemeService().getAllThemesForBrightness(isDark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 6, 32, 8),
          child: Text(
            l10n.trOr('appearance_section_themes', 'Темы'),
            style: TextStyle(
              color: activePrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.15,
            ),
          ),
        ),
        ThemeCarouselStrip(
          themes: allThemes,
          activeTheme: activeTheme,
          activePrimary: activePrimary,
          onThemeSelected: (t) {
            HapticUtils.selection();
            context.read<ThemeProvider>().setActiveTheme(
                  t,
                  syncCounterpart: t.isBuiltIn,
                  preserveSystemMode: t.isDark == isDark,
                );
            final wp = _maybeWallpaperProvider(context);
            if (wp != null) {
              if (t.wallpaper.type != 'image') {
                wp.removeWallpaper(syncToServer: false);
              } else if (t.wallpaper.imagePath != null) {
                wp.setWallpaper(t.wallpaper.imagePath!);
              }
            }
          },
          onThemeLongPress: (t) {
            if (!t.isBuiltIn) {
              _showThemeOptionsModal(context, t);
            }
          },
          trailingCard: RepaintBoundary(
            child: GestureDetector(
              key: const ValueKey<String>('appearance_create_theme_card'),
              onTap: () {
                HapticUtils.tap();
                Navigator.push(
                  context,
                  SwipeBackPageRoute<void>(
                    builder: (_) => const ThemeEditorScreen(),
                  ),
                );
              },
              child: SizedBox(
                width: 80,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 78,
                      height: 68,
                      decoration: BoxDecoration(
                        color: activeTheme.palette.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: activeTheme.palette.divider,
                          width: 1.0,
                        ),
                      ),
                      child: Center(
                        child: iconoir.Plus(
                          color: activePrimary,
                          width: 28,
                          height: 28,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.translate('theme_create_button'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: activePrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ThemeModeAndScheduleSection extends StatelessWidget {
  const _ThemeModeAndScheduleSection();

  String _formatTod(TimeOfDay tod) =>
      '${tod.hour.toString().padLeft(2, '0')}:${tod.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final slice = context.select<
        ThemeProvider,
        (ThemeMode, bool, TimeOfDay, TimeOfDay)>(
      (tp) => (tp.themeMode, tp.scheduleEnabled, tp.darkStart, tp.darkEnd),
    );
    final themeMode = slice.$1;
    final scheduleEnabled = slice.$2;
    final darkStart = slice.$3;
    final darkEnd = slice.$4;
    final useGlass = LiquidGlassProvider.glassModeOf(context) !=
        GlassMode.disabled;

    return TheavInsetGroup(
      header: l10n.trOr('appearance_section_mode', 'Режим оформления'),
      dividerIndent: 16,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: TheavSegmentedControl<ThemeMode>(
            key: const ValueKey<String>('appearance_theme_mode_segmented'),
            selected: themeMode,
            expand: true,
            height: 40,
            useGlass: useGlass,
            onChanged: (mode) {
              final tp = context.read<ThemeProvider>();
              switch (mode) {
                case ThemeMode.light:
                  tp.setToLight();
                  break;
                case ThemeMode.dark:
                  tp.setToDark();
                  break;
                case ThemeMode.system:
                  tp.setToSystem();
                  break;
              }
            },
            options: [
              TheavSegmentOption<ThemeMode>(
                value: ThemeMode.light,
                label: l10n.translate('theme_light'),
                icon: const iconoir.SunLight(width: 16, height: 16),
              ),
              TheavSegmentOption<ThemeMode>(
                value: ThemeMode.dark,
                label: l10n.translate('theme_dark'),
                icon: const iconoir.HalfMoon(width: 16, height: 16),
              ),
              TheavSegmentOption<ThemeMode>(
                value: ThemeMode.system,
                label: l10n.translate('theme_system'),
                icon: const iconoir.Laptop(width: 16, height: 16),
              ),
            ],
          ),
        ),
        TheavListRow(
          leading: iconoir.Clock(
            width: 22,
            height: 22,
            color: scheduleEnabled ? palette.primary : palette.subtext,
          ),
          title: l10n.translate('theme_schedule_title'),
          subtitle: scheduleEnabled
              ? '${_formatTod(darkStart)} – ${_formatTod(darkEnd)}'
              : l10n.translate('theme_schedule_desc'),
          trailing: TheavSwitch(
            key: const ValueKey<String>('appearance_schedule_switch'),
            value: scheduleEnabled,
            onChanged: (val) =>
                context.read<ThemeProvider>().setScheduleEnabled(val),
          ),
          onTap: () =>
              context.read<ThemeProvider>().setScheduleEnabled(!scheduleEnabled),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          child: scheduleEnabled
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ScheduleTimePill(
                          icon: iconoir.HalfMoon(
                            width: 15,
                            height: 15,
                            color: palette.primary,
                          ),
                          label:
                              '${l10n.translate('theme_schedule_dark_from')}: ${_formatTod(darkStart)}',
                          onTap: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: darkStart,
                            );
                            if (picked != null && context.mounted) {
                              await context
                                  .read<ThemeProvider>()
                                  .setDarkSchedule(start: picked);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ScheduleTimePill(
                          icon: iconoir.SunLight(
                            width: 15,
                            height: 15,
                            color: palette.primary,
                          ),
                          label:
                              '${l10n.translate('theme_schedule_light_from')}: ${_formatTod(darkEnd)}',
                          onTap: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: darkEnd,
                            );
                            if (picked != null && context.mounted) {
                              await context
                                  .read<ThemeProvider>()
                                  .setDarkSchedule(end: picked);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _ScheduleTimePill extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  const _ScheduleTimePill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return Material(
      color: palette.primary.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.onSurface,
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

class _ChatsAndIconSection extends StatelessWidget {
  const _ChatsAndIconSection();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wallpaper = context.select<ThemeProvider, TheavWallpaper>(
      (tp) => (isDark ? tp.activeDarkTheme : tp.activeLightTheme).wallpaper,
    );

    final String wallpaperSubtitle = wallpaper.type == 'pattern'
        ? (wallpaper.patternName != null && wallpaper.patternName != 'none'
            ? l10n
                .translate('theme_wallpaper_pattern_desc')
                .replaceAll('{pattern}', wallpaper.patternName!)
            : l10n.translate('theme_wallpaper_gradient_desc'))
        : wallpaper.type == 'image'
            ? l10n.translate('theme_wallpaper_photo_desc')
            : l10n.translate('theme_wallpaper_default_desc');

    return TheavInsetGroup(
      header: l10n.trOr('appearance_section_chats_icon', 'Чаты и иконка'),
      children: [
        TheavListRow(
          key: const ValueKey<String>('appearance_wallpaper_tile'),
          leading: iconoir.MediaImage(
            width: 22,
            height: 22,
            color: palette.primary,
          ),
          title: l10n.translate('wallpaper_title'),
          subtitle: wallpaperSubtitle,
          showChevron: true,
          onTap: () {
            HapticUtils.tap();
            Navigator.push(
              context,
              SwipeBackPageRoute<void>(
                builder: (_) => WallpaperScreen(initialWallpaper: wallpaper),
              ),
            );
          },
        ),
        const _AppIconRow(),
      ],
    );
  }
}

class _AppIconRow extends StatelessWidget {
  const _AppIconRow();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeVariant = AppIconService.of(context).activeVariant;
    final List<AppIconVariant> teaserVariants = AppIconVariant.all
        .where((v) => v.id != activeVariant.id)
        .take(2)
        .toList();

    return TheavListRow(
      key: const ValueKey<String>('appearance_app_icon_tile'),
      leading: Container(
        width: 34,
        height: 34,
        decoration: ShapeDecoration(
          shape: const SquircleBorder(),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.12),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipPath(
          clipper: const ShapeBorderClipper(shape: SquircleBorder()),
          child: Image.asset(
            activeVariant.assetPath,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
      title: l10n.trOr('settings_app_icon_title', 'Иконка приложения'),
      subtitle: l10n.trOr(activeVariant.titleKey, activeVariant.fallbackTitle),
      trailing: SizedBox(
        width: 44,
        height: 24,
        child: Stack(
          alignment: Alignment.centerRight,
          children: [
            for (int i = teaserVariants.length - 1; i >= 0; i--)
              Positioned(
                right: (i * 12).toDouble(),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: ShapeDecoration(
                    shape: SquircleBorder(
                      side: BorderSide(
                        color: palette.surface,
                        width: 1.5,
                      ),
                    ),
                  ),
                  child: ClipPath(
                    clipper: const ShapeBorderClipper(shape: SquircleBorder()),
                    child: Image.asset(
                      teaserVariants[i].assetPath,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.low,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      showChevron: true,
      onTap: () {
        HapticUtils.tap();
        Navigator.of(context).push(
          SwipeBackPageRoute<void>(
            builder: (_) => const AppIconScreen(),
          ),
        );
      },
    );
  }
}

class _TextAndBubblesSection extends StatelessWidget {
  final ValueNotifier<double> fontSizeListenable;
  final ValueNotifier<double> bubbleRadiusListenable;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<double> onFontSizeChangeEnd;
  final ValueChanged<double> onBubbleRadiusChanged;
  final ValueChanged<double> onBubbleRadiusChangeEnd;

  const _TextAndBubblesSection({
    required this.fontSizeListenable,
    required this.bubbleRadiusListenable,
    required this.onFontSizeChanged,
    required this.onFontSizeChangeEnd,
    required this.onBubbleRadiusChanged,
    required this.onBubbleRadiusChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return TheavInsetGroup(
      header: l10n.trOr('appearance_section_text_bubbles', 'Текст и пузыри'),
      dividerIndent: 16,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: ValueListenableBuilder<double>(
            valueListenable: fontSizeListenable,
            builder: (context, fontSize, _) {
              final clamped = fontSize.clamp(12.0, 24.0).toDouble();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        l10n.translate('theme_message_font_size'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: palette.onSurface,
                        ),
                      ),
                      Text(
                        '${clamped.round()} px',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  AdaptiveSlider(
                    key: const ValueKey<String>('appearance_font_size_slider'),
                    value: clamped,
                    min: 12,
                    max: 24,
                    divisions: 12,
                    activeColor: palette.primary,
                    onChanged: onFontSizeChanged,
                    onChangeEnd: onFontSizeChangeEnd,
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: ValueListenableBuilder<double>(
            valueListenable: bubbleRadiusListenable,
            builder: (context, radius, _) {
              final clamped = radius.clamp(0.0, 24.0).toDouble();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        l10n.translate('theme_bubble_radius'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: palette.onSurface,
                        ),
                      ),
                      Text(
                        '${clamped.round()} px',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  AdaptiveSlider(
                    key: const ValueKey<String>(
                      'appearance_bubble_radius_slider',
                    ),
                    value: clamped,
                    min: 0,
                    max: 24,
                    divisions: 24,
                    activeColor: palette.primary,
                    onChanged: onBubbleRadiusChanged,
                    onChangeEnd: onBubbleRadiusChangeEnd,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _LiquidGlassSection extends StatelessWidget {
  const _LiquidGlassSection();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = LiquidGlassProvider.maybeOf(context, listen: false);
    if (provider == null) return const SizedBox.shrink();

    final slice = context.select<LiquidGlassProvider, (bool, GlassMode)>(
      (g) => (g.isSupported, g.mode),
    );
    final isSupported = slice.$1;
    final mode = slice.$2;
    if (!isSupported) return const SizedBox.shrink();

    return TheavInsetGroup(
      header: l10n.trOr('appearance_section_glass', 'Liquid Glass'),
      footer: l10n.trOr(
        'appearance_glass_footer',
        'Выберите стиль стеклянных панелей. Тонкие параметры освещения и размытия доступны в расширенных настройках.',
      ),
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TheavSegmentedControl<GlassMode>(
            key: const ValueKey<String>('appearance_glass_mode_segmented'),
            selected: mode,
            expand: true,
            height: 40,
            useGlass: mode != GlassMode.disabled,
            onChanged: (next) => provider.setMode(next),
            options: [
              TheavSegmentOption<GlassMode>(
                value: GlassMode.disabled,
                label: l10n.translate('settings_glass_off'),
                icon: const iconoir.Xmark(width: 15, height: 15),
              ),
              TheavSegmentOption<GlassMode>(
                value: GlassMode.lite,
                label: l10n.translate('settings_glass_lite'),
                icon: const iconoir.Spark(width: 15, height: 15),
              ),
              TheavSegmentOption<GlassMode>(
                value: GlassMode.full,
                label: l10n.translate('settings_glass_full'),
                icon: const iconoir.Sparks(width: 15, height: 15),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SeasonalEffectsSection extends StatelessWidget {
  const _SeasonalEffectsSection();

  ChatEffectsProvider? _maybeEffectsProvider(BuildContext context) {
    try {
      return Provider.of<ChatEffectsProvider>(context);
    } on ProviderNotFoundException {
      return ChatEffectsProvider.activeInstance;
    } catch (_) {
      return ChatEffectsProvider.activeInstance;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final provider = _maybeEffectsProvider(context);
    if (provider == null) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: provider,
      builder: (context, _) {
        final enabled = provider.userEnabled;
        return TheavInsetGroup(
          header: l10n.trOr('settings_seasonal_effects_section', 'Эффекты и события'),
          children: [
            TheavListRow(
              key: const ValueKey<String>('appearance_seasonal_effects_tile'),
              leading: iconoir.Sparks(
                width: 22,
                height: 22,
                color: palette.primary,
              ),
              title: l10n.trOr(
                'settings_seasonal_effects_title',
                'Сезонные эффекты в чатах',
              ),
              subtitle: l10n.trOr(
                'settings_seasonal_effects_subtitle',
                'Праздничные фоны и события. Автоматически отключаются при энергосбережении.',
              ),
              trailing: AdaptiveSwitch(
                key: const ValueKey<String>('appearance_seasonal_effects_switch'),
                value: enabled,
                onChanged: (next) {
                  HapticUtils.selection();
                  provider.setUserEnabled(next);
                },
              ),
              onTap: () {
                HapticUtils.selection();
                provider.setUserEnabled(!enabled);
              },
            ),
          ],
        );
      },
    );
  }
}
