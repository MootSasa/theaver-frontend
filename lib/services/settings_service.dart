import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'glass_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Сервис для хранения и управления настройками пользователя
class SettingsService {
  SettingsService._internal();
  static final SettingsService _instance = SettingsService._internal();
  factory SettingsService() => _instance;

  late SharedPreferences _prefs;
  String? _currentUserId;

  String _k(String baseKey) {
    final uid = _currentUserId;
    if (uid != null && uid.isNotEmpty) {
      return 'u_${uid}_$baseKey';
    }
    return baseKey;
  }

  // Ключи для хранения настроек
  static const String _profileKey = 'user_profile';
  static const String _foldersKey = 'chat_folders';
  static const String _storageSettingsKey = 'storage_settings';
  static const String _powerSavingKey = 'power_saving_settings';
  static const String _liquidGlassDesignKey = 'liquid_glass_design';
  static const String _glassModeKey = 'glass_mode';
  static const String _manualLightAngleKey = 'manual_light_angle';
  static const String _glassBlurKey = 'glass_blur';
  static const String _glassShaderBlurKey = 'glass_shader_blur';
  static const String _notificationSettingsKey = 'notification_settings';
  static const String _chatNotificationSettingsKey = 'chat_notification_settings';
  static const String _sendByEnterKey = 'chat_send_by_enter';
  static const String _raiseToListenKey = 'chat_raise_to_listen';
  static const String _liveVoiceTranscriptionKey = 'chat_live_voice_transcription';
  static const String _showTranslateButtonKey = 'translate_show_button';
  static const String _translateEntireChatsKey = 'translate_entire_chats';
  static const String _doNotTranslateLangsKey = 'translate_do_not_translate_langs';
  static const String _doNotTranslateCustomKey = 'translate_do_not_translate_custom';
  static const String _inAppBrowserKey = 'chat_in_app_browser';
  static const String _quickReactionKey = 'chat_quick_reaction';
  static const String _audioInputDeviceIdKey = 'voice_audio_input_device_id';
  static const String _audioInputDeviceLabelKey = 'voice_audio_input_device_label';
  static const String _audioNoiseSuppressionKey = 'voice_audio_noise_suppression';
  static const String _audioAutoGainKey = 'voice_audio_auto_gain';
  static const String _sttEngineModeKey = 'voice_stt_engine_mode';
  static const String _sttOnDeviceServerFallbackKey =
      'voice_stt_on_device_server_fallback';
  static const String sttEngineModeServer = 'server';
  static const String sttEngineModeOnDevice = 'on_device';
  static const String defaultQuickReaction = '❤️';

  // Кэшированные данные
  UserProfile? _cachedProfile;
  List<String>? _cachedFolders;
  StorageSettings? _cachedStorageSettings;
  PowerSavingSettings? _cachedPowerSavingSettings;
  bool? _cachedLiquidGlassDesign;
  GlassMode? _cachedGlassMode;
  double? _cachedManualLightAngle;
  double? _cachedGlassBlur;
  bool? _cachedGlassShaderBlur;
  GlobalNotificationSettings? _cachedNotificationSettings;
  Map<String, ChatNotificationSettings>? _cachedChatNotificationSettings;
  final ValueNotifier<bool> sendByEnterNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<bool> raiseToListenNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<bool> liveVoiceTranscriptionNotifier =
      ValueNotifier<bool>(true);
  final ValueNotifier<bool> showTranslateButtonNotifier =
      ValueNotifier<bool>(true);
  final ValueNotifier<bool> translateEntireChatsNotifier =
      ValueNotifier<bool>(true);
  final ValueNotifier<Set<String>> doNotTranslateLanguagesNotifier =
      ValueNotifier<Set<String>>(const <String>{});
  bool _doNotTranslateCustomized = false;
  final ValueNotifier<bool> inAppBrowserNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<String> quickReactionNotifier =
      ValueNotifier<String>(defaultQuickReaction);
  final ValueNotifier<String?> audioInputDeviceIdNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<String?> audioInputDeviceLabelNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<bool> audioNoiseSuppressionNotifier =
      ValueNotifier<bool>(true);
  final ValueNotifier<bool> audioAutoGainNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<String> sttEngineModeNotifier =
      ValueNotifier<String>(sttEngineModeServer);
  final ValueNotifier<bool> sttOnDeviceServerFallbackNotifier =
      ValueNotifier<bool>(false);

