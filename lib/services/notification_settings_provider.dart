import 'dart:async';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'account_manager.dart';
import 'settings_service.dart';
import 'notification_service.dart';
import 'auth_service.dart';
import 'websocket_service.dart';
import '../config/app_config.dart';

/// Provider для управления настройками уведомлений.
/// Синхронизирует глобальные и per-chat настройки с SettingsService и REST API.
class NotificationSettingsProvider extends ChangeNotifier {
  static NotificationSettingsProvider? _activeInstance;
  static NotificationSettingsProvider get instance =>
      _activeInstance ?? NotificationSettingsProvider();

  NotificationSettingsProvider() {
    _activeInstance = this;
    _globalSettings = _settingsService.notificationSettings;
    _chatSettings = Map<String, ChatNotificationSettings>.from(
      _settingsService.allChatNotificationSettings,
    );
  }

  final SettingsService _settingsService = SettingsService();
  final Dio _dio = Dio();

  GlobalNotificationSettings _globalSettings = GlobalNotificationSettings.defaults();
  Map<String, ChatNotificationSettings> _chatSettings = {};
  List<ChatNotificationException> _exceptions = [];
  bool _backgroundConnection = false;
  bool _isInitialized = false;
  bool _isLoadingSettings = false;
  bool _hasLoadedSettings = false;
  Future<void>? _loadSettingsInFlight;
  bool _isLoadingExceptions = false;
  bool _hasLoadedExceptions = false;
  int _exceptionsSeq = 0;
  int _accountEpoch = 0;
  StreamSubscription<WebSocketEvent>? _wsSub;

  String? get _currentUserId => AccountManager().currentAccount?.userId;

  GlobalNotificationSettings get globalSettings => _globalSettings;
  Map<String, ChatNotificationSettings> get chatSettings => _chatSettings;
  List<ChatNotificationException> get exceptions => _exceptions;
  bool get backgroundConnection => _backgroundConnection;
  bool get isInitialized => _isInitialized;
  bool get isLoadingSettings => _isLoadingSettings;
  bool get hasLoadedSettings => _hasLoadedSettings;
  bool get isLoadingExceptions => _isLoadingExceptions;
  bool get hasLoadedExceptions => _hasLoadedExceptions;

  Future<Map<String, String>> _authHeaders() async {
    final token = await AuthService.getToken();
    return {
      'Authorization': 'Bearer ${token ?? ""}',
      'Content-Type': 'application/json',
    };
  }

  /// Инициализация: загрузка из SettingsService, запуск NotificationService и синк с сервером
  Future<void> init() async {
    _activeInstance = this;
    if (_isInitialized) {
      await refreshFromServer();
      return;
    }
    _globalSettings = _settingsService.notificationSettings;
    _chatSettings = _settingsService.allChatNotificationSettings;

    try {
      final prefs = await SharedPreferences.getInstance();
      _backgroundConnection = prefs.getBool('bg_connection_enabled') ?? false;
      await WebSocketService().initKeepAlive();
    } catch (_) {}

    notifyListeners();

    try {
      await NotificationService().init(this);
    } catch (e) {
      debugPrint('NotificationSettingsProvider: NotificationService init error: $e');
    }

    _wsSub?.cancel();
    _wsSub = WebSocketService().eventStream.listen((event) {
      if (event.type == WebSocketEventType.notificationSettingsUpdated) {
        handleNotificationSettingsEvent(event.data);
      }
    });

    _isInitialized = true;
    // Фоновая синхронизация с сервером
    loadSettingsFromServer();
    loadExceptionsFromServer();
  }

