import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/theav_theme_service.dart';
import '../../theme/theme_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/theme/theme_preview_sheet.dart';
import 'advanced_theme_colors_screen.dart';
import 'theme_editor_screen.dart';

/// Power-user appearance settings tucked away from the main [AppearanceScreen]:
/// - Advanced theme palette editor
/// - Custom theme creation
/// - `.theavtheme` import & export
/// - Liquid Glass optical tuning (light angle, blur intensity, Shader Blur 5.2)
class AppearanceAdvancedScreen extends StatelessWidget {
  const AppearanceAdvancedScreen({super.key});

  /// Imports a `.theavtheme` package and presents [ThemePreviewSheet].
  static Future<void> importTheme(BuildContext context) async {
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
          GlassToastService().show(
            context,
            l10n.translate('theme_select_theavtheme'),
            isError: true,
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
              GlassToastService().show(
                context,
                l10n.translate('theme_import_success'),
                icon: Icons.check_rounded,
              );
            }
          },
          onSaveToCloud: () async {
            await TheavThemeService().saveTheme(imported, saveToCloud: true);
            if (context.mounted) {
              await context.read<ThemeProvider>().setActiveTheme(imported);
              if (context.mounted) {
                GlassToastService().show(
                  context,
                  l10n.translate('theme_saved_in_cloud'),
                  icon: Icons.cloud_done_rounded,
                );
              }
            }
          },
        );
      }
    } catch (e) {
      if (context.mounted) {
        GlassToastService().show(
          context,
          l10n.translate('theme_import_error').replaceAll(
                '{error}',
                e.toString(),
              ),
          isError: true,
        );
      }
    }
  }

  /// Exports [themeToExport] as a `.theavtheme` package via the OS share sheet.
  static Future<void> exportTheme(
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
        GlassToastService().show(
          context,
          l10n.translate('theme_export_error').replaceAll(
                '{error}',
                e.toString(),
              ),
          isError: true,
        );
      }
    }
  }

  static Future<void> _exportActiveTheme(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeProvider = context.read<ThemeProvider>();
    final activeTheme =
        isDark ? themeProvider.activeDarkTheme : themeProvider.activeLightTheme;
    await exportTheme(context, activeTheme);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final hasGlassProvider =
        LiquidGlassProvider.maybeOf(context, listen: false) != null;

    return SettingsFloatingScaffold(
      title: l10n.trOr('appearance_advanced_title', 'Расширенные настройки'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          TheavInsetGroup(
            header: l10n.trOr(
              'appearance_advanced_themes_section',
              'Темы и цвета',
            ),
            children: [
              TheavListRow(
                key: const ValueKey<String>('appearance_advanced_colors_tile'),
                leading: iconoir.Palette(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('theme_advanced_settings'),
                subtitle: l10n.translate('theme_advanced_settings_desc'),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  final isDark =
                      Theme.of(context).brightness == Brightness.dark;
                  final tp = context.read<ThemeProvider>();
                  final activeTheme =
                      isDark ? tp.activeDarkTheme : tp.activeLightTheme;
                  Navigator.push(
                    context,
                    SwipeBackPageRoute<void>(
                      builder: (_) =>
                          AdvancedThemeColorsScreen(initialTheme: activeTheme),
                    ),
                  );
                },
              ),
              TheavListRow(
                key: const ValueKey<String>('appearance_create_theme_tile'),
                leading: iconoir.PlusCircle(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('theme_create_new'),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.push(
                    context,
                    SwipeBackPageRoute<void>(
                      builder: (_) => const ThemeEditorScreen(),
                    ),
                  );
                },
              ),
              TheavListRow(
                key: const ValueKey<String>('appearance_import_theme_tile'),
                leading: iconoir.Download(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('theme_import'),
                onTap: () {
                  HapticUtils.tap();
                  importTheme(context);
                },
              ),
              TheavListRow(
                key: const ValueKey<String>('appearance_export_theme_tile'),
                leading: iconoir.ShareAndroid(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('theme_export'),
                onTap: () {
                  HapticUtils.tap();
                  _exportActiveTheme(context);
                },
              ),
            ],
          ),
          if (hasGlassProvider) const _AdvancedGlassTuningSection(),
        ],
      ),
    );
  }
}

class _AdvancedGlassTuningSection extends StatefulWidget {
  const _AdvancedGlassTuningSection();

  @override
  State<_AdvancedGlassTuningSection> createState() =>
      _AdvancedGlassTuningSectionState();
}