  /// Инициализация сервиса
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _currentUserId = _prefs.getString('current_account_id');
    await _loadSettings();
  }

  /// Перезагрузить все настройки для указанного аккаунта
  Future<void> reloadForUser(String? userId) async {
    _currentUserId = userId;
    _cachedProfile = null;
    _cachedFolders = null;
    _cachedStorageSettings = null;
    _cachedPowerSavingSettings = null;
    _cachedLiquidGlassDesign = null;
    _cachedGlassMode = null;
    _cachedManualLightAngle = null;
    _cachedGlassBlur = null;
    _cachedGlassShaderBlur = null;
    _cachedGlassShaderBlur = null;
    _cachedNotificationSettings = null;
    _cachedChatNotificationSettings = null;
    await _loadSettings();
  }

  /// Copies pre-login device onboarding glass & shader appearance settings into
  /// the authenticated user's namespace if that user has no saved overrides yet.
  Future<void> adoptDeviceOnboardingAppearanceIfUnset(String userId) async {
    if (userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    String userKey(String base) => 'u_${userId}_$base';

    if (!prefs.containsKey(userKey(_glassModeKey)) &&
        prefs.containsKey(_glassModeKey)) {
      final modeIdx = prefs.getInt(_glassModeKey);
      if (modeIdx != null) {
        await prefs.setInt(userKey(_glassModeKey), modeIdx);
      }
    }
    for (final boolKey in [_liquidGlassDesignKey, _glassShaderBlurKey]) {
      if (!prefs.containsKey(userKey(boolKey)) && prefs.containsKey(boolKey)) {
        final v = prefs.getBool(boolKey);
        if (v != null) {
          await prefs.setBool(userKey(boolKey), v);
        }
      }
    }
    for (final dblKey in [_glassBlurKey, _manualLightAngleKey]) {
      if (!prefs.containsKey(userKey(dblKey)) && prefs.containsKey(dblKey)) {
        final v = prefs.getDouble(dblKey);
        if (v != null) {
          await prefs.setDouble(userKey(dblKey), v);
        }
      }
    }
  }

  Future<void> _migrateLegacyKeysIfNeeded() async {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) return;
    final claimedBy = _prefs.getString('legacy_settings_claimed_by');
    if (claimedBy != null && claimedBy.isNotEmpty) return;

    const legacyStringKeys = [
      _profileKey,
      _foldersKey,
      _storageSettingsKey,
      _powerSavingKey,
      _notificationSettingsKey,
      _chatNotificationSettingsKey,
    ];
    for (final k in legacyStringKeys) {
      if (!_prefs.containsKey(_k(k)) && _prefs.containsKey(k)) {
        final v = _prefs.getString(k);
        if (v != null) await _prefs.setString(_k(k), v);
      }
    }
    const legacyBoolKeys = [
      _liquidGlassDesignKey,
      _sendByEnterKey,
      _raiseToListenKey,
      'storage_settings_v2_manual_default',
    ];
    for (final k in legacyBoolKeys) {
      if (!_prefs.containsKey(_k(k)) && _prefs.containsKey(k)) {
        final v = _prefs.getBool(k);
        if (v != null) await _prefs.setBool(_k(k), v);
      }
    }
    if (!_prefs.containsKey(_k(_glassModeKey)) && _prefs.containsKey(_glassModeKey)) {
      final v = _prefs.getInt(_glassModeKey);
      if (v != null) await _prefs.setInt(_k(_glassModeKey), v);
    }
    for (final k in [_manualLightAngleKey, _glassBlurKey]) {
      if (!_prefs.containsKey(_k(k)) && _prefs.containsKey(k)) {
        final v = _prefs.getDouble(k);
        if (v != null) await _prefs.setDouble(_k(k), v);
      }
    }
    await _prefs.setString('legacy_settings_claimed_by', uid);
  }

  Future<void> _loadSettings() async {
    await _migrateLegacyKeysIfNeeded();

    // Загрузка профиля
    final profileJson = _prefs.getString(_k(_profileKey));
    if (profileJson != null) {
      _cachedProfile = UserProfile.fromJson(jsonDecode(profileJson));
    }

    // Загрузка папок
    final foldersJson = _prefs.getString(_k(_foldersKey));
    if (foldersJson != null) {
      _cachedFolders = List<String>.from(jsonDecode(foldersJson));
    } else {
      _cachedFolders = ['Work', 'Family', 'Friends', 'Acquaintances'];
    }

    // Загрузка настроек хранилища
    final storageV2Key = _k('storage_settings_v2_manual_default');
    final migratedToManualDefault = _prefs.getBool(storageV2Key) ?? false;
    final storageJson = _prefs.getString(_k(_storageSettingsKey));
    if (storageJson != null && migratedToManualDefault) {
      _cachedStorageSettings = StorageSettings.fromJson(jsonDecode(storageJson));
    } else {
      _cachedStorageSettings = StorageSettings.defaults();
      if (!migratedToManualDefault) {
        await _prefs.setBool(storageV2Key, true);
        if (storageJson != null) {
          await _prefs.setString(
            _k(_storageSettingsKey),
            jsonEncode(_cachedStorageSettings!.toJson()),
          );
        }
      }
    }

    // Загрузка настроек энергосбережения
    final powerSavingJson = _prefs.getString(_k(_powerSavingKey));
    if (powerSavingJson != null) {
      _cachedPowerSavingSettings = PowerSavingSettings.fromJson(jsonDecode(powerSavingJson));
    } else {
      _cachedPowerSavingSettings = PowerSavingSettings.defaults();
    }

    // Загрузка настройки Liquid Glass дизайна
    _cachedLiquidGlassDesign = _prefs.getBool(_k(_liquidGlassDesignKey)) ?? false;

    // Загрузка режима стекла (новый формат)
    final glassModeIndex = _prefs.getInt(_k(_glassModeKey));
    if (glassModeIndex != null && glassModeIndex >= 0 && glassModeIndex < GlassMode.values.length) {
      _cachedGlassMode = GlassMode.values[glassModeIndex];
    } else if (_cachedLiquidGlassDesign == true) {
      // Миграция со старого формата: если был включён — ставим full
      _cachedGlassMode = GlassMode.full;
    } else {
      _cachedGlassMode = GlassMode.disabled;
    }

    _cachedManualLightAngle = _prefs.getDouble(_k(_manualLightAngleKey)) ?? 62.0;
    _cachedGlassBlur = _prefs.getDouble(_k(_glassBlurKey)) ?? 8.0;
    _cachedGlassShaderBlur = _prefs.getBool(_k(_glassShaderBlurKey)) ?? true;

    // Загрузка глобальных настроек уведомлений
    final notifJson = _prefs.getString(_k(_notificationSettingsKey));
    if (notifJson != null) {
      _cachedNotificationSettings = GlobalNotificationSettings.fromJson(jsonDecode(notifJson));
    } else {
      _cachedNotificationSettings = GlobalNotificationSettings.defaults();
    }

    // Загрузка per-chat настроек уведомлений
    final chatNotifJson = _prefs.getString(_k(_chatNotificationSettingsKey));
    if (chatNotifJson != null) {
      final Map<String, dynamic> decoded = jsonDecode(chatNotifJson);
      _cachedChatNotificationSettings = decoded.map(
        (key, value) => MapEntry(key, ChatNotificationSettings.fromJson(value as Map<String, dynamic>)),
      );
    } else {
      _cachedChatNotificationSettings = {};
    }

    sendByEnterNotifier.value = _prefs.getBool(_k(_sendByEnterKey)) ?? true;
    raiseToListenNotifier.value = _prefs.getBool(_k(_raiseToListenKey)) ?? true;
    liveVoiceTranscriptionNotifier.value =
        _prefs.getBool(_k(_liveVoiceTranscriptionKey)) ?? true;
    showTranslateButtonNotifier.value =
        _prefs.getBool(_k(_showTranslateButtonKey)) ?? true;
    translateEntireChatsNotifier.value =
        _prefs.getBool(_k(_translateEntireChatsKey)) ?? true;
    _doNotTranslateCustomized =
        _prefs.getBool(_k(_doNotTranslateCustomKey)) ?? false;
    final savedDoNotTranslate =
        _prefs.getStringList(_k(_doNotTranslateLangsKey)) ?? const <String>[];
    doNotTranslateLanguagesNotifier.value = savedDoNotTranslate
        .map((e) => e.trim().toLowerCase().split(RegExp(r'[-_]')).first)
        .where((e) => e.isNotEmpty)
        .toSet();
    inAppBrowserNotifier.value = _prefs.getBool(_k(_inAppBrowserKey)) ?? true;
    final savedQuickReaction = _prefs.getString(_k(_quickReactionKey))?.trim();
    quickReactionNotifier.value =
        (savedQuickReaction != null && savedQuickReaction.isNotEmpty)
            ? savedQuickReaction
            : defaultQuickReaction;

    // Hardware audio input preferences are device-scoped (not account-scoped).
    final savedMicId = _prefs.getString(_audioInputDeviceIdKey)?.trim();
    final savedMicLabel = _prefs.getString(_audioInputDeviceLabelKey)?.trim();
    audioInputDeviceIdNotifier.value =
        (savedMicId != null && savedMicId.isNotEmpty) ? savedMicId : null;
    audioInputDeviceLabelNotifier.value =
        (savedMicLabel != null && savedMicLabel.isNotEmpty)
            ? savedMicLabel
            : null;
    audioNoiseSuppressionNotifier.value =
        _prefs.getBool(_audioNoiseSuppressionKey) ?? true;
    audioAutoGainNotifier.value = _prefs.getBool(_audioAutoGainKey) ?? true;
    final savedSttMode = _prefs.getString(_sttEngineModeKey)?.trim();
    sttEngineModeNotifier.value = savedSttMode == sttEngineModeOnDevice
        ? sttEngineModeOnDevice
        : sttEngineModeServer;
    sttOnDeviceServerFallbackNotifier.value =
        _prefs.getBool(_sttOnDeviceServerFallbackKey) ?? false;
  }

  // ============ Профиль ============

  /// Получить профиль пользователя
  UserProfile? get userProfile => _cachedProfile;

  /// Сохранить профиль пользователя
  Future<void> saveUserProfile(UserProfile profile) async {
    _cachedProfile = profile;
    await _prefs.setString(_k(_profileKey), jsonEncode(profile.toJson()));
  }

  /// Обновить профиль с сервера
  Future<void> updateProfileFromServer(Map<String, dynamic> userData) async {
    final profile = UserProfile.fromJson(userData);
    await saveUserProfile(profile);
  }

  // ============ Папки чатов ============

  /// Получить список папок
  List<String> get folders => _cachedFolders ?? [];

  /// Сохранить список папок
  Future<void> saveFolders(List<String> folders) async {
    _cachedFolders = folders;
    await _prefs.setString(_k(_foldersKey), jsonEncode(folders));
  }

  /// Добавить папку
  Future<void> addFolder(String folderName) async {
    _cachedFolders ??= [];
    if (!_cachedFolders!.contains(folderName)) {
      _cachedFolders!.add(folderName);
      await _prefs.setString(_k(_foldersKey), jsonEncode(_cachedFolders));
    }
  }

  /// Переименовать папку
  Future<void> renameFolder(String oldName, String newName) async {
    if (_cachedFolders == null) return;
    final index = _cachedFolders!.indexOf(oldName);
    if (index != -1) {
      _cachedFolders![index] = newName;
      await _prefs.setString(_k(_foldersKey), jsonEncode(_cachedFolders));
    }
  }

  /// Удалить папку
  Future<void> removeFolder(String folderName) async {
    if (_cachedFolders == null) return;
    _cachedFolders!.remove(folderName);
    await _prefs.setString(_k(_foldersKey), jsonEncode(_cachedFolders));
  }

  // ============ Настройки хранилища ============

  /// Получить настройки хранилища
  StorageSettings get storageSettings => _cachedStorageSettings ?? StorageSettings.defaults();

  /// Сохранить настройки хранилища
  Future<void> saveStorageSettings(StorageSettings settings) async {
    _cachedStorageSettings = settings;
    await _prefs.setString(_k(_storageSettingsKey), jsonEncode(settings.toJson()));
  }

  /// Обновить отдельные настройки автозагрузки
  Future<void> updateAutoDownloadSettings({
    bool? photosWifi,
    bool? videosWifi,
    bool? filesWifi,
    bool? audioWifi,
    bool? photosCellular,
    bool? videosCellular,
    bool? filesCellular,
    bool? audioCellular,
    bool? photosRoaming,
    bool? videosRoaming,
    bool? filesRoaming,
    bool? audioRoaming,
  }) async {
    final current = storageSettings;
    final updated = current.copyWith(
      autoDownloadPhotosOnWifi: photosWifi,
      autoDownloadVideosOnWifi: videosWifi,
      autoDownloadFilesOnWifi: filesWifi,
      autoDownloadAudioOnWifi: audioWifi,
      autoDownloadPhotosOnCellular: photosCellular,
      autoDownloadVideosOnCellular: videosCellular,
      autoDownloadFilesOnCellular: filesCellular,
      autoDownloadAudioOnCellular: audioCellular,
      autoDownloadPhotosOnRoaming: photosRoaming,
      autoDownloadVideosOnRoaming: videosRoaming,
      autoDownloadFilesOnRoaming: filesRoaming,
      autoDownloadAudioOnRoaming: audioRoaming,
    );
    await saveStorageSettings(updated);
  }

  /// Обновить путь для загрузок (null сбрасывает на системную папку по умолчанию)
  Future<void> updateDownloadPath(String? downloadPath) async {
    final current = storageSettings;
    final updated = downloadPath == null
        ? current.copyWith(clearDownloadPath: true)
        : current.copyWith(downloadPath: downloadPath);
    await saveStorageSettings(updated);
  }

  /// Сбросить настройки автозагрузки к значениям по умолчанию
  Future<void> resetAutoDownloadSettings() async {
    final current = storageSettings;
    final defaults = StorageSettings.defaults();
    await saveStorageSettings(
      current.copyWith(
        autoDownloadPhotosOnWifi: defaults.autoDownloadPhotosOnWifi,
        autoDownloadVideosOnWifi: defaults.autoDownloadVideosOnWifi,
        autoDownloadFilesOnWifi: defaults.autoDownloadFilesOnWifi,
        autoDownloadAudioOnWifi: defaults.autoDownloadAudioOnWifi,
        autoDownloadPhotosOnCellular: defaults.autoDownloadPhotosOnCellular,
        autoDownloadVideosOnCellular: defaults.autoDownloadVideosOnCellular,
        autoDownloadFilesOnCellular: defaults.autoDownloadFilesOnCellular,
        autoDownloadAudioOnCellular: defaults.autoDownloadAudioOnCellular,
        autoDownloadPhotosOnRoaming: defaults.autoDownloadPhotosOnRoaming,
        autoDownloadVideosOnRoaming: defaults.autoDownloadVideosOnRoaming,
        autoDownloadFilesOnRoaming: defaults.autoDownloadFilesOnRoaming,
        autoDownloadAudioOnRoaming: defaults.autoDownloadAudioOnRoaming,
        wifiProfile: defaults.wifiProfile,
        cellularProfile: defaults.cellularProfile,
        roamingProfile: defaults.roamingProfile,
      ),
    );
  }

  // ============ Настройки энергосбережения ============

  /// Получить настройки энергосбережения
  PowerSavingSettings get powerSavingSettings => _cachedPowerSavingSettings ?? PowerSavingSettings.defaults();

  /// Сохранить настройки энергосбережения
  Future<void> savePowerSavingSettings(PowerSavingSettings settings) async {
    _cachedPowerSavingSettings = settings;
    await _prefs.setString(_k(_powerSavingKey), jsonEncode(settings.toJson()));
  }

  /// Обновить настройки энергосбережения
  Future<void> updatePowerSavingSettings({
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
    final current = powerSavingSettings;
    final updated = current.copyWith(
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
    await savePowerSavingSettings(updated);
  }

  // ============ Liquid Glass дизайн ============

  /// Проверяет, поддерживает ли текущая платформа Liquid Glass
  /// Доступно на всех платформах (Android, iOS, macOS, Windows, Linux и Web)
  static bool get isLiquidGlassSupported => true;

  /// Получить настройку Liquid Glass дизайна (устаревший, для совместимости)
  bool get liquidGlassDesign => _cachedLiquidGlassDesign ?? false;

  /// Получить режим стекла
  GlassMode get glassMode => _cachedGlassMode ?? GlassMode.disabled;

  /// Сохранить режим стекла
  Future<void> saveGlassMode(GlassMode mode) async {
    _cachedGlassMode = mode;
    _cachedLiquidGlassDesign = mode != GlassMode.disabled;
    await _prefs.setInt(_k(_glassModeKey), mode.index);
    await _prefs.setBool(_k(_liquidGlassDesignKey), mode != GlassMode.disabled);
  }

  /// Сохранить настройку Liquid Glass дизайна (устаревший, для совместимости)
  Future<void> saveLiquidGlassDesign(bool enabled) async {
    _cachedLiquidGlassDesign = enabled;
    _cachedGlassMode = enabled ? GlassMode.full : GlassMode.disabled;
    await _prefs.setBool(_k(_liquidGlassDesignKey), enabled);
    await _prefs.setInt(_k(_glassModeKey), _cachedGlassMode!.index);
  }

  /// Получить значение угла освещения при ручной настройке (в градусах)
  double get manualLightAngle => _cachedManualLightAngle ?? 62.0;

  /// Сохранить значение угла освещения при ручной настройке (в градусах)
  Future<void> saveManualLightAngle(double angle) async {
    _cachedManualLightAngle = angle;
    await _prefs.setDouble(_k(_manualLightAngleKey), angle);
  }

  /// Получить степень размытия стекла (блюр)
  double get glassBlur => _cachedGlassBlur ?? 8.0;

  /// Сохранить степень размытия стекла (блюр)
  Future<void> saveGlassBlur(double blur) async {
    _cachedGlassBlur = blur;
    await _prefs.setDouble(_k(_glassBlurKey), blur);
  }

  /// Использовать ли однопроходное шейдерное размытие (5.2.0) вместо Гаусса движка
  bool get glassShaderBlur => _cachedGlassShaderBlur ?? true;

  /// Сохранить выбор метода размытия стекла (шейдер / классический Гаусс)
  Future<void> saveGlassShaderBlur(bool enabled) async {
    _cachedGlassShaderBlur = enabled;
    await _prefs.setBool(_k(_glassShaderBlurKey), enabled);
  }

  // ============ Глобальные настройки уведомлений ============

  /// Получить глобальные настройки уведомлений
  GlobalNotificationSettings get notificationSettings =>
      _cachedNotificationSettings ?? GlobalNotificationSettings.defaults();

  /// Сохранить глобальные настройки уведомлений
  Future<void> saveNotificationSettings(GlobalNotificationSettings settings) async {
    _cachedNotificationSettings = settings;
    await _prefs.setString(_k(_notificationSettingsKey), jsonEncode(settings.toJson()));
  }

  // ============ Per-chat настройки уведомлений ============

  /// Получить per-chat настройки уведомлений
  ChatNotificationSettings? getChatNotificationSettings(String chatId) {
    return _cachedChatNotificationSettings?[chatId];
  }

  /// Получить все per-chat настройки уведомлений
  Map<String, ChatNotificationSettings> get allChatNotificationSettings =>
      _cachedChatNotificationSettings ?? {};

  /// Сохранить per-chat настройки уведомлений
  Future<void> saveChatNotificationSettings(String chatId, ChatNotificationSettings settings) async {
    _cachedChatNotificationSettings ??= {};
    _cachedChatNotificationSettings![chatId] = settings;
    await _prefs.setString(
      _k(_chatNotificationSettingsKey),
      jsonEncode(_cachedChatNotificationSettings!.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  /// Удалить per-chat настройки уведомлений (вернуть к глобальным)
  Future<void> removeChatNotificationSettings(String chatId) async {
    _cachedChatNotificationSettings?.remove(chatId);
    final data = _cachedChatNotificationSettings ?? {};
    await _prefs.setString(
      _k(_chatNotificationSettingsKey),
      jsonEncode(data.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  /// Сбросить все per-chat настройки уведомлений
  Future<void> resetAllChatNotificationSettings() async {
    _cachedChatNotificationSettings = {};
    await _prefs.remove(_k(_chatNotificationSettingsKey));
  }

  /// Получить эффективные настройки для чата (per-chat или глобальные)
  EffectiveChatSettings getEffectiveChatSettings(
    String chatId, {
    String? chatType,
  }) {
    final global = notificationSettings;
    final chat = getChatNotificationSettings(chatId);

    final bool catNotifications;
    final bool catPreview;
    final bool catSound;
    final String? catSoundUri;
    final VibrationPattern catVibration;

    switch (chatType) {
      case 'private':
        catNotifications = global.privateChatNotifications;
        catPreview = global.privateChatPreview && global.contentPreview;
        catSound = global.privateChatSound;
        catSoundUri = global.privateChatSoundUri;
        catVibration = global.privateChatVibration;
        break;
      case 'group':
      case 'supergroup':
        catNotifications = global.groupChatNotifications;
        catPreview = global.groupChatPreview && global.contentPreview;
        catSound = global.groupChatSound;
        catSoundUri = global.groupChatSoundUri;
        catVibration = global.groupChatVibration;
        break;
      case 'channel':
        catNotifications = global.channelNotifications;
        catPreview = global.channelPreview && global.contentPreview;
        catSound = global.channelSound;
        catSoundUri = global.channelSoundUri;
        catVibration = global.channelVibration;
        break;
      default:
        catNotifications = true;
        catPreview = global.contentPreview;
        catSound = true;
        catSoundUri = null;
        catVibration = VibrationPattern.default_;
        break;
    }

    final globalKws =
        global.keywordsNotifications ? global.globalKeywords : const <String>[];

    if (chat == null) {
      return EffectiveChatSettings(
        muteState: catNotifications ? MuteState.notMuted : MuteState.muted,
        previewEnabled: catPreview,
        soundEnabled: catSound,
        soundUri: catSoundUri,
        vibration: catVibration,
        mentionsOnly: false,
        keywords: globalKws,
      );
    }

    var effectiveMute = chat.muteState;
    if (effectiveMute == MuteState.default_) {
      effectiveMute = catNotifications ? MuteState.notMuted : MuteState.muted;
    } else if (effectiveMute == MuteState.mutedUntil &&
        chat.muteUntil != null &&
        chat.muteUntil!.isBefore(DateTime.now())) {
      effectiveMute = catNotifications ? MuteState.notMuted : MuteState.muted;
    }

    final mergedKeywords = <String>{
      ...globalKws,
      ...chat.keywords,
    }.toList();

    return EffectiveChatSettings(
      muteState: effectiveMute,
      previewEnabled: chat.previewEnabled ?? catPreview,
      soundEnabled: chat.soundEnabled ?? catSound,
      soundUri: (chat.soundUri != null && chat.soundUri!.isNotEmpty)
          ? chat.soundUri
          : catSoundUri,
      vibration: chat.vibration ?? catVibration,
      mentionsOnly: chat.mentionsOnly,
      keywords: mergedKeywords,
    );
  }

  // ============ Клавиатура и отправка (ПК) ============

  /// Отправлять ли сообщение по нажатию Enter (иначе — по Ctrl+Enter)
  bool get sendByEnter => sendByEnterNotifier.value;

  /// Сохранить режим отправки по Enter / Ctrl+Enter
  Future<void> setSendByEnter(bool value) async {
    sendByEnterNotifier.value = value;
    try {
      await _prefs.setBool(_k(_sendByEnterKey), value);
    } catch (_) {}
  }

  /// Поднести к уху для прослушивания голосовых сообщений через разговорный динамик
  bool get raiseToListen => raiseToListenNotifier.value;

  /// Сохранить настройку «Поднести для прослушивания»
  Future<void> setRaiseToListen(bool value) async {
    raiseToListenNotifier.value = value;
    try {
      await _prefs.setBool(_k(_raiseToListenKey), value);
    } catch (_) {}
  }

  /// Показывать живую расшифровку речи во время записи голосового сообщения
  bool get liveVoiceTranscription => liveVoiceTranscriptionNotifier.value;

  /// Сохранить настройку «Живая расшифровка при записи»
  Future<void> setLiveVoiceTranscription(bool value) async {
    liveVoiceTranscriptionNotifier.value = value;
    try {
      await _prefs.setBool(_k(_liveVoiceTranscriptionKey), value);
    } catch (_) {}
  }

  /// Показывать кнопку «Перевести» в контекстном меню сообщений
  bool get showTranslateButton => showTranslateButtonNotifier.value;

  Future<void> setShowTranslateButton(bool value) async {
    showTranslateButtonNotifier.value = value;
    try {
      await _prefs.setBool(_k(_showTranslateButtonKey), value);
    } catch (_) {}
  }

  /// Предлагать и включать перевод чатов целиком (баннер в иностранных чатах)
  bool get translateEntireChats => translateEntireChatsNotifier.value;

  Future<void> setTranslateEntireChats(bool value) async {
    translateEntireChatsNotifier.value = value;
    try {
      await _prefs.setBool(_k(_translateEntireChatsKey), value);
    } catch (_) {}
  }

  /// Эффективный набор языков «Не переводить» для текущего языка интерфейса.
  /// Пока пользователь не редактировал список вручную, туда автоматически входит [activeUiLang].
  Set<String> effectiveDoNotTranslateLanguages(String activeUiLang) {
    final normUi =
        activeUiLang.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    final saved = doNotTranslateLanguagesNotifier.value;
    if (!_doNotTranslateCustomized && saved.isEmpty) {
      return normUi.isNotEmpty ? {normUi} : const <String>{};
    }
    return Set<String>.from(saved);
  }

  Future<void> setDoNotTranslateLanguages(Set<String> languages) async {
    final normalized = languages
        .map((e) => e.trim().toLowerCase().split(RegExp(r'[-_]')).first)
        .where((e) => e.isNotEmpty)
        .toSet();
    _doNotTranslateCustomized = true;
    doNotTranslateLanguagesNotifier.value = normalized;
    try {
      await _prefs.setBool(_k(_doNotTranslateCustomKey), true);
      await _prefs.setStringList(
          _k(_doNotTranslateLangsKey), normalized.toList()..sort());
    } catch (_) {}
  }

  Future<void> addDoNotTranslateLanguage(
    String langCode, {
    required String activeUiLang,
  }) async {
    final norm = langCode.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    if (norm.isEmpty) return;
    final next = effectiveDoNotTranslateLanguages(activeUiLang)..add(norm);
    await setDoNotTranslateLanguages(next);
  }

  Future<void> toggleDoNotTranslateLanguage(
    String langCode, {
    required String activeUiLang,
  }) async {
    final norm = langCode.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    if (norm.isEmpty) return;
    final next = effectiveDoNotTranslateLanguages(activeUiLang);
    if (!next.remove(norm)) {
      next.add(norm);
    }
    await setDoNotTranslateLanguages(next);
  }

  /// Открывать ли внешние веб-ссылки во встроенном браузере Theaver по умолчанию
  bool get inAppBrowser => inAppBrowserNotifier.value;

  /// Сохранить настройку способа открытия ссылок
  Future<void> setInAppBrowser(bool value) async {
    inAppBrowserNotifier.value = value;
    try {
      await _prefs.setBool(_k(_inAppBrowserKey), value);
    } catch (_) {}
  }

  /// Выбранная пользователем быстрая реакция по двойному тапу (эмодзи или `custom:<id>`).
  String get quickReaction => quickReactionNotifier.value;

  /// Сохранить быструю реакцию пользователя.
  Future<void> setQuickReaction(String emoji) async {
    final trimmed = emoji.trim();
    final effective = trimmed.isNotEmpty ? trimmed : defaultQuickReaction;
    quickReactionNotifier.value = effective;
    try {
      await _prefs.setString(_k(_quickReactionKey), effective);
    } catch (_) {}
  }

  /// Выбранный ID микрофона (null = встроенный микрофон устройства без BT HFP/SCO).
  String? get audioInputDeviceId => audioInputDeviceIdNotifier.value;

  /// Отображаемое имя выбранного микрофона (null = микрофон устройства по умолчанию).
  String? get audioInputDeviceLabel => audioInputDeviceLabelNotifier.value;

  /// Сохранить выбранный микрофон (передайте null, чтобы сбросить на микрофон устройства).
  Future<void> setAudioInputDevice({String? id, String? label}) async {
    final cleanId = id?.trim();
    final cleanLabel = label?.trim();
    final effectiveId = (cleanId != null && cleanId.isNotEmpty) ? cleanId : null;
    final effectiveLabel =
        (effectiveId != null && cleanLabel != null && cleanLabel.isNotEmpty)
            ? cleanLabel
            : null;
    audioInputDeviceIdNotifier.value = effectiveId;
    audioInputDeviceLabelNotifier.value = effectiveLabel;
    try {
      if (effectiveId == null) {
        await _prefs.remove(_audioInputDeviceIdKey);
        await _prefs.remove(_audioInputDeviceLabelKey);
      } else {
        await _prefs.setString(_audioInputDeviceIdKey, effectiveId);
        if (effectiveLabel != null) {
          await _prefs.setString(_audioInputDeviceLabelKey, effectiveLabel);
        } else {
          await _prefs.remove(_audioInputDeviceLabelKey);
        }
      }
    } catch (_) {}
  }

  /// Шумоподавление при записи голосовых, кружков и в звонках.
  bool get audioNoiseSuppression => audioNoiseSuppressionNotifier.value;

  Future<void> setAudioNoiseSuppression(bool value) async {
    audioNoiseSuppressionNotifier.value = value;
    try {
      await _prefs.setBool(_audioNoiseSuppressionKey, value);
    } catch (_) {}
  }

  /// Автоматическая регулировка усиления (AGC) при записи и в звонках.
  bool get audioAutoGain => audioAutoGainNotifier.value;

  Future<void> setAudioAutoGain(bool value) async {
    audioAutoGainNotifier.value = value;
    try {
      await _prefs.setBool(_audioAutoGainKey, value);
    } catch (_) {}
  }

  /// Режим расшифровки речи: `'on_device'` (локально) или `'server'` (облачно).
  String get sttEngineMode => sttEngineModeNotifier.value;

  bool get isOnDeviceSttEnabled =>
      sttEngineModeNotifier.value == sttEngineModeOnDevice;

  Future<void> setSttEngineMode(String mode) async {
    final normalized = mode == sttEngineModeOnDevice
        ? sttEngineModeOnDevice
        : sttEngineModeServer;
    sttEngineModeNotifier.value = normalized;
    try {
      await _prefs.setString(_sttEngineModeKey, normalized);
    } catch (_) {}
  }

  /// Разрешить ли автоматический резервный запрос на сервер, если в режиме
  /// «На устройстве» языковой пакет для обнаруженного языка ещё не скачан.
  /// По умолчанию `false` (строгая приватность).
  bool get sttOnDeviceServerFallback => sttOnDeviceServerFallbackNotifier.value;

  Future<void> setSttOnDeviceServerFallback(bool value) async {
    sttOnDeviceServerFallbackNotifier.value = value;
    try {
      await _prefs.setBool(_sttOnDeviceServerFallbackKey, value);
    } catch (_) {}
  }

  /// Очистить все настройки (при выходе из аккаунта)
  Future<void> clearAllSettings() async {
    _cachedProfile = null;
    _cachedFolders = null;
    _cachedStorageSettings = null;
    _cachedPowerSavingSettings = null;
    _cachedLiquidGlassDesign = null;
    _cachedGlassMode = null;
    _cachedManualLightAngle = null;
    _cachedGlassBlur = null;
    _cachedGlassShaderBlur = null;
    _cachedGlassShaderBlur = null;
    _cachedNotificationSettings = null;
    _cachedChatNotificationSettings = null;
    sendByEnterNotifier.value = true;
    raiseToListenNotifier.value = true;
    liveVoiceTranscriptionNotifier.value = true;
    showTranslateButtonNotifier.value = true;
    translateEntireChatsNotifier.value = true;
    _doNotTranslateCustomized = false;
    doNotTranslateLanguagesNotifier.value = const <String>{};
    inAppBrowserNotifier.value = true;
    await _prefs.remove(_k(_profileKey));
    await _prefs.remove(_k(_foldersKey));
    await _prefs.remove(_k(_storageSettingsKey));
    await _prefs.remove(_k(_powerSavingKey));
    await _prefs.remove(_k(_liquidGlassDesignKey));
    await _prefs.remove(_k(_glassModeKey));
    await _prefs.remove(_k(_manualLightAngleKey));
    await _prefs.remove(_k(_glassBlurKey));
    await _prefs.remove(_k(_glassShaderBlurKey));
    await _prefs.remove(_k(_notificationSettingsKey));
    await _prefs.remove(_k(_chatNotificationSettingsKey));
    await _prefs.remove(_k(_sendByEnterKey));
    await _prefs.remove(_k(_raiseToListenKey));
    await _prefs.remove(_k(_liveVoiceTranscriptionKey));
    await _prefs.remove(_k(_showTranslateButtonKey));
    await _prefs.remove(_k(_translateEntireChatsKey));
    await _prefs.remove(_k(_doNotTranslateLangsKey));
    await _prefs.remove(_k(_doNotTranslateCustomKey));
    await _prefs.remove(_k(_inAppBrowserKey));
  }
}

/// Модель профиля пользователя
class UserProfile {
  final String name;
  final String surname;
  final String username;
  final String email;
  final String phone;
  final String? avatarUrl;

  UserProfile({
    required this.name,
    required this.surname,
    required this.username,
    required this.email,
    required this.phone,
    this.avatarUrl,
  });

  UserProfile copyWith({
    String? name,
    String? surname,
    String? username,
    String? email,
    String? phone,
    String? avatarUrl,
  }) {
    return UserProfile(
      name: name ?? this.name,
      surname: surname ?? this.surname,
      username: username ?? this.username,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      avatarUrl: avatarUrl ?? this.avatarUrl,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'surname': surname,
      'username': username,
      'email': email,
      'phone': phone,
      if (avatarUrl != null) 'avatar_url': avatarUrl,
    };
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      name: json['name'] ?? json['display_name'] ?? '',
      surname: json['surname'] ?? '',
      username: json['username'] ?? '',
      email: json['email'] ?? '',
      phone: json['phone'] ?? '',
      avatarUrl: json['avatar_url'] ?? json['avatarUrl'],
    );
  }
}

/// Гранулированное правило автозагрузки для одного типа медиа внутри сети.
class AutoDownloadRule {
  final bool enabled;
  final bool privateChats;
  final bool groups;
  final bool channels;

  /// Максимальный размер файла в мегабайтах (`0` = без лимита).
  final int maxSizeMb;

  const AutoDownloadRule({
    this.enabled = false,
    this.privateChats = true,
    this.groups = true,
    this.channels = true,
    this.maxSizeMb = 10,
  });

  bool allowsChatType(String? chatType) {
    if (!enabled) return false;
    switch ((chatType ?? '').toLowerCase()) {
      case 'private':
      case 'saved':
      case 'system':
        return privateChats;
      case 'group':
      case 'supergroup':
        return groups;
      case 'channel':
        return channels;
      default:
        return privateChats || groups || channels;
    }
  }

  AutoDownloadRule copyWith({
    bool? enabled,
    bool? privateChats,
    bool? groups,
    bool? channels,
    int? maxSizeMb,
  }) {
    return AutoDownloadRule(
      enabled: enabled ?? this.enabled,
      privateChats: privateChats ?? this.privateChats,
      groups: groups ?? this.groups,
      channels: channels ?? this.channels,
      maxSizeMb: maxSizeMb ?? this.maxSizeMb,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'privateChats': privateChats,
        'groups': groups,
        'channels': channels,
        'maxSizeMb': maxSizeMb,
      };

  factory AutoDownloadRule.fromJson(
    Map<String, dynamic> json, {
    bool fallbackEnabled = false,
    int fallbackMaxMb = 10,
  }) {
    return AutoDownloadRule(
      enabled: json['enabled'] as bool? ?? fallbackEnabled,
      privateChats: json['privateChats'] as bool? ?? true,
      groups: json['groups'] as bool? ?? true,
      channels: json['channels'] as bool? ?? true,
      maxSizeMb: (json['maxSizeMb'] as num?)?.toInt() ?? fallbackMaxMb,
    );
  }
}

/// Профиль автозагрузки для конкретного типа подключения (Wi-Fi / Cellular / Roaming).
class AutoDownloadNetworkProfile {
  final bool enabled;

  /// 'low' | 'medium' | 'high' | 'custom'
  final String preset;
  final AutoDownloadRule photos;
  final AutoDownloadRule videos;
  final AutoDownloadRule files;
  final AutoDownloadRule audio;

  const AutoDownloadNetworkProfile({
    required this.enabled,
    required this.preset,
    required this.photos,
    required this.videos,
    required this.files,
    required this.audio,
  });

  factory AutoDownloadNetworkProfile.low() => const AutoDownloadNetworkProfile(
        enabled: true,
        preset: 'low',
        photos: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 2,
        ),
        videos: AutoDownloadRule(
          enabled: false,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 2,
        ),
        files: AutoDownloadRule(
          enabled: false,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 1,
        ),
        audio: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 2,
        ),
      );

  factory AutoDownloadNetworkProfile.medium() =>
      const AutoDownloadNetworkProfile(
        enabled: true,
        preset: 'medium',
        photos: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: true,
          maxSizeMb: 10,
        ),
        videos: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: false,
          maxSizeMb: 10,
        ),
        files: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 3,
        ),
        audio: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: false,
          maxSizeMb: 10,
        ),
      );

  factory AutoDownloadNetworkProfile.high() => const AutoDownloadNetworkProfile(
        enabled: true,
        preset: 'high',
        photos: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: true,
          maxSizeMb: 25,
        ),
        videos: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: true,
          maxSizeMb: 50,
        ),
        files: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: true,
          maxSizeMb: 20,
        ),
        audio: AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: true,
          channels: true,
          maxSizeMb: 25,
        ),
      );

  factory AutoDownloadNetworkProfile.fromLegacyBooleans({
    required bool photos,
    required bool videos,
    required bool files,
    required bool audio,
    required bool isWifi,
  }) {
    final anyEnabled = photos || videos || files || audio;
    return AutoDownloadNetworkProfile(
      enabled: anyEnabled,
      preset: 'custom',
      photos: AutoDownloadRule(enabled: photos, maxSizeMb: 10),
      videos: AutoDownloadRule(enabled: videos, maxSizeMb: isWifi ? 15 : 5),
      files: AutoDownloadRule(enabled: files, maxSizeMb: 3),
      audio: AutoDownloadRule(enabled: audio, maxSizeMb: 10),
    );
  }

  AutoDownloadNetworkProfile copyWith({
    bool? enabled,
    String? preset,
    AutoDownloadRule? photos,
    AutoDownloadRule? videos,
    AutoDownloadRule? files,
    AutoDownloadRule? audio,
  }) {
    return AutoDownloadNetworkProfile(
      enabled: enabled ?? this.enabled,
      preset: preset ?? this.preset,
      photos: photos ?? this.photos,
      videos: videos ?? this.videos,
      files: files ?? this.files,
      audio: audio ?? this.audio,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'preset': preset,
        'photos': photos.toJson(),
        'videos': videos.toJson(),
        'files': files.toJson(),
        'audio': audio.toJson(),
      };

  factory AutoDownloadNetworkProfile.fromJson(
    Map<String, dynamic> json, {
    required bool fallbackPhotos,
    required bool fallbackVideos,
    required bool fallbackFiles,
    required bool fallbackAudio,
    required bool isWifi,
  }) {
    final pMap = json['photos'];
    final vMap = json['videos'];
    final fMap = json['files'];
    final aMap = json['audio'];
    return AutoDownloadNetworkProfile(
      enabled: json['enabled'] as bool? ??
          (fallbackPhotos || fallbackVideos || fallbackFiles || fallbackAudio),
      preset: (json['preset'] as String?) ?? 'custom',
      photos: pMap is Map
          ? AutoDownloadRule.fromJson(
              Map<String, dynamic>.from(pMap),
              fallbackEnabled: fallbackPhotos,
              fallbackMaxMb: 10,
            )
          : AutoDownloadRule(enabled: fallbackPhotos, maxSizeMb: 10),
      videos: vMap is Map
          ? AutoDownloadRule.fromJson(
              Map<String, dynamic>.from(vMap),
              fallbackEnabled: fallbackVideos,
              fallbackMaxMb: isWifi ? 15 : 5,
            )
          : AutoDownloadRule(
              enabled: fallbackVideos,
              maxSizeMb: isWifi ? 15 : 5,
            ),
      files: fMap is Map
          ? AutoDownloadRule.fromJson(
              Map<String, dynamic>.from(fMap),
              fallbackEnabled: fallbackFiles,
              fallbackMaxMb: 3,
            )
          : AutoDownloadRule(enabled: fallbackFiles, maxSizeMb: 3),
      audio: aMap is Map
          ? AutoDownloadRule.fromJson(
              Map<String, dynamic>.from(aMap),
              fallbackEnabled: fallbackAudio,
              fallbackMaxMb: 10,
            )
          : AutoDownloadRule(enabled: fallbackAudio, maxSizeMb: 10),
    );
  }
}

