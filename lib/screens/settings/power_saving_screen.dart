import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/power_saving_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Telegram-style Power Saving screen backed by real `battery_plus` battery
/// monitoring and granular toggles for blur, animations, media autoplay,
/// haptics, and mobile screen brightness.
class PowerSavingScreen extends StatefulWidget {
  /// Optional override for mobile brightness row visibility in widget tests.
  final bool? showMobileBrightnessForTest;

  const PowerSavingScreen({
    super.key,
    this.showMobileBrightnessForTest,
  });

  @override
  State<PowerSavingScreen> createState() => _PowerSavingScreenState();
}

class _PowerSavingScreenState extends State<PowerSavingScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          Provider.of<PowerSavingProvider>(context, listen: false)
              .refreshBatteryLevel(),
        );
      }
    });
  }

  bool get _supportsBrightnessControl {
    if (widget.showMobileBrightnessForTest != null) {
      return widget.showMobileBrightnessForTest!;
    }
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  Widget _batteryGlyph(PowerSavingProvider provider, Color color, double size) {
    if (provider.isCharging) {
      return iconoir.BatteryCharging(width: size, height: size, color: color);
    }
    final level = provider.batteryLevel;
    if (level == null) {
      return provider.isActive
          ? iconoir.Leaf(width: size, height: size, color: color)
          : iconoir.BatteryFull(width: size, height: size, color: color);
    }
    if (level <= 15) {
      return iconoir.BatteryWarning(width: size, height: size, color: color);
    }
    if (level <= 35) {
      return iconoir.Battery25(width: size, height: size, color: color);
    }
    if (level <= 65) {
      return iconoir.Battery50(width: size, height: size, color: color);
    }
    if (level <= 85) {
      return iconoir.Battery75(width: size, height: size, color: color);
    }
    return iconoir.BatteryFull(width: size, height: size, color: color);
  }

  Widget _buildHeroHeader(
    BuildContext context,
    PowerSavingProvider provider,
    AppLocalizations l10n,
  ) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final settings = provider.settings;
    final isActive = provider.isActive;
    final accent = isActive ? palette.primary : palette.subtext;

    final String statusTitle;
    if (isActive) {
      statusTitle = l10n.trOr(
        'power_saving_hero_active',
        'Энергосбережение активно',
      );
    } else if (settings.mode == PowerSavingMode.auto) {
      statusTitle = l10n.trOr(
        'power_saving_hero_auto',
        'Авторежим · ниже {percent}%',
        {'percent': settings.batteryThreshold.toString()},
      );
    } else {
      statusTitle = l10n.trOr(
        'power_saving_hero_off',
        'Энергосбережение выключено',
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 14),
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: (isActive ? palette.primary : palette.onSurface)
                  .withValues(alpha: isActive ? (isDark ? 0.20 : 0.13) : 0.07),
              borderRadius: BorderRadius.circular(17),
              border: Border.all(
                color: (isActive ? palette.primary : palette.onSurface)
                    .withValues(alpha: isActive ? 0.30 : 0.10),
                width: 1.0,
              ),
            ),
            alignment: Alignment.center,
            child: isActive
                ? iconoir.Leaf(width: 26, height: 26, color: palette.primary)
                : _batteryGlyph(provider, accent, 26),
          ),
          const SizedBox(height: 12),
          Text(
            statusTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          if (provider.isBatteryAvailable) ...[
            const SizedBox(height: 6),
            Container(
              key: const ValueKey('power_saving_battery_pill'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _batteryGlyph(provider, palette.primary, 15),
                  const SizedBox(width: 6),
                  Text(
                    provider.isCharging
                        ? '${provider.batteryLevel}% · ${l10n.trOr('power_saving_battery_charging', 'Заряжается')}'
                        : l10n.trOr(
                            'power_saving_battery_level',
                            'Заряд батареи: {percent}%',
                            {'percent': provider.batteryLevel.toString()},
                          ),
                    style: TextStyle(
                      color: palette.primary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            l10n.trOr(
              'power_saving_hero_desc',
              'Автоматически отключает ресурсоёмкие эффекты и фоновое воспроизведение медиа для продления работы от батареи.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('power_saving_title'),
      body: Consumer<PowerSavingProvider>(
        builder: (context, provider, _) {
          final settings = provider.settings;
          final offLabel = l10n.trOr('power_saving_mode_off', 'Выкл');
          final alwaysLabel = l10n.trOr('power_saving_mode_always', 'Всегда');
          const thresholds = PowerSavingSettings.supportedThresholds;

          final labels = <String>[
            offLabel,
            for (final t in thresholds) '≤ $t%',
            alwaysLabel,
          ];
          final tickLabels = <String>[
            offLabel,
            for (final t in thresholds) '$t%',
            alwaysLabel,
          ];

          final modeFooter = (settings.mode == PowerSavingMode.auto &&
                  !provider.isBatteryAvailable)
              ? l10n.trOr(
                  'power_saving_mode_no_battery_footer',
                  'Датчик батареи недоступен на этом устройстве. Выберите «Всегда» для ручного включения.',
                )
              : l10n.trOr(
                  'power_saving_mode_footer',
                  'При выборе порога режим включается автоматически, когда заряд опускается ниже указанного уровня и устройство не заряжается.',
                );

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: MediaQuery.paddingOf(context).bottom + 36,
            ),
            children: [
              _buildHeroHeader(context, provider, l10n),

              // 1. Activation Mode Slider (Off / 10% / 20% / 30% / 50% / Always)
              TheavInsetGroup(
                header: l10n.trOr('power_saving_mode_header', 'Режим работы'),
                footer: modeFooter,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                    child: TheavSteppedSlider(
                      key: const ValueKey('power_saving_mode_slider'),
                      title: l10n.translate('power_saving_threshold'),
                      selectedIndex: settings.sliderStepIndex,
                      labels: labels,
                      tickLabels: tickLabels,
                      onChanged: (idx) {
                        HapticUtils.selection();
                        provider.applySliderStep(idx);
                      },
                    ),
                  ),
                ],
              ),

              // 2. Real Granular Power-Saving Optimizations
              TheavInsetGroup(
                header: l10n.trOr(
                  'power_saving_options_header',
                  'Отключать при энергосбережении',
                ),
                children: [
                  TheavListRow(
                    key: const ValueKey('power_saving_row_blur'),
                    leading: iconoir.Droplet(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.trOr(
                      'power_saving_disable_blur',
                      'Liquid Glass и размытие',
                    ),
                    subtitle: l10n.trOr(
                      'power_saving_disable_blur_desc',
                      'Отключает шейдеры стекла и размытие фона',
                    ),
                    trailing: TheavSwitch(
                      value: settings.disableBlur,
                      onChanged: (v) {
                        HapticUtils.selection();
                        provider.updateSettings(disableBlur: v);
                      },
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      provider.updateSettings(disableBlur: !settings.disableBlur);
                    },
                  ),
                  TheavListRow(
                    key: const ValueKey('power_saving_row_animations'),
                    leading: iconoir.EaseCurveControlPoints(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.trOr(
                      'power_saving_disable_animations',
                      'Анимации интерфейса',
                    ),
                    subtitle: l10n.trOr(
                      'power_saving_disable_animations_desc',
                      'Упрощает переходы, эффекты и анимации интерфейса',
                    ),
                    trailing: TheavSwitch(
                      value: settings.disableAnimations,
                      onChanged: (v) {
                        HapticUtils.selection();
                        provider.updateSettings(disableAnimations: v);
                      },
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      provider.updateSettings(
                        disableAnimations: !settings.disableAnimations,
                      );
                    },
                  ),
                  TheavListRow(
                    key: const ValueKey('power_saving_row_autoplay'),
                    leading: iconoir.MediaVideo(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.trOr(
                      'power_saving_disable_autoplay',
                      'Автовоспроизведение GIF и видео',
                    ),
                    subtitle: l10n.trOr(
                      'power_saving_disable_autoplay_desc',
                      'Запускать GIF и видео в чатах только по нажатию',
                    ),
                    trailing: TheavSwitch(
                      value: settings.disableAutoplayMedia,
                      onChanged: (v) {
                        HapticUtils.selection();
                        provider.updateSettings(disableAutoplayMedia: v);
                      },
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      provider.updateSettings(
                        disableAutoplayMedia: !settings.disableAutoplayMedia,
                      );
                    },
                  ),
                  TheavListRow(
                    key: const ValueKey('power_saving_row_vibrations'),
                    leading: iconoir.SmartphoneDevice(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.translate('power_saving_disable_vibration'),
                    subtitle:
                        l10n.translate('power_saving_disable_vibration_desc'),
                    trailing: TheavSwitch(
                      value: settings.disableVibrations,
                      onChanged: (v) {
                        HapticUtils.selection();
                        provider.updateSettings(disableVibrations: v);
                      },
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      provider.updateSettings(
                        disableVibrations: !settings.disableVibrations,
                      );
                    },
                  ),
                  if (_supportsBrightnessControl)
                    TheavListRow(
                      key: const ValueKey('power_saving_row_brightness'),
                      leading: iconoir.SunLight(
                        width: 22,
                        height: 22,
                        color: palette.primary,
                      ),
                      title: l10n.translate('power_saving_lower_brightness'),
                      subtitle:
                          l10n.translate('power_saving_lower_brightness_desc'),
                      trailing: TheavSwitch(
                        value: settings.lowerScreenBrightness,
                        onChanged: (v) {
                          HapticUtils.selection();
                          provider.updateSettings(lowerScreenBrightness: v);
                        },
                      ),
                      onTap: () {
                        HapticUtils.selection();
                        provider.updateSettings(
                          lowerScreenBrightness:
                              !settings.lowerScreenBrightness,
                        );
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
