import 'dart:async' show Timer, unawaited;
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'services/notification_service.dart';
import 'config/app_config.dart';
import 'services/app_icon_service.dart';
import 'services/desktop_tray_service.dart';
import 'theme/theme_provider.dart';
import 'screens/auth/splash_screen.dart';
import 'services/settings_service.dart';
import 'services/account_manager.dart';
import 'services/app_lock_service.dart';
import 'widgets/security/app_lock_gate.dart';
import 'services/chat_folder_service.dart';
import 'services/chat_swipe_service.dart';
import 'services/cache_service.dart';
import 'services/media_cache_manager.dart';
import 'services/network_usage_service.dart';
import 'services/storage_settings_provider.dart';
import 'services/draft_service.dart';
import 'services/emoji_haptic_service.dart';
import 'services/chat_realtime_manager.dart';
import 'services/community_service.dart';
import 'services/sync_service.dart';
import 'services/database/app_database.dart';
import 'services/liquid_glass_provider.dart';
import 'services/unread_count_provider.dart';
import 'services/deep_link_service.dart';
import 'services/notification_settings_provider.dart';
import 'services/push_service_detector.dart';
import 'services/privacy_settings_provider.dart';
import 'services/power_saving_provider.dart';
import 'services/banking_cards_provider.dart';
import 'services/wallet_security_provider.dart';
import 'services/wallpaper_provider.dart';
import 'services/profile_theme_provider.dart';
import 'services/campaign_provider.dart';
import 'services/chat_effects_provider.dart';
import 'services/runtime_config_provider.dart';
import 'widgets/common/maintenance_gate.dart';
import 'services/peer_customization_cache.dart';
import 'services/presence_store.dart';
import 'services/profile_instant_cache.dart';
import 'services/chat_instant_cache.dart';
import 'services/websocket_service.dart';
import 'utils/emoji_utils.dart';
import 'l10n/app_localizations.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:theav_blur/theav_blur.dart';
import 'widgets/design_system/theav_scroll_behavior.dart';
import 'widgets/design_system/theav_skeleton_adapter.dart';
import 'screens/call/incoming_call_screen.dart';
import 'screens/call/voice_call_screen.dart';
import 'screens/call/video_call_screen.dart';
import 'services/call_state_provider.dart';
import 'widgets/call/active_call_top_banner.dart';
import 'widgets/call/call_pip_overlay.dart';
import 'screens/chat/user_profile_screen.dart';
import 'screens/search/search_screen.dart';
import 'utils/swipe_back_route.dart';
import 'services/tiling_layout_controller.dart';
import 'widgets/bot/mini_app_webview_sheet.dart';
import 'widgets/chat/floating_video_note_overlay.dart';
import 'widgets/media_viewer/floating_video_pip_overlay.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:audio_session/audio_session.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Reduce visibility polling interval from default 500ms so unread messages
  // visible in a chat viewport are detected promptly even on quick open/close.
  VisibilityDetectorController.instance.updateInterval =
      const Duration(milliseconds: 100);
  MiniAppSessionController.instance.ensureInitialized();
  debugPrint('main() started');

  if (kIsWeb) {
    BrowserContextMenu.disableContextMenu();
  }

  // Initialize cross-platform video player engine (Windows, Linux, macOS)
  if (!kIsWeb) {
    try {
      fvp.registerWith(options: {
        'platforms': ['windows', 'linux', 'macos'],
      });
    } catch (e) {
      debugPrint('fvp initialization skipped: $e');
    }

    // Initialize cross-platform audio player engine (Linux, Windows uses native just_audio_windows)
    try {
      JustAudioMediaKit.ensureInitialized(
        linux: true,
        windows: false,
        android: false,
        iOS: false,
        macOS: false,
      );
    } catch (e) {
      debugPrint('JustAudioMediaKit initialization skipped: $e');
    }
  }

  // Configure AudioSession for media playback (A2DP stereo, no SCO phone mode, active during iOS mute switch)
  if (!kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS)) {
    try {
      final audioSession = await AudioSession.instance;
      await audioSession.configure(const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playback,
        avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.allowBluetoothA2dp,
        avAudioSessionMode: AVAudioSessionMode.defaultMode,
        avAudioSessionRouteSharingPolicy: AVAudioSessionRouteSharingPolicy.defaultPolicy,
        avAudioSessionSetActiveOptions: AVAudioSessionSetActiveOptions.none,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.music,
          flags: AndroidAudioFlags.none,
          usage: AndroidAudioUsage.media,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
        androidWillPauseWhenDucked: true,
      ));
      debugPrint('AudioSession configured for media playback');
    } catch (e) {
      debugPrint('Failed to configure AudioSession: $e');
    }
  }

  // Initialize AppConfig (4-tier dynamic environment configuration)
  await AppConfig.init();

  // Load Apple Emoji font dynamically
  // We don't await it here to not block the splash screen, 
  // but it will apply once loaded.
  EmojiUtils.loadAppleEmojiFont();

  // Detect available push services (GMS/HMS) before Firebase init
  final pushDetector = PushServiceDetector();
  final pushType = await pushDetector.detect();
  debugPrint('Detected push service: $pushType');

  // Initialize Firebase only if GMS is available
  if (pushType == PushServiceType.gms) {
    try {
      await Firebase.initializeApp();
      // On Android, TheaverFirebaseMessagingService renders all pushes natively
      // and FlutterFirebaseMessagingReceiver is removed — avoid spinning up a
      // redundant cold background Dart isolate on Android.
      if (kIsWeb || !Platform.isAndroid) {
        FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      }
      debugPrint('Firebase initialized successfully');
    } catch (e) {
      debugPrint('Firebase initialization skipped: $e');
    }
  } else {
    debugPrint('Firebase skipped: GMS not available (pushType=$pushType)');
  }

  // Preload Liquid Glass and Theav Blur shaders if supported
  if (SettingsService.isLiquidGlassSupported) {
    try {
      await Future.wait<void>(<Future<void>>[
        LiquidGlassShaders.ensureLoaded(),
        BlurShaders.ensureLoaded(),
      ]);
    } catch (e) {
      debugPrint('Failed to preload shaders: $e');
    }
  }

  // Initialize services
  await SettingsService().init();
  await AccountManager().init();
  await AppLockService.instance.init();
  await ProfileInstantCache.instance.init();
  await ChatInstantCache.instance.init();
  AppDatabase.setActiveUser(AccountManager().currentAccount?.userId);
  unawaited(SyncService().sweepInterruptedPendingMessages());
  await ChatFolderService().init();
  await ChatSwipeService().init();
  await MediaCacheManager.instance.init();
  await CacheService().init();
  await NetworkUsageService.instance.init();
  await DraftService().init();
  await EmojiHapticService.instance.init();
  await CommunityService.warmCache();
  ChatRealtimeManager().init();
  ProfileInstantCache.instance.warmupSelf();

  // Initialize deep link service
  await DeepLinkService().init();

  // Initialize selected app icon before tray/theme setup
  await AppIconService.instance.init();

  // Initialize desktop window and system tray
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await DesktopTrayService().init();
  }

  runApp(const TheaverApp());
}