/// Модель локальных настроек хранилища, автозагрузки и экономии данных (per-device).
class StorageSettings {
  // Legacy boolean mirrors for full backward compatibility
  final bool autoDownloadPhotosOnWifi;
  final bool autoDownloadVideosOnWifi;
  final bool autoDownloadFilesOnWifi;
  final bool autoDownloadAudioOnWifi;

  final bool autoDownloadPhotosOnCellular;
  final bool autoDownloadVideosOnCellular;
  final bool autoDownloadFilesOnCellular;
  final bool autoDownloadAudioOnCellular;

  final bool autoDownloadPhotosOnRoaming;
  final bool autoDownloadVideosOnRoaming;
  final bool autoDownloadFilesOnRoaming;
  final bool autoDownloadAudioOnRoaming;

  // Granular per-network profiles (presets, chat types, MB caps)
  final AutoDownloadNetworkProfile wifiProfile;
  final AutoDownloadNetworkProfile cellularProfile;
  final AutoDownloadNetworkProfile roamingProfile;

  // Download path for saving files
  final String? downloadPath;

  // Media compression, playback, gallery & call data saving (device-local)
  final bool compressImages;
  final int imageCompressionQuality; // 60 | 75 | 85 | 95 (default 80)
  final bool streamVideos;
  final bool autoplayGifs;
  final bool autoplayVideos;
  final bool saveToGalleryPrivate;
  final bool saveToGalleryGroups;
  final bool saveToGalleryChannels;

