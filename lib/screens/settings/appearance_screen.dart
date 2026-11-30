import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_icon_variant.dart';
import '../../models/theav_theme.dart';
import '../../services/app_icon_service.dart';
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
import '../../widgets/theme/theme_preview_sheet.dart';
import 'advanced_theme_colors_screen.dart';
import 'app_icon_screen.dart';
import 'theme_editor_screen.dart';
import 'wallpaper_screen.dart';

/// Visual appearance hub: live interactive interface preview, app icon picker,
/// themes carousel (including icon-adaptive sync), theme editor/.theavtheme
/// import-export, dark/light/schedule mode, Liquid Glass, and chat visuals.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  Future<void> _importTheme(BuildContext context) async {
    final l10n = context.l10n;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: kIsWeb,
      );

      if (result == null || result.files.isEmpty) {
        return;
      }

      final pickedFile = result.files.single;
      final pickedFileName = pickedFile.name;
      if (!pickedFileName.toLowerCase().endsWith('.theavtheme')) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.translate('theme_select_theavtheme'))),
          );
        }
        return;
      }

      final Uint8List bytes;
      if (kIsWeb) {
        final pickedBytes = pickedFile.bytes;
        if (pickedBytes == null) {
          return;
        }
        bytes = pickedBytes;
      } else {
        if (pickedFile.path == null) {
          return;
        }
        bytes = await File(pickedFile.path!).readAsBytes();
      }

      final defaultName = pickedFileName.toLowerCase().endsWith('.theavtheme')
          ? pickedFileName.substring(
              0,
              pickedFileName.length - '.theavtheme'.length,
            )
          : pickedFileName;
      final imported = await TheavThemeService().importThemePackage(
        bytes,
        defaultName: defaultName,
      );

      if (context.mounted) {
        ThemePreviewSheet.show(
          context,
          theme: imported,
          onApply: () async {
            await context.read<ThemeProvider>().setActiveTheme(imported);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.translate('theme_import_success'))),
              );
            }
          },
          onSaveToCloud: () async {
            await TheavThemeService().saveTheme(imported, saveToCloud: true);
            if (context.mounted) {
              await context.read<ThemeProvider>().setActiveTheme(imported);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l10n.translate('theme_saved_in_cloud')),
                  ),
                );
              }
            }
          },
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.translate('theme_import_error').replaceAll(
                    '{error}',
                    e.toString(),
                  ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _exportTheme(
    BuildContext context,
    TheavTheme themeToExport,
  ) async {
    final l10n = context.l10n;
    final shareText = context.trOr(
      'theme_share_file_text',
      'Тема Theaver: {name}',
      {'name': themeToExport.name},
    );
    try {
      final bytes = await TheavThemeService().exportThemePackage(themeToExport);
      final cleanName = TheavThemeService.sanitizeFileName(themeToExport.name);
      final XFile exportFile;
      if (kIsWeb) {
        exportFile = XFile.fromData(
          Uint8List.fromList(bytes),
          name: '$cleanName.theavtheme',
          mimeType: 'application/octet-stream',
        );
      } else {
        final tempDir = await getTemporaryDirectory();
        final file = File('${tempDir.path}/$cleanName.theavtheme');
        await file.writeAsBytes(bytes);
        exportFile = XFile(file.path, name: '$cleanName.theavtheme');
      }

      await SharePlus.instance.share(
        ShareParams(
          files: [exportFile],
          text: shareText,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.translate('theme_export_error').replaceAll(
                    '{error}',
                    e.toString(),
                  ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _exportActiveTheme(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.read<ThemeProvider>();
    final activeTheme =
        isDark ? themeProvider.activeDarkTheme : themeProvider.activeLightTheme;
    await _exportTheme(context, activeTheme);
  }

  void _showThemeOptionsModal(BuildContext context, TheavTheme t) {
    final l10n = context.l10n;
    showTheavModalSheet<void>(
      context: context,
      title: t.name,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const iconoir.EditPencil(width: 22, height: 22),
            title: Text(l10n.translate('theme_edit')),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => ThemeEditorScreen(themeToEdit: t),
                ),
              );
            },
          ),
          ListTile(
            leading: const iconoir.ShareAndroid(width: 22, height: 22),
            title: Text(l10n.translate('theme_export')),
            onTap: () {
              Navigator.pop(ctx);
              _exportTheme(context, t);
            },
          ),
          ListTile(
            leading: iconoir.Trash(
              width: 22,
              height: 22,
              color: t.palette.error,
            ),
            title: Text(
              l10n.translate('theme_delete'),
              style: TextStyle(
                color: t.palette.error,
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () async {
              Navigator.pop(ctx);
              final confirm = await showDialog<bool>(
                context: context,
                builder: (dCtx) => AlertDialog(
                  title: Text(l10n.translate('theme_delete')),
                  content: Text(l10n.translate('theme_delete_confirm')),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx, false),
                      child: Text(l10n.translate('cancel')),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dCtx, true),
                      child: Text(
                        l10n.translate('common_delete'),
                        style: TextStyle(color: t.palette.error),
                      ),
                    ),
                  ],
                ),
              );
              if (confirm == true) {
                await TheavThemeService().deleteTheme(t.id);
              }
            },
          ),
        ],
      ),
    );
  }

  LiquidGlassProvider? _maybeGlassProvider(BuildContext context) {
    try {
      return Provider.of<LiquidGlassProvider?>(context);
    } on ProviderNotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  WallpaperProvider? _maybeWallpaperProvider(BuildContext context) {
    try {
      return Provider.of<WallpaperProvider?>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final themeProvider = context.watch<ThemeProvider>();
    final iconSvc = AppIconService.of(context);
    final activeIcon = iconSvc.activeVariant;
    final glassProvider = _maybeGlassProvider(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeTheme =
        isDark ? themeProvider.activeDarkTheme : themeProvider.activeLightTheme;
    final activePrimary = activeTheme.palette.primary;
    final allThemes = TheavThemeService().getAllThemesForBrightness(isDark);

    final headerFg = SettingsFloatingHeader.foregroundColorOf(context);
    final headerActions = [
      SettingsHeaderAction(
        icon: iconoir.Download(width: 21, height: 21, color: headerFg),
        tooltip: l10n.translate('theme_import'),
        onTap: () => _importTheme(context),
      ),
      SettingsHeaderAction(
        icon: iconoir.ShareAndroid(width: 20, height: 20, color: headerFg),
        tooltip: l10n.translate('theme_export'),
        onTap: () => _exportActiveTheme(context),
      ),
    ];

    final listView = ListView(
      padding: EdgeInsets.only(
        top: SettingsFloatingHeader.topClearanceOf(context) + 8,
        bottom: 36,
      ),
      children: [
        // 1. Live Interactive UI Preview ([Dialog | Main Screen])
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: RealAppAppearancePreview(height: 336),
        ),

        // 2. App Icon Picker Entry Card
        _AppIconEntryTile(
          key: const ValueKey<String>('appearance_app_icon_tile'),
          activeVariant: activeIcon,
          title: l10n.trOr('settings_app_icon_title', 'Иконка приложения'),
          subtitle: l10n.trOr(activeIcon.titleKey, activeIcon.fallbackTitle),
          onTap: () {
            HapticUtils.tap();
            Navigator.of(context).push(
              SwipeBackPageRoute<void>(
                builder: (_) => const AppIconScreen(),
              ),
            );
          },
        ),

        const SizedBox(height: 12),

        // 3. Themes Carousel
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.translate('theme_custom_title'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              TextButton.icon(
                icon: const iconoir.Plus(width: 18, height: 18),
                label: Text(
                  l10n.translate('theme_create_new'),
                  style: const TextStyle(fontSize: 12.5),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    SwipeBackPageRoute(
                      builder: (_) => const ThemeEditorScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        ThemeCarouselStrip(
          themes: allThemes,
          activeTheme: activeTheme,
          activePrimary: activePrimary,
          onThemeSelected: (t) {
            themeProvider.setActiveTheme(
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
          trailingCard: GestureDetector(
            onTap: () {
              Navigator.push(
                context,
                SwipeBackPageRoute(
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
                      color: Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.grey.withValues(alpha: 0.3),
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

        const SizedBox(height: 8),

        // 4. Advanced Theme Colors Tile
        ListTile(
          key: const ValueKey<String>('appearance_advanced_colors_tile'),
          leading: iconoir.Palette(color: activePrimary, width: 22, height: 22),
          title: Text(l10n.translate('theme_advanced_settings')),
          subtitle: Text(
            l10n.translate('theme_advanced_settings_desc'),
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          trailing:
              const iconoir.NavArrowRight(color: Colors.grey, width: 20, height: 20),
          onTap: () {
            Navigator.push(
              context,
              SwipeBackPageRoute(
                builder: (_) =>
                    AdvancedThemeColorsScreen(initialTheme: activeTheme),
              ),
            );
          },
        ),

        const SizedBox(height: 8),

        // 5. Light / Dark / System Mode + Schedule
        Column(
          children: [
            ListTile(
              leading: iconoir.HalfMoon(
                color: themeProvider.themeMode == ThemeMode.dark ||
                        themeProvider.themeMode == ThemeMode.light
                    ? activePrimary
                    : Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(l10n.translate('settings_theme')),
              subtitle: Text(
                _themeModeLabel(themeProvider.themeMode, l10n),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _ThemeModeButton(
                    icon: const iconoir.SunLight(width: 22, height: 22),
                    label: l10n.translate('theme_light'),
                    isSelected: !themeProvider.scheduleEnabled &&
                        themeProvider.themeMode == ThemeMode.light,
                    onTap: () => themeProvider.setToLight(),
                  ),
                  const SizedBox(width: 8),
                  _ThemeModeButton(
                    icon: const iconoir.HalfMoon(width: 22, height: 22),
                    label: l10n.translate('theme_dark'),
                    isSelected: !themeProvider.scheduleEnabled &&
                        themeProvider.themeMode == ThemeMode.dark,
                    onTap: () => themeProvider.setToDark(),
                  ),
                  const SizedBox(width: 8),
                  _ThemeModeButton(
                    icon: const iconoir.Laptop(width: 22, height: 22),
                    label: l10n.translate('theme_system'),
                    isSelected: !themeProvider.scheduleEnabled &&
                        themeProvider.themeMode == ThemeMode.system,
                    onTap: () => themeProvider.setToSystem(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: iconoir.Clock(
                color: themeProvider.scheduleEnabled
                    ? activePrimary
                    : Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(l10n.translate('theme_schedule_title')),
              subtitle: Text(
                themeProvider.scheduleEnabled
                    ? '${_formatTod(themeProvider.darkStart)} – ${_formatTod(themeProvider.darkEnd)}'
                    : l10n.translate('theme_schedule_desc'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: AdaptiveSwitch(
                value: themeProvider.scheduleEnabled,
                onChanged: (val) => themeProvider.setScheduleEnabled(val),
              ),
            ),
            if (themeProvider.scheduleEnabled)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const iconoir.HalfMoon(width: 16, height: 16),
                        label: Text(
                          '${l10n.translate('theme_schedule_dark_from')}: ${_formatTod(themeProvider.darkStart)}',
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: themeProvider.darkStart,
                          );
                          if (picked != null) {
                            await themeProvider.setDarkSchedule(start: picked);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const iconoir.SunLight(width: 16, height: 16),
                        label: Text(
                          '${l10n.translate('theme_schedule_light_from')}: ${_formatTod(themeProvider.darkEnd)}',
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: themeProvider.darkEnd,
                          );
                          if (picked != null) {
                            await themeProvider.setDarkSchedule(end: picked);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),

        const SizedBox(height: 10),

        // 6. Chat Visuals: Wallpaper, Bubble Corner Radius & Message Font Size
        ListTile(
          key: const ValueKey<String>('appearance_wallpaper_tile'),
          leading: iconoir.MediaImage(color: activePrimary, width: 22, height: 22),
          title: Text(l10n.translate('wallpaper_title')),
          subtitle: Text(
            activeTheme.wallpaper.type == 'pattern'
                ? (activeTheme.wallpaper.patternName != null &&
                        activeTheme.wallpaper.patternName != 'none'
                    ? l10n
                        .translate('theme_wallpaper_pattern_desc')
                        .replaceAll('{pattern}', activeTheme.wallpaper.patternName!)
                    : l10n.translate('theme_wallpaper_gradient_desc'))
                : activeTheme.wallpaper.type == 'image'
                    ? l10n.translate('theme_wallpaper_photo_desc')
                    : l10n.translate('theme_wallpaper_default_desc'),
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          trailing:
              const iconoir.NavArrowRight(color: Colors.grey, width: 20, height: 20),
          onTap: () {
            Navigator.push(
              context,
              SwipeBackPageRoute(
                builder: (_) => WallpaperScreen(
                  initialWallpaper: activeTheme.wallpaper,
                ),
              ),
            );
          },
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      l10n.translate('theme_bubble_radius'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('${activeTheme.bubbleRadius.round()} px'),
                  ],
                ),
                AdaptiveSlider(
                  key: const ValueKey<String>('appearance_bubble_radius_slider'),
                  value: activeTheme.bubbleRadius.clamp(0.0, 24.0),
                  min: 0,
                  max: 24,
                  divisions: 24,
                  activeColor: activePrimary,
                  onChanged: (val) {
                    final updated = activeTheme.copyWith(bubbleRadius: val);
                    themeProvider.setActiveTheme(updated);
                    TheavThemeService().saveTheme(
                      updated,
                      saveToCloud:
                          !activeTheme.isBuiltIn || activeTheme.isCloudSaved,
                    );
                  },
                ),
                const Divider(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      l10n.translate('theme_message_font_size'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('${themeProvider.messageFontSize.round()} px'),
                  ],
                ),
                AdaptiveSlider(
                  key: const ValueKey<String>('appearance_font_size_slider'),
                  value: themeProvider.messageFontSize.clamp(12.0, 24.0),
                  min: 12,
                  max: 24,
                  divisions: 12,
                  activeColor: activePrimary,
                  onChanged: (val) {
                    themeProvider.setMessageFontSize(val.roundToDouble());
                  },
                ),
              ],
            ),
          ),
        ),

        // 7. Liquid Glass Design Controls
        if (glassProvider != null) ...[
          const SizedBox(height: 10),
          _buildLiquidGlassSection(context, glassProvider, activePrimary, l10n),
        ],
      ],
    );

    return SettingsFloatingScaffold(
      title: l10n.trOr('settings_appearance', 'Оформление'),
      actions: headerActions,
      body: listView,
    );
  }

  Widget _buildLiquidGlassSection(
    BuildContext context,
    LiquidGlassProvider provider,
    Color activePrimary,
    AppLocalizations l10n,
  ) {
    final isSupported = provider.isSupported;
    final mode = provider.mode;

    return Column(
      children: [
        ListTile(
          leading: iconoir.Spark(
            color: isSupported ? activePrimary : Colors.grey,
            width: 22,
            height: 22,
          ),
          title: Text(
            l10n.translate('settings_liquid_glass'),
            style: TextStyle(color: isSupported ? null : Colors.grey),
          ),
          subtitle: Text(
            isSupported
                ? l10n.translate('settings_liquid_glass_desc')
                : l10n.translate('settings_liquid_glass_unsupported'),
            style: TextStyle(
              fontSize: 12,
              color: isSupported ? Colors.grey[600] : Colors.grey,
            ),
          ),
          trailing: isSupported
              ? AdaptiveSwitch(
                  value: provider.enabled,
                  onChanged: (val) => provider.setMode(
                    val ? GlassMode.full : GlassMode.disabled,
                  ),
                )
              : null,
        ),
        if (isSupported)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _ThemeModeButton(
                  icon: const iconoir.Xmark(width: 20, height: 20),
                  label: l10n.translate('settings_glass_off'),
                  isSelected: mode == GlassMode.disabled,
                  onTap: () => provider.setMode(GlassMode.disabled),
                ),
                const SizedBox(width: 8),
                _ThemeModeButton(
                  icon: const iconoir.Spark(width: 20, height: 20),
                  label: l10n.translate('settings_glass_lite'),
                  isSelected: mode == GlassMode.lite,
                  onTap: () => provider.setMode(GlassMode.lite),
                ),
                const SizedBox(width: 8),
                _ThemeModeButton(
                  icon: const iconoir.Spark(width: 20, height: 20),
                  label: l10n.translate('settings_glass_full'),
                  isSelected: mode == GlassMode.full,
                  onTap: () => provider.setMode(GlassMode.full),
                ),
              ],
            ),
          ),
        if (isSupported && mode != GlassMode.disabled) ...[
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  l10n.translate('theme_glass_light_angle').replaceAll(
                        '{value}',
                        '${provider.manualLightAngle.round()}',
                      ),
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey[700],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AdaptiveSlider(
              value: provider.manualLightAngle.clamp(0.0, 360.0),
              min: 0,
              max: 360,
              divisions: 72,
              activeColor: activePrimary,
              label: '${provider.manualLightAngle.round()}°',
              onChanged: (val) => provider.setManualLightAngle(val),
            ),
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              const blurSteps = [0.0, 4.0, 8.0, 16.0, 24.0];
              int currentStepIndex = 0;
              double minDiff = double.infinity;
              for (int i = 0; i < blurSteps.length; i++) {
                final diff = (blurSteps[i] - provider.blur).abs();
                if (diff < minDiff) {
                  minDiff = diff;
                  currentStepIndex = i;
                }
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.translate('theme_glass_blur').replaceAll(
                                '{value}',
                                blurSteps[currentStepIndex].toInt().toString(),
                              ),
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey[700],
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdaptiveSlider(
                      value: currentStepIndex.toDouble(),
                      min: 0,
                      max: (blurSteps.length - 1).toDouble(),
                      divisions: blurSteps.length - 1,
                      activeColor: activePrimary,
                      label: blurSteps[currentStepIndex].toInt().toString(),
                      onChanged: (val) {
                        final idx = val.round().clamp(0, blurSteps.length - 1);
                        provider.setBlur(blurSteps[idx]);
                      },
                    ),
                  ),
                ],
              );
            },
          ),
          if (mode == GlassMode.full) ...[
            const SizedBox(height: 8),
            ListTile(
              title: Text(
                context.trOr(
                  'settings_glass_shader_blur',
                  'Шейдерное размытие (5.2)',
                ),
              ),
              subtitle: Text(
                context.trOr(
                  'settings_glass_shader_blur_desc',
                  'Однопроходный оптический иней внутри шейдера вместо классического Гаусса',
                ),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: AdaptiveSwitch(
                key: const ValueKey('settings_glass_shader_blur_switch'),
                value: provider.shaderBlur,
                onChanged: (val) => provider.setShaderBlur(val),
              ),
            ),
          ],
        ],
      ],
    );
  }

  String _formatTod(TimeOfDay tod) =>
      '${tod.hour.toString().padLeft(2, '0')}:${tod.minute.toString().padLeft(2, '0')}';

  String _themeModeLabel(ThemeMode mode, AppLocalizations l10n) {
    switch (mode) {
      case ThemeMode.light:
        return l10n.translate('theme_light');
      case ThemeMode.dark:
        return l10n.translate('theme_dark');
      case ThemeMode.system:
        return l10n.translate('theme_system');
    }
  }
}

class _AppIconEntryTile extends StatelessWidget {
  final AppIconVariant activeVariant;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _AppIconEntryTile({
    super.key,
    required this.activeVariant,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final List<AppIconVariant> teaserVariants = AppIconVariant.all
        .where((v) => v.id != activeVariant.id)
        .take(2)
        .toList();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: ShapeDecoration(
                    shape: const SquircleBorder(),
                    shadows: [
                      BoxShadow(
                        color: Colors.black
                            .withValues(alpha: isDark ? 0.35 : 0.14),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipPath(
                    clipper: const ShapeBorderClipper(
                      shape: SquircleBorder(),
                    ),
                    child: Image.asset(
                      activeVariant.assetPath,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.grey[600],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                // Overlapping mini trio hint
                SizedBox(
                  width: 50,
                  height: 28,
                  child: Stack(
                    alignment: Alignment.centerRight,
                    children: [
                      for (int i = teaserVariants.length - 1; i >= 0; i--)
                        Positioned(
                          right: (i * 14).toDouble(),
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: ShapeDecoration(
                              shape: SquircleBorder(
                                side: BorderSide(
                                  color: theme.cardColor,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            child: ClipPath(
                              clipper: const ShapeBorderClipper(
                                shape: SquircleBorder(),
                              ),
                              child: Image.asset(
                                teaserVariants[i].assetPath,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                const iconoir.NavArrowRight(
                  color: Colors.grey,
                  width: 20,
                  height: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeModeButton extends StatelessWidget {
  const _ThemeModeButton({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.primaryColor;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? primary : Colors.grey.withValues(alpha: 0.3),
              width: isSelected ? 1.5 : 0.5,
            ),
          ),
          child: Column(
            children: [
              icon,
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected
                      ? primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
