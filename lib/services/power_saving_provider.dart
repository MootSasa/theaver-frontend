import 'dart:async';
import 'dart:io' show Platform;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:theav_blur/theav_blur.dart';

import 'settings_service.dart';

/// Провайдер энергосбережения, синхронизированный с [SettingsService] и
/// реальным уровнем заряда батареи через `battery_plus`.
/// Управляет размытием Liquid Glass, анимациями, автовоспроизведением медиа,
/// тактильной отдачей и яркостью экрана на мобильных устройствах.
class PowerSavingProvider extends ChangeNotifier with WidgetsBindingObserver {
  PowerSavingProvider._internal();
  static final PowerSavingProvider instance = PowerSavingProvider._internal();
  factory PowerSavingProvider() => instance;

  final Battery _battery = Battery();
  StreamSubscription<BatteryState>? _batteryStateSub;
  Timer? _pollTimer;
  bool _observerAttached = false;
  bool _batteryMonitoringStarted = false;

  @visibleForTesting
  static bool disableBatteryPluginForTest = false;

  PowerSavingSettings _settings = PowerSavingSettings.defaults();
  bool _brightnessLowered = false;
  int? _batteryLevel;
  BatteryState? _batteryState;

  PowerSavingSettings get settings => _settings;

  /// Текущий уровень заряда батареи в процентах (`0..100`), либо `null`,
  /// если датчик батареи недоступен на текущем устройстве.
  int? get batteryLevel => _batteryLevel;

  /// Текущее состояние зарядки батареи (или `null`, если недоступно).
  BatteryState? get batteryState => _batteryState;

  /// Доступен ли датчик батареи на устройстве.
  bool get isBatteryAvailable => _batteryLevel != null;

  /// Подключено ли устройство к зарядке в данный момент.
  bool get isCharging =>
      _batteryState == BatteryState.charging ||
      _batteryState == BatteryState.connectedNotCharging ||
      _batteryState == BatteryState.full;

  /// Включён ли сейчас режим энергосбережения (фактическое активное состояние).
  bool get isActive {
    switch (_settings.mode) {
      case PowerSavingMode.off:
        return false;
      case PowerSavingMode.always:
        return true;
      case PowerSavingMode.auto:
        final level = _batteryLevel;
        if (level == null || isCharging) return false;
        return level <= _settings.batteryThreshold;
    }
  }

  /// Разрешены ли шейдеры и размытие Liquid Glass.
  bool get allowBlur => !(isActive && _settings.disableBlur);

  /// Разрешены ли сложные анимации интерфейса.
  bool get allowAnimations => !(isActive && _settings.disableAnimations);

  /// Разрешено ли автовоспроизведение GIF.
  bool get allowAutoplayGif => !(isActive && _settings.disableAutoplayMedia);

  /// Разрешено ли автовоспроизведение видео.
  bool get allowAutoplayVideo => !(isActive && _settings.disableAutoplayMedia);

  /// Разрешена ли тактильная отдача (вибрация / haptic feedback).
  bool get allowHaptics => !(isActive && _settings.disableVibrations);

  Future<void> init() async {
    _loadFromSettingsService();
    _attachLifecycleObserver();
    await _startBatteryMonitoring();
    _syncPollTimer();
    await _applyEffects();
    notifyListeners();
  }

  Future<void> reloadForUser() async {
    _loadFromSettingsService();
    _syncPollTimer();
    await _applyEffects();
    notifyListeners();
  }