  /// 'never' | 'cellular' | 'always'
  final String callsUseLessData;

  // Per-chat-type cache auto-remove TTLs ('1day' | '3days' | '1week' | '1month' | 'forever')
  final String keepPrivateChats;
  final String keepGroups;
  final String keepChannels;

  /// Per-chat override map: chatId -> period ('forever' protects from auto-cleanup)
  final Map<String, String> keepExceptions;

  /// Max local cache size in bytes (`0` = unlimited)
  final int maxCacheSizeBytes;

  StorageSettings({
    required this.autoDownloadPhotosOnWifi,
    required this.autoDownloadVideosOnWifi,
    required this.autoDownloadFilesOnWifi,
    required this.autoDownloadAudioOnWifi,
    required this.autoDownloadPhotosOnCellular,
    required this.autoDownloadVideosOnCellular,
    required this.autoDownloadFilesOnCellular,
    required this.autoDownloadAudioOnCellular,
    required this.autoDownloadPhotosOnRoaming,
    required this.autoDownloadVideosOnRoaming,
    required this.autoDownloadFilesOnRoaming,
    required this.autoDownloadAudioOnRoaming,
    AutoDownloadNetworkProfile? wifiProfile,
    AutoDownloadNetworkProfile? cellularProfile,
    AutoDownloadNetworkProfile? roamingProfile,
    this.downloadPath,
    this.compressImages = true,
    this.imageCompressionQuality = 80,
    this.streamVideos = true,
    this.autoplayGifs = true,
    this.autoplayVideos = true,
    this.saveToGalleryPrivate = false,
    this.saveToGalleryGroups = false,
    this.saveToGalleryChannels = false,
    this.callsUseLessData = 'never',
    this.keepPrivateChats = 'forever',
    this.keepGroups = '1month',
    this.keepChannels = '1week',
    Map<String, String>? keepExceptions,
    this.maxCacheSizeBytes = 0,
  })  : wifiProfile = wifiProfile ??
            AutoDownloadNetworkProfile.fromLegacyBooleans(
              photos: autoDownloadPhotosOnWifi,
              videos: autoDownloadVideosOnWifi,
              files: autoDownloadFilesOnWifi,
              audio: autoDownloadAudioOnWifi,
              isWifi: true,
            ),
        cellularProfile = cellularProfile ??
            AutoDownloadNetworkProfile.fromLegacyBooleans(
              photos: autoDownloadPhotosOnCellular,
              videos: autoDownloadVideosOnCellular,
              files: autoDownloadFilesOnCellular,
              audio: autoDownloadAudioOnCellular,
              isWifi: false,
            ),
        roamingProfile = roamingProfile ??
            AutoDownloadNetworkProfile.fromLegacyBooleans(
              photos: autoDownloadPhotosOnRoaming,
              videos: autoDownloadVideosOnRoaming,
              files: autoDownloadFilesOnRoaming,
              audio: autoDownloadAudioOnRoaming,
              isWifi: false,
            ),
        keepExceptions = Map<String, String>.unmodifiable(
          keepExceptions ?? const <String, String>{},
        );

  factory StorageSettings.defaults() {
    return StorageSettings(
      autoDownloadPhotosOnWifi: false,
      autoDownloadVideosOnWifi: false,
      autoDownloadFilesOnWifi: false,
      autoDownloadAudioOnWifi: false,
      autoDownloadPhotosOnCellular: false,
      autoDownloadVideosOnCellular: false,
      autoDownloadFilesOnCellular: false,
      autoDownloadAudioOnCellular: false,
      autoDownloadPhotosOnRoaming: false,
      autoDownloadVideosOnRoaming: false,
      autoDownloadFilesOnRoaming: false,
      autoDownloadAudioOnRoaming: false,
    );
  }

  /// Helper returning the active profile for 'wifi' / 'cellular' / 'roaming'.
  AutoDownloadNetworkProfile profileForNetwork(String networkKey) {
    switch (networkKey) {
      case 'cellular':
        return cellularProfile;
      case 'roaming':
        return roamingProfile;
      case 'wifi':
      default:
        return wifiProfile;
    }
  }

  Set<String> get protectedChatIds => {
        for (final entry in keepExceptions.entries)
          if (entry.value == 'forever') entry.key,
      };

  Map<String, dynamic> toJson() {
    return {
      'autoDownloadPhotosOnWifi': autoDownloadPhotosOnWifi,
      'autoDownloadVideosOnWifi': autoDownloadVideosOnWifi,
      'autoDownloadFilesOnWifi': autoDownloadFilesOnWifi,
      'autoDownloadAudioOnWifi': autoDownloadAudioOnWifi,
      'autoDownloadPhotosOnCellular': autoDownloadPhotosOnCellular,
      'autoDownloadVideosOnCellular': autoDownloadVideosOnCellular,
      'autoDownloadFilesOnCellular': autoDownloadFilesOnCellular,
      'autoDownloadAudioOnCellular': autoDownloadAudioOnCellular,
      'autoDownloadPhotosOnRoaming': autoDownloadPhotosOnRoaming,
      'autoDownloadVideosOnRoaming': autoDownloadVideosOnRoaming,
      'autoDownloadFilesOnRoaming': autoDownloadFilesOnRoaming,
      'autoDownloadAudioOnRoaming': autoDownloadAudioOnRoaming,
      'wifiProfile': wifiProfile.toJson(),
      'cellularProfile': cellularProfile.toJson(),
      'roamingProfile': roamingProfile.toJson(),
      'downloadPath': downloadPath,
      'compressImages': compressImages,
      'imageCompressionQuality': imageCompressionQuality,
      'streamVideos': streamVideos,
      'autoplayGifs': autoplayGifs,
      'autoplayVideos': autoplayVideos,
      'saveToGalleryPrivate': saveToGalleryPrivate,
      'saveToGalleryGroups': saveToGalleryGroups,
      'saveToGalleryChannels': saveToGalleryChannels,
      'callsUseLessData': callsUseLessData,
      'keepPrivateChats': keepPrivateChats,
      'keepGroups': keepGroups,
      'keepChannels': keepChannels,
      'keepExceptions': keepExceptions,
      'maxCacheSizeBytes': maxCacheSizeBytes,
    };
  }

