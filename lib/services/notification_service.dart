import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show Color, Widget, WidgetsBindingObserver, AppLifecycleState, WidgetsBinding;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../config/app_config.dart';
import '../l10n/app_localizations.dart';
import '../screens/chat/channel_screen.dart';
import '../screens/chat/group_chat_screen.dart';
import '../screens/chat/private_chat_screen.dart';
import '../screens/settings/profile_screen.dart';
import '../screens/settings/widgets/update_dialog.dart';
import '../utils/image_utils.dart';
import '../utils/swipe_back_route.dart';
import 'account_manager.dart';
import 'account_switch_orchestrator.dart';
import 'auth_service.dart';
import 'chat_instant_cache.dart';
import 'community_service.dart';
import 'contacts_service.dart';
import 'database/app_database.dart';
import 'deep_link_service.dart';
import 'desktop_tray_service.dart';
import 'notification_service_hms.dart';
import 'notification_settings_provider.dart';
import 'notifications/background_handlers.dart';
import 'notifications/call_notifications.dart';
import 'notifications/message_notification_presenter.dart';
import 'notifications/notification_channels.dart';
import 'notifications/notification_decider.dart';
import 'notifications/notification_dedup_store.dart';
import 'notifications/notification_history_store.dart';
import 'notifications/notification_payload.dart';
import 'profile_instant_cache.dart';
import 'push_service_detector.dart';
import 'settings_service.dart';
import 'sound_preview_service.dart';
import 'tiling_layout_controller.dart';
import 'unread_count_provider.dart';
import 'update_service.dart';
import 'web_notification_helper.dart';
import 'websocket_service.dart';

export 'notifications/background_handlers.dart'
    show firebaseMessagingBackgroundHandler, hmsMessagingBackgroundHandler;
export 'notifications/notification_images.dart'
    show downloadOrGetCachedImage, downloadOrGetCachedAvatar;

/// Result of the system notification sound picker.
class ChatSoundPick {
  const ChatSoundPick({required this.uri, required this.title});

  /// null = system default sound, '' = silent, otherwise a content URI.
  final String? uri;
  final String title;
}

/// Central notification facade.
///
/// Every notification is an OS system notification (no custom in-app banners):
///
/// * **Foreground**: the app renders notifications itself from WebSocket events
///   (and from FCM/HMS foreground messages as a fallback, de-duplicated by
///   message ID). The server does not push to foreground devices
///   (`client_state`, see backend `api/websocket_client_state.go`).
/// * **Background / killed**: the server sends FCM/HMS/APNs notification messages
///   that the OS renders with the same `tag chat_<id>` as foreground notifications.
/// * **Desktop / Web**: no push service — the WebSocket is always the source.
class NotificationService with WidgetsBindingObserver {
  NotificationService._internal();
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;

  static const MethodChannel _native = MethodChannel('app.theaver.messenger/push_detector');

  /// Native chat-notification renderer (Android) / notification config (iOS).
  /// On Android every chat notification — WebSocket or FCM/HMS push — is drawn by
  /// the same native code: chat avatar, history, "Ответить"/"Прочитано".
  static const MethodChannel _nativeNotifications =
      MethodChannel('app.theaver.messenger/native_notifications');

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  FirebaseMessaging? _firebaseMessaging;
  final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  late final MessageNotificationPresenter _presenter = MessageNotificationPresenter(_localNotifications);
  HMSPushService? _hmsPushService;
  final PushServiceDetector _detector = PushServiceDetector();
  final NotificationDedupStore _dedup = NotificationDedupStore.instance;
  final Map<String, Timer> _repeatTimers = <String, Timer>{};
  final Map<String, Timer> _wsFallbackTimers = <String, Timer>{};
  final Map<String, String> _wsFallbackChatIds = <String, String>{};
  final Map<String, DateTime> _recentAlbumGroups = <String, DateTime>{};
  final Map<String, DateTime> _lastChatAlertAt = <String, DateTime>{};

  NotificationSettingsProvider? _settingsProvider;
  String? _pushToken;
  bool _initialized = false;
  bool _pushAvailable = false;
  bool _tokenSyncedWithServer = false;
  bool _tokenRegistrationInFlight = false;
  bool _pendingTokenRegistration = false;
  bool _localNotificationsReady = false;
  VoidCallback? _onMainScreenReadyCallback;

  int _unreadCount = 0;
  int _lastSyncedBadgeCount = -1;
  int get unreadCount => _unreadCount;
  String? get pushToken => _pushToken;
  bool get isInitialized => _initialized;
  PushServiceType get pushServiceType => _detector.serviceType;

  /// True when FCM/HMS is initialized and a token is registered, i.e. the server
  /// can reach this device while it is backgrounded.
  bool get isPushAvailable => _pushAvailable;

  /// Flag set by MainScreen when navigation from a notification tap is safe.
  bool isMainScreenReady = false;

  void registerMainScreenReadyCallback(VoidCallback cb) {
    _onMainScreenReadyCallback = cb;
  }

  static bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
  static bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Windows/Linux use local_notifier; Android/iOS/macOS use flutter_local_notifications.
  static bool get _usesLocalNotifier => !kIsWeb && (Platform.isWindows || Platform.isLinux);

  // ======================= Active chat / lifecycle =======================

  /// Reference-counted chats currently open in visible tiles/routes
  /// (notifications suppressed while focused).
  final Map<String, int> _activeChatRefCounts = <String, int>{};

  Iterable<String> get _activeChatIds => _activeChatRefCounts.keys;

  String? get currentActiveChatId =>
      _activeChatRefCounts.isNotEmpty ? _activeChatRefCounts.keys.last : null;
  set currentActiveChatId(String? value) => setActiveChat(value);

  bool _isAppInForeground = true;
  bool get isAppInForeground => _isAppInForeground;

  /// Whether a chat is open on screen. Only meaningful while the app/window is
  /// in the foreground — a chat left open in a minimized window is not "seen".
  bool isChatActive(String chatId) {
    if (chatId.isEmpty || !_isAppInForeground) return false;
    return (_activeChatRefCounts[chatId] ?? 0) > 0 ||
        TilingLayoutController.instance.isChatOpenInAnyTile(chatId);
  }

  void addActiveChat(String chatId) {
    if (chatId.isEmpty) return;
    final nextCount = (_activeChatRefCounts.remove(chatId) ?? 0) + 1;
    _activeChatRefCounts[chatId] = nextCount;
    cancelChatNotifications(chatId);
    _syncClientState();
  }

  void removeActiveChat(String chatId) {
    if (chatId.isEmpty) return;
    final current = _activeChatRefCounts[chatId] ?? 0;
    if (current <= 1) {
      _activeChatRefCounts.remove(chatId);
    } else {
      _activeChatRefCounts[chatId] = current - 1;
    }
    _syncClientState();
  }

  /// Clears all active-chat refcounts (used on account switch / logout).
  void clearAllActiveChats() {
    if (_activeChatRefCounts.isEmpty) return;
    _activeChatRefCounts.clear();
    _syncClientState();
  }

  /// Sets the chat currently open on this device (legacy single-chat API).
  void setActiveChat(String? chatId, {String? previousChatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      addActiveChat(chatId);
    } else if (previousChatId != null && previousChatId.isNotEmpty) {
      removeActiveChat(previousChatId);
    } else if (!TilingLayoutController.instance.isWorkspaceMounted) {
      _activeChatRefCounts.clear();
      _syncClientState();
    } else {
      final openIds = TilingLayoutController.instance.chatTiles.map((t) => t.chatId).toSet();
      _activeChatRefCounts.removeWhere((id, _) => !openIds.contains(id));
      _syncClientState();
    }
  }

  /// App/window/tab went to background (also called by DesktopTrayService and the web helper).
  void onAppPause() {
    if (!_isAppInForeground) return;
    _isAppInForeground = false;
    _syncClientState();
  }