class TheaverApp extends StatelessWidget {
  const TheaverApp({super.key});

  void _restoreActiveCall(BuildContext context) {
    final callProvider = context.read<CallStateProvider>();
    callProvider.openActiveCallScreen();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => LocaleProvider()),
        ChangeNotifierProvider(create: (_) => LiquidGlassProvider()..init(), lazy: false),
        ChangeNotifierProvider(create: (_) => UnreadCountProvider()..initialize()),
        ChangeNotifierProvider(create: (_) => NotificationSettingsProvider()..init(), lazy: false),
        ChangeNotifierProvider(create: (_) => PrivacySettingsProvider()..loadAll()),
        ChangeNotifierProvider(create: (_) => StorageSettingsProvider()),
        ChangeNotifierProvider<NetworkUsageService>.value(
          value: NetworkUsageService.instance,
        ),
        ChangeNotifierProvider(create: (_) => WallpaperProvider()..init()),
        ChangeNotifierProvider.value(value: PeerCustomizationCache.instance..init()),
        ChangeNotifierProvider<PresenceStore>.value(
          value: PresenceStore.instance,
        ),
        ChangeNotifierProvider(create: (_) => ProfileThemeProvider()..init(), lazy: false),
        ChangeNotifierProvider(create: (_) => CampaignProvider()..init(), lazy: false),
        ChangeNotifierProvider(create: (_) => ChatEffectsProvider()..init(), lazy: false),
        ChangeNotifierProvider<RuntimeConfigProvider>.value(
          value: RuntimeConfigProvider.instance..init(),
        ),
        ChangeNotifierProvider(create: (_) => WalletSecurityProvider()),
        ChangeNotifierProvider.value(value: AppLockService.instance),
        ChangeNotifierProvider<AppIconService>.value(
          value: AppIconService.instance,
        ),
        ChangeNotifierProvider<PowerSavingProvider>.value(
          value: PowerSavingProvider.instance..init(),
        ),
        ChangeNotifierProvider(create: (_) => CallStateProvider(), lazy: false),
        ChangeNotifierProvider.value(value: EmojiHapticService.instance),
        ChangeNotifierProxyProvider<WalletSecurityProvider, BankingCardsProvider>(
          create: (_) => BankingCardsProvider(),
          update: (_, security, cards) => cards!..update(security),
        ),
      ],
      child: Consumer2<ThemeProvider, LocaleProvider>(
        builder: (context, themeProvider, localeProvider, child) {
          return MaterialApp(
            title: 'Theaver',
            debugShowCheckedModeBanner: false,
            scrollBehavior: const TheavScrollBehavior(),
            theme: themeProvider.lightThemeData,
            darkTheme: themeProvider.darkThemeData,
            themeMode: themeProvider.themeMode,
            locale: localeProvider.locale,
            supportedLocales: const [
              Locale('en'),
              Locale('ru'),
              Locale('es'),
              Locale('fr'),
              Locale('de'),
              Locale('it'),
              Locale('pt'),
              Locale('zh'),
              Locale('ja'),
              Locale('ko'),
            ],
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            navigatorKey: DeepLinkService().navigatorKey,
            navigatorObservers: [TilingBackGuardNavigatorObserver()],
            home: const SplashScreen(),
            builder: (context, child) {
              return DefaultSvgTheme(
                theme: SvgTheme(
                  currentColor: Theme.of(context).colorScheme.onSurface,
                ),
                child: TheavSkeletonThemeAdapter(
                  child: _DesktopIdlePresenceWrapper(
                    child: Stack(
                      children: [
                        MaintenanceGate(
                          child: AppLockGate(
                            child: Stack(
                              children: [
                                ActiveCallTopBanner(
                                  onRestoreCall: () => _restoreActiveCall(context),
                                  child: MinimizedMiniAppHost(
                                    navigatorKey: DeepLinkService().navigatorKey,
                                    child: child ?? const SizedBox.shrink(),
                                  ),
                                ),
                                CallPipOverlay(
                                  onRestoreCall: () => _restoreActiveCall(context),
                                ),
                                const FloatingVideoNoteOverlay(),
                                const FloatingVideoPipOverlay(),
                              ],
                            ),
                          ),
                        ),
                        // Mounted above AppLockGate so tapping the OS incoming-call
                        // notification body (or lock-screen full-screen intent) opens
                        // the full-screen IncomingCallScreen even over PIN/biometric lock.
                        IncomingCallScreenHost(
                          onCallAccepted: () => _restoreActiveCall(context),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
            onGenerateRoute: (settings) {
              if (settings.name == '/voice-call') {
                final args = settings.arguments as Map<String, dynamic>? ?? {};
                final chatId = args['chatId']?.toString() ?? '0';
                final peerName = (args['peerName'] ?? args['userName'])?.toString();
                final avatarUrl = args['avatarUrl']?.toString();
                return MaterialPageRoute(
                  builder: (_) => VoiceCallScreen(
                    callId: chatId,
                    chatId: chatId,
                    isCaller: true,
                    peerName: peerName,
                    peerAvatarUrl: avatarUrl,
                  ),
                  settings: settings,
                );
              }
              if (settings.name == '/video-call') {
                final args = settings.arguments as Map<String, dynamic>? ?? {};
                final chatId = args['chatId']?.toString() ?? '0';
                final peerName = (args['peerName'] ?? args['userName'])?.toString();
                final avatarUrl = args['avatarUrl']?.toString();
                return MaterialPageRoute(
                  builder: (_) => VideoCallScreen(
                    callId: chatId,
                    chatId: chatId,
                    isCaller: true,
                    peerName: peerName,
                    peerAvatarUrl: avatarUrl,
                  ),
                  settings: settings,
                );
              }
              if (settings.name == '/profile') {
                final args = settings.arguments as Map<String, dynamic>? ?? {};
                final userId = args['userId']?.toString() ?? '';
                final name = args['name']?.toString();
                final avatarUrl = args['avatarUrl']?.toString();
                return SwipeBackPageRoute(
                  builder: (_) => UserProfileScreen(
                    userId: userId,
                    initialName: name,
                    initialAvatarUrl: avatarUrl,
                  ),
                  settings: settings,
                );
              }
              if (settings.name == '/search') {
                final args = settings.arguments as Map<String, dynamic>? ?? {};
                final chatId = args['chatId']?.toString();
                final chatName = args['chatName']?.toString();
                return SwipeBackPageRoute(
                  builder: (_) => SearchScreen(
                    initialChatId: chatId,
                    initialChatName: chatName,
                  ),
                  settings: settings,
                );
              }
              return null;
            },
          );
        },
      ),
    );
  }
}

/// Tracks user pointer/scroll/keyboard activity on Desktop and Web to report
/// AFK idle state (`is_idle: true`) to the WebSocket presence hub after 5 minutes
/// of inactivity, while keeping foreground push suppression intact.
class _DesktopIdlePresenceWrapper extends StatefulWidget {
  final Widget child;
  const _DesktopIdlePresenceWrapper({required this.child});

  @override
  State<_DesktopIdlePresenceWrapper> createState() =>
      _DesktopIdlePresenceWrapperState();
}

class _DesktopIdlePresenceWrapperState
    extends State<_DesktopIdlePresenceWrapper> {
  static const Duration _idleThreshold = Duration(minutes: 5);
  static const Duration _resetThrottle = Duration(seconds: 5);

  Timer? _idleTimer;
  DateTime? _lastResetAt;
  bool _isIdle = false;

  bool get _enabled =>
      kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      HardwareKeyboard.instance.addHandler(_handleKeyEvent);
      _scheduleIdleTimer();
    }
  }

  @override
  void dispose() {
    if (_enabled) {
      HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
      _idleTimer?.cancel();
      _idleTimer = null;
    }
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    _recordActivity();
    return false;
  }

  void _recordActivity() {
    if (!_enabled) return;
    final now = DateTime.now();
    if (_isIdle) {
      _isIdle = false;
      _lastResetAt = now;
      WebSocketService().setIdleState(false);
      _scheduleIdleTimer();
      return;
    }
    if (_lastResetAt != null && now.difference(_lastResetAt!) < _resetThrottle) {
      return;
    }
    _lastResetAt = now;
    _scheduleIdleTimer();
  }

  void _scheduleIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleThreshold, () {
      if (!mounted) return;
      _isIdle = true;
      WebSocketService().setIdleState(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _recordActivity(),
      onPointerMove: (_) => _recordActivity(),
      onPointerHover: (_) => _recordActivity(),
      onPointerSignal: (_) => _recordActivity(),
      child: widget.child,
    );
  }
}