  factory StorageSettings.fromJson(Map<String, dynamic> json) {
    final pWifi = json['autoDownloadPhotosOnWifi'] as bool? ?? false;
    final vWifi = json['autoDownloadVideosOnWifi'] as bool? ?? false;
    final fWifi = json['autoDownloadFilesOnWifi'] as bool? ?? false;
    final aWifi = json['autoDownloadAudioOnWifi'] as bool? ?? false;

    final pCell = json['autoDownloadPhotosOnCellular'] as bool? ?? false;
    final vCell = json['autoDownloadVideosOnCellular'] as bool? ?? false;
    final fCell = json['autoDownloadFilesOnCellular'] as bool? ?? false;
    final aCell = json['autoDownloadAudioOnCellular'] as bool? ?? false;

    final pRoam = json['autoDownloadPhotosOnRoaming'] as bool? ?? false;
    final vRoam = json['autoDownloadVideosOnRoaming'] as bool? ?? false;
    final fRoam = json['autoDownloadFilesOnRoaming'] as bool? ?? false;
    final aRoam = json['autoDownloadAudioOnRoaming'] as bool? ?? false;

    final rawWifi = json['wifiProfile'];
    final rawCell = json['cellularProfile'];
    final rawRoam = json['roamingProfile'];

    final rawEx = json['keepExceptions'];
    final parsedExceptions = <String, String>{};
    if (rawEx is Map) {
      rawEx.forEach((k, v) {
        final key = k.toString();
        final val = v?.toString() ?? 'forever';
        if (key.isNotEmpty) parsedExceptions[key] = val;
      });
    }

    return StorageSettings(
      autoDownloadPhotosOnWifi: pWifi,
      autoDownloadVideosOnWifi: vWifi,
      autoDownloadFilesOnWifi: fWifi,
      autoDownloadAudioOnWifi: aWifi,
      autoDownloadPhotosOnCellular: pCell,
      autoDownloadVideosOnCellular: vCell,
      autoDownloadFilesOnCellular: fCell,
      autoDownloadAudioOnCellular: aCell,
      autoDownloadPhotosOnRoaming: pRoam,
      autoDownloadVideosOnRoaming: vRoam,
      autoDownloadFilesOnRoaming: fRoam,
      autoDownloadAudioOnRoaming: aRoam,
      wifiProfile: rawWifi is Map
          ? AutoDownloadNetworkProfile.fromJson(
              Map<String, dynamic>.from(rawWifi),
              fallbackPhotos: pWifi,
              fallbackVideos: vWifi,
              fallbackFiles: fWifi,
              fallbackAudio: aWifi,
              isWifi: true,
            )
          : null,
      cellularProfile: rawCell is Map
          ? AutoDownloadNetworkProfile.fromJson(
              Map<String, dynamic>.from(rawCell),
              fallbackPhotos: pCell,
              fallbackVideos: vCell,
              fallbackFiles: fCell,
              fallbackAudio: aCell,
              isWifi: false,
            )
          : null,
      roamingProfile: rawRoam is Map
          ? AutoDownloadNetworkProfile.fromJson(
              Map<String, dynamic>.from(rawRoam),
              fallbackPhotos: pRoam,
              fallbackVideos: vRoam,
              fallbackFiles: fRoam,
              fallbackAudio: aRoam,
              isWifi: false,
            )
          : null,
      downloadPath: json['downloadPath'] as String?,
      compressImages: json['compressImages'] as bool? ?? true,
      imageCompressionQuality:
          ((json['imageCompressionQuality'] as num?)?.toInt() ?? 80)
              .clamp(20, 100),
      streamVideos: json['streamVideos'] as bool? ?? true,
      autoplayGifs: json['autoplayGifs'] as bool? ?? true,
      autoplayVideos: json['autoplayVideos'] as bool? ?? true,
      saveToGalleryPrivate: json['saveToGalleryPrivate'] as bool? ?? false,
      saveToGalleryGroups: json['saveToGalleryGroups'] as bool? ?? false,
      saveToGalleryChannels: json['saveToGalleryChannels'] as bool? ?? false,
      callsUseLessData: (json['callsUseLessData'] as String?) ?? 'never',
      keepPrivateChats: (json['keepPrivateChats'] as String?) ?? 'forever',
      keepGroups: (json['keepGroups'] as String?) ?? '1month',
      keepChannels: (json['keepChannels'] as String?) ?? '1week',
      keepExceptions: parsedExceptions,
      maxCacheSizeBytes: (json['maxCacheSizeBytes'] as num?)?.toInt() ?? 0,
    );
  }

  StorageSettings copyWith({
    bool? autoDownloadPhotosOnWifi,
    bool? autoDownloadVideosOnWifi,
    bool? autoDownloadFilesOnWifi,
    bool? autoDownloadAudioOnWifi,
    bool? autoDownloadPhotosOnCellular,
    bool? autoDownloadVideosOnCellular,
    bool? autoDownloadFilesOnCellular,
    bool? autoDownloadAudioOnCellular,
    bool? autoDownloadPhotosOnRoaming,
    bool? autoDownloadVideosOnRoaming,
    bool? autoDownloadFilesOnRoaming,
    bool? autoDownloadAudioOnRoaming,
    AutoDownloadNetworkProfile? wifiProfile,
    AutoDownloadNetworkProfile? cellularProfile,
    AutoDownloadNetworkProfile? roamingProfile,
    String? downloadPath,
    bool clearDownloadPath = false,
    bool? compressImages,
    int? imageCompressionQuality,
    bool? streamVideos,
    bool? autoplayGifs,
    bool? autoplayVideos,
    bool? saveToGalleryPrivate,
    bool? saveToGalleryGroups,
    bool? saveToGalleryChannels,
    String? callsUseLessData,
    String? keepPrivateChats,
    String? keepGroups,
    String? keepChannels,
    Map<String, String>? keepExceptions,
    int? maxCacheSizeBytes,
  }) {
    final nextWifiProfile = wifiProfile ??
        this.wifiProfile.copyWith(
              enabled: (autoDownloadPhotosOnWifi != null ||
                      autoDownloadVideosOnWifi != null ||
                      autoDownloadFilesOnWifi != null ||
                      autoDownloadAudioOnWifi != null)
                  ? ((autoDownloadPhotosOnWifi ?? this.autoDownloadPhotosOnWifi) ||
                      (autoDownloadVideosOnWifi ?? this.autoDownloadVideosOnWifi) ||
                      (autoDownloadFilesOnWifi ?? this.autoDownloadFilesOnWifi) ||
                      (autoDownloadAudioOnWifi ?? this.autoDownloadAudioOnWifi))
                  : null,
              photos: autoDownloadPhotosOnWifi != null
                  ? this.wifiProfile.photos.copyWith(enabled: autoDownloadPhotosOnWifi)
                  : null,
              videos: autoDownloadVideosOnWifi != null
                  ? this.wifiProfile.videos.copyWith(enabled: autoDownloadVideosOnWifi)
                  : null,
              files: autoDownloadFilesOnWifi != null
                  ? this.wifiProfile.files.copyWith(enabled: autoDownloadFilesOnWifi)
                  : null,
              audio: autoDownloadAudioOnWifi != null
                  ? this.wifiProfile.audio.copyWith(enabled: autoDownloadAudioOnWifi)
                  : null,
            );
    final nextCellularProfile = cellularProfile ??
        this.cellularProfile.copyWith(
              enabled: (autoDownloadPhotosOnCellular != null ||
                      autoDownloadVideosOnCellular != null ||
                      autoDownloadFilesOnCellular != null ||
                      autoDownloadAudioOnCellular != null)
                  ? ((autoDownloadPhotosOnCellular ?? this.autoDownloadPhotosOnCellular) ||
                      (autoDownloadVideosOnCellular ?? this.autoDownloadVideosOnCellular) ||
                      (autoDownloadFilesOnCellular ?? this.autoDownloadFilesOnCellular) ||
                      (autoDownloadAudioOnCellular ?? this.autoDownloadAudioOnCellular))
                  : null,
              photos: autoDownloadPhotosOnCellular != null
                  ? this.cellularProfile.photos.copyWith(enabled: autoDownloadPhotosOnCellular)
                  : null,
              videos: autoDownloadVideosOnCellular != null
                  ? this.cellularProfile.videos.copyWith(enabled: autoDownloadVideosOnCellular)
                  : null,
              files: autoDownloadFilesOnCellular != null
                  ? this.cellularProfile.files.copyWith(enabled: autoDownloadFilesOnCellular)
                  : null,
              audio: autoDownloadAudioOnCellular != null
                  ? this.cellularProfile.audio.copyWith(enabled: autoDownloadAudioOnCellular)
                  : null,
            );
    final nextRoamingProfile = roamingProfile ??
        this.roamingProfile.copyWith(
              enabled: (autoDownloadPhotosOnRoaming != null ||
                      autoDownloadVideosOnRoaming != null ||
                      autoDownloadFilesOnRoaming != null ||
                      autoDownloadAudioOnRoaming != null)
                  ? ((autoDownloadPhotosOnRoaming ?? this.autoDownloadPhotosOnRoaming) ||
                      (autoDownloadVideosOnRoaming ?? this.autoDownloadVideosOnRoaming) ||
                      (autoDownloadFilesOnRoaming ?? this.autoDownloadFilesOnRoaming) ||
                      (autoDownloadAudioOnRoaming ?? this.autoDownloadAudioOnRoaming))
                  : null,
              photos: autoDownloadPhotosOnRoaming != null
                  ? this.roamingProfile.photos.copyWith(enabled: autoDownloadPhotosOnRoaming)
                  : null,
              videos: autoDownloadVideosOnRoaming != null
                  ? this.roamingProfile.videos.copyWith(enabled: autoDownloadVideosOnRoaming)
                  : null,
              files: autoDownloadFilesOnRoaming != null
                  ? this.roamingProfile.files.copyWith(enabled: autoDownloadFilesOnRoaming)
                  : null,
              audio: autoDownloadAudioOnRoaming != null
                  ? this.roamingProfile.audio.copyWith(enabled: autoDownloadAudioOnRoaming)
                  : null,
            );

    return StorageSettings(
      autoDownloadPhotosOnWifi:
          autoDownloadPhotosOnWifi ?? (nextWifiProfile.enabled && nextWifiProfile.photos.enabled),
      autoDownloadVideosOnWifi:
          autoDownloadVideosOnWifi ?? (nextWifiProfile.enabled && nextWifiProfile.videos.enabled),
      autoDownloadFilesOnWifi:
          autoDownloadFilesOnWifi ?? (nextWifiProfile.enabled && nextWifiProfile.files.enabled),
      autoDownloadAudioOnWifi:
          autoDownloadAudioOnWifi ?? (nextWifiProfile.enabled && nextWifiProfile.audio.enabled),
      autoDownloadPhotosOnCellular:
          autoDownloadPhotosOnCellular ?? (nextCellularProfile.enabled && nextCellularProfile.photos.enabled),
      autoDownloadVideosOnCellular:
          autoDownloadVideosOnCellular ?? (nextCellularProfile.enabled && nextCellularProfile.videos.enabled),
      autoDownloadFilesOnCellular:
          autoDownloadFilesOnCellular ?? (nextCellularProfile.enabled && nextCellularProfile.files.enabled),
      autoDownloadAudioOnCellular:
          autoDownloadAudioOnCellular ?? (nextCellularProfile.enabled && nextCellularProfile.audio.enabled),
      autoDownloadPhotosOnRoaming:
          autoDownloadPhotosOnRoaming ?? (nextRoamingProfile.enabled && nextRoamingProfile.photos.enabled),
      autoDownloadVideosOnRoaming:
          autoDownloadVideosOnRoaming ?? (nextRoamingProfile.enabled && nextRoamingProfile.videos.enabled),
      autoDownloadFilesOnRoaming:
          autoDownloadFilesOnRoaming ?? (nextRoamingProfile.enabled && nextRoamingProfile.files.enabled),
      autoDownloadAudioOnRoaming:
          autoDownloadAudioOnRoaming ?? (nextRoamingProfile.enabled && nextRoamingProfile.audio.enabled),
      wifiProfile: nextWifiProfile,
      cellularProfile: nextCellularProfile,
      roamingProfile: nextRoamingProfile,
      downloadPath: clearDownloadPath ? null : (downloadPath ?? this.downloadPath),
      compressImages: compressImages ?? this.compressImages,
      imageCompressionQuality:
          (imageCompressionQuality ?? this.imageCompressionQuality)
              .clamp(20, 100),
      streamVideos: streamVideos ?? this.streamVideos,
      autoplayGifs: autoplayGifs ?? this.autoplayGifs,
      autoplayVideos: autoplayVideos ?? this.autoplayVideos,
      saveToGalleryPrivate: saveToGalleryPrivate ?? this.saveToGalleryPrivate,
      saveToGalleryGroups: saveToGalleryGroups ?? this.saveToGalleryGroups,
      saveToGalleryChannels:
          saveToGalleryChannels ?? this.saveToGalleryChannels,
      callsUseLessData: callsUseLessData ?? this.callsUseLessData,
      keepPrivateChats: keepPrivateChats ?? this.keepPrivateChats,
      keepGroups: keepGroups ?? this.keepGroups,
      keepChannels: keepChannels ?? this.keepChannels,
      keepExceptions: keepExceptions ?? this.keepExceptions,
      maxCacheSizeBytes: maxCacheSizeBytes ?? this.maxCacheSizeBytes,
    );
  }
}

/// Режим активации энергосбережения.
enum PowerSavingMode {
  /// Энергосбережение полностью выключено.
  off,

  /// Включается автоматически при разряде батареи до [PowerSavingSettings.batteryThreshold]%.
  auto,

  /// Энергосбережение всегда активно.
  always,
}

/// Модель настроек энергосбережения
class PowerSavingSettings {
  static const List<int> supportedThresholds = [10, 20, 30, 50];

  final PowerSavingMode mode;
  final int batteryThreshold;
  final bool disableBlur;
  final bool disableAnimations;
  final bool disableAutoplayMedia;
  final bool lowerScreenBrightness;
  final bool disableVibrations;

  /// Backward-compatible getters for existing callers & legacy tests.
  bool get powerSavingEnabled => mode != PowerSavingMode.off;
  bool get reduceBackgroundActivity => disableAutoplayMedia;
  bool get limitFrameRate => disableBlur && disableAnimations;
  bool get disableLocationServices => false;