  /// App/window/tab returned to foreground.
  void onAppResume() {
    if (_isAppInForeground) return;
    _isAppInForeground = true;
    _syncClientState();
    for (final id in _activeChatIds.toList()) {
      cancelChatNotifications(id);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` (notification shade, app switcher, incoming system dialog) is
    // NOT background: the user is still in the app.
    if (state == AppLifecycleState.resumed) {
      onAppResume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!_isDesktop) onAppPause();
    }
  }

  /// Synchronizes foreground state, active chat IDs, and foreground/badge settings
  /// with both WebSocket and native notification layers.
  void syncClientState() => _syncClientState();

  /// Removes stale unused Android dynamic sound/vibration channels.
  Future<void> pruneAndroidDynamicChannels() async {
    if (!_isAndroid) return;
    try {
      await _nativeNotifications.invokeMethod('pruneNotificationChannels');
    } catch (_) {}
  }

  void _syncClientState() {
    final active = <String>{
      ..._activeChatIds,
      if (TilingLayoutController.instance.isWorkspaceMounted)
        ...TilingLayoutController.instance.visibleChatIds,
    }.where((id) => id.isNotEmpty).toList();
    WebSocketService().sendClientState(
      isForeground: _isAppInForeground,
      activeChatId: _isAppInForeground ? currentActiveChatId : null,
      activeChatIds: _isAppInForeground ? active : const <String>[],
      pushAvailable: _pushAvailable && _tokenSyncedWithServer,
    );
    final gs = _settingsProvider?.globalSettings ??
        SettingsService().notificationSettings;
    if (_isAndroid) {
      _nativeNotifications.invokeMethod('setState', <String, dynamic>{
        'foreground': _isAppInForeground,
        'foreground_enabled': foregroundNotificationsEnabled,
        'active_chat_ids': _isAppInForeground ? active : <String>[],
        'badge_enabled': gs.badgeEnabled,
        'badge_mode': gs.badgeMode == BadgeMode.chats ? 'chats' : 'messages',
        'repeat_notifications': gs.repeatNotifications,
      }).catchError((_) {});
    } else if (!kIsWeb && Platform.isIOS) {
      _nativeNotifications.invokeMethod('setState', <String, dynamic>{
        'repeat_notifications': gs.repeatNotifications,
      }).catchError((_) {});
    }
  }

  /// Passes API URLs, auth token, canonical device ID, and locale to native code
  /// so notification actions ("Ответить"/"Прочитано") work without Flutter running.
  Future<void> configureNativeNotifications({String? localeOverride}) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      final token = await AuthService.getToken() ?? '';
      final userId = await AuthService.getUserId() ?? '';
      final deviceId = token.isNotEmpty
          ? await _resolveSessionDeviceId(token, fallback: '')
          : '';
      final effectiveLocale =
          (localeOverride != null && localeOverride.trim().isNotEmpty)
              ? localeOverride.trim()
              : (AppLocalizations.current?.locale.languageCode ?? 'ru');
      final gs = _settingsProvider?.globalSettings ??
          SettingsService().notificationSettings;
      final accountTokens = <String, String>{};
      if (userId.isNotEmpty && token.isNotEmpty) {
        accountTokens[userId] = token;
      }
      if (gs.accountNotifications) {
        for (final acct in AccountManager().accounts) {
          if (acct.userId.isNotEmpty && acct.token.isNotEmpty) {
            accountTokens[acct.userId] = acct.token;
          }
        }
      }
      await _nativeNotifications.invokeMethod('configure', <String, dynamic>{
        'base_url': AppConfig.baseUrl,
        'storage_url': AppConfig.storageUrl,
        'token': token,
        'user_id': userId,
        'device_id': deviceId,
        'locale': effectiveLocale,
        'app_build': AppConfig.currentBuildNumber,
        'badge_enabled': gs.badgeEnabled,
        'account_tokens': accountTokens,
        'clear_session': false,
      });
    } catch (e) {
      debugPrint('NotificationService: native configure failed: $e');
    }
  }

  /// Clears stored auth credentials in native notification storage without
  /// calling remote unregister (for locally/remotely terminated sessions).
  Future<void> clearNativeNotificationsAuth() async {
    _tokenSyncedWithServer = false;
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await _nativeNotifications.invokeMethod('configure', <String, dynamic>{
        'base_url': AppConfig.baseUrl,
        'storage_url': AppConfig.storageUrl,
        'token': '',
        'user_id': '',
        'device_id': '',
        'clear_session': true,
      });
    } catch (_) {}
  }

  Future<void> _initNativeNotificationBridge() async {
    if (!_isAndroid) return;
    _nativeNotifications.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationTap') {
        final payload = (call.arguments as Map?)?['payload']?.toString();
        if (payload != null && payload.isNotEmpty) {
          _navigateFromNotificationData(normalizePushPayload(payload));
        }
        return true;
      }
      if (call.method == 'onNativePushEvent') {
        final raw = call.arguments;
        if (raw is Map) {
          unawaited(_handlePushData(Map<String, dynamic>.from(raw)));
        }
        return true;
      }
      if (call.method == 'onChatDismissed') {
        final args = call.arguments as Map?;
        final cid = args?['chat_id']?.toString() ?? '';
        if (cid.isNotEmpty) {
          final markedRead = args?['marked_read'] == true;
          final rawRem = args?['remaining_unread'];
          final remainingUnread = rawRem is num
              ? rawRem.toInt()
              : int.tryParse(rawRem?.toString() ?? '');
          if (remainingUnread == null || remainingUnread <= 0) {
            _repeatTimers.remove(cid)?.cancel();
          }
          if (markedRead) {
            final safeUnread = (remainingUnread ?? 0) < 0 ? 0 : (remainingUnread ?? 0);
            if (CommunityService.isCommunityChannelId(cid)) {
              CommunityService.incrementChannelUnread(
                cid,
                absoluteUnread: safeUnread,
              );
            } else {
              if (safeUnread <= 0) {
                UnreadCountProvider.activeInstance?.clear(cid);
              } else {
                UnreadCountProvider.activeInstance?.setCount(cid, safeUnread);
              }
              unawaited(
                AppDatabase().updateUnreadCount(cid, safeUnread).catchError((_) {}),
              );
            }
          }
        }
        return true;
      }
      return null;
    });
    try {
      final initial = await _nativeNotifications.invokeMethod<String>('getInitialTap');
      if (initial != null && initial.isNotEmpty) {
        _navigateFromNotificationData(normalizePushPayload(initial));
      }
    } catch (_) {}
  }

  // ======================= Pending navigation / calls =======================

  Map<String, dynamic>? _pendingNotificationData;
  Map<String, dynamic>? get pendingNotificationData => _pendingNotificationData;
  bool get hasPendingNotification => _pendingNotificationData != null;

  void Function(String action, Map<String, dynamic> callData)? _callActionHandler;
  Map<String, dynamic>? _pendingCallAction;

  void registerCallActionHandler(
    void Function(String action, Map<String, dynamic> callData) handler,
  ) {
    _callActionHandler = handler;
    final pending = _pendingCallAction;
    if (pending != null) {
      _pendingCallAction = null;
      Future.microtask(() => handler(
            pending['action']?.toString() ?? 'open_call',
            Map<String, dynamic>.from(pending['data'] as Map),
          ));
    }
  }

  void _dispatchCallAction(String action, Map<String, dynamic> callData) {
    final handler = _callActionHandler;
    if (handler != null) {
      handler(action, callData);
    } else {
      _pendingCallAction = <String, dynamic>{'action': action, 'data': callData};
    }
  }

  void consumePendingNotification() {
    _onMainScreenReadyCallback?.call();
    final pendingCall = _pendingCallAction;
    if (pendingCall != null && _callActionHandler != null) {
      _pendingCallAction = null;
      _callActionHandler!(
        pendingCall['action']?.toString() ?? 'open_call',
        Map<String, dynamic>.from(pendingCall['data'] as Map),
      );
    }
    final data = _pendingNotificationData;
    if (data != null) {
      _pendingNotificationData = null;
      _navigateFromNotificationData(data);
    }
  }

  // ======================= Initialization =======================

  StreamSubscription? _wsSubscription;

  /// Initializes notifications. Each step is isolated: a failing push provider
  /// (e.g. FCM `SERVICE_NOT_AVAILABLE`, missing iOS Firebase config) must never
  /// disable local/WebSocket notifications.
  Future<void> init(NotificationSettingsProvider settingsProvider) async {
    if (_initialized) return;
    _initialized = true;
    _settingsProvider = settingsProvider;
    WidgetsBinding.instance.addObserver(this);

    await _step('push detection', _detector.detect);
    debugPrint('NotificationService: push service = ${_detector.serviceType}');

    if (kIsWeb) {
      WebNotificationHelper.init(onTabHidden: onAppPause, onTabVisible: onAppResume);
    } else {
      if (_isDesktop) await _step('desktop tray', () => DesktopTrayService().init());
      if (_usesLocalNotifier) {
        await _step('local_notifier', () => localNotifier.setup(
              appName: 'Theaver',
              shortcutPolicy: ShortcutPolicy.requireCreate,
            ));
      } else {
        await _step('local notifications', _initLocalNotifications);
      }
    }

    // WebSocket notifications work regardless of the push provider outcome.
    _subscribeWebSocketMessages();
    await _step('native notifications', () async {
      await configureNativeNotifications();
      await _initNativeNotificationBridge();
    });

    if (_isMobile) {
      switch (_detector.serviceType) {
        case PushServiceType.gms:
          await _step('FCM', _initFCM);
          break;
        case PushServiceType.hms:
          await _step('HMS', _initHMS);
          break;
        case PushServiceType.none:
          debugPrint('NotificationService: no push service, WebSocket notifications only');
          break;
      }
    }
    _syncClientState();
    debugPrint('NotificationService: initialized (push=${_detector.serviceType}, available=$_pushAvailable)');
  }

  Future<void> _step(String name, Future<void> Function() body) async {
    try {
      await body();
    } catch (e, st) {
      debugPrint('NotificationService: $name init failed: $e\n$st');
    }
  }

  Future<void> _initLocalNotifications() async {
    const darwinIOS = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      // On iOS AppDelegate registers localized categories; keep [] so they are not overwritten.
      notificationCategories: <DarwinNotificationCategory>[],
    );
    final darwinMacOS = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      notificationCategories: MessageNotificationPresenter.darwinCategories(),
    );
    await _localNotifications.initialize(
      InitializationSettings(
        android: const AndroidInitializationSettings('@drawable/ic_notification'),
        iOS: darwinIOS,
        macOS: darwinMacOS,
      ),
      onDidReceiveNotificationResponse: _onLocalNotificationResponse,
      onDidReceiveBackgroundNotificationResponse: notificationActionBackgroundHandler,
    );
    _localNotificationsReady = true;

    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();
      await NotificationChannels.ensureBaseChannels(_localNotifications);
    } else if (!kIsWeb && Platform.isIOS) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (!kIsWeb && Platform.isMacOS) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }

    final launch = await _localNotifications.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true && launch?.notificationResponse != null) {
      _onLocalNotificationResponse(launch!.notificationResponse!);
    }
  }

  // ======================= Push providers =======================

  Future<void> _initFCM() async {
    _firebaseMessaging = FirebaseMessaging.instance;

    // Handlers first: they must work even if permission/token calls fail.
    FirebaseMessaging.onMessage.listen((m) => _handlePushData(m.data));
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _navigateFromNotificationData(m.data));
    if (kIsWeb || !Platform.isAndroid) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }
    _firebaseMessaging!.onTokenRefresh.listen((token) {
      _pushToken = token;
      _pushAvailable = token.isNotEmpty;
      _tokenSyncedWithServer = false;
      _registerPushTokenOnServer(token, 'fcm').whenComplete(() {
        _syncClientState();
        unawaited(_refreshOtherAccountTokensIfEnabled(token, 'fcm'));
      });
    });

    if (!kIsWeb && Platform.isIOS) {
      // In foreground the app renders notifications itself (WebSocket); a push
      // that still arrives (state race) is handled in onMessage + de-duplicated.
      await _firebaseMessaging!.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );
    }

    await _step('FCM permission', () async {
      final settings = await _firebaseMessaging!.requestPermission(alert: true, badge: true, sound: true);
      debugPrint('NotificationService: FCM permission = ${settings.authorizationStatus}');
    });

    await _step('FCM initial message', () async {
      final initial = await _firebaseMessaging!.getInitialMessage();
      if (initial != null) _navigateFromNotificationData(initial.data);
    });

    final token = await _firebaseMessaging!.getToken();
    if (token != null && token.isNotEmpty) {
      _pushToken = token;
      _pushAvailable = true;
      await _registerPushTokenOnServer(token, 'fcm');
    }
  }

  Future<void> _initHMS() async {
    _hmsPushService = HMSPushService();
    _hmsPushService!.onMessageReceived.listen(_handlePushData);
    _hmsPushService!.onMessageOpenedApp.listen(_navigateFromNotificationData);
    _hmsPushService!.onTokenRefresh.listen((token) {
      _pushToken = token;
      _pushAvailable = token.isNotEmpty;
      _tokenSyncedWithServer = false;
      _registerPushTokenOnServer(token, 'hms').whenComplete(() {
        _syncClientState();
        unawaited(_refreshOtherAccountTokensIfEnabled(token, 'hms'));
      });
    });
    await _hmsPushService!.registerBackgroundMessageHandler(hmsMessagingBackgroundHandler);
    await _hmsPushService!.requestPermission();

    await _step('HMS initial notification', () async {
      final initial = await _hmsPushService!.getInitialNotification();
      if (initial != null && initial.isNotEmpty) _navigateFromNotificationData(initial);
    });

    final token = await _hmsPushService!.getToken();
    if (token != null && token.isNotEmpty) {
      _pushToken = token;
      _pushAvailable = true;
      await _registerPushTokenOnServer(token, 'hms');
    } else {
      Future<void>.delayed(const Duration(seconds: 8), () {
        if (_pushToken == null || _pushToken!.isEmpty) {
          unawaited(registerCurrentToken());
        }
      });
    }
  }

  // ======================= Token registration =======================

  String? _extractDeviceIdFromJwt(String? jwt) {
    if (jwt == null || jwt.isEmpty) return null;
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final map = jsonDecode(decoded);
      if (map is Map) {
        final devId = map['device_id']?.toString().trim();
        if (devId != null && devId.isNotEmpty) {
          return devId;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String> _resolveSessionDeviceId(
    String? authToken, {
    String fallback = 'unknown',
  }) async {
    final jwtDeviceId = _extractDeviceIdFromJwt(authToken);
    if (jwtDeviceId != null && jwtDeviceId.isNotEmpty) {
      return jwtDeviceId;
    }
    final acctDeviceId = AccountManager().currentDeviceId;
    if (acctDeviceId != null && acctDeviceId.isNotEmpty) {
      return acctDeviceId;
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('current_device_id') ??
        prefs.getString('device_id') ??
        fallback;
  }

  Future<void> _registerPushTokenOnServer(
    String token,
    String type, {
    String? authTokenOverride,
  }) async {
    final isPrimaryAccount = authTokenOverride == null;
    try {
      final authToken = authTokenOverride ?? await AuthService.getToken();
      if (authToken == null || authToken.isEmpty) {
        if (isPrimaryAccount) _tokenSyncedWithServer = false;
        debugPrint('NotificationService: $type token will be registered after login');
        return;
      }
      final deviceId = await _resolveSessionDeviceId(authToken);
      var deviceName = '';
      try {
        deviceName = (await AccountManager().getCurrentDeviceInfo()).deviceName.trim();
      } catch (_) {}
      final updateService = AppUpdateService.instance;
      final payload = <String, dynamic>{
        'token': token,
        'push_token': token,
        'fcm_token': token,
        'service_type': type,
        'type': type,
        'device_id': deviceId,
        if (deviceName.isNotEmpty) 'device_name': deviceName,
        'platform': updateService.getPlatform(),
        'app_version': await updateService.getCurrentVersion(),
        'app_build': await updateService.getCurrentBuildNumber(),
        'architecture': await updateService.getDeviceArchitecture(),
        'update_channel': await updateService.getChannel(),
        'auto_check_updates': await updateService.isAutoCheckEnabled(),
        // Android renders chat pushes natively (data messages): avatar, history,
        // reply/read actions — the same look as foreground notifications.
        if (_isAndroid) 'push_render': 'native',
      };
      final options = Options(headers: <String, String>{
        'Authorization': 'Bearer $authToken',
        'Content-Type': 'application/json',
      });
      try {
        await Dio().put('${AppConfig.baseUrl}/api/sessions/push-token', data: payload, options: options);
      } catch (_) {
        await Dio().post('${AppConfig.baseUrl}/api/notifications/push-token', data: payload, options: options);
      }
      if (isPrimaryAccount) _tokenSyncedWithServer = true;
      debugPrint('NotificationService: $type push token registered');
    } catch (e) {
      if (isPrimaryAccount) _tokenSyncedWithServer = false;
      debugPrint('NotificationService: failed to register $type token: $e');
    }
  }

  /// Registers the current device push token for a secondary saved account
  /// (e.g. when `accountNotifications` is toggled back on).
  Future<void> registerCurrentTokenForAccount(String authToken) async {
    final token = _pushToken;
    if (token == null || token.isEmpty || authToken.isEmpty) return;
    await _registerPushTokenOnServer(
      token,
      _detector.serviceType == PushServiceType.hms ? 'hms' : 'fcm',
      authTokenOverride: authToken,
    );
  }

  /// Re-registers a rotated FCM/HMS token for all secondary saved accounts
  /// when `accountNotifications` is enabled so background accounts never keep stale tokens.
  Future<void> _refreshOtherAccountTokensIfEnabled(
    String token,
    String type,
  ) async {
    if (token.isEmpty) return;
    final gs = _settingsProvider?.globalSettings ??
        SettingsService().notificationSettings;
    if (!gs.accountNotifications) return;
    try {
      final manager = AccountManager();
      final currentId = manager.currentAccount?.userId;
      for (final acct in manager.accounts) {
        if (acct.userId == currentId || acct.token.isEmpty) continue;
        await _registerPushTokenOnServer(
          token,
          type,
          authTokenOverride: acct.token,
        );
      }
    } catch (e) {
      debugPrint('NotificationService: refresh secondary tokens warning: $e');
    }
  }

  Future<void> registerCurrentToken() async {
    if (_tokenRegistrationInFlight) {
      _pendingTokenRegistration = true;
      return;
    }
    _tokenRegistrationInFlight = true;
    try {
      do {
        _pendingTokenRegistration = false;
        _tokenSyncedWithServer = false;
        if (_pushToken == null || _pushToken!.isEmpty) {
          try {
            if (_detector.serviceType == PushServiceType.hms) {
              _pushToken = await _hmsPushService?.getToken();
            } else if (_detector.serviceType == PushServiceType.gms) {
              _pushToken = await _firebaseMessaging?.getToken();
            }
          } catch (e) {
            debugPrint('NotificationService: token refresh failed: $e');
          }
        }
        final token = _pushToken;
        if (token != null && token.isNotEmpty) {
          _pushAvailable = true;
          final serviceType =
              _detector.serviceType == PushServiceType.hms ? 'hms' : 'fcm';
          await _registerPushTokenOnServer(token, serviceType);
          await _refreshOtherAccountTokensIfEnabled(token, serviceType);
        }
        await configureNativeNotifications();
        _syncClientState();
      } while (_pendingTokenRegistration);
    } finally {
      _tokenRegistrationInFlight = false;
    }
  }

  Future<void> unregisterPushToken({
    String? authToken,
    String? deviceId,
    bool clearNativeAuth = true,
  }) async {
    if (clearNativeAuth) {
      _tokenSyncedWithServer = false;
    }
    if (clearNativeAuth && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      // Logged out: native notification actions must not use the old token.
      _nativeNotifications.invokeMethod('configure', <String, dynamic>{
        'base_url': AppConfig.baseUrl,
        'storage_url': AppConfig.storageUrl,
        'token': '',
        'user_id': '',
        'clear_session': true,
      }).catchError((_) {});
    }
    try {
      final resolvedToken = authToken ?? await AuthService.getToken();
      if (resolvedToken == null || resolvedToken.isEmpty) return;
      final resolvedDeviceId = (deviceId != null && deviceId.isNotEmpty)
          ? deviceId
          : await _resolveSessionDeviceId(resolvedToken);
      final options = Options(headers: <String, String>{
        'Authorization': 'Bearer $resolvedToken',
        'Content-Type': 'application/json',
      });
      try {
        await Dio().delete('${AppConfig.baseUrl}/api/sessions/push-token',
            data: {'device_id': resolvedDeviceId}, options: options);
      } catch (_) {
        await Dio().delete('${AppConfig.baseUrl}/api/notifications/push-token',
            data: {'device_id': resolvedDeviceId}, options: options);
      }
    } catch (e) {
      debugPrint('NotificationService: failed to unregister token: $e');
    }
  }

  // ======================= Incoming events =======================

  void _subscribeWebSocketMessages() {
    _wsSubscription?.cancel();
    _wsSubscription = WebSocketService().eventStream.listen((event) async {
      try {
        switch (event.type) {
          case WebSocketEventType.connected:
            if (_detector.isPushAvailable &&
                (_pushToken == null ||
                    _pushToken!.isEmpty ||
                    !_tokenSyncedWithServer)) {
              unawaited(registerCurrentToken());
            }
            return;
          case WebSocketEventType.unreadCountUpdated:
            final cid = event.data['chat_id']?.toString();
            final rawUnread = event.data['unread_count'];
            final unreadZero =
                rawUnread == 0 || rawUnread?.toString().trim() == '0';
            if (cid != null && cid.isNotEmpty && unreadZero) {
              final rawTopic = event.data['topic_id']?.toString().trim();
              cancelChatNotifications(
                cid,
                topicId: (rawTopic != null &&
                        rawTopic.isNotEmpty &&
                        rawTopic != '0')
                    ? rawTopic
                    : null,
              );
            }
            return;
          case WebSocketEventType.newMessage:
            final data = Map<String, dynamic>.from(event.data);
            final rawMsg = ChatMessageNotification.fromWebSocket(data);
            if (rawMsg == null || rawMsg.messageType == 'call') return;
            // Suppress routine group system events (join/leave/title), keeping
            // security alerts in system chats and explicit non-silent notices.
            final msgMap = data['message'] is Map ? data['message'] as Map : const {};
            final groupedId =
                (msgMap['grouped_id'] ?? data['grouped_id'])?.toString().trim() ?? '';
            if (groupedId.isNotEmpty) {
              final now = DateTime.now();
              final groupKey = '${rawMsg.chatId}_$groupedId';
              final prevTs = _recentAlbumGroups[groupKey];
              if (prevTs != null && now.difference(prevTs).inSeconds < 10) {
                return;
              }
              _recentAlbumGroups[groupKey] = now;
              if (_recentAlbumGroups.length > 100) {
                _recentAlbumGroups.removeWhere(
                  (_, ts) => now.difference(ts).inSeconds > 15,
                );
              }
            }
            final isSystemSecurity = rawMsg.chatType == 'system' ||
                (msgMap['media_payload'] is Map &&
                    (msgMap['media_payload'] as Map)['is_system'] == true);
            if (rawMsg.messageType == 'system' && !isSystemSecurity) return;
            await ContactsService.init();
            final m = _applyContactOverridesToMessageNotification(
              rawMsg,
              rawData: data,
            );
            await _onChatMessage(
              isSystemSecurity
                  ? m.copyWith(notificationType: 'security_alert')
                  : m,
              NotificationSource.websocket,
            );
            return;
          case WebSocketEventType.messageReactionUpdated:
            await _handleReactionWebSocketEvent(event.data);
            return;
          case WebSocketEventType.chatHistoryCleared:
          case WebSocketEventType.chatDeleted:
            final clearedChatId = payloadString(event.data, const ['chat_id']);
            if (clearedChatId.isNotEmpty) {
              cancelChatNotifications(clearedChatId);
            }
            return;
          case WebSocketEventType.messageDeleted:
            final chatId = payloadString(event.data, const ['chat_id']);
            if (chatId.isEmpty) return;
            final ids = parseNotificationMessageIds(event.data);
            if (ids.isNotEmpty) {
              await _handleMessagesDeleted(chatId, ids);
            }
            return;
          case WebSocketEventType.messageEdited:
            final chatId = payloadString(event.data, const ['chat_id']);
            final msgId = payloadString(event.data, const ['message_id', 'id']);
            if (chatId.isNotEmpty && msgId.isNotEmpty) {
              final content = payloadString(event.data, const ['content', 'message_text']);
              await _handleMessageEdited(chatId, msgId, content);
            }
            return;
          case WebSocketEventType.appUpdateAvailable:
            await _handleAppUpdatePush();
            return;
          default:
            return;
        }
      } catch (e, st) {
        debugPrint('NotificationService: WebSocket event handling failed: $e\n$st');
      }
    });
  }

  Future<void> _handleReactionWebSocketEvent(Map<String, dynamic> data) async {
    final action = payloadString(data, const ['action']).toLowerCase();
    if (action != 'added') return;
    if (payloadBool(data['suppress_notification'])) return;
    final currentUserId = await AuthService.getUserId();
    if (currentUserId == null || currentUserId.isEmpty) return;

    final reactorId = payloadString(data, const ['user_id']);
    if (reactorId.isEmpty || reactorId == currentUserId) return;
    if (ProfileInstantCache.instance.isUserBlockedSync(reactorId)) return;

    final messageSenderId = payloadString(data, const ['message_sender_id']);
    if (messageSenderId.isEmpty || messageSenderId != currentUserId) return;

    final chatId = payloadString(data, const ['chat_id']);
    final messageId = payloadString(data, const ['message_id']);
    final emoji = payloadString(data, const ['emoji'], '❤️');
    if (chatId.isEmpty || messageId.isEmpty) return;

    final cachedChat = ChatInstantCache.instance.getSync(chatId)?.chat;
    final chatType = payloadString(
      data,
      const ['chat_type'],
      cachedChat?.chatType ?? 'private',
    );
    final isChannel = chatType == 'channel';
    final isGroup = !isChannel && (chatType == 'group' || chatType == 'supergroup');

    await ContactsService.init();
    final rawReactorName = payloadString(data, const ['reactor_name']);
    final reactorName = ContactsService.shouldResolveUserIdentity(reactorId)
        ? ContactsService.resolveName(reactorId, rawReactorName)
        : rawReactorName;
    final displayReactor =
        reactorName.isNotEmpty ? reactorName : (_isEnglishLocale ? 'Someone' : 'Пользователь');

    final snippet = payloadString(data, const ['message_snippet']).trim();
    final isEn = _isEnglishLocale;
    final body = snippet.isNotEmpty
        ? (isEn
            ? '$displayReactor reacted $emoji to "$snippet"'
            : '$displayReactor отреагировал(а) $emoji на «$snippet»')
        : (isEn
            ? '$displayReactor reacted $emoji to your message'
            : '$displayReactor отреагировал(а) $emoji на ваше сообщение');

    final payloadChatName = payloadString(data, const ['chat_name']);
    final chatName = (isGroup || isChannel)
        ? (payloadChatName.isNotEmpty
            ? payloadChatName
            : (cachedChat?.name.isNotEmpty == true ? cachedChat!.name : displayReactor))
        : displayReactor;
    final avatarUrl = (isGroup || isChannel)
        ? cachedChat?.avatarUrl
        : ContactsService.resolveAvatarUrl(reactorId, cachedChat?.avatarUrl);

    final notif = ChatMessageNotification(
      chatId: chatId,
      chatName: chatName,
      senderName: displayReactor,
      senderId: reactorId,
      text: body,
      messageId: 'react_${messageId}_${reactorId}_$emoji',
      avatarUrl: avatarUrl,
      senderAvatarUrl: ContactsService.resolveAvatarUrl(reactorId, null),
      isGroup: isGroup,
      isChannel: isChannel,
      isReaction: true,
      chatType: chatType,
      notificationType: 'reaction',
    );
    await _onChatMessage(notif, NotificationSource.websocket);
  }

  /// FCM/HMS message delivered to the running app.
  Future<void> _handlePushData(Map<String, dynamic> rawData) async {
    final data = normalizePushPayload(rawData);
    final type = data['type']?.toString() ?? '';
    final targetUserId = payloadString(data, const ['target_user_id']);
    if (targetUserId.isNotEmpty) {
      final currentUserId = await AuthService.getUserId();
      if (currentUserId != null &&
          currentUserId.isNotEmpty &&
          targetUserId != currentUserId) {
        // Secondary account pushes are rendered/cancelled natively per account slot
        // and must never cancel or mutate the active account's notifications/unread state.
        return;
      }
    }
    debugPrint('NotificationService: push "$type" in foreground');
    switch (type) {
      case 'new_message':
      case 'reaction':
      case 'security_alert':
      case 'campaign':
      case 'scheduled_reminder':
      case 'join_request':
      case 'chat_invite':
      case 'contact_added':
        if ((data['msg_type'] ?? data['message_type'] ?? '').toString() == 'call') return;
        final rawMsg = ChatMessageNotification.fromPush(data);
        if (rawMsg != null) {
          await ContactsService.init();
          final m = _applyContactOverridesToMessageNotification(
            rawMsg,
            rawData: data,
          );
          await _onChatMessage(m, NotificationSource.push);
        }
        break;
      case 'read_status_updated':
        final cid = data['chat_id']?.toString();
        final topicId = data['topic_id']?.toString().trim();
        final badgeOnlyRaw =
            data['badge_only']?.toString().trim().toLowerCase();
        final badgeOnly = badgeOnlyRaw == 'true' || badgeOnlyRaw == '1';
        if (cid != null && cid.isNotEmpty && !badgeOnly) {
          cancelChatNotifications(
            cid,
            topicId: (topicId != null && topicId.isNotEmpty && topicId != '0')
                ? topicId
                : null,
          );
          if (!WebSocketService().isConnected) {
            if (CommunityService.isCommunityChannelId(cid)) {
              CommunityService.resetChannelUnread(cid);
              CommunityService.updateChannelBadges(
                cid,
                unreadMentionsCount: 0,
              );
            } else {
              UnreadCountProvider.activeInstance?.clear(cid);
              unawaited(
                AppDatabase()
                    .updateChatUnreadBadges(cid, unreadMentionsCount: 0)
                    .catchError((_) {}),
              );
            }
          }
        }
        break;
      case 'message_deleted':
        final delChatId = payloadString(data, const ['chat_id']);
        if (delChatId.isNotEmpty) {
          if (payloadBool(data['sync_deleted'])) {
            await cancelChatNotifications(delChatId);
            break;
          }
          final ids = parseNotificationMessageIds(data);
          if (ids.isNotEmpty) {
            await _handleMessagesDeleted(delChatId, ids);
          }
        }
        break;
      case 'message_edited':
        final editChatId = payloadString(data, const ['chat_id']);
        final editMsgId = payloadString(data, const ['message_id', 'id']);
        if (editChatId.isNotEmpty && editMsgId.isNotEmpty) {
          final content = payloadString(data, const ['message_text', 'content']);
          final previewHidden = payloadBool(data['preview_hidden']);
          await _handleMessageEdited(
            editChatId,
            editMsgId,
            content,
            chatType: data['chat_type']?.toString(),
            forcePreviewHidden: previewHidden ? true : null,
          );
        }
        break;
      case 'channel_live_started':
        final liveChatId = payloadString(data, const ['chat_id']);
        if (liveChatId.isNotEmpty) {
          final isEn = _isEnglishLocale;
          final liveTitle = payloadString(
            data,
            const ['chat_title', 'chat_name', 'caller_name'],
            isEn ? 'Channel' : 'Канал',
          );
          final liveAvatar =
              payloadString(data, const ['caller_avatar', 'avatar_url']);
          await _onChatMessage(
            ChatMessageNotification(
              chatId: liveChatId,
              chatName: liveTitle,
              senderName: '',
              text: isEn ? 'Live stream started' : 'Прямой эфир начался',
              senderId: payloadString(data, const ['caller_id']),
              avatarUrl: liveAvatar.isNotEmpty ? liveAvatar : null,
              isChannel: true,
              messageType: 'system',
              notificationType: 'channel_live_started',
            ),
            NotificationSource.push,
          );
        }
        break;
      case 'incoming_call':
        _handleIncomingCallPush(data);
        break;
      case 'active_call_control':
        final ctrlAction = payloadString(data, const ['action']);
        if (ctrlAction.isNotEmpty) {
          _dispatchCallAction(ctrlAction, data);
        }
        break;
      case 'call_ended':
        cancelIncomingCallNotification(
          callId: data['call_id']?.toString(),
          chatId: data['chat_id']?.toString(),
        );
        break;
      case 'app_update':
        _handleAppUpdatePush();
        break;
    }
  }

  ChatMessageNotification _applyContactOverridesToMessageNotification(
    ChatMessageNotification m, {
    Map<String, dynamic>? rawData,
  }) {
    if (m.isChannel) return m;
    final msgMap = rawData?['message'] is Map
        ? Map<String, dynamic>.from(rawData!['message'] as Map)
        : rawData;
    final senderChatId =
        (msgMap?['sender_chat_id'] ?? rawData?['sender_chat_id'])
                ?.toString()
                .trim() ??
            '';
    final isAnon = payloadBool(msgMap?['is_from_anonymous_admin']) ||
        payloadBool(rawData?['is_from_anonymous_admin']);
    final isMaskedSender = senderChatId.isNotEmpty || isAnon;

    if (m.isGroup) {
      final sid = m.senderId.trim();
      if (isMaskedSender || sid.isEmpty || sid == '0') return m;
      return m.copyWith(
        senderName: ContactsService.resolveName(sid, m.senderName),
        senderAvatarUrl:
            ContactsService.resolveAvatarUrl(sid, m.senderAvatarUrl),
      );
    }

    if (m.isOwn) return m;
    final peerId = m.senderId.trim().isNotEmpty && m.senderId.trim() != '0'
        ? m.senderId.trim()
        : (ChatInstantCache.instance.getSync(m.chatId)?.chat?.otherUserId ??
            '');
    if (peerId.isEmpty || peerId == '0') return m;

    return m.copyWith(
      chatName: ContactsService.resolveName(peerId, m.chatName),
      senderName: ContactsService.resolveName(peerId, m.senderName),
      avatarUrl: ContactsService.resolveAvatarUrl(peerId, m.avatarUrl),
      senderAvatarUrl:
          ContactsService.resolveAvatarUrl(peerId, m.senderAvatarUrl),
    );
  }

  static bool _isUsernameMentioned(String text, String? username) {
    final u = username?.trim().toLowerCase() ?? '';
    if (u.isEmpty || text.isEmpty || !text.contains('@')) return false;
    final lower = text.toLowerCase();
    final needle = '@$u';
    bool isUsernameChar(int c) =>
        (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x5F;
    var idx = lower.indexOf(needle);
    while (idx >= 0) {
      final end = idx + needle.length;
      final leftOk = idx == 0 ||
          (!isUsernameChar(lower.codeUnitAt(idx - 1)) &&
              lower.codeUnitAt(idx - 1) != 0x2E);
      final rightOk = end >= lower.length || !isUsernameChar(lower.codeUnitAt(end));
      if (leftOk && rightOk) return true;
      idx = lower.indexOf(needle, end);
    }
    return false;
  }

  Future<void> _onChatMessage(ChatMessageNotification m, NotificationSource source) async {
    final currentUserId = await AuthService.getUserId();
    final isReminder = m.notificationType == 'scheduled_reminder';
    final isSecurityAlert = m.notificationType == 'security_alert';
    final isOwn = !isReminder &&
        !isSecurityAlert &&
        (m.isOwn ||
            (m.senderId.isNotEmpty &&
                currentUserId != null &&
                m.senderId == currentUserId));
    final chatType = m.resolvedChatType;
    final currentUsername = AccountManager().currentAccount?.username;
    // Mentions are strictly enabled ONLY in groups and community channels.
    final isMentionEligibleChat = m.isGroup ||
        m.isCommunityChannel ||
        CommunityService.isCommunityChannelId(m.chatId);
    final effectiveIsMention = !m.isReaction &&
        isMentionEligibleChat &&
        (m.isMention ||
            (!isOwn &&
                ((currentUserId != null &&
                        currentUserId.isNotEmpty &&
                        m.mentionedUserIds.contains(currentUserId)) ||
                    (currentUserId != null &&
                        currentUserId.isNotEmpty &&
                        m.replyToSenderId == currentUserId) ||
                    _isUsernameMentioned(m.text, currentUsername))));
    final effectiveSettings = _settingsProvider?.getEffectiveSettings(
      m.chatId,
      chatType: chatType,
    );
    final hasKeywordMatch = !m.isReaction &&
        !isOwn &&
        (m.isKeywordMatch ||
            (m.text.trim().isNotEmpty &&
                (effectiveSettings?.keywords.any(
                      (kw) => NotificationSettingsProvider.matchesKeyword(m.text, kw),
                    ) ??
                    false)));
    final effectiveMsg = (effectiveIsMention == m.isMention &&
            hasKeywordMatch == m.isKeywordMatch)
        ? m
        : m.copyWith(
            isMention: effectiveIsMention,
            isKeywordMatch: hasKeywordMatch,
          );

    final bool allowedBySettings;
    if (isSecurityAlert || isReminder) {
      allowedBySettings = true;
    } else if (effectiveMsg.isReaction) {
      allowedBySettings = _settingsProvider?.shouldShowReactionNotification(
            effectiveMsg.chatId,
            chatType: chatType,
          ) ??
          true;
    } else {
      allowedBySettings = _settingsProvider?.shouldShowNotification(
            effectiveMsg.chatId,
            isMention: effectiveMsg.isMention,
            messageText: effectiveMsg.text,
            chatType: chatType,
          ) ??
          true;
    }

    final ctx = NotificationContext(
      source: source,
      chatId: effectiveMsg.chatId,
      isOwnMessage: isOwn,
      isChatOpen: isChatActive(effectiveMsg.chatId),
      isAppInForeground: _isAppInForeground,
      isAllowedBySettings: allowedBySettings,
      foregroundNotificationsEnabled:
          isSecurityAlert ? true : foregroundNotificationsEnabled,
      pushAvailable: _pushAvailable && _tokenSyncedWithServer,
      isDuplicate: false,
      isDesktopOrWeb: kIsWeb || _isDesktop,
    );
    final dedupKey = NotificationDedupStore.keyFor(
      kind: effectiveMsg.isReaction ? 'react' : 'msg',
      chatId: effectiveMsg.chatId,
      messageId: effectiveMsg.messageId,
      fallbackText: effectiveMsg.text,
      userId: currentUserId,
    );
    var decision = decideNotification(ctx);
    if (decision == NotificationDecision.skipPushWillRender &&
        _isAndroid &&
        source == NotificationSource.websocket) {
      // KeepAlive / background WebSocket fallback: if FCM/HMS push fails or is
      // throttled by OEM battery management within 3s, render from the WS frame
      // we already received (after verifying native dedup store has not shown it).
      _scheduleBackgroundWsFallback(effectiveMsg, dedupKey);
      return;
    }
    if (decision == NotificationDecision.show) {
      if (await _dedup.checkAndMark(dedupKey)) {
        decision = NotificationDecision.skipDuplicate;
      }
    }
    if (decision != NotificationDecision.show) {
      debugPrint('NotificationService: chat ${effectiveMsg.chatId} msg ${effectiveMsg.messageId} -> $decision');
      return;
    }
    await _presentChatMessage(
      effectiveMsg,
      source: source,
    );
  }

  void _scheduleBackgroundWsFallback(ChatMessageNotification m, String dedupKey) {
    if (_wsFallbackTimers.containsKey(dedupKey)) return;
    _wsFallbackChatIds[dedupKey] = m.chatId;
    _wsFallbackTimers[dedupKey] = Timer(const Duration(seconds: 3), () async {
      _wsFallbackTimers.remove(dedupKey);
      _wsFallbackChatIds.remove(dedupKey);
      if (isChatActive(m.chatId)) return;
      if (_isAppInForeground && !foregroundNotificationsEnabled) return;
      try {
        var alreadyRenderedNatively =
            await _nativeNotifications.invokeMethod<bool>(
                  'isDedupShown',
                  <String, dynamic>{'key': dedupKey},
                ) ??
                false;
        if (!alreadyRenderedNatively) {
          final unscopedKey = NotificationDedupStore.unscopedKeyFor(
            kind: m.isReaction ? 'react' : 'msg',
            chatId: m.chatId,
            messageId: m.messageId,
            fallbackText: m.text,
          );
          if (unscopedKey != dedupKey) {
            alreadyRenderedNatively =
                await _nativeNotifications.invokeMethod<bool>(
                      'isDedupShown',
                      <String, dynamic>{'key': unscopedKey},
                    ) ??
                    false;
          }
        }
        if (alreadyRenderedNatively) return;
      } catch (_) {}
      if (await _dedup.checkAndMark(dedupKey)) return;
      debugPrint(
        'NotificationService: push fallback triggered for chat ${m.chatId} msg ${m.messageId}',
      );
      await _presentChatMessage(
        m,
        source: NotificationSource.websocket,
      );
    });
  }

  void _cancelWsFallbackForChat(String chatId) {
    final keysToRemove = _wsFallbackChatIds.entries
        .where((e) => e.value == chatId)
        .map((e) => e.key)
        .toList();
    for (final k in keysToRemove) {
      _wsFallbackTimers.remove(k)?.cancel();
      _wsFallbackChatIds.remove(k);
    }
  }

  static String _vibrationKey(VibrationPattern? p) => switch (p) {
        VibrationPattern.none => 'none',
        VibrationPattern.short => 'short',
        VibrationPattern.long => 'long',
        VibrationPattern.doubleShort => 'double_short',
        VibrationPattern.tripleShort => 'triple_short',
        _ => 'default',
      };

  static const Set<String> _bundledSounds = <String>{
    'crystal',
    'aurora',
    'pulse',
    'bamboo',
    'chime',
  };

  Future<void> _presentChatMessage(
    ChatMessageNotification m, {
    bool isRepeat = false,
    NotificationSource? source,
  }) async {
    final chatType = m.resolvedChatType;
    final effective = _settingsProvider?.getEffectiveSettings(
      m.chatId,
      chatType: chatType,
    );
    final showPreview = m.notificationType == 'security_alert'
        ? true
        : (effective?.previewEnabled ?? true);
    final bool effectiveSoundEnabled = (m.isSilent || m.soundDisabled)
        ? false
        : (effective?.soundEnabled ?? true);
    final bool effectiveVibrationEnabled = m.isSilent
        ? false
        : (effective?.vibration != VibrationPattern.none);
    final rawSoundUri = (effective?.soundUri ?? '').trim().toLowerCase();
    final isCustomBundledSound = _bundledSounds.contains(rawSoundUri);

    void maybeScheduleDartRepeat({required bool nativeHandlesRepeat}) {
      if (nativeHandlesRepeat || isRepeat || m.isSilent || m.isReaction) return;
      if (!kIsWeb && Platform.isIOS && source == NotificationSource.push) return;
      _scheduleRepeatNotification(m);
    }

    var soundWithCooldown = effectiveSoundEnabled;
    var vibWithCooldown = effectiveVibrationEnabled;
    if (!_isAndroid &&
        effectiveSoundEnabled &&
        !isRepeat &&
        !m.isMention &&
        !m.isKeywordMatch &&
        !m.isSilent &&
        m.notificationType != 'security_alert') {
      final now = DateTime.now();
      final last = _lastChatAlertAt[m.chatId];
      if (last != null && now.difference(last).inMilliseconds < 3000) {
        soundWithCooldown = false;
        vibWithCooldown = false;
      } else {
        _lastChatAlertAt[m.chatId] = now;
        if (_lastChatAlertAt.length > 200) {
          _lastChatAlertAt.removeWhere((_, ts) => now.difference(ts).inSeconds > 12);
        }
      }
    }

    final isEn = _isEnglishLocale;
    final hiddenBody = isEn ? 'New message' : 'Новое сообщение';
    final displayTitle = showPreview ? m.chatName : 'Theaver';
    final displayBody = showPreview
        ? (m.isGroup && !m.isReaction && m.senderName.isNotEmpty
            ? '${m.senderName}: ${m.text}'
            : m.text)
        : hiddenBody;

    if (kIsWeb) {
      if (WebNotificationHelper.hasPermission) {
        final history = await NotificationHistoryStore.append(
          m.chatId,
          NotificationHistoryEntry(
            text: showPreview ? m.text : hiddenBody,
            senderName: showPreview
                ? (m.isGroup ? m.senderName : m.chatName)
                : '',
            senderKey: showPreview
                ? (m.senderId.isNotEmpty ? m.senderId : m.senderName)
                : 'hidden',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            messageId: m.messageId,
          ),
          userId: m.targetUserId,
        );
        final webBody = showPreview
            ? _formatMultiMessageBody(
                history,
                isGroup: m.isGroup,
                isReaction: m.isReaction,
                fallback: displayBody,
              )
            : hiddenBody;
        WebNotificationHelper.showBrowserNotification(
          title: displayTitle,
          body: webBody,
          iconUrl: showPreview ? getValidAvatarUrl(m.avatarUrl) : null,
          tag: 'chat_${m.chatId}',
          // Always silence OS sound when Web Audio / custom sound plays so it never double-chimes.
          silent: true,
          onTap: () => _navigateFromNotificationData(m.toTapPayload()),
          onClose: () {
            _repeatTimers.remove(m.chatId)?.cancel();
            unawaited(
              NotificationHistoryStore.clear(m.chatId, userId: m.targetUserId),
            );
          },
        );
      }
      if (soundWithCooldown) {
        if (isCustomBundledSound) {
          unawaited(SoundPreviewService.instance.preview(rawSoundUri));
        } else {
          WebNotificationHelper.playNotificationSound();
        }
      }
      maybeScheduleDartRepeat(nativeHandlesRepeat: false);
      return;
    }

    if (_usesLocalNotifier) {
      await _showDesktopMessage(
        m,
        showPreview: showPreview,
        soundEnabled: soundWithCooldown,
        customSoundId: isCustomBundledSound ? rawSoundUri : null,
      );
      maybeScheduleDartRepeat(nativeHandlesRepeat: false);
      return;
    }

    if (_isAndroid) {
      try {
        final androidSound = (m.isSilent || !effectiveSoundEnabled)
            ? 'none'
            : (isCustomBundledSound ? rawSoundUri : '');
        final androidVib = m.isSilent ? 'none' : _vibrationKey(effective?.vibration);
        final repeatMins = _settingsProvider?.globalSettings.repeatNotifications ?? 0;
        final shown = await _nativeNotifications.invokeMethod<bool>('showChatNotification', <String, dynamic>{
          'type': m.notificationType,
          'chat_id': m.chatId,
          'chat_name': showPreview ? m.chatName : 'Theaver',
          'chat_type': chatType,
          'is_group': '${m.isGroup}',
          'is_channel': '${m.isChannel}',
          'is_mention': '${m.isMention}',
          'is_keyword_match': '${m.isKeywordMatch}',
          'is_reaction': '${m.isReaction}',
          if (isRepeat) 'is_repeat': 'true',
          if (repeatMins > 0) 'repeat_notifications': '$repeatMins',
          'sender_id': showPreview ? m.senderId : '',
          'sender_name': showPreview ? m.senderName : '',
          'message_text': showPreview ? m.text : hiddenBody,
          'preview_hidden': '${!showPreview}',
          if (m.topicId != null && m.topicId!.isNotEmpty) 'topic_id': m.topicId,
          if (m.threadRootMessageId != null && m.threadRootMessageId!.isNotEmpty)
            'thread_root_message_id': m.threadRootMessageId,
          if (m.messageId != null) 'id': m.messageId,
          if (showPreview && m.avatarUrl != null) 'avatar_url': m.avatarUrl,
          if (!showPreview) 'avatar_url': '',
          if (showPreview && m.senderAvatarUrl != null) 'sender_avatar_url': m.senderAvatarUrl,
          if (!showPreview) 'sender_avatar_url': '',
          if (showPreview && m.mediaUrl != null && m.mediaUrl!.isNotEmpty) 'media_url': m.mediaUrl,
          if (m.isSilent) 'silent': 'true',
          if (androidSound.isNotEmpty) 'sound': androidSound,
          if (androidVib != 'default') 'vibration': androidVib,
          'locale': _isEnglishLocale ? 'en' : 'ru',
        });
        if (shown != false) {
          // Native ChatNotificationRenderer already schedules AlarmManager repeat reminders.
          maybeScheduleDartRepeat(nativeHandlesRepeat: true);
        }
      } catch (e) {
        debugPrint('NotificationService: native chat notification failed: $e');
      }
      return;
    }

    maybeScheduleDartRepeat(nativeHandlesRepeat: false);

    if (!_localNotificationsReady) return;
    await _presenter.present(
      m,
      options: MessagePresentationOptions(
        showPreview: showPreview,
        soundEnabled: soundWithCooldown,
        darwinSound: (soundWithCooldown && isCustomBundledSound)
            ? '$rawSoundUri.wav'
            : null,
        vibrationEnabled: vibWithCooldown,
        vibrationPattern: vibWithCooldown
            ? _vibrationPattern(effective?.vibration)
            : null,
      ),
    );
  }

  bool get _isEnglishLocale =>
      (AppLocalizations.current?.locale.languageCode ?? 'ru')
          .toLowerCase()
          .startsWith('en');

  Future<void> _handleMessagesDeleted(String chatId, Set<String> ids) async {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await _nativeNotifications.invokeMethod('onMessageDeleted', <String, dynamic>{
          'chat_id': chatId,
          'message_ids': ids.toList(),
        });
      } catch (_) {}
    }
    if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) {
      await _presenter.cancelMessagesOnDarwin(chatId, ids);
    }
    // Cancel pending background WS fallback timers targeting any deleted message.
    if (ids.isNotEmpty && _wsFallbackTimers.isNotEmpty) {
      final matchingKeys = _wsFallbackChatIds.entries
          .where((e) =>
              e.value == chatId &&
              ids.any((id) => e.key.endsWith(':$chatId:$id')))
          .map((e) => e.key)
          .toList();
      for (final k in matchingKeys) {
        _wsFallbackTimers.remove(k)?.cancel();
        _wsFallbackChatIds.remove(k);
      }
    }
    final remaining = await NotificationHistoryStore.removeMessages(chatId, ids);
    if (remaining != null && remaining.isEmpty) {
      _repeatTimers.remove(chatId)?.cancel();
      _cancelWsFallbackForChat(chatId);
      if (kIsWeb) {
        WebNotificationHelper.closeByTag('chat_$chatId');
      } else if (_usesLocalNotifier) {
        _desktopLastMessages.remove(chatId);
        for (final n in _desktopNotifications.remove(chatId) ?? const <LocalNotification>[]) {
          try {
            await n.close();
          } catch (_) {}
        }
      } else {
        await _presenter.cancelChat(chatId);
      }
    } else if (_usesLocalNotifier &&
        remaining != null &&
        remaining.isNotEmpty &&
        (_desktopNotifications[chatId]?.isNotEmpty ?? false)) {
      final lastMsg = _desktopLastMessages[chatId];
      if (lastMsg != null && ids.contains(lastMsg.messageId)) {
        final fallback = remaining.last;
        final resolvedChatType = lastMsg.chatType;
        final showPreview = _settingsProvider
                ?.getEffectiveSettings(chatId, chatType: resolvedChatType)
                .previewEnabled ??
            true;
        await _showDesktopMessage(
          ChatMessageNotification(
            chatId: lastMsg.chatId,
            chatName: lastMsg.chatName,
            senderName: fallback.senderName,
            senderId: lastMsg.senderId,
            text: fallback.text,
            messageId: fallback.messageId,
            avatarUrl: lastMsg.avatarUrl,
            isGroup: lastMsg.isGroup,
            isChannel: lastMsg.isChannel,
            chatType: lastMsg.chatType,
            topicId: lastMsg.topicId,
            threadRootMessageId: lastMsg.threadRootMessageId,
          ),
          showPreview: showPreview,
          soundEnabled: false,
          recordHistory: false,
        );
      }
    }
  }

  Future<void> _handleMessageEdited(
    String chatId,
    String messageId,
    String newContent, {
    String? chatType,
    bool? forcePreviewHidden,
  }) async {
    final resolvedChatType =
        chatType ?? ChatInstantCache.instance.getSync(chatId)?.chat?.chatType;
    final showPreview = forcePreviewHidden == true
        ? false
        : (_settingsProvider
                ?.getEffectiveSettings(chatId, chatType: resolvedChatType)
                .previewEnabled ??
            true);
    final isEn = _isEnglishLocale;
    final trimmed = newContent.trim();
    final textForNotif = !showPreview
        ? (isEn ? 'New message' : 'Новое сообщение')
        : (trimmed.isNotEmpty
            ? trimmed
            : (isEn ? 'Message edited' : 'Сообщение изменено'));
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await _nativeNotifications.invokeMethod('onMessageEdited', <String, dynamic>{
          'chat_id': chatId,
          'message_id': messageId,
          'message_text': textForNotif,
          'preview_hidden': !showPreview,
        });
      } catch (_) {}
      if (_isAndroid) return;
    }
    final edited = await NotificationHistoryStore.editMessage(chatId, messageId, textForNotif);
    if (_usesLocalNotifier && edited != null && (_desktopNotifications[chatId]?.isNotEmpty ?? false)) {
      final lastMsg = _desktopLastMessages[chatId];
      if (lastMsg != null) {
        final updatedEntry = edited.isNotEmpty ? edited.last : null;
        await _showDesktopMessage(
          ChatMessageNotification(
            chatId: lastMsg.chatId,
            chatName: lastMsg.chatName,
            senderName: updatedEntry?.senderName ?? lastMsg.senderName,
            senderId: lastMsg.senderId,
            text: updatedEntry?.text ?? textForNotif,
            messageId: updatedEntry?.messageId ?? messageId,
            avatarUrl: lastMsg.avatarUrl,
            isGroup: lastMsg.isGroup,
            isChannel: lastMsg.isChannel,
            chatType: lastMsg.chatType,
            topicId: lastMsg.topicId,
            threadRootMessageId: lastMsg.threadRootMessageId,
          ),
          showPreview: showPreview,
          soundEnabled: false,
          recordHistory: false,
        );
      }
    }
  }

  // ======================= Desktop (Windows / Linux) =======================

  final Map<String, List<LocalNotification>> _desktopNotifications = <String, List<LocalNotification>>{};
  final Map<String, ChatMessageNotification> _desktopLastMessages = <String, ChatMessageNotification>{};

  String _formatMultiMessageBody(
    List<NotificationHistoryEntry> history, {
    required bool isGroup,
    required bool isReaction,
    required String fallback,
  }) {
    final incoming = history.where((e) => !e.isOwn).toList();
    if (incoming.length <= 1) return fallback;
    final tail = incoming.length > 3
        ? incoming.sublist(incoming.length - 3)
        : incoming;
    final lines = tail.map((e) {
      if (isGroup && !isReaction && e.senderName.isNotEmpty) {
        return '${e.senderName}: ${e.text}';
      }
      return e.text;
    }).toList();
    if (incoming.length > 3) {
      final extra = incoming.length - 3;
      lines.insert(
        0,
        _isEnglishLocale ? '(+$extra earlier)' : '(+$extra ранее)',
      );
    }
    return lines.join('\n');
  }

  Future<void> _showDesktopMessage(
    ChatMessageNotification m, {
    required bool showPreview,
    required bool soundEnabled,
    String? customSoundId,
    bool recordHistory = true,
  }) async {
    try {
      final hiddenBody = _isEnglishLocale ? 'New message' : 'Новое сообщение';
      final List<NotificationHistoryEntry> history;
      if (recordHistory) {
        history = await NotificationHistoryStore.append(
          m.chatId,
          NotificationHistoryEntry(
            text: showPreview ? m.text : hiddenBody,
            senderName: showPreview
                ? (m.isGroup ? m.senderName : m.chatName)
                : '',
            senderKey: showPreview
                ? (m.senderId.isNotEmpty ? m.senderId : m.senderName)
                : 'hidden',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            messageId: m.messageId,
          ),
          userId: m.targetUserId,
        );
      } else {
        history = await NotificationHistoryStore.read(
          m.chatId,
          userId: m.targetUserId,
        );
      }
      _desktopLastMessages[m.chatId] = m;
      // One toast per chat, summarizing recent unread lines so earlier messages are preserved.
      final previous = _desktopNotifications.remove(m.chatId);
      for (final n in previous ?? const <LocalNotification>[]) {
        try {
          await n.close();
        } catch (_) {}
      }
      final singleBody = showPreview
          ? (m.isGroup && !m.isReaction && m.senderName.isNotEmpty
              ? '${m.senderName}: ${m.text}'
              : m.text)
          : hiddenBody;
      final body = showPreview
          ? _formatMultiMessageBody(
              history,
              isGroup: m.isGroup,
              isReaction: m.isReaction,
              fallback: singleBody,
            )
          : hiddenBody;
      final useBundledSound = soundEnabled && customSoundId != null;
      final notification = LocalNotification(
        identifier: 'msg_${m.chatId}_${DateTime.now().microsecondsSinceEpoch}',
        title: showPreview ? m.chatName : 'Theaver',
        body: body,
        silent: !soundEnabled || useBundledSound,
      );
      (_desktopNotifications[m.chatId] ??= <LocalNotification>[]).add(notification);
      notification.onClose = (reason) {
        _desktopNotifications[m.chatId]?.remove(notification);
        if (reason == LocalNotificationCloseReason.userCanceled) {
          _repeatTimers.remove(m.chatId)?.cancel();
        }
      };
      notification.onClick = () async {
        _desktopNotifications[m.chatId]?.remove(notification);
        try {
          await notification.close();
        } catch (_) {}
        await DesktopTrayService().showAndFocusWindow();
        _navigateFromNotificationData(m.toTapPayload());
      };
      await notification.show();
      if (useBundledSound) {
        unawaited(SoundPreviewService.instance.preview(customSoundId));
      }
    } catch (e) {
      debugPrint('NotificationService: desktop toast failed: $e');
    }
  }

  // ======================= Calls =======================

  final Map<String, DateTime> _shownIncomingCallIds = <String, DateTime>{};

  void _handleIncomingCallPush(Map<String, dynamic> data) {
    final gs = _settingsProvider?.globalSettings;
    if (gs != null && (!gs.notificationsEnabled || !gs.callNotifications)) {
      return;
    }
    showCallNotification(
      callId: data['call_id']?.toString() ?? '',
      chatId: data['chat_id']?.toString() ?? '',
      callerId: data['caller_id']?.toString() ?? '',
      callerName: payloadString(
        data,
        const ['caller_name', 'chat_name'],
        _isEnglishLocale ? 'Incoming call' : 'Входящий звонок',
      ),
      callerAvatar: payloadString(data, const ['caller_avatar', 'avatar_url']),
      isVideo: payloadBool(data['is_video']) ||
          data['call_type'] == 'video' ||
          payloadBool(data['video_enabled']),
      isGroup: data['chat_type'] == 'group' ||
          data['chat_type'] == 'supergroup' ||
          payloadBool(data['is_group']),
      chatTitle: payloadString(data, const ['chat_title', 'chat_name']),
      sound: data['sound']?.toString(),
      vibration: data['vibration'] != null ? payloadBool(data['vibration']) : null,
    );
    _dispatchCallAction('incoming_push', data);
  }

  /// Shows the system incoming-call notification on every platform, in
  /// foreground and background (there is no custom in-app call banner).
  Future<void> showCallNotification({
    required String callId,
    required String callerName,
    String chatId = '',
    String callerId = '',
    String? callerAvatar,
    bool isVideo = false,
    bool isGroup = false,
    String? chatTitle,
    String? sound,
    bool? vibration,
  }) async {
    final gs = _settingsProvider?.globalSettings;
    if (gs != null && (!gs.notificationsEnabled || !gs.callNotifications)) {
      return;
    }

    final now = DateTime.now();
    _shownIncomingCallIds.removeWhere((_, ts) => now.difference(ts).inSeconds > 45);
    final dedupKey = callId.isNotEmpty ? callId : chatId;
    if (dedupKey.isNotEmpty) {
      if (_shownIncomingCallIds.containsKey(dedupKey)) return;
      _shownIncomingCallIds[dedupKey] = now;
      if (!_isAndroid &&
          !kIsWeb &&
          callId.isNotEmpty &&
          !await CallNotifications.markCallShown(callId)) {
        return;
      }
    }

    await ContactsService.init();
    final cleanCallerId = callerId.trim();
    final peerId = cleanCallerId.isNotEmpty
        ? cleanCallerId
        : (!isGroup && chatId.isNotEmpty
            ? (ChatInstantCache.instance.getSync(chatId)?.chat?.otherUserId ??
                '')
            : '');
    final resolvedCallerName = (peerId.isNotEmpty && peerId != '0')
        ? ContactsService.resolveName(peerId, callerName)
        : callerName;
    final resolvedCallerAvatar = (peerId.isNotEmpty && peerId != '0')
        ? ContactsService.resolveAvatarUrl(peerId, callerAvatar)
        : callerAvatar;
    final resolvedChatTitle =
        (!isGroup && peerId.isNotEmpty && peerId != '0' && chatTitle != null)
            ? ContactsService.resolveName(peerId, chatTitle)
            : chatTitle;

    final isEn = _isEnglishLocale;
    final displayCaller = resolvedCallerName.isNotEmpty
        ? resolvedCallerName
        : (resolvedChatTitle != null && resolvedChatTitle.isNotEmpty
            ? resolvedChatTitle
            : (isEn ? 'Incoming call' : 'Входящий звонок'));
    final effectiveSound = sound ??
        ((gs != null && (!gs.callSound || gs.callRingtone == 'none'))
            ? 'none'
            : (gs?.callRingtone ?? ''));
    final effectiveVibration = vibration ?? (gs?.callVibration ?? true);
    final title = CallNotifications.titleFor(isVideo: isVideo, isGroup: isGroup);
    final body = isEn ? '$displayCaller is calling you' : '$displayCaller звонит вам';
    final payload = <String, dynamic>{
      'type': 'incoming_call',
      'call_id': callId,
      'chat_id': chatId,
      'caller_id': callerId,
      'caller_name': displayCaller,
      if (resolvedCallerAvatar != null) 'caller_avatar': resolvedCallerAvatar,
      'is_video': isVideo,
      'is_group': isGroup,
      if (resolvedChatTitle != null) 'chat_title': resolvedChatTitle,
      if (effectiveSound.isNotEmpty) 'sound': effectiveSound,
      'vibration': effectiveVibration,
    };

    final callSoundEnabled = effectiveSound.toLowerCase() != 'none';
    if (kIsWeb) {
      if (WebNotificationHelper.hasPermission) {
        WebNotificationHelper.showBrowserNotification(
          title: title,
          body: body,
          iconUrl: getValidAvatarUrl(resolvedCallerAvatar),
          tag: 'incoming_call_$dedupKey',
          requireInteraction: true,
          // Silence OS default ping because SoundPreviewService loops the ringtone.
          silent: true,
          onTap: () => _dispatchCallAction('open_call', payload),
        );
      }
      if (callSoundEnabled) {
        unawaited(
          SoundPreviewService.instance.preview(
            effectiveSound.isEmpty ? 'ringtone_classic' : effectiveSound,
            isRingtone: true,
            loop: true,
          ),
        );
      }
      return;
    }

    if (_usesLocalNotifier) {
      await _showDesktopCall(
        title: title,
        body: body,
        callId: callId,
        payload: payload,
        soundEnabled: callSoundEnabled,
        ringtoneId: effectiveSound,
      );
      return;
    }

    if (!_isAndroid && !_localNotificationsReady) return;
    final cleanRingtone = effectiveSound.trim().toLowerCase();
    final darwinRingtoneFile = callSoundEnabled
        ? ((cleanRingtone.isEmpty || cleanRingtone == 'default')
            ? 'ringtone_classic.wav'
            : '$cleanRingtone.wav')
        : null;
    await CallNotifications.showIncoming(
      _localNotifications,
      payload: payload,
      callerName: displayCaller,
      callerAvatar: resolvedCallerAvatar,
      isVideo: isVideo,
      isGroup: isGroup,
      soundEnabled: callSoundEnabled,
      soundFile: darwinRingtoneFile,
    );
    if (Platform.isMacOS) {
      try {
        if (!await windowManager.isVisible()) {
          await DesktopTrayService().showAndFocusWindow();
        }
      } catch (_) {}
    }
  }

  Future<void> _showDesktopCall({
    required String title,
    required String body,
    required String callId,
    required Map<String, dynamic> payload,
    bool soundEnabled = true,
    String ringtoneId = '',
  }) async {
    try {
      for (final prev in _desktopNotifications.remove('calls') ?? const <LocalNotification>[]) {
        try {
          await prev.close();
        } catch (_) {}
      }
      final isEn = _isEnglishLocale;
      final useCustomRingtone = soundEnabled;
      final notification = LocalNotification(
        identifier: 'call_${callId.isNotEmpty ? callId : DateTime.now().millisecondsSinceEpoch}',
        title: title,
        body: body,
        silent: true,
        actions: <LocalNotificationAction>[
          LocalNotificationAction(text: isEn ? 'Accept' : 'Принять'),
          LocalNotificationAction(text: isEn ? 'Decline' : 'Отклонить'),
        ],
      );
      (_desktopNotifications['calls'] ??= <LocalNotification>[]).add(notification);
      notification.onClose = (_) => _desktopNotifications['calls']?.remove(notification);
      notification.onClick = () async {
        _desktopNotifications['calls']?.remove(notification);
        await DesktopTrayService().showAndFocusWindow();
        _dispatchCallAction('open_call', payload);
      };
      notification.onClickAction = (index) async {
        _desktopNotifications['calls']?.remove(notification);
        if (index == 0) {
          await DesktopTrayService().showAndFocusWindow();
          _dispatchCallAction('accept_call', payload);
        } else {
          _dispatchCallAction('decline_call', payload);
        }
      };
      await notification.show();
      if (useCustomRingtone) {
        unawaited(
          SoundPreviewService.instance.preview(
            (ringtoneId.isEmpty || ringtoneId == 'default')
                ? 'ringtone_classic'
                : ringtoneId,
            isRingtone: true,
            loop: true,
          ),
        );
      }
    } catch (e) {
      debugPrint('NotificationService: desktop call toast failed: $e');
    }
  }

  Future<void> showMissedCallNotification({
    required String callId,
    required String chatId,
    required String callerName,
    String callerId = '',
    bool isVideo = false,
    bool isGroup = false,
  }) async {
    await cancelIncomingCallNotification(callId: callId, chatId: chatId);
    final gs = _settingsProvider?.globalSettings;
    if (gs != null && (!gs.notificationsEnabled || !gs.callNotifications)) {
      return;
    }
    await ContactsService.init();
    final cleanCallerId = callerId.trim();
    final peerId = cleanCallerId.isNotEmpty
        ? cleanCallerId
        : (!isGroup && chatId.isNotEmpty
            ? (ChatInstantCache.instance.getSync(chatId)?.chat?.otherUserId ??
                '')
            : '');
    final resolvedCallerName = (peerId.isNotEmpty && peerId != '0')
        ? ContactsService.resolveName(peerId, callerName)
        : callerName;
    final isEn = _isEnglishLocale;
    final displayCaller = resolvedCallerName.isNotEmpty
        ? resolvedCallerName
        : (isEn ? 'Caller' : 'Собеседник');
    final title = isEn
        ? (isVideo ? 'Missed video call' : 'Missed call')
        : (isVideo ? 'Пропущенный видеозвонок' : 'Пропущенный звонок');
    final payload = <String, dynamic>{
      'type': 'missed_call',
      'call_id': callId,
      'chat_id': chatId,
      'caller_name': displayCaller,
      'chat_name': displayCaller,
      'is_video': isVideo,
      'is_group': isGroup,
    };

    if (kIsWeb) {
      WebNotificationHelper.showBrowserNotification(
        title: title,
        body: displayCaller,
        tag: 'missed_call_${callId.isNotEmpty ? callId : chatId}',
        silent: true,
        onTap: () => _navigateFromNotificationData({...payload, 'type': 'new_message'}),
      );
      return;
    }
    if (_usesLocalNotifier) {
      try {
        final notification = LocalNotification(
          identifier: 'missed_call_${callId.isNotEmpty ? callId : chatId}',
          title: title,
          body: displayCaller,
          silent: true,
        );
        notification.onClick = () async {
          await DesktopTrayService().showAndFocusWindow();
          await _navigateFromNotificationData({...payload, 'type': 'new_message'});
        };
        await notification.show();
      } catch (_) {}
      return;
    }
    if (!_localNotificationsReady) return;
    await CallNotifications.showMissed(
      _localNotifications,
      payload: payload,
      callerName: displayCaller,
      callKey: callId.isNotEmpty ? callId : chatId,
      isVideo: isVideo,
    );
  }

  Future<void> cancelIncomingCallNotification({String? callId, String? chatId}) async {
    if (callId != null && callId.isNotEmpty) _shownIncomingCallIds.remove(callId);
    if (chatId != null && chatId.isNotEmpty) _shownIncomingCallIds.remove(chatId);
    unawaited(SoundPreviewService.instance.stop());
    if (kIsWeb) {
      var closedAny = false;
      if (callId != null && callId.isNotEmpty) {
        WebNotificationHelper.closeByTag('incoming_call_$callId');
        closedAny = true;
      }
      if (chatId != null && chatId.isNotEmpty) {
        WebNotificationHelper.closeByTag('incoming_call_$chatId');
        closedAny = true;
      }
      if (!closedAny) {
        WebNotificationHelper.closeByTagPrefix('incoming_call_');
      }
      return;
    }
    if (_usesLocalNotifier) {
      for (final n in _desktopNotifications.remove('calls') ?? const <LocalNotification>[]) {
        try {
          await n.close();
        } catch (_) {}
      }
      await CallNotifications.clearCallShown(callId);
      return;
    }
    await CallNotifications.cancelIncoming(_localNotifications, callId: callId, chatId: chatId);
  }

  Future<void> startCallForegroundService({
    required String title,
    bool isVideo = false,
    bool isScreenShare = false,
    bool isMuted = false,
    bool isCommunity = false,
    bool isStage = false,
    String callId = '',
    String chatId = '',
    int? startedAtMs,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _native.invokeMethod('startCallForegroundService', {
        'title': title,
        'is_video': isVideo,
        'is_screen_share': isScreenShare,
        'is_muted': isMuted,
        'is_community': isCommunity,
        'is_stage': isStage,
        if (callId.isNotEmpty) 'call_id': callId,
        if (chatId.isNotEmpty) 'chat_id': chatId,
        if (startedAtMs != null && startedAtMs > 0) 'started_at_ms': startedAtMs,
      });
    } catch (e) {
      debugPrint('NotificationService: startCallForegroundService error: $e');
    }
  }

  Future<void> prepareScreenShare() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _native.invokeMethod('prepareScreenShare');
    } catch (e) {
      debugPrint('NotificationService: prepareScreenShare error: $e');
    }
  }

  Future<void> promoteCallToMediaProjection() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _native.invokeMethod('promoteCallToMediaProjection');
    } catch (e) {
      debugPrint('NotificationService: promoteCallToMediaProjection error: $e');
    }
  }

  Future<void> stopCallForegroundService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _native.invokeMethod('stopCallForegroundService');
    } catch (e) {
      debugPrint('NotificationService: stopCallForegroundService error: $e');
    }
  }

  // ======================= App updates =======================

  static const int _kAppUpdateNotificationId = 88888;

  Future<void> _handleAppUpdatePush() async {
    try {
      final isAutoCheck = await AppUpdateService.instance.isAutoCheckEnabled();
      if (!isAutoCheck) return;
      final update = await AppUpdateService.instance.checkForUpdate(silent: true);
      if (update.hasUpdate &&
          await AppUpdateService.instance.shouldNotifyDevice(update)) {
        await showAppUpdateNotification(update);
        await AppUpdateService.instance.markDeviceNotified(update.latestBuild);
      }
    } catch (e) {
      debugPrint('NotificationService: app update push error: $e');
    }
  }

  /// System notification about a new Theaver version.
  Future<void> showAppUpdateNotification(AppUpdateInfo update) async {
    if (!update.hasUpdate) return;
    final isEn = _isEnglishLocale;
    final title = isEn
        ? (update.forceUpdate
            ? 'Theaver v${update.latestVersion} update required'
            : 'Theaver v${update.latestVersion} update available')
        : (update.forceUpdate
            ? 'Требуется обновление Theaver v${update.latestVersion}'
            : 'Доступно обновление Theaver v${update.latestVersion}');
    final langCode = AppLocalizations.current?.locale.languageCode ?? 'ru';
    final cleanNotes = update.plainSummary(languageCode: langCode, maxChars: 140);
    final sizeInfo = update.formattedSize.isNotEmpty ? ' (${update.formattedSize})' : '';
    final body = cleanNotes.isNotEmpty
        ? (isEn
            ? 'Build #${update.latestBuild}$sizeInfo: $cleanNotes'
            : 'Сборка #${update.latestBuild}$sizeInfo: $cleanNotes')
        : (isEn
            ? 'New build #${update.latestBuild}$sizeInfo is available. Tap to install.'
            : 'Доступна новая сборка #${update.latestBuild}$sizeInfo. Нажмите, чтобы установить обновление.');
    final payload = <String, dynamic>{...update.toJson(), 'type': 'app_update'};

    if (kIsWeb) {
      WebNotificationHelper.showBrowserNotification(
        title: title,
        body: body,
        tag: 'app_update_${update.latestBuild}',
        onTap: () => _navigateFromNotificationData(payload),
      );
      return;
    }
    if (_isAndroid) {
      try {
        await _nativeNotifications.invokeMethod('showAppUpdateNotification', <String, String>{
          'type': 'app_update',
          'latest_version': update.latestVersion,
          'latest_build': update.latestBuild.toString(),
          'min_supported_build': update.minSupportedBuild.toString(),
          'force_update': update.forceUpdate.toString(),
          'download_url': update.downloadUrl,
          'apk_size_bytes': update.apkSizeBytes.toString(),
          'sha256': update.sha256,
          'release_notes': cleanNotes,
          'architecture': update.architecture,
          'channel': update.channel,
        });
        return;
      } catch (e) {
        debugPrint('NotificationService: native app_update failed, falling back: $e');
      }
    }
    if (_usesLocalNotifier) {
      try {
        for (final prev in _desktopNotifications.remove('app_updates') ?? const <LocalNotification>[]) {
          try {
            await prev.close();
          } catch (_) {}
        }
        final notification = LocalNotification(
          identifier: 'app_update_${update.latestBuild}',
          title: title,
          body: body,
        );
        (_desktopNotifications['app_updates'] ??= <LocalNotification>[]).add(notification);
        notification.onClick = () async {
          await DesktopTrayService().showAndFocusWindow();
          await _navigateFromNotificationData(payload);
        };
        await notification.show();
      } catch (e) {
        debugPrint('NotificationService: desktop update toast failed: $e');
      }
      return;
    }
    if (!_localNotificationsReady) return;
    try {
      await _localNotifications.show(
        _kAppUpdateNotificationId,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            NotificationChannels.appUpdates,
            NotificationChannels.label(NotificationChannels.appUpdates),
            channelDescription: NotificationChannels.description(NotificationChannels.appUpdates),
            importance: Importance.high,
            priority: Priority.high,
            icon: '@drawable/ic_notification',
            color: const Color(0xFFD97E1A),
            autoCancel: true,
            onlyAlertOnce: true,
            styleInformation: BigTextStyleInformation(
              body,
              contentTitle: title,
              summaryText: 'Theaver v${update.latestVersion}',
            ),
          ),
          iOS: const DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentSound: true),
          macOS: const DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentSound: true),
        ),
        payload: jsonEncode(payload),
      );
    } catch (e) {
      debugPrint('NotificationService: update notification failed: $e');
    }
  }

  // ======================= Cancellation =======================

  void updateUnreadCount(int count, {bool force = false}) {
    final normalized = count < 0 ? 0 : count;
    _unreadCount = normalized;
    if (!force && _lastSyncedBadgeCount == normalized) return;
    _lastSyncedBadgeCount = normalized;

    if (kIsWeb) {
      WebNotificationHelper.updateBadgeCount(normalized);
      return;
    }
    if (_isDesktop) {
      unawaited(
        DesktopTrayService().updateUnreadBadge(normalized, force: force),
      );
    }
    if (_isAndroid || Platform.isIOS || Platform.isMacOS) {
      _nativeNotifications
          .invokeMethod('setBadgeCount', <String, dynamic>{'count': normalized})
          .catchError((_) {});
    }
  }

  static const int _kMaxRepeatNotifications = 5;

  /// Планирует повторное напоминание (до [_kMaxRepeatNotifications] раз),
  /// если включён интервал повтора уведомлений.
  void _scheduleRepeatNotification(ChatMessageNotification m, {int attempt = 1}) {
    _repeatTimers.remove(m.chatId)?.cancel();
    final intervalMinutes = _settingsProvider?.globalSettings.repeatNotifications ?? 0;
    if (intervalMinutes <= 0 || m.chatId.isEmpty || attempt > _kMaxRepeatNotifications) return;

    final chatType = m.resolvedChatType;
    _repeatTimers[m.chatId] = Timer(Duration(minutes: intervalMinutes), () async {
      _repeatTimers.remove(m.chatId);
      if ((_settingsProvider?.globalSettings.repeatNotifications ?? 0) <= 0) return;
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return;
      if (isChatActive(m.chatId)) return;
      if (_isAppInForeground && !foregroundNotificationsEnabled) return;
      final allowed = _settingsProvider?.shouldShowNotification(
            m.chatId,
            isMention: m.isMention,
            messageText: m.text,
            chatType: chatType,
          ) ??
          true;
      if (!allowed) return;
      await _presentChatMessage(m, isRepeat: true);
      if (attempt < _kMaxRepeatNotifications) {
        _scheduleRepeatNotification(m, attempt: attempt + 1);
      }
    });
  }

  /// Removes all notifications of a chat (local, FCM-rendered and HMS-rendered).
  Future<void> cancelChatNotifications(
    String chatId, {
    String? chatTitle,
    String? topicId,
  }) async {
    _cancelWsFallbackForChat(chatId);
    _repeatTimers.remove(chatId)?.cancel();
    _desktopLastMessages.remove(chatId);
    if (chatId.isEmpty) return;
    if (kIsWeb) {
      await NotificationHistoryStore.clear(chatId);
      WebNotificationHelper.closeByTag('chat_$chatId');
      return;
    }
    if (_usesLocalNotifier) {
      for (final n in _desktopNotifications.remove(chatId) ?? const <LocalNotification>[]) {
        try {
          await n.close();
        } catch (_) {}
      }
      await NotificationHistoryStore.clear(chatId);
      return;
    }
    if (Platform.isAndroid) {
      // ChatNotificationRenderer.cancelChat handles native slots, HMS OS fallback
      // notifications, repeat alarms, and summary updates in a single pass.
      try {
        await _nativeNotifications.invokeMethod('cancelChat', <String, dynamic>{
          'chat_id': chatId,
          if (topicId != null && topicId.isNotEmpty) 'topic_id': topicId,
        });
      } catch (_) {}
      if (topicId == null || topicId.isEmpty) {
        await NotificationHistoryStore.clear(chatId);
        if (_detector.serviceType == PushServiceType.hms) {
          try {
            await (_hmsPushService ?? HMSPushService()).cancelChatNotifications(chatId);
          } catch (_) {}
        }
      }
      return;
    }
    if (topicId == null || topicId.isEmpty) {
      await _presenter.cancelChat(chatId);
    }
    if (Platform.isIOS) {
      try {
        await _nativeNotifications.invokeMethod('cancelChat', <String, dynamic>{'chat_id': chatId});
      } catch (_) {}
    }
  }

  Future<void> cancelAllNotifications() async {
    updateUnreadCount(0);
    _desktopLastMessages.clear();
    for (final timer in _wsFallbackTimers.values) {
      timer.cancel();
    }
    _wsFallbackTimers.clear();
    _wsFallbackChatIds.clear();
    for (final timer in _repeatTimers.values) {
      timer.cancel();
    }
    _repeatTimers.clear();
    if (kIsWeb) {
      await NotificationHistoryStore.clearAll();
      WebNotificationHelper.closeAll();
      return;
    }
    for (final list in _desktopNotifications.values) {
      for (final n in list) {
        try {
          await n.close();
        } catch (_) {}
      }
    }
    _desktopNotifications.clear();
    if (_usesLocalNotifier) {
      await NotificationHistoryStore.clearAll();
      return;
    }
    await _presenter.cancelAll();
    if (Platform.isIOS) {
      try {
        await _nativeNotifications.invokeMethod('cancelAll');
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        await _nativeNotifications.invokeMethod('cancelAll');
      } catch (_) {}
      try {
        await _native.invokeMethod('cancelAllNotifications');
      } catch (_) {}
      if (_detector.serviceType == PushServiceType.hms) {
        try {
          await (_hmsPushService ?? HMSPushService()).cancelAllNotifications();
        } catch (_) {}
      }
    }
  }

  // ======================= Settings =======================

  /// "Показывать уведомления, когда приложение открыто".
  bool get foregroundNotificationsEnabled =>
      _settingsProvider?.globalSettings.foregroundNotifications ?? true;

  bool shouldShowNotification(
    String chatId, {
    bool isMention = false,
    String? messageText,
    String? chatType,
  }) {
    if (isChatActive(chatId)) return false;
    return _settingsProvider?.shouldShowNotification(
          chatId,
          isMention: isMention,
          messageText: messageText,
          chatType: chatType,
        ) ??
        true;
  }

  static Int64List? _vibrationPattern(VibrationPattern? p) => switch (p) {
        VibrationPattern.short => Int64List.fromList(<int>[0, 100]),
        VibrationPattern.long => Int64List.fromList(<int>[0, 400]),
        VibrationPattern.doubleShort => Int64List.fromList(<int>[0, 100, 100, 100]),
        VibrationPattern.tripleShort => Int64List.fromList(<int>[0, 100, 100, 100, 100, 100]),
        _ => null,
      };

  // ======================= Per-chat channels (Android) =======================

  /// Whether per-chat notification channels / the system sound picker are supported.
  bool get supportsChatChannels => !kIsWeb && Platform.isAndroid;

  /// Opens the system notification sound picker (Android). Returns null when
  /// cancelled/unsupported; otherwise a [ChatSoundPick] where `uri == null`
  /// means "system default" and `uri == ''` means "silent".
  Future<ChatSoundPick?> pickChatSound({String? currentUri}) async {
    if (!supportsChatChannels) return null;
    try {
      final result = await _native.invokeMethod<Map<dynamic, dynamic>>(
        'pickNotificationSound',
        <String, dynamic>{'current_uri': currentUri},
      );
      if (result == null || result['cancelled'] == true) return null;
      return ChatSoundPick(uri: result['uri'] as String?, title: result['title']?.toString() ?? '');
    } catch (e) {
      debugPrint('NotificationService: sound picker failed: $e');
      return null;
    }
  }

  /// Device-local sound URI of a chat channel (null = default, '' = silent).
  Future<String?> chatSoundUri(String chatId) => NotificationChannels.customSoundFor(chatId);

  /// Creates/updates the per-chat Android channel (Theaver) and tells the
  /// server which channel to reference in pushes for this chat on this device.
  ///
  /// Pass [useCustomChannel] = false to drop the custom channel and fall back to
  /// the base channel of the chat type.
  Future<void> applyChatChannelSettings({
    required String chatId,
    required String chatTitle,
    required bool isGroup,
    required bool useCustomChannel,
    String? soundUri,
    VibrationPattern? vibration,
  }) async {
    if (!supportsChatChannels || chatId.isEmpty) return;
    String? channelId;
    try {
      if (useCustomChannel) {
        channelId = await NotificationChannels.upsertChatChannel(
          _localNotifications,
          chatId: chatId,
          chatTitle: chatTitle,
          isGroup: isGroup,
          soundUri: soundUri,
          vibrationEnabled: vibration != VibrationPattern.none,
          vibrationPattern: _vibrationPattern(vibration),
        );
      } else {
        await NotificationChannels.removeChatChannel(_localNotifications, chatId);
      }
    } catch (e) {
      debugPrint('NotificationService: chat channel update failed: $e');
      return;
    }
    await _syncChatChannelWithServer(chatId, channelId);
  }

  /// Opens the system settings page of the chat's channel (or of the app).
  Future<void> openChatChannelSettings(String chatId) async {
    if (!supportsChatChannels) return;
    final channelId = await NotificationChannels.customChannelFor(chatId);
    try {
      await _native.invokeMethod('openChannelSettings', <String, dynamic>{'channel_id': channelId});
    } catch (_) {}
  }

  /// Removes all local per-chat notification channels created on Android.
  Future<void> removeAllCustomChatChannels() async {
    if (!supportsChatChannels) return;
    try {
      await NotificationChannels.removeAllChatChannels(_localNotifications);
    } catch (e) {
      debugPrint('NotificationService: removeAllCustomChatChannels failed: $e');
    }
  }

  Future<void> _syncChatChannelWithServer(String chatId, String? channelId) async {
    try {
      final authToken = await AuthService.getToken();
      if (authToken == null || authToken.isEmpty) return;
      final deviceId = await _resolveSessionDeviceId(authToken, fallback: '');
      if (deviceId.isEmpty) return;
      final options = Options(headers: <String, String>{
        'Authorization': 'Bearer $authToken',
        'Content-Type': 'application/json',
      });
      final url = '${AppConfig.baseUrl}/api/notifications/channels';
      final body = <String, dynamic>{'chat_id': chatId, 'device_id': deviceId};
      if (channelId != null) {
        await Dio().put(url, data: {...body, 'channel_id': channelId}, options: options);
      } else {
        await Dio().delete(url, data: body, options: options);
      }
    } catch (e) {
      debugPrint('NotificationService: channel sync failed: $e');
    }
  }

  // ======================= Taps & actions =======================

  void _onLocalNotificationResponse(NotificationResponse response) {
    final actionId = response.actionId;
    if (actionId == MessageNotificationPresenter.actionReply ||
        actionId == MessageNotificationPresenter.actionMarkRead) {
      // iOS/macOS deliver text/plain actions here while the app is running.
      handleMessageNotificationAction(
        response,
        isBackgroundIsolate: false,
        plugin: _localNotifications,
      );
      return;
    }
    final payload = response.payload;
    if (payload == null || payload.isEmpty || payload == 'test') return;

    if (payload.startsWith('call_')) {
      final callId = payload.substring(5);
      final callAction = actionId ?? 'open_call';
      if (callAction != 'open_call') {
        cancelIncomingCallNotification(callId: callId);
      }
      _dispatchCallAction(callAction, <String, dynamic>{'type': 'incoming_call', 'call_id': callId});
      return;
    }

    final data = normalizePushPayload(payload);
    if (data['type'] == 'active_call') {
      final callAction = data['action']?.toString() ?? 'open_active_call';
      _dispatchCallAction(callAction, data);
      return;
    }

    if (data['type'] == 'incoming_call') {
      final callAction = actionId ?? data['action']?.toString() ?? 'open_call';
      if (callAction != 'open_call') {
        cancelIncomingCallNotification(callId: data['call_id']?.toString(), chatId: data['chat_id']?.toString());
      }
      _dispatchCallAction(callAction, data);
      return;
    }
    if (data['type'] == 'missed_call' || actionId == 'callback_missed_call') {
      if (actionId == 'callback_missed_call') {
        _dispatchCallAction('callback_missed_call', data);
        return;
      }
      _navigateFromNotificationData(<String, dynamic>{...data, 'type': 'new_message'});
      return;
    }
    _navigateFromNotificationData(data);
  }

  Future<void> _navigateFromNotificationData(Map<String, dynamic> rawData) async {
    final data = normalizePushPayload(rawData);

    if (data['type'] == 'active_call') {
      final callAction = data['action']?.toString() ?? 'open_active_call';
      _dispatchCallAction(callAction, data);
      return;
    }

    if (data['type'] == 'incoming_call') {
      final callAction = data['action']?.toString() ?? 'open_call';
      if (callAction != 'open_call') {
        cancelIncomingCallNotification(callId: data['call_id']?.toString(), chatId: data['chat_id']?.toString());
      }
      _dispatchCallAction(callAction, data);
      return;
    }

    if (_isDesktop) {
      try {
        await DesktopTrayService().showAndFocusWindow();
      } catch (_) {}
    }

    if (data['type'] == 'app_update') {
      await _openAppUpdate(data);
      return;
    }

    final notifType = data['type']?.toString();
    final chatId = data['chat_id']?.toString();
    final campaignSlug = payloadString(data, const ['campaign_slug']);
    final isCampaignTap = notifType == 'campaign' || campaignSlug.isNotEmpty;
    final isContactAddedTap = notifType == 'contact_added' &&
        (chatId == null || chatId.isEmpty || chatId == '0' || chatId.startsWith('contact_'));
    if (!isContactAddedTap &&
        !isCampaignTap &&
        (chatId == null || chatId.isEmpty || chatId == '0')) {
      return;
    }

    if (!isMainScreenReady) {
      _pendingNotificationData = data;
      return;
    }

    var token = await AuthService.getToken();
    for (var i = 0; token == null && i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      token = await AuthService.getToken();
    }
    if (token == null) return;

    var navState = DeepLinkService().navigatorKey.currentState;
    if (navState == null) {
      _pendingNotificationData = data;
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (_pendingNotificationData != null && isMainScreenReady) consumePendingNotification();
      });
      return;
    }

    // Multi-account notification tap: switch to the target account first so the
    // chat opens in the right account instead of failing with 403 in the active one.
    final targetUserId = payloadString(data, const ['target_user_id']);
    final currentUserId = await AuthService.getUserId();
    navState = DeepLinkService().navigatorKey.currentState;
    if (navState == null || !navState.mounted) return;
    if (targetUserId.isNotEmpty &&
        currentUserId != null &&
        currentUserId.isNotEmpty &&
        targetUserId != currentUserId) {
      Account? targetAccount;
      for (final acct in AccountManager().accounts) {
        if (acct.userId == targetUserId) {
          targetAccount = acct;
          break;
        }
      }
      if (targetAccount == null) return;
      final res = await AccountSwitchOrchestrator().switchToAccount(
        navState.context,
        targetAccount,
      );
      if (!res.isSuccess) return;
      navState = DeepLinkService().navigatorKey.currentState;
      if (navState == null || !navState.mounted) return;
    }

    if (isCampaignTap) {
      if (chatId != null && chatId.isNotEmpty) {
        cancelChatNotifications(chatId);
      }
      final rawLink = payloadString(data, const ['deep_link']);
      final targetLink = rawLink.isNotEmpty
          ? rawLink
          : (campaignSlug.isNotEmpty ? 'theaver://campaign/$campaignSlug' : '');
      final uri = Uri.tryParse(targetLink);
      if (uri != null) {
        await DeepLinkService().handleLink(uri);
        return;
      }
    }

    if (isContactAddedTap) {
      final senderId = payloadString(data, const ['sender_id', 'user_id']);
      if (chatId != null && chatId.isNotEmpty) {
        cancelChatNotifications(chatId);
      }
      if (senderId.isEmpty || senderId == '0') return;
      final actorName = payloadString(data, const ['sender_name', 'chat_name']);
      final actorAvatar = payloadString(data, const ['avatar_url', 'avatar']);
      try {
        navState.popUntil((route) => route.isFirst);
      } catch (_) {}
      navState.push(
        SwipeBackPageRoute(
          builder: (_) => ProfileScreen(
            entityType: ProfileEntityType.user,
            userId: senderId,
            initialName: actorName.isNotEmpty ? actorName : null,
            initialAvatarUrl: actorAvatar.isNotEmpty ? actorAvatar : null,
          ),
        ),
      );
      return;
    }

    cancelChatNotifications(chatId!);

    final rawChatName = payloadString(data, const ['chat_name', 'sender_name']);
    final rawAvatarUrl = payloadString(data, const ['avatar_url', 'avatar']);
    final messageId = payloadString(data, const ['id', 'message_id']);
    final rawChatType = payloadString(data, const ['chat_type']);
    final isSystem = rawChatType == 'system' || data['type'] == 'security_alert';
    final isSaved = rawChatType == 'saved';
    final isChannel = !isSystem &&
        (payloadBool(data['is_channel']) || rawChatType == 'channel');
    final isGroup = !isSystem &&
        !isChannel &&
        (payloadBool(data['is_group']) ||
            rawChatType == 'group' ||
            rawChatType == 'supergroup');
    await ContactsService.init();
    final rawPeerId = payloadString(
      data,
      const ['sender_id', 'caller_id', 'other_user_id'],
      ChatInstantCache.instance.getSync(chatId)?.chat?.otherUserId ?? '',
    );
    final chatName = (!isSystem && !isSaved && !isGroup && !isChannel && rawPeerId.isNotEmpty && rawPeerId != '0')
        ? ContactsService.resolveName(rawPeerId, rawChatName)
        : rawChatName;
    final avatarUrl = (!isSystem && !isSaved && !isGroup && !isChannel && rawPeerId.isNotEmpty && rawPeerId != '0')
        ? (ContactsService.resolveAvatarUrl(
              rawPeerId,
              rawAvatarUrl.isEmpty ? null : rawAvatarUrl,
            ) ??
            '')
        : rawAvatarUrl;

    final resolvedChatType = isSystem
        ? 'system'
        : (isSaved
            ? 'saved'
            : (isChannel ? 'channel' : (isGroup ? 'group' : 'private')));

    if (TilingLayoutController.instance.isWorkspaceMounted) {
      try {
        navState.popUntil((route) => route.isFirst);
      } catch (_) {}
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: chatId,
        chatType: resolvedChatType,
        chatName: chatName,
        avatarUrl: avatarUrl.isEmpty ? null : avatarUrl,
        initialMessageId: messageId.isEmpty ? null : messageId,
      );
      return;
    }

    if (isChatActive(chatId)) return;
    try {
      navState.popUntil((route) => route.isFirst);
    } catch (_) {}

    final Widget screen;
    if (isChannel) {
      screen = ChannelScreen(
        channelId: chatId,
        channelName: chatName.isNotEmpty ? chatName : null,
        channelAvatar: avatarUrl.isEmpty ? null : avatarUrl,
        highlightMessageId: messageId.isEmpty ? null : messageId,
      );
    } else if (isGroup) {
      screen = GroupChatScreen(
        chatId: chatId,
        groupName: chatName.isNotEmpty ? chatName : null,
        groupAvatar: avatarUrl.isEmpty ? null : avatarUrl,
        initialMessageId: messageId.isEmpty ? null : messageId,
      );
    } else {
      screen = PrivateChatScreen(
        chatId: chatId,
        otherUserId: (!isSystem && !isSaved && rawPeerId.isNotEmpty && rawPeerId != '0')
            ? rawPeerId
            : null,
        otherUserName: chatName.isNotEmpty ? chatName : null,
        otherUserAvatar: avatarUrl.isEmpty ? null : avatarUrl,
        initialMessageId: messageId.isEmpty ? null : messageId,
        initialChatType: isSystem ? 'system' : (isSaved ? 'saved' : null),
      );
    }
    navState.push(SwipeBackPageRoute(builder: (_) => screen));
  }

  Future<void> _openAppUpdate(Map<String, dynamic> data) async {
    if (!isMainScreenReady) {
      _pendingNotificationData = data;
      return;
    }
    final context = DeepLinkService().navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      _pendingNotificationData = data;
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (_pendingNotificationData != null && isMainScreenReady) consumePendingNotification();
      });
      return;
    }
    // Re-query the server for this device's exact ABI, SHA-256, and full release notes.
    final verified = await AppUpdateService.instance.checkForUpdate(silent: false);
    final AppUpdateInfo update;
    if (verified.hasUpdate) {
      update = verified;
    } else if (AppUpdateService.instance.stateNotifier.value.status == AppUpdateStatus.error &&
        data['download_url']?.toString().isNotEmpty == true &&
        data['latest_version']?.toString().isNotEmpty == true) {
      update = AppUpdateInfo.fromJson(data);
    } else {
      update = verified;
    }
    if (update.hasUpdate && context.mounted) {
      UpdateDialog.show(context, update, isManual: true);
    }
  }

  // ======================= Diagnostics =======================

  /// Sends a real test push via the backend when push is available, or shows a
  /// local test notification when running without mobile push / unauthenticated.
  Future<Map<String, dynamic>> sendTestNotification() async {
    Future<void> showLocalTest() async {
      final test = ChatMessageNotification(
        chatId: '0',
        chatName: 'Theaver',
        senderName: 'Тест',
        text: 'Тестовое уведомление доставлено успешно!',
        messageId: 'test_${DateTime.now().millisecondsSinceEpoch}',
      );
      await _presentChatMessage(test);
    }

    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) {
        await showLocalTest();
        return {'success': true, 'message': 'Локальное уведомление показано (вход не выполнен)'};
      }
      if (kIsWeb || !_isMobile || _detector.serviceType == PushServiceType.none) {
        await showLocalTest();
        return {
          'success': true,
          'message': 'Локальное уведомление показано (режим ${kIsWeb ? 'web' : 'desktop'})',
        };
      }

      if (_detector.isPushAvailable &&
          (!_pushAvailable ||
              _pushToken == null ||
              _pushToken!.isEmpty ||
              !_tokenSyncedWithServer)) {
        await registerCurrentToken();
      }

      final response = await Dio().post(
        '${AppConfig.baseUrl}/api/notifications/test',
        options: Options(headers: <String, String>{
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        }),
      );
      if (response.statusCode == 200 && response.data != null) {
        final data = response.data;
        final success = data['success'] == true;
        final msg = data['message'] ?? (success ? 'Push отправлен сервером' : 'Ошибка отправки');
        final deviceCount = data['device_count'] ?? 0;
        final hmsErr = (!_pushAvailable && _detector.serviceType == PushServiceType.hms)
            ? _hmsPushService?.lastTokenError?.trim()
            : null;
        final errSuffix = (hmsErr != null && hmsErr.isNotEmpty) ? ' [$hmsErr]' : '';
        return {
          'success': success,
          'message': '$msg (устройств: $deviceCount, push: ${_detector.serviceType.name}, '
              'токен ${_pushAvailable ? 'зарегистрирован' : 'отсутствует$errSuffix'})',
          'device_count': deviceCount,
        };
      }
      return {'success': false, 'message': 'Сервер ответил со статусом ${response.statusCode}'};
    } catch (e) {
      return {'success': false, 'message': 'Ошибка отправки тестового push: $e'};
    }
  }

  void dispose() {
    _wsSubscription?.cancel();
    for (final timer in _wsFallbackTimers.values) {
      timer.cancel();
    }
    _wsFallbackTimers.clear();
    _wsFallbackChatIds.clear();
    for (final timer in _repeatTimers.values) {
      timer.cancel();
    }
    _repeatTimers.clear();
  }
}