class _AdvancedGlassTuningSectionState
    extends State<_AdvancedGlassTuningSection> {
  static const List<double> _blurSteps = <double>[0.0, 4.0, 8.0, 16.0, 24.0];
  static const List<String> _blurLabels = <String>['0', '4', '8', '16', '24'];

  double? _draftLightAngle;
  Timer? _angleCommitTimer;
  LiquidGlassProvider? _attachedProvider;

  @override
  void dispose() {
    _angleCommitTimer?.cancel();
    if (_draftLightAngle != null && _attachedProvider != null) {
      unawaited(
        _attachedProvider!.setManualLightAngle(
          _draftLightAngle!,
          persist: true,
        ),
      );
    }
    super.dispose();
  }

  int _closestBlurIndex(double blur) {
    int best = 0;
    double minDiff = double.infinity;
    for (int i = 0; i < _blurSteps.length; i++) {
      final diff = (_blurSteps[i] - blur).abs();
      if (diff < minDiff) {
        minDiff = diff;
        best = i;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final provider = LiquidGlassProvider.maybeOf(context, listen: false);
    if (provider == null) return const SizedBox.shrink();
    _attachedProvider = provider;

    final glassSlice = context.select<
        LiquidGlassProvider,
        (bool, GlassMode, double, double, bool)>(
      (g) => (
        g.isSupported,
        g.mode,
        g.manualLightAngle,
        g.blur,
        g.shaderBlur,
      ),
    );

    final isSupported = glassSlice.$1;
    if (!isSupported) return const SizedBox.shrink();

    final mode = glassSlice.$2;
    final currentAngle = (_draftLightAngle ?? glassSlice.$3).clamp(0.0, 360.0);
    final currentBlurIndex = _closestBlurIndex(glassSlice.$4);
    final shaderBlur = glassSlice.$5;

    if (mode == GlassMode.disabled) {
      return TheavInsetGroup(
        header: l10n.trOr(
          'appearance_advanced_glass_section',
          'Тонкая настройка Liquid Glass',
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                iconoir.Spark(
                  width: 20,
                  height: 20,
                  color: palette.subtext,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.trOr(
                      'appearance_advanced_glass_disabled_hint',
                      'Включите режим Lite или Полный на экране «Оформление», чтобы настроить освещение и размытие.',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.subtext,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return TheavInsetGroup(
      header: l10n.trOr(
        'appearance_advanced_glass_section',
        'Тонкая настройка Liquid Glass',
      ),
      dividerIndent: 16,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      l10n.translate('theme_glass_light_angle').replaceAll(
                            '{value}',
                            '${currentAngle.round()}',
                          ),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: palette.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    '${currentAngle.round()}°',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              AdaptiveSlider(
                key: const ValueKey<String>(
                  'appearance_advanced_light_angle_slider',
                ),
                value: currentAngle,
                min: 0,
                max: 360,
                divisions: 72,
                activeColor: palette.primary,
                label: '${currentAngle.round()}°',
                onChanged: (val) {
                  setState(() => _draftLightAngle = val);
                  provider.setManualLightAngle(val, persist: false);
                  _angleCommitTimer?.cancel();
                  _angleCommitTimer = Timer(
                    const Duration(milliseconds: 250),
                    () {
                      if (!mounted) return;
                      final pending = _draftLightAngle;
                      if (pending != null) {
                        _draftLightAngle = null;
                        provider.setManualLightAngle(pending, persist: true);
                      }
                    },
                  );
                },
                onChangeEnd: (val) {
                  _angleCommitTimer?.cancel();
                  _draftLightAngle = null;
                  provider.setManualLightAngle(val, persist: true);
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: TheavSteppedSlider(
            key: const ValueKey<String>('appearance_advanced_blur_slider'),
            title: l10n
                .translate('theme_glass_blur')
                .replaceAll('{value}', _blurLabels[currentBlurIndex]),
            selectedIndex: currentBlurIndex,
            labels: _blurLabels,
            activeColor: palette.primary,
            onChanged: (idx) {
              provider.setBlur(_blurSteps[idx]);
            },
          ),
        ),
        if (mode == GlassMode.full)
          TheavListRow(
            title: context.trOr(
              'settings_glass_shader_blur',
              'Шейдерное размытие (5.2)',
            ),
            subtitle: context.trOr(
              'settings_glass_shader_blur_desc',
              'Однопроходный оптический иней внутри шейдера вместо классического Гаусса',
            ),
            trailing: TheavSwitch(
              key: const ValueKey<String>('settings_glass_shader_blur_switch'),
              value: shaderBlur,
              onChanged: (val) => provider.setShaderBlur(val),
            ),
            onTap: () => provider.setShaderBlur(!shaderBlur),
          ),
      ],
    );
  }
}