  PowerSavingSettings({
    PowerSavingMode? mode,
    bool? powerSavingEnabled,
    this.batteryThreshold = 20,
    bool? disableBlur,
    bool? disableAnimations,
    bool? disableAutoplayMedia,
    bool? reduceBackgroundActivity,
    this.lowerScreenBrightness = false,
    bool? limitFrameRate,
    this.disableVibrations = true,
    bool? disableLocationServices,
  })  : mode = mode ??
            (powerSavingEnabled == true
                ? PowerSavingMode.always
                : PowerSavingMode.off),
        disableBlur = disableBlur ?? limitFrameRate ?? true,
        disableAnimations = disableAnimations ?? limitFrameRate ?? true,
        disableAutoplayMedia =
            disableAutoplayMedia ?? reduceBackgroundActivity ?? true;

  factory PowerSavingSettings.defaults() {
    return PowerSavingSettings(
      mode: PowerSavingMode.off,
      batteryThreshold: 20,
      disableBlur: true,
      disableAnimations: true,
      disableAutoplayMedia: true,
      lowerScreenBrightness: false,
      disableVibrations: true,
    );
  }

  /// Step index on the 6-step Telegram-style slider:
  /// `0 = off`, `1 = 10%`, `2 = 20%`, `3 = 30%`, `4 = 50%`, `5 = always`.
  int get sliderStepIndex {
    switch (mode) {
      case PowerSavingMode.off:
        return 0;
      case PowerSavingMode.always:
        return supportedThresholds.length + 1;
      case PowerSavingMode.auto:
        final idx = supportedThresholds.indexOf(batteryThreshold);
        if (idx >= 0) return idx + 1;
        // Snap nearest threshold
        for (int i = 0; i < supportedThresholds.length; i++) {
          if (batteryThreshold <= supportedThresholds[i]) return i + 1;
        }
        return supportedThresholds.length;
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'mode': mode.name,
      'powerSavingEnabled': powerSavingEnabled,
      'batteryThreshold': batteryThreshold,
      'disableBlur': disableBlur,
      'disableAnimations': disableAnimations,
      'disableAutoplayMedia': disableAutoplayMedia,
      'reduceBackgroundActivity': disableAutoplayMedia,
      'lowerScreenBrightness': lowerScreenBrightness,
      'limitFrameRate': limitFrameRate,
      'disableVibrations': disableVibrations,
      'disableLocationServices': false,
    };
  }

  factory PowerSavingSettings.fromJson(Map<String, dynamic> json) {
    final rawMode = json['mode']?.toString().trim().toLowerCase();
    final PowerSavingMode parsedMode;
    if (rawMode == 'auto') {
      parsedMode = PowerSavingMode.auto;
    } else if (rawMode == 'always') {
      parsedMode = PowerSavingMode.always;
    } else if (rawMode == 'off') {
      parsedMode = PowerSavingMode.off;
    } else {
      parsedMode = json['powerSavingEnabled'] == true
          ? PowerSavingMode.always
          : PowerSavingMode.off;
    }

    final rawThreshold = (json['batteryThreshold'] as num?)?.toInt() ?? 20;
    final int normalizedThreshold = supportedThresholds.contains(rawThreshold)
        ? rawThreshold
        : (rawThreshold <= 15
            ? 10
            : (rawThreshold <= 25
                ? 20
                : (rawThreshold <= 40 ? 30 : 50)));

    return PowerSavingSettings(
      mode: parsedMode,
      batteryThreshold: normalizedThreshold,
      disableBlur: json['disableBlur'] is bool
          ? json['disableBlur'] as bool
          : (json['limitFrameRate'] is bool
              ? json['limitFrameRate'] as bool
              : true),
      disableAnimations: json['disableAnimations'] is bool
          ? json['disableAnimations'] as bool
          : (json['limitFrameRate'] is bool
              ? json['limitFrameRate'] as bool
              : true),
      disableAutoplayMedia: json['disableAutoplayMedia'] is bool
          ? json['disableAutoplayMedia'] as bool
          : (json['reduceBackgroundActivity'] is bool
              ? json['reduceBackgroundActivity'] as bool
              : true),
      lowerScreenBrightness: json['lowerScreenBrightness'] == true,
      disableVibrations: json['disableVibrations'] is bool
          ? json['disableVibrations'] as bool
          : true,
    );
  }

  PowerSavingSettings copyWith({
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
  }) {
    final resolvedMode = mode ??
        (powerSavingEnabled != null
            ? (powerSavingEnabled ? PowerSavingMode.always : PowerSavingMode.off)
            : this.mode);
    return PowerSavingSettings(
      mode: resolvedMode,
      batteryThreshold: batteryThreshold ?? this.batteryThreshold,
      disableBlur: disableBlur ?? limitFrameRate ?? this.disableBlur,
      disableAnimations:
          disableAnimations ?? limitFrameRate ?? this.disableAnimations,
      disableAutoplayMedia: disableAutoplayMedia ??
          reduceBackgroundActivity ??
          this.disableAutoplayMedia,
      lowerScreenBrightness:
          lowerScreenBrightness ?? this.lowerScreenBrightness,
      disableVibrations: disableVibrations ?? this.disableVibrations,
    );
  }
}

/// Паттерн вибрации для уведомлений
enum VibrationPattern {
  default_,
  none,
  short,
  long,
  doubleShort,
  tripleShort,
}

/// Состояние мьюта чата
enum MuteState {
  notMuted,
  muted,
  mutedUntil,
  default_,
}

/// Режим подсчёта для бейджа
enum BadgeMode {
  messages,
  chats,
}

/// Глобальные настройки уведомлений пользователя
class GlobalNotificationSettings {
  // Главный переключатель
  final bool notificationsEnabled;

  // Приватные чаты
  final bool privateChatNotifications;
  final bool privateChatPreview;
  final bool privateChatSound;
  final String? privateChatSoundUri;
  final VibrationPattern privateChatVibration;

  // Групповые чаты
  final bool groupChatNotifications;
  final bool groupChatPreview;
  final bool groupChatSound;
  final String? groupChatSoundUri;
  final VibrationPattern groupChatVibration;

  // Каналы
  final bool channelNotifications;
  final bool channelPreview;
  final bool channelSound;
  final String? channelSoundUri;
  final VibrationPattern channelVibration;

  // Звонки
  final bool callNotifications;
  final bool callSound;
  final bool callVibration;
  final String? callRingtone;

  // Упоминания, ключевые слова и реакции
  final bool mentionsNotifications;
  final bool keywordsNotifications;
  final bool reactionsNotifications;

  // Поведение и бейдж
  final bool badgeEnabled;
  final BadgeMode badgeMode;
  final bool popupEnabled;
  final bool contentPreview;
  final bool includeMutedChats;
  final bool accountNotifications;

  // Показывать системные уведомления, когда приложение открыто (foreground).
  // Заменяет старые in-app настройки (inAppSounds, inAppVibrate, inAppPreview,
  // inAppChatSounds, disableInAppNotifications).
  final bool foregroundNotifications;

  // Повтор уведомлений (в минутах, 0 = выкл)
  final int repeatNotifications;

  // Оставлять звук/уведомления у архивных чатов
  final bool keepArchivedUnmuted;

  // Глобальные ключевые слова для уведомлений
  final List<String> globalKeywords;

  // Режим «Не беспокоить» (тихие часы)
  final bool dndEnabled;
  final int dndStartMinute; // минуты от 00:00 (по умолчанию 23:00 = 1380)
  final int dndEndMinute; // минуты от 00:00 (по умолчанию 07:00 = 420)
  final int dndTimezoneOffsetMinutes;

  GlobalNotificationSettings({
    this.notificationsEnabled = true,
    this.privateChatNotifications = true,
    this.privateChatPreview = true,
    this.privateChatSound = true,
    this.privateChatSoundUri,
    this.privateChatVibration = VibrationPattern.default_,
    this.groupChatNotifications = true,
    this.groupChatPreview = true,
    this.groupChatSound = true,
    this.groupChatSoundUri,
    this.groupChatVibration = VibrationPattern.default_,
    this.channelNotifications = true,
    this.channelPreview = true,
    this.channelSound = true,
    this.channelSoundUri,
    this.channelVibration = VibrationPattern.default_,
    this.callNotifications = true,
    this.callSound = true,
    this.callVibration = true,
    this.callRingtone,
    this.mentionsNotifications = true,
    this.keywordsNotifications = false,
    this.reactionsNotifications = true,
    this.badgeEnabled = true,
    this.badgeMode = BadgeMode.messages,
    this.popupEnabled = false,
    this.contentPreview = true,
    this.includeMutedChats = false,
    this.accountNotifications = true,
    this.foregroundNotifications = true,
    this.repeatNotifications = 0,
    this.keepArchivedUnmuted = false,
    this.globalKeywords = const [],
    this.dndEnabled = false,
    this.dndStartMinute = 1380,
    this.dndEndMinute = 420,
    this.dndTimezoneOffsetMinutes = 0,
  });

  /// Returns true when [now] (in local time) falls inside the configured Quiet Hours window.
  bool isWithinDND([DateTime? now]) {
    if (!dndEnabled) return false;
    final t = now ?? DateTime.now();
    final cur = t.hour * 60 + t.minute;
    final start = ((dndStartMinute % 1440) + 1440) % 1440;
    final end = ((dndEndMinute % 1440) + 1440) % 1440;
    if (start == end) return true;
    if (start < end) return cur >= start && cur < end;
    return cur >= start || cur < end;
  }

  factory GlobalNotificationSettings.defaults() => GlobalNotificationSettings();

  Map<String, dynamic> toJson() => {
    'notificationsEnabled': notificationsEnabled,
    'privateChatNotifications': privateChatNotifications,
    'privateChatPreview': privateChatPreview,
    'privateChatSound': privateChatSound,
    'privateChatSoundUri': privateChatSoundUri,
    'privateChatVibration': privateChatVibration.index,
    'groupChatNotifications': groupChatNotifications,
    'groupChatPreview': groupChatPreview,
    'groupChatSound': groupChatSound,
    'groupChatSoundUri': groupChatSoundUri,
    'groupChatVibration': groupChatVibration.index,
    'channelNotifications': channelNotifications,
    'channelPreview': channelPreview,
    'channelSound': channelSound,
    'channelSoundUri': channelSoundUri,
    'channelVibration': channelVibration.index,
    'callNotifications': callNotifications,
    'callSound': callSound,
    'callVibration': callVibration,
    'callRingtone': callRingtone,
    'mentionsNotifications': mentionsNotifications,
    'keywordsNotifications': keywordsNotifications,
    'reactionsNotifications': reactionsNotifications,
    'badgeEnabled': badgeEnabled,
    'badgeMode': badgeMode.index,
    'popupEnabled': popupEnabled,
    'contentPreview': contentPreview,
    'includeMutedChats': includeMutedChats,
    'accountNotifications': accountNotifications,
    'foregroundNotifications': foregroundNotifications,
    'repeatNotifications': repeatNotifications,
    'keepArchivedUnmuted': keepArchivedUnmuted,
    'globalKeywords': globalKeywords,
    'dndEnabled': dndEnabled,
    'dndStartMinute': dndStartMinute,
    'dndEndMinute': dndEndMinute,
    'dndTimezoneOffsetMinutes': dndTimezoneOffsetMinutes,
  };

  Map<String, dynamic> toServerJson() => {
    'notifications_enabled': notificationsEnabled,
    'private_chat_notifications': privateChatNotifications,
    'private_chat_preview': privateChatPreview,
    'private_chat_sound': privateChatSound,
    'private_chat_sound_uri': privateChatSoundUri ?? '',
    'private_chat_vibration': _vibrationToString(privateChatVibration),
    'group_chat_notifications': groupChatNotifications,
    'group_chat_preview': groupChatPreview,
    'group_chat_sound': groupChatSound,
    'group_chat_sound_uri': groupChatSoundUri ?? '',
    'group_chat_vibration': _vibrationToString(groupChatVibration),
    'channel_notifications': channelNotifications,
    'channel_preview': channelPreview,
    'channel_sound': channelSound,
    'channel_sound_uri': channelSoundUri ?? '',
    'channel_vibration': _vibrationToString(channelVibration),
    'call_notifications': callNotifications,
    'call_sound': callSound,
    'call_vibration': callVibration,
    'call_ringtone': callRingtone ?? '',
    'mentions_notifications': mentionsNotifications,
    'keywords_notifications': keywordsNotifications,
    'reactions_notifications': reactionsNotifications,
    'badge_enabled': badgeEnabled,
    'badge_mode': badgeMode == BadgeMode.chats ? 'chats' : 'messages',
    'popup_enabled': popupEnabled,
    'content_preview': contentPreview,
    'include_muted_chats': includeMutedChats,
    'account_notifications': accountNotifications,
    'foreground_notifications': foregroundNotifications,
    // Обратная совместимость со старыми версиями приложения
    'disable_in_app_notifications': !foregroundNotifications,
    'repeat_notifications': repeatNotifications,
    'keep_archived_unmuted': keepArchivedUnmuted,
    'global_keywords': globalKeywords,
    'dnd_enabled': dndEnabled,
    'dnd_start_minute': dndStartMinute,
    'dnd_end_minute': dndEndMinute,
    'dnd_timezone_offset_minutes': dndTimezoneOffsetMinutes,
  };