  void _attachLifecycleObserver() {
    if (_observerAttached) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshBatteryLevel());
    }
  }

  Future<void> _startBatteryMonitoring() async {
    if (_batteryMonitoringStarted || disableBatteryPluginForTest) return;
    _batteryMonitoringStarted = true;
    await refreshBatteryLevel(notify: false);
    try {
      _batteryStateSub?.cancel();
      _batteryStateSub = _battery.onBatteryStateChanged.listen(
        (state) {
          final prevActive = isActive;
          final prevState = _batteryState;
          _batteryState = state;
          unawaited(
            refreshBatteryLevel(notify: false).whenComplete(() {
              if (prevActive != isActive || prevState != _batteryState) {
                unawaited(_applyEffects());
                notifyListeners();
              }
            }),
          );
        },
        onError: (_) {},
      );
    } catch (_) {
      // Desktop without battery or unsupported platform — gracefully ignored.
    }
  }

  void _syncPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (disableBatteryPluginForTest) return;
    if (_settings.mode == PowerSavingMode.auto) {
      _pollTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(refreshBatteryLevel()),
      );
    }
  }

  /// Обновляет показания уровня и состояния батареи без генерации исключений.
  Future<void> refreshBatteryLevel({bool notify = true}) async {
    if (disableBatteryPluginForTest) return;
    final prevActive = isActive;
    final prevLevel = _batteryLevel;
    final prevState = _batteryState;

    try {
      final level = await _battery.batteryLevel;
      if (level >= 0 && level <= 100) {
        _batteryLevel = level;
      }
    } catch (_) {
      // Device has no battery sensor or plugin unavailable.
    }

    try {
      _batteryState = await _battery.batteryState;
    } catch (_) {}

    if (prevActive != isActive) {
      await _applyEffects();
    }
    if (notify &&
        (prevActive != isActive ||
            prevLevel != _batteryLevel ||
            prevState != _batteryState)) {
      notifyListeners();
    }
  }

  void _loadFromSettingsService() {
    try {
      _settings = SettingsService().powerSavingSettings;
    } catch (_) {
      _settings = PowerSavingSettings.defaults();
    }
  }

  Future<void> _applyEffects() async {
    BlurConfig.enabled = allowBlur;
    await _syncScreenBrightness();
  }

  /// Применяет шаг 6-позиционного слайдера:
  /// `0 = Выкл`, `1 = 10%`, `2 = 20%`, `3 = 30%`, `4 = 50%`, `5 = Всегда`.
  Future<void> applySliderStep(int stepIndex) async {
    const thresholds = PowerSavingSettings.supportedThresholds;
    if (stepIndex <= 0) {
      await updateSettings(mode: PowerSavingMode.off);
    } else if (stepIndex > thresholds.length) {
      await updateSettings(mode: PowerSavingMode.always);
    } else {
      await updateSettings(
        mode: PowerSavingMode.auto,
        batteryThreshold: thresholds[stepIndex - 1],
      );
    }
  }

  Future<void> updateSettings({
    PowerSavingMode? mode,
    bool? powerSavingEnabled,
    int? batteryThreshold,
    bool? disableBlur,
    bool? disableAnimations,
    bool? disableAutoplayMedia,
    bool? reduceBackgroundActivity,
    bool? lowerScreenBrightness,
    bool? limitFrameRate,
    bool? disableVibrations,
    bool? disableLocationServices,
  }) async {
    final settingsService = SettingsService();
    try {
      await settingsService.updatePowerSavingSettings(
        mode: mode,
        powerSavingEnabled: powerSavingEnabled,
        batteryThreshold: batteryThreshold,
        disableBlur: disableBlur,
        disableAnimations: disableAnimations,
        disableAutoplayMedia: disableAutoplayMedia,
        reduceBackgroundActivity: reduceBackgroundActivity,
        lowerScreenBrightness: lowerScreenBrightness,
        limitFrameRate: limitFrameRate,
        disableVibrations: disableVibrations,
        disableLocationServices: disableLocationServices,
      );
      _settings = settingsService.powerSavingSettings;
    } catch (_) {
      // Fallback for isolated widget tests where SettingsService.init() wasn't run
      _settings = _settings.copyWith(
        mode: mode,
        powerSavingEnabled: powerSavingEnabled,
        batteryThreshold: batteryThreshold,
        disableBlur: disableBlur,
        disableAnimations: disableAnimations,
        disableAutoplayMedia: disableAutoplayMedia,
        reduceBackgroundActivity: reduceBackgroundActivity,
        lowerScreenBrightness: lowerScreenBrightness,
        limitFrameRate: limitFrameRate,
        disableVibrations: disableVibrations,
        disableLocationServices: disableLocationServices,
      );
    }
    _syncPollTimer();
    await _applyEffects();
    notifyListeners();
  }

  Future<void> _syncScreenBrightness() async {
    if (kIsWeb || disableBatteryPluginForTest) return;
    bool isMobile = false;
    try {
      isMobile = Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return;
    }
    if (!isMobile) return;
    final shouldLower = isActive && _settings.lowerScreenBrightness;
    if (shouldLower && !_brightnessLowered) {
      try {
        await ScreenBrightness.instance.setApplicationScreenBrightness(0.25);
        _brightnessLowered = true;
      } catch (e) {
        debugPrint('PowerSavingProvider: failed to lower brightness: $e');
      }
    } else if (!shouldLower && _brightnessLowered) {
      try {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
        _brightnessLowered = false;
      } catch (e) {
        debugPrint('PowerSavingProvider: failed to reset brightness: $e');
      }
    }
  }

  @visibleForTesting
  void setSettingsForTest(PowerSavingSettings settings) {
    _settings = settings;
    BlurConfig.enabled = allowBlur;
    notifyListeners();
  }

  @visibleForTesting
  void setBatteryStateForTest({
    int? level,
    BatteryState? state,
    bool clearLevel = false,
  }) {
    if (clearLevel) {
      _batteryLevel = null;
    } else if (level != null) {
      _batteryLevel = level;
    }
    if (state != null) {
      _batteryState = state;
    }
    BlurConfig.enabled = allowBlur;
    notifyListeners();
  }
}