  /// Processes a real-time `notification_settings_updated` WebSocket payload.
  @visibleForTesting
  void handleNotificationSettingsEvent(Map<String, dynamic> data) {
    final scope = data['scope']?.toString() ?? 'all';
    if (scope == 'global' || scope == 'all') {
      unawaited(loadSettingsFromServer());
    }
    if (scope == 'exceptions_cleared') {
      _exceptionsSeq++;
      _exceptions = [];
      _chatSettings = {};
      unawaited(_settingsService.resetAllChatNotificationSettings());
      unawaited(NotificationService().removeAllCustomChatChannels());
      notifyListeners();
      unawaited(loadExceptionsFromServer());
    } else if (scope == 'chat' || scope == 'exceptions' || scope == 'all') {
      unawaited(loadExceptionsFromServer());
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }

  /// Обновить глобальные настройки и исключения чатов с сервера.
  Future<void> refreshFromServer() async {
    await Future.wait([
      loadSettingsFromServer(),
      loadExceptionsFromServer(),
    ]);
  }

  /// Перезагрузить настройки при смене аккаунта
  Future<void> reloadForUser() async {
    _accountEpoch++;
    _loadSettingsInFlight = null;
    _exceptionsSeq++;
    _globalSettings = _settingsService.notificationSettings;
    _chatSettings = Map<String, ChatNotificationSettings>.from(
      _settingsService.allChatNotificationSettings,
    );
    _exceptions = [];
    _isLoadingSettings = false;
    _isLoadingExceptions = false;
    _hasLoadedSettings = false;
    _hasLoadedExceptions = false;
    notifyListeners();
    await loadSettingsFromServer();
    await loadExceptionsFromServer();
  }

  /// Включить / выключить постоянное фоновое соединение (Keep-Alive для VPN)
  Future<void> updateBackgroundConnection(bool enabled) async {
    _backgroundConnection = enabled;
    notifyListeners();
    await WebSocketService().setKeepAliveEnabled(enabled);
  }

  /// Загрузить настройки уведомлений с сервера (коалесцирует параллельные запросы)
  Future<void> loadSettingsFromServer() {
    final existing = _loadSettingsInFlight;
    if (existing != null) return existing;
    final future = _doLoadSettingsFromServer();
    _loadSettingsInFlight = future;
    future.whenComplete(() {
      if (identical(_loadSettingsInFlight, future)) {
        _loadSettingsInFlight = null;
      }
    });
    return future;
  }

  Future<void> _doLoadSettingsFromServer() async {
    final epoch = _accountEpoch;
    final reqUserId = _currentUserId;
    _isLoadingSettings = true;
    notifyListeners();
    try {
      final token = await AuthService.getToken();
      if (epoch != _accountEpoch || _currentUserId != reqUserId) return;
      if (token == null || token.isEmpty) return;

      final res = await _dio.get(
        '${AppConfig.baseUrl}/api/settings/notifications',
        options: Options(headers: await _authHeaders()),
      );
      if (epoch != _accountEpoch || _currentUserId != reqUserId) return;

      if (res.statusCode == 200 && res.data != null) {
        final prev = _globalSettings;
        final serverSettings = GlobalNotificationSettings.fromJson(res.data);
        _globalSettings = serverSettings;
        await _settingsService.saveNotificationSettings(serverSettings);
        if (epoch != _accountEpoch || _currentUserId != reqUserId) return;
        final clientStateRelevantChanged = !_hasLoadedSettings ||
            prev.foregroundNotifications != serverSettings.foregroundNotifications ||
            prev.badgeEnabled != serverSettings.badgeEnabled ||
            prev.badgeMode != serverSettings.badgeMode ||
            prev.includeMutedChats != serverSettings.includeMutedChats ||
            prev.repeatNotifications != serverSettings.repeatNotifications;
        if (clientStateRelevantChanged) {
          NotificationService().syncClientState();
        }
        // If Quiet Hours (DND) is enabled and the device moved to a new timezone,
        // keep the server's DND timezone offset aligned automatically.
        final localTzOffset = DateTime.now().timeZoneOffset.inMinutes;
        if (serverSettings.dndEnabled &&
            serverSettings.dndTimezoneOffsetMinutes != localTzOffset) {
          unawaited(
            saveGlobalSettings(
              serverSettings.copyWith(dndTimezoneOffsetMinutes: localTzOffset),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: loadSettingsFromServer error: $e');
    } finally {
      if (epoch == _accountEpoch && _currentUserId == reqUserId) {
        _isLoadingSettings = false;
        _hasLoadedSettings = true;
        notifyListeners();
      }
    }
  }

  /// Загрузить список исключений чатов с сервера
  Future<void> loadExceptionsFromServer() async {
    final epoch = _accountEpoch;
    final reqUserId = _currentUserId;
    final reqSeq = ++_exceptionsSeq;
    _isLoadingExceptions = true;
    notifyListeners();
    try {
      final token = await AuthService.getToken();
      if (reqSeq != _exceptionsSeq ||
          epoch != _accountEpoch ||
          _currentUserId != reqUserId) {
        return;
      }
      if (token == null || token.isEmpty) return;

      final res = await _dio.get(
        '${AppConfig.baseUrl}/api/settings/notifications/exceptions',
        options: Options(headers: await _authHeaders()),
      );

      // Ignore stale responses if account switched or a newer local save/remove occurred while in flight.
      if (reqSeq != _exceptionsSeq ||
          epoch != _accountEpoch ||
          _currentUserId != reqUserId) {
        return;
      }

      if (res.statusCode == 200 && res.data is List) {
        final list = (res.data as List)
            .map((e) => ChatNotificationException.fromJson(e as Map<String, dynamic>))
            .toList();
        _exceptions = list;
        final nextMap = <String, ChatNotificationSettings>{};
        for (final ex in list) {
          nextMap[ex.settings.chatId] = ex.settings;
        }
        _chatSettings = nextMap;
        await _settingsService.resetAllChatNotificationSettings();
        if (reqSeq != _exceptionsSeq ||
            epoch != _accountEpoch ||
            _currentUserId != reqUserId) {
          return;
        }
        for (final ex in list) {
          if (reqSeq != _exceptionsSeq ||
              epoch != _accountEpoch ||
              _currentUserId != reqUserId) {
            return;
          }
          await _settingsService.saveChatNotificationSettings(
            ex.settings.chatId,
            ex.settings,
          );
        }
        if (reqSeq != _exceptionsSeq ||
            epoch != _accountEpoch ||
            _currentUserId != reqUserId) {
          return;
        }
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: loadExceptionsFromServer error: $e');
    } finally {
      if (reqSeq == _exceptionsSeq &&
          epoch == _accountEpoch &&
          _currentUserId == reqUserId) {
        _isLoadingExceptions = false;
        _hasLoadedExceptions = true;
        notifyListeners();
      }
    }
  }

  // ============ Глобальные настройки ============

  /// Сохранить глобальные настройки уведомлений
  Future<void> saveGlobalSettings(GlobalNotificationSettings settings) async {
    final prev = _globalSettings;
    _globalSettings = settings;
    await _settingsService.saveNotificationSettings(settings);
    notifyListeners();

    if (prev.foregroundNotifications != settings.foregroundNotifications ||
        prev.badgeEnabled != settings.badgeEnabled ||
        prev.badgeMode != settings.badgeMode ||
        prev.includeMutedChats != settings.includeMutedChats ||
        prev.repeatNotifications != settings.repeatNotifications) {
      NotificationService().syncClientState();
    }
    if (prev.privateChatSoundUri != settings.privateChatSoundUri ||
        prev.privateChatVibration != settings.privateChatVibration ||
        prev.groupChatSoundUri != settings.groupChatSoundUri ||
        prev.groupChatVibration != settings.groupChatVibration ||
        prev.channelSoundUri != settings.channelSoundUri ||
        prev.channelVibration != settings.channelVibration) {
      unawaited(NotificationService().pruneAndroidDynamicChannels());
    }
    if (prev.accountNotifications && !settings.accountNotifications) {
      unawaited(_unregisterNonActiveAccountTokens());
      unawaited(NotificationService().configureNativeNotifications());
    } else if (!prev.accountNotifications && settings.accountNotifications) {
      unawaited(_registerNonActiveAccountTokens());
      unawaited(NotificationService().configureNativeNotifications());
    }

    try {
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        await _dio.put(
          '${AppConfig.baseUrl}/api/settings/notifications',
          data: settings.toServerJson(),
          options: Options(headers: await _authHeaders()),
        );
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: saveGlobalSettings remote error: $e');
    }
  }

  Future<void> _registerNonActiveAccountTokens() async {
    try {
      final manager = AccountManager();
      final currentId = manager.currentAccount?.userId;
      for (final acct in manager.accounts) {
        if (acct.userId == currentId || acct.token.isEmpty) continue;
        await NotificationService().registerCurrentTokenForAccount(acct.token);
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: _registerNonActiveAccountTokens error: $e');
    }
  }

  Future<void> _unregisterNonActiveAccountTokens() async {
    try {
      final manager = AccountManager();
      final currentId = manager.currentAccount?.userId;
      for (final acct in manager.accounts) {
        if (acct.userId == currentId || acct.token.isEmpty) continue;
        await NotificationService().unregisterPushToken(
          authToken: acct.token,
          clearNativeAuth: false,
        );
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: _unregisterNonActiveAccountTokens error: $e');
    }
  }

  /// Обновить отдельные поля глобальных настроек
  Future<void> updateGlobalSettings({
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
  }) async {
    final effectiveTzOffset = dndTimezoneOffsetMinutes ??
        ((dndEnabled != null || dndStartMinute != null || dndEndMinute != null)
            ? DateTime.now().timeZoneOffset.inMinutes
            : null);
    final updated = _globalSettings.copyWith(
      notificationsEnabled: notificationsEnabled,
      privateChatNotifications: privateChatNotifications,
      privateChatPreview: privateChatPreview,
      privateChatSound: privateChatSound,
      privateChatSoundUri: privateChatSoundUri,
      privateChatVibration: privateChatVibration,
      groupChatNotifications: groupChatNotifications,
      groupChatPreview: groupChatPreview,
      groupChatSound: groupChatSound,
      groupChatSoundUri: groupChatSoundUri,
      groupChatVibration: groupChatVibration,
      channelNotifications: channelNotifications,
      channelPreview: channelPreview,
      channelSound: channelSound,
      channelSoundUri: channelSoundUri,
      channelVibration: channelVibration,
      callNotifications: callNotifications,
      callSound: callSound,
      callVibration: callVibration,
      callRingtone: callRingtone,
      mentionsNotifications: mentionsNotifications,
      keywordsNotifications: keywordsNotifications,
      reactionsNotifications: reactionsNotifications,
      badgeEnabled: badgeEnabled,
      badgeMode: badgeMode,
      popupEnabled: popupEnabled,
      contentPreview: contentPreview,
      includeMutedChats: includeMutedChats,
      accountNotifications: accountNotifications,
      foregroundNotifications: foregroundNotifications,
      repeatNotifications: repeatNotifications,
      keepArchivedUnmuted: keepArchivedUnmuted,
      globalKeywords: globalKeywords,
      dndEnabled: dndEnabled,
      dndStartMinute: dndStartMinute,
      dndEndMinute: dndEndMinute,
      dndTimezoneOffsetMinutes: effectiveTzOffset,
    );
    await saveGlobalSettings(updated);
  }

  // ============ Per-chat настройки ============

  /// Получить per-chat настройки
  ChatNotificationSettings? getChatSettings(String chatId) {
    return _chatSettings[chatId];
  }

  /// Получить эффективные настройки для чата (per-chat или категории/глобальные)
  EffectiveChatSettings getEffectiveSettings(
    String chatId, {
    String? chatType,
  }) {
    return _settingsService.getEffectiveChatSettings(
      chatId,
      chatType: chatType,
    );
  }

  /// Проверяет, заглушен ли чат с учётом наследования от категории.
  bool isChatMuted(String chatId, {String? chatType}) {
    return getEffectiveSettings(chatId, chatType: chatType).isMuted;
  }

  /// Сохранить per-chat настройки
  Future<void> saveChatSettings(String chatId, ChatNotificationSettings settings) async {
    if (settings.isDefaultOnly) {
      await removeChatSettings(chatId);
      return;
    }
    _exceptionsSeq++;
    _chatSettings[chatId] = settings;
    await _settingsService.saveChatNotificationSettings(chatId, settings);
    notifyListeners();

    try {
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        await _dio.put(
          '${AppConfig.baseUrl}/api/settings/notifications/chats/$chatId',
          data: settings.toServerJson(),
          options: Options(headers: await _authHeaders()),
        );
        unawaited(loadExceptionsFromServer());
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: saveChatSettings remote error: $e');
    }
  }

  /// Установить mute для чата
  Future<void> setMuteState(String chatId, MuteState state, {DateTime? until}) async {
    final existing = _chatSettings[chatId];
    final updated = (existing ?? ChatNotificationSettings(chatId: chatId)).copyWith(
      muteState: state,
      muteUntil: until,
    );
    await saveChatSettings(chatId, updated);
  }

  /// Установить mentions-only для чата
  Future<void> setMentionsOnly(String chatId, bool mentionsOnly) async {
    final existing = _chatSettings[chatId];
    final updated = (existing ?? ChatNotificationSettings(chatId: chatId)).copyWith(
      mentionsOnly: mentionsOnly,
    );
    await saveChatSettings(chatId, updated);
  }

  /// Установить ключевые слова для чата
  Future<void> setKeywords(String chatId, List<String> keywords) async {
    final existing = _chatSettings[chatId];
    final updated = (existing ?? ChatNotificationSettings(chatId: chatId)).copyWith(
      keywords: keywords,
    );
    await saveChatSettings(chatId, updated);
  }

  /// Удалить per-chat настройки (вернуть к глобальным)
  Future<void> removeChatSettings(String chatId) async {
    _exceptionsSeq++;
    _chatSettings.remove(chatId);
    _exceptions.removeWhere((ex) => ex.settings.chatId == chatId);
    await _settingsService.removeChatNotificationSettings(chatId);
    unawaited(
      NotificationService().applyChatChannelSettings(
        chatId: chatId,
        chatTitle: '',
        isGroup: false,
        useCustomChannel: false,
      ),
    );
    notifyListeners();

    try {
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        await _dio.delete(
          '${AppConfig.baseUrl}/api/settings/notifications/chats/$chatId',
          options: Options(headers: await _authHeaders()),
        );
      }
    } catch (e) {
      debugPrint('NotificationSettingsProvider: removeChatSettings remote error: $e');
    }
  }

  /// Сбросить все настройки уведомлений к дефолтным (глобальные и per-chat)
  Future<bool> resetAllSettings() async {
    _exceptionsSeq++;
    _globalSettings = GlobalNotificationSettings.defaults();
    _chatSettings = {};
    _exceptions = [];

    await _settingsService.saveNotificationSettings(_globalSettings);
    await _settingsService.resetAllChatNotificationSettings();
    unawaited(NotificationService().removeAllCustomChatChannels());
    NotificationService().syncClientState();
    notifyListeners();

    try {
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        final headers = await _authHeaders();
        await _dio.post(
          '${AppConfig.baseUrl}/api/settings/notifications/reset',
          options: Options(headers: headers),
        );
        await _dio.delete(
          '${AppConfig.baseUrl}/api/settings/notifications/exceptions',
          options: Options(headers: headers),
        );
      }
      return true;
    } catch (e) {
      debugPrint('NotificationSettingsProvider: resetAllSettings remote error: $e');
      return false;
    }
  }

  /// Сбросить все per-chat настройки
  Future<bool> resetAllChatSettings() async {
    _exceptionsSeq++;
    _chatSettings = {};
    _exceptions = [];
    await _settingsService.resetAllChatNotificationSettings();
    unawaited(NotificationService().removeAllCustomChatChannels());
    notifyListeners();

    try {
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        await _dio.delete(
          '${AppConfig.baseUrl}/api/settings/notifications/exceptions',
          options: Options(headers: await _authHeaders()),
        );
      }
      return true;
    } catch (e) {
      debugPrint('NotificationSettingsProvider: resetAllChatSettings remote error: $e');
      return false;
    }
  }

  static final RegExp _unicodeWordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);

  static bool _isWordCharStr(String ch) => _unicodeWordChar.hasMatch(ch);

  /// Word-boundary keyword match (matching backend `keywordMatchesMessage`, full Unicode).
  static bool matchesKeyword(String text, String keyword) {
    final lowerText = text.trim().toLowerCase();
    final kw = keyword.trim().toLowerCase();
    if (lowerText.isEmpty || kw.isEmpty) return false;
    final kwRunes = kw.runes.toList();
    final kwStartsWord = _isWordCharStr(String.fromCharCode(kwRunes.first));
    final kwEndsWord = _isWordCharStr(String.fromCharCode(kwRunes.last));
    var start = 0;
    while (start <= lowerText.length - kw.length) {
      final idx = lowerText.indexOf(kw, start);
      if (idx < 0) return false;
      final end = idx + kw.length;
      final leftOk = !kwStartsWord ||
          idx == 0 ||
          !_isWordCharStr(lowerText.substring(0, idx).characters.last);
      final rightOk = !kwEndsWord ||
          end >= lowerText.length ||
          !_isWordCharStr(lowerText.substring(end).characters.first);
      if (leftOk && rightOk) return true;
      start = idx + 1;
    }
    return false;
  }

  /// Проверить, нужно ли показывать уведомление о реакции в этом чате
  bool shouldShowReactionNotification(
    String chatId, {
    String? chatType,
  }) {
    if (!_globalSettings.notificationsEnabled ||
        !_globalSettings.reactionsNotifications ||
        _globalSettings.isWithinDND()) {
      return false;
    }
    final effective = getEffectiveSettings(chatId, chatType: chatType);
    return !effective.isMuted;
  }

  /// Проверить, нужно ли показывать уведомление для чата
  bool shouldShowNotification(
    String chatId, {
    bool isMention = false,
    String? messageText,
    String? chatType,
  }) {
    if (!_globalSettings.notificationsEnabled) return false;

    final effective = getEffectiveSettings(chatId, chatType: chatType);
    final rawText = (messageText ?? '').trim();
    // Per-chat keywords always work even when global keywordsNotifications is off;
    // global keywords are included in `effective.keywords` only when global toggle is on.
    final hasKeywordMatch = rawText.isNotEmpty &&
        effective.keywords.any((kw) => matchesKeyword(rawText, kw));

    if (_globalSettings.isWithinDND() && !hasKeywordMatch) {
      return false;
    }

    if (effective.isMuted && !hasKeywordMatch) {
      final rawChat = _chatSettings[chatId] ??
          _settingsService.allChatNotificationSettings[chatId];
      final now = DateTime.now();
      final explicitlyMuted = rawChat != null &&
          (rawChat.muteState == MuteState.muted ||
              (rawChat.muteState == MuteState.mutedUntil &&
                  rawChat.muteUntil != null &&
                  rawChat.muteUntil!.isAfter(now)));
      final mentionOverride = isMention && _globalSettings.mentionsNotifications;
      if (explicitlyMuted || !mentionOverride) return false;
    }
    if (effective.mentionsOnly && !isMention && !hasKeywordMatch) return false;

    return true;
  }
}