  factory GlobalNotificationSettings.fromJson(Map<String, dynamic> json) {
    final rawKeywords = json['globalKeywords'] ?? json['global_keywords'];
    return GlobalNotificationSettings(
      notificationsEnabled: json['notificationsEnabled'] ?? json['notifications_enabled'] ?? true,
      privateChatNotifications: json['privateChatNotifications'] ?? json['private_chat_notifications'] ?? true,
      privateChatPreview: json['privateChatPreview'] ?? json['private_chat_preview'] ?? true,
      privateChatSound: json['privateChatSound'] ?? json['private_chat_sound'] ?? true,
      privateChatSoundUri: json['privateChatSoundUri'] ?? json['private_chat_sound_uri'],
      privateChatVibration: _parseVibration(json['privateChatVibration'] ?? json['private_chat_vibration']),
      groupChatNotifications: json['groupChatNotifications'] ?? json['group_chat_notifications'] ?? true,
      groupChatPreview: json['groupChatPreview'] ?? json['group_chat_preview'] ?? true,
      groupChatSound: json['groupChatSound'] ?? json['group_chat_sound'] ?? true,
      groupChatSoundUri: json['groupChatSoundUri'] ?? json['group_chat_sound_uri'],
      groupChatVibration: _parseVibration(json['groupChatVibration'] ?? json['group_chat_vibration']),
      channelNotifications: json['channelNotifications'] ?? json['channel_notifications'] ?? true,
      channelPreview: json['channelPreview'] ?? json['channel_preview'] ?? true,
      channelSound: json['channelSound'] ?? json['channel_sound'] ?? true,
      channelSoundUri: json['channelSoundUri'] ?? json['channel_sound_uri'],
      channelVibration: _parseVibration(json['channelVibration'] ?? json['channel_vibration']),
      callNotifications: json['callNotifications'] ?? json['call_notifications'] ?? true,
      callSound: json['callSound'] ?? json['call_sound'] ?? true,
      callVibration: json['callVibration'] ?? json['call_vibration'] ?? true,
      callRingtone: json['callRingtone'] ?? json['call_ringtone'],
      mentionsNotifications: json['mentionsNotifications'] ?? json['mentions_notifications'] ?? true,
      keywordsNotifications: json['keywordsNotifications'] ?? json['keywords_notifications'] ?? false,
      reactionsNotifications: json['reactionsNotifications'] ?? json['reactions_notifications'] ?? true,
      badgeEnabled: json['badgeEnabled'] ?? json['badge_enabled'] ?? true,
      badgeMode: _parseBadgeMode(json['badgeMode'] ?? json['badge_mode']),
      popupEnabled: json['popupEnabled'] ?? json['popup_enabled'] ?? false,
      contentPreview: json['contentPreview'] ?? json['content_preview'] ?? true,
      includeMutedChats: json['includeMutedChats'] ?? json['include_muted_chats'] ?? false,
      accountNotifications: json['accountNotifications'] ?? json['account_notifications'] ?? true,
      foregroundNotifications: _parseForegroundNotifications(json),
      repeatNotifications: json['repeatNotifications'] ?? json['repeat_notifications'] ?? 0,
      keepArchivedUnmuted:
          json['keepArchivedUnmuted'] ?? json['keep_archived_unmuted'] ?? false,
      globalKeywords: rawKeywords is List
          ? rawKeywords.map((e) => e.toString()).toList()
          : const [],
      dndEnabled: json['dndEnabled'] ?? json['dnd_enabled'] ?? false,
      dndStartMinute: (json['dndStartMinute'] ?? json['dnd_start_minute'] ?? 1380) as int,
      dndEndMinute: (json['dndEndMinute'] ?? json['dnd_end_minute'] ?? 420) as int,
      dndTimezoneOffsetMinutes:
          (json['dndTimezoneOffsetMinutes'] ?? json['dnd_timezone_offset_minutes'] ?? 0) as int,
    );
  }

  /// Читает foregroundNotifications; если ключа нет — мигрирует со старого
  /// `disableInAppNotifications` / `disable_in_app_notifications`.
  static bool _parseForegroundNotifications(Map<String, dynamic> json) {
    final value = json['foregroundNotifications'] ?? json['foreground_notifications'];
    if (value is bool) return value;
    final legacyDisabled =
        json['disableInAppNotifications'] ?? json['disable_in_app_notifications'];
    return !(legacyDisabled is bool ? legacyDisabled : false);
  }

  static VibrationPattern _parseVibration(dynamic value) {
    if (value is int && value >= 0 && value < VibrationPattern.values.length) {
      return VibrationPattern.values[value];
    }
    if (value is String) {
      switch (value) {
        case 'none':
          return VibrationPattern.none;
        case 'short':
          return VibrationPattern.short;
        case 'long':
          return VibrationPattern.long;
        case 'double_short':
          return VibrationPattern.doubleShort;
        case 'triple_short':
          return VibrationPattern.tripleShort;
        default:
          return VibrationPattern.default_;
      }
    }
    return VibrationPattern.default_;
  }

  static String _vibrationToString(VibrationPattern pattern) {
    switch (pattern) {
      case VibrationPattern.none:
        return 'none';
      case VibrationPattern.short:
        return 'short';
      case VibrationPattern.long:
        return 'long';
      case VibrationPattern.doubleShort:
        return 'double_short';
      case VibrationPattern.tripleShort:
        return 'triple_short';
      default:
        return 'default';
    }
  }

  static BadgeMode _parseBadgeMode(dynamic value) {
    if (value == 'chats' || value == 1) return BadgeMode.chats;
    return BadgeMode.messages;
  }

  GlobalNotificationSettings copyWith({
    bool? notificationsEnabled,
    bool? privateChatNotifications,
    bool? privateChatPreview,
    bool? privateChatSound,
    String? privateChatSoundUri,
    VibrationPattern? privateChatVibration,
    bool? groupChatNotifications,
    bool? groupChatPreview,
    bool? groupChatSound,
    String? groupChatSoundUri,
    VibrationPattern? groupChatVibration,
    bool? channelNotifications,
    bool? channelPreview,
    bool? channelSound,
    String? channelSoundUri,
    VibrationPattern? channelVibration,
    bool? callNotifications,
    bool? callSound,
    bool? callVibration,
    String? callRingtone,
    bool? mentionsNotifications,
    bool? keywordsNotifications,
    bool? reactionsNotifications,
    bool? badgeEnabled,
    BadgeMode? badgeMode,
    bool? popupEnabled,
    bool? contentPreview,
    bool? includeMutedChats,
    bool? accountNotifications,
    bool? foregroundNotifications,
    int? repeatNotifications,
    bool? keepArchivedUnmuted,
    List<String>? globalKeywords,
    bool? dndEnabled,
    int? dndStartMinute,
    int? dndEndMinute,
    int? dndTimezoneOffsetMinutes,
  }) {
    return GlobalNotificationSettings(
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      privateChatNotifications: privateChatNotifications ?? this.privateChatNotifications,
      privateChatPreview: privateChatPreview ?? this.privateChatPreview,
      privateChatSound: privateChatSound ?? this.privateChatSound,
      privateChatSoundUri: privateChatSoundUri ?? this.privateChatSoundUri,
      privateChatVibration: privateChatVibration ?? this.privateChatVibration,
      groupChatNotifications: groupChatNotifications ?? this.groupChatNotifications,
      groupChatPreview: groupChatPreview ?? this.groupChatPreview,
      groupChatSound: groupChatSound ?? this.groupChatSound,
      groupChatSoundUri: groupChatSoundUri ?? this.groupChatSoundUri,
      groupChatVibration: groupChatVibration ?? this.groupChatVibration,
      channelNotifications: channelNotifications ?? this.channelNotifications,
      channelPreview: channelPreview ?? this.channelPreview,
      channelSound: channelSound ?? this.channelSound,
      channelSoundUri: channelSoundUri ?? this.channelSoundUri,
      channelVibration: channelVibration ?? this.channelVibration,
      callNotifications: callNotifications ?? this.callNotifications,
      callSound: callSound ?? this.callSound,
      callVibration: callVibration ?? this.callVibration,
      callRingtone: callRingtone ?? this.callRingtone,
      mentionsNotifications: mentionsNotifications ?? this.mentionsNotifications,
      keywordsNotifications: keywordsNotifications ?? this.keywordsNotifications,
      reactionsNotifications: reactionsNotifications ?? this.reactionsNotifications,
      badgeEnabled: badgeEnabled ?? this.badgeEnabled,
      badgeMode: badgeMode ?? this.badgeMode,
      popupEnabled: popupEnabled ?? this.popupEnabled,
      contentPreview: contentPreview ?? this.contentPreview,
      includeMutedChats: includeMutedChats ?? this.includeMutedChats,
      accountNotifications: accountNotifications ?? this.accountNotifications,
      foregroundNotifications: foregroundNotifications ?? this.foregroundNotifications,
      repeatNotifications: repeatNotifications ?? this.repeatNotifications,
      keepArchivedUnmuted: keepArchivedUnmuted ?? this.keepArchivedUnmuted,
      globalKeywords: globalKeywords ?? this.globalKeywords,
      dndEnabled: dndEnabled ?? this.dndEnabled,
      dndStartMinute: dndStartMinute ?? this.dndStartMinute,
      dndEndMinute: dndEndMinute ?? this.dndEndMinute,
      dndTimezoneOffsetMinutes:
          dndTimezoneOffsetMinutes ?? this.dndTimezoneOffsetMinutes,
    );
  }
}

/// Настройки уведомлений для конкретного чата
class ChatNotificationSettings {
  final String chatId;
  final MuteState muteState;
  final DateTime? muteUntil;
  final bool? previewEnabled;
  final bool? soundEnabled;
  final String? soundUri;
  final VibrationPattern? vibration;
  final bool mentionsOnly;
  final List<String> keywords;

  const ChatNotificationSettings({
    required this.chatId,
    this.muteState = MuteState.default_,
    this.muteUntil,
    this.previewEnabled,
    this.soundEnabled,
    this.soundUri,
    this.vibration,
    this.mentionsOnly = false,
    this.keywords = const [],
  });

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'muteState': muteState.index,
    'muteUntil': muteUntil?.toIso8601String(),
    'previewEnabled': previewEnabled,
    'soundEnabled': soundEnabled,
    'soundUri': soundUri,
    'vibration': vibration?.index,
    'mentionsOnly': mentionsOnly,
    'keywords': keywords,
  };

  Map<String, dynamic> toServerJson() => {
    'chat_id': chatId,
    'mute_state': switch (muteState) {
      MuteState.default_ => 'default',
      MuteState.notMuted => 'not_muted',
      MuteState.muted => 'muted',
      MuteState.mutedUntil => 'muted_until',
    },
    'mute_until': muteUntil?.toIso8601String(),
    'preview_enabled': previewEnabled,
    'sound_enabled': soundEnabled,
    'sound_uri': soundUri ?? '',
    'vibration': vibration != null
        ? GlobalNotificationSettings._vibrationToString(vibration!)
        : '',
    'mentions_only': mentionsOnly,
    'keywords': keywords,
  };

  factory ChatNotificationSettings.fromJson(Map<String, dynamic> json) {
    return ChatNotificationSettings(
      chatId: json['chatId']?.toString() ?? json['chat_id']?.toString() ?? '',
      muteState: _parseMuteState(json['muteState'] ?? json['mute_state']),
      muteUntil: json['muteUntil'] != null
          ? DateTime.tryParse(json['muteUntil'])
          : (json['mute_until'] != null ? DateTime.tryParse(json['mute_until']) : null),
      previewEnabled: json['previewEnabled'] as bool? ?? json['preview_enabled'] as bool?,
      soundEnabled: json['soundEnabled'] ?? json['sound_enabled'],
      soundUri: json['soundUri'] ?? json['sound_uri'],
      vibration: (json['vibration'] != null &&
              json['vibration'].toString().trim().isNotEmpty)
          ? GlobalNotificationSettings._parseVibration(json['vibration'])
          : null,
      mentionsOnly: json['mentionsOnly'] ?? json['mentions_only'] ?? false,
      keywords: json['keywords'] != null ? List<String>.from(json['keywords']) : [],
    );
  }

  static MuteState _parseMuteState(dynamic value) {
    if (value is int && value >= 0 && value < MuteState.values.length) {
      return MuteState.values[value];
    }
    if (value == 'muted') return MuteState.muted;
    if (value == 'muted_until') return MuteState.mutedUntil;
    if (value == 'not_muted' || value == 'unmuted') return MuteState.notMuted;
    return MuteState.default_;
  }

  ChatNotificationSettings copyWith({
    String? chatId,
    MuteState? muteState,
    DateTime? muteUntil,
    bool? previewEnabled,
    bool? soundEnabled,
    String? soundUri,
    VibrationPattern? vibration,
    bool? mentionsOnly,
    List<String>? keywords,
    // Явный сброс nullable-полей к null («как в общих настройках»).
    bool clearPreviewEnabled = false,
    bool clearSoundEnabled = false,
    bool clearSoundUri = false,
    bool clearVibration = false,
  }) {
    return ChatNotificationSettings(
      chatId: chatId ?? this.chatId,
      muteState: muteState ?? this.muteState,
      muteUntil: muteUntil ?? this.muteUntil,
      previewEnabled: clearPreviewEnabled ? null : (previewEnabled ?? this.previewEnabled),
      soundEnabled: clearSoundEnabled ? null : (soundEnabled ?? this.soundEnabled),
      soundUri: clearSoundUri ? null : (soundUri ?? this.soundUri),
      vibration: clearVibration ? null : (vibration ?? this.vibration),
      mentionsOnly: mentionsOnly ?? this.mentionsOnly,
      keywords: keywords ?? this.keywords,
    );
  }

  bool get isDefaultOnly =>
      muteState == MuteState.default_ &&
      previewEnabled == null &&
      soundEnabled == null &&
      (soundUri == null || soundUri!.isEmpty) &&
      vibration == null &&
      !mentionsOnly &&
      keywords.isEmpty;
}

/// Исключение в настройках уведомлений с метаданными чата
class ChatNotificationException {
  final ChatNotificationSettings settings;
  final String chatType;
  final String chatTitle;
  final String? avatarUrl;
  final String? otherUserId;

  const ChatNotificationException({
    required this.settings,
    required this.chatType,
    required this.chatTitle,
    this.avatarUrl,
    this.otherUserId,
  });

  factory ChatNotificationException.fromJson(Map<String, dynamic> json) {
    final rawOtherUserId = json['other_user_id']?.toString().trim();
    return ChatNotificationException(
      settings: ChatNotificationSettings.fromJson(json),
      chatType: json['chat_type'] ?? 'private',
      chatTitle: json['chat_title'] ?? 'Chat',
      avatarUrl: json['avatar_url'],
      otherUserId: (rawOtherUserId != null && rawOtherUserId.isNotEmpty)
          ? rawOtherUserId
          : null,
    );
  }
}

/// Эффективные настройки чата (результат слияния глобальных и per-chat)
class EffectiveChatSettings {
  final MuteState muteState;
  final bool previewEnabled;
  final bool soundEnabled;
  final String? soundUri;
  final VibrationPattern vibration;
  final bool mentionsOnly;
  final List<String> keywords;

  const EffectiveChatSettings({
    required this.muteState,
    required this.previewEnabled,
    required this.soundEnabled,
    this.soundUri,
    required this.vibration,
    required this.mentionsOnly,
    required this.keywords,
  });

  bool get isMuted => muteState != MuteState.notMuted;
}

// ============ Privacy Settings Models ============

/// Варианты видимости для правил приватности
enum PrivacyVisibility {
  everybody,
  contacts,
  nobody;

  String toJson() => name;
  static PrivacyVisibility fromJson(String value) =>
      PrivacyVisibility.values.firstWhere((e) => e.name == value,
          orElse: () => PrivacyVisibility.contacts);
}

/// Счётчик исключений для одного правила приватности
class PrivacyExceptionCount {
  final int always;
  final int never;

  const PrivacyExceptionCount({this.always = 0, this.never = 0});

  int get total => always + never;

  factory PrivacyExceptionCount.fromJson(Map<String, dynamic> json) =>
      PrivacyExceptionCount(
        always: (json['always'] as num?)?.toInt() ?? 0,
        never: (json['never'] as num?)?.toInt() ?? 0,
      );
}

/// Расширенные настройки приватности
class PrivacySettings {
  final PrivacyVisibility lastSeenVisibility;
  final PrivacyVisibility profilePhotoVisibility;
  final PrivacyVisibility phoneNumberVisibility;
  final PrivacyVisibility phoneDiscovery; // everybody / contacts
  final PrivacyVisibility phoneCallPrivacy;
  final PrivacyVisibility callPrivacy;
  final PrivacyVisibility groupsChannelsPrivacy;
  final PrivacyVisibility bioVisibility;
  final PrivacyVisibility birthdayVisibility;
  final PrivacyVisibility forwardedMessages; // everybody / contacts / nobody
  final PrivacyVisibility voiceMessagesPrivacy;
  final PrivacyVisibility messagesPrivacy; // everybody / contacts
  final int defaultMessageAutoDeleteTime; // seconds: 0, 86400, 604800, 2592000
  final bool showOnlineStatus;
  final bool showReadReceipts;
  final Map<String, PrivacyExceptionCount> exceptionCounts;

  const PrivacySettings({
    this.lastSeenVisibility = PrivacyVisibility.everybody,
    this.profilePhotoVisibility = PrivacyVisibility.everybody,
    this.phoneNumberVisibility = PrivacyVisibility.contacts,
    this.phoneDiscovery = PrivacyVisibility.everybody,
    this.phoneCallPrivacy = PrivacyVisibility.everybody,
    this.callPrivacy = PrivacyVisibility.everybody,
    this.groupsChannelsPrivacy = PrivacyVisibility.everybody,
    this.bioVisibility = PrivacyVisibility.everybody,
    this.birthdayVisibility = PrivacyVisibility.contacts,
    this.forwardedMessages = PrivacyVisibility.everybody,
    this.voiceMessagesPrivacy = PrivacyVisibility.everybody,
    this.messagesPrivacy = PrivacyVisibility.everybody,
    this.defaultMessageAutoDeleteTime = 0,
    this.showOnlineStatus = true,
    this.showReadReceipts = true,
    this.exceptionCounts = const {},
  });

  PrivacySettings copyWith({
    PrivacyVisibility? lastSeenVisibility,
    PrivacyVisibility? profilePhotoVisibility,
    PrivacyVisibility? phoneNumberVisibility,
    PrivacyVisibility? phoneDiscovery,
    PrivacyVisibility? phoneCallPrivacy,
    PrivacyVisibility? callPrivacy,
    PrivacyVisibility? groupsChannelsPrivacy,
    PrivacyVisibility? bioVisibility,
    PrivacyVisibility? birthdayVisibility,
    PrivacyVisibility? forwardedMessages,
    PrivacyVisibility? voiceMessagesPrivacy,
    PrivacyVisibility? messagesPrivacy,
    int? defaultMessageAutoDeleteTime,
    bool? showOnlineStatus,
    bool? showReadReceipts,
    Map<String, PrivacyExceptionCount>? exceptionCounts,
  }) =>
      PrivacySettings(
        lastSeenVisibility: lastSeenVisibility ?? this.lastSeenVisibility,
        profilePhotoVisibility:
            profilePhotoVisibility ?? this.profilePhotoVisibility,
        phoneNumberVisibility:
            phoneNumberVisibility ?? this.phoneNumberVisibility,
        phoneDiscovery: phoneDiscovery ?? this.phoneDiscovery,
        phoneCallPrivacy: phoneCallPrivacy ?? this.phoneCallPrivacy,
        callPrivacy: callPrivacy ?? this.callPrivacy,
        groupsChannelsPrivacy:
            groupsChannelsPrivacy ?? this.groupsChannelsPrivacy,
        bioVisibility: bioVisibility ?? this.bioVisibility,
        birthdayVisibility: birthdayVisibility ?? this.birthdayVisibility,
        forwardedMessages: forwardedMessages ?? this.forwardedMessages,
        voiceMessagesPrivacy:
            voiceMessagesPrivacy ?? this.voiceMessagesPrivacy,
        messagesPrivacy: messagesPrivacy ?? this.messagesPrivacy,
        defaultMessageAutoDeleteTime:
            defaultMessageAutoDeleteTime ?? this.defaultMessageAutoDeleteTime,
        showOnlineStatus: showOnlineStatus ?? this.showOnlineStatus,
        showReadReceipts: showReadReceipts ?? this.showReadReceipts,
        exceptionCounts: exceptionCounts ?? this.exceptionCounts,
      );

  static Map<String, PrivacyExceptionCount> _parseExceptionCounts(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, PrivacyExceptionCount>{};
    raw.forEach((key, value) {
      if (value is Map) {
        out[key.toString()] =
            PrivacyExceptionCount.fromJson(Map<String, dynamic>.from(value));
      }
    });
    return out;
  }

  factory PrivacySettings.fromJson(Map<String, dynamic> json) {
    final callVis = PrivacyVisibility.fromJson(
      (json['call_privacy'] ?? json['phone_call_privacy'] ?? 'everybody')
          .toString(),
    );
    return PrivacySettings(
      lastSeenVisibility: PrivacyVisibility.fromJson(
          (json['last_seen_visibility'] ?? 'everybody').toString()),
      profilePhotoVisibility: PrivacyVisibility.fromJson(
          (json['profile_photo_visibility'] ?? 'everybody').toString()),
      phoneNumberVisibility: PrivacyVisibility.fromJson(
          (json['phone_number_visibility'] ?? 'contacts').toString()),
      phoneDiscovery: PrivacyVisibility.fromJson(
          (json['phone_discovery'] ?? 'everybody').toString()),
      phoneCallPrivacy: callVis,
      callPrivacy: callVis,
      groupsChannelsPrivacy: PrivacyVisibility.fromJson(
          (json['groups_channels_privacy'] ?? 'everybody').toString()),
      bioVisibility: PrivacyVisibility.fromJson(
          (json['bio_visibility'] ?? 'everybody').toString()),
      birthdayVisibility: PrivacyVisibility.fromJson(
          (json['birthday_visibility'] ?? 'contacts').toString()),
      forwardedMessages: PrivacyVisibility.fromJson(
          (json['forwarded_messages'] ?? 'everybody').toString()),
      voiceMessagesPrivacy: PrivacyVisibility.fromJson(
          (json['voice_messages_privacy'] ?? 'everybody').toString()),
      messagesPrivacy: PrivacyVisibility.fromJson(
          (json['messages_privacy'] ?? 'everybody').toString()),
      defaultMessageAutoDeleteTime:
          (json['default_message_auto_delete_time'] as num?)?.toInt() ?? 0,
      showOnlineStatus: json['show_online_status'] ?? true,
      showReadReceipts: json['show_read_receipts'] ?? true,
      exceptionCounts: _parseExceptionCounts(json['exception_counts']),
    );
  }

  Map<String, dynamic> toJson() => {
        'last_seen_visibility': lastSeenVisibility.toJson(),
        'profile_photo_visibility': profilePhotoVisibility.toJson(),
        'phone_number_visibility': phoneNumberVisibility.toJson(),
        'phone_discovery': phoneDiscovery.toJson(),
        'phone_call_privacy': callPrivacy.toJson(),
        'call_privacy': callPrivacy.toJson(),
        'groups_channels_privacy': groupsChannelsPrivacy.toJson(),
        'bio_visibility': bioVisibility.toJson(),
        'birthday_visibility': birthdayVisibility.toJson(),
        'forwarded_messages': forwardedMessages.toJson(),
        'voice_messages_privacy': voiceMessagesPrivacy.toJson(),
        'messages_privacy': messagesPrivacy.toJson(),
        'default_message_auto_delete_time': defaultMessageAutoDeleteTime,
        'show_online_status': showOnlineStatus,
        'show_read_receipts': showReadReceipts,
      };
}

/// Исключение для правила приватности (всегда/никогда для конкретного пользователя)
class PrivacyException {
  final String id;
  final String ruleType;
  final String targetUserId;
  final String targetUserName;
  final String? targetUserAvatarUrl;
  final String exceptionType; // always / never

  const PrivacyException({
    required this.id,
    required this.ruleType,
    required this.targetUserId,
    required this.targetUserName,
    this.targetUserAvatarUrl,
    required this.exceptionType,
  });

  factory PrivacyException.fromJson(Map<String, dynamic> json) {
    final rawAvatar =
        (json['target_user_avatar'] ?? json['avatar_url'])?.toString().trim();
    return PrivacyException(
      id: json['id'] ?? '',
      ruleType: json['rule_type'] ?? '',
      targetUserId: json['target_user_id'] ?? '',
      targetUserName: json['target_user_name'] ?? '',
      targetUserAvatarUrl:
          (rawAvatar != null && rawAvatar.isNotEmpty) ? rawAvatar : null,
      exceptionType: json['exception_type'] ?? 'always',
    );
  }
}

/// Настройки двухэтапной аутентификации
class TwoFactorAuthSettings {
  final bool enabled;
  final bool hasPassword;
  final String passwordHint;
  final String recoveryEmail;
  final int recoveryCodesRemaining;

  const TwoFactorAuthSettings({
    this.enabled = false,
    this.hasPassword = false,
    this.passwordHint = '',
    this.recoveryEmail = '',
    this.recoveryCodesRemaining = 0,
  });

  factory TwoFactorAuthSettings.fromJson(Map<String, dynamic> json) =>
      TwoFactorAuthSettings(
        enabled: json['enabled'] ?? false,
        hasPassword: json['has_password'] ?? false,
        passwordHint: (json['password_hint'] ?? '').toString(),
        recoveryEmail: (json['recovery_email'] ?? '').toString(),
        recoveryCodesRemaining:
            (json['recovery_codes_remaining'] as num?)?.toInt() ?? 0,
      );
}

/// Настройки блокировки приложения
class AppLockSettings {
  final bool hasPin;
  final bool biometricsEnabled;
  final String autoLockTimeout; // immediately, 1min, 5min, 15min, 1hour

  const AppLockSettings({
    this.hasPin = false,
    this.biometricsEnabled = false,
    this.autoLockTimeout = '5min',
  });

  factory AppLockSettings.fromJson(Map<String, dynamic> json) => AppLockSettings(
        hasPin: json['has_pin'] ?? false,
        biometricsEnabled: json['biometrics_enabled'] ?? false,
        autoLockTimeout: json['auto_lock_timeout'] ?? '5min',
      );

  Map<String, dynamic> toJson() => {
        'has_pin': hasPin,
        'biometrics_enabled': biometricsEnabled,
        'auto_lock_timeout': autoLockTimeout,
      };
}

/// Заблокированный пользователь
class BlockedUser {
  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final String blockedAt;

  const BlockedUser({
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    required this.blockedAt,
  });

  factory BlockedUser.fromJson(Map<String, dynamic> json) => BlockedUser(
        userId: json['user_id'] ?? '',
        username: json['username'] ?? '',
        displayName: json['display_name'] ?? '',
        avatarUrl: json['avatar_url'],
        blockedAt: json['blocked_at'] ?? '',
      );
}
