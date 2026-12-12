import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/chat/private_chat_screen.dart';
import '../theme/theme_provider.dart';
import '../widgets/bot/mini_app_webview_sheet.dart';
import 'account_manager.dart';
import 'account_switch_orchestrator.dart';
import 'auth_service.dart';
import 'browser_cookie_jar_vault.dart';
import 'browser_data_service.dart';
import 'browser_site_settings_service.dart';
import 'browser_vault_auth_gate.dart';
import 'browser_vault_service.dart';
import 'call_state_provider.dart';
import 'campaign_provider.dart';
import 'chat_effects_provider.dart';
import 'chat_instant_cache.dart';
import 'contacts_service.dart';
import 'database/app_database.dart';
import 'draft_service.dart';
import 'liquid_glass_provider.dart';
import 'media_send_coordinator.dart';
import 'network_usage_service.dart';
import 'notification_service.dart';
import 'notification_settings_provider.dart';
import 'notifications/notification_dedup_store.dart';
import 'peer_customization_cache.dart';
import 'power_saving_provider.dart';
import 'presence_store.dart';
import 'privacy_settings_provider.dart';
import 'profile_instant_cache.dart';
import 'settings_service.dart';
import 'storage_settings_provider.dart';
import 'sync_service.dart';
import 'theav_theme_service.dart';
import 'tiling_layout_controller.dart';
import 'transcript_cache_service.dart';
import 'unread_count_provider.dart';
import 'websocket_service.dart';

/// Atomically coordinates post-authentication session setup across account storage,
/// SQLite user scoping, onboarding appearance inheritance, and runtime providers.
class SessionBootstrapCoordinator {
  SessionBootstrapCoordinator._();

  /// Shared onboarding completion preference key synced with [SplashScreen] and [FirstStartWizardScreen].
  static const String onboardingCompletedPrefKey =
      'onboarding_wizard_completed_v1';

  /// Optional test hook capturing exact activation order (`setActiveUser:<id>`,
  /// `ensureSavedChatExists:<id>`, etc.).
  @visibleForTesting
  static List<String>? debugCallOrderLog;

  /// Optional test override replacing actual database operations while preserving
  /// strict call ordering for widget/unit tests.
  @visibleForTesting
  static Future<void> Function(String userId)? debugEnsureSavedChatOverride;

  /// Optional test flag to skip background network/push side effects during headless tests.
  @visibleForTesting
  static bool skipBackgroundNetworkSyncInTests = false;

  /// Completes authentication state for [userId], adopting device onboarding appearance
  /// before binding user-scoped services, activating the user database before creating
  /// Saved Messages, and reloading all dependent providers.
  static Future<void> bootstrapAuthenticatedSession({
    required String token,
    required String userId,
    Map<String, dynamic>? userMap,
    String? fallbackUsername,
    String? fallbackEmail,
    String? fallbackPhone,
    String? fallbackFirstName,
    String? fallbackLastName,
    String? fallbackDisplayName,
    String? fallbackAvatarUrl,
    BuildContext? context,
  }) async {
    if (userId.isEmpty) return;

    ThemeProvider? themeProvider;
    LiquidGlassProvider? liquidGlass;
    PrivacySettingsProvider? privacy;
    NotificationSettingsProvider? notif;
    StorageSettingsProvider? storage;
    final BuildContext? capturedContext =
        (context != null && context.mounted) ? context : null;
    if (capturedContext != null) {
      try {
        themeProvider = capturedContext.read<ThemeProvider>();
      } catch (_) {}
      try {
        liquidGlass = capturedContext.read<LiquidGlassProvider>();
      } catch (_) {}
      try {
        privacy = capturedContext.read<PrivacySettingsProvider>();
      } catch (_) {}
      try {
        notif = capturedContext.read<NotificationSettingsProvider>();
      } catch (_) {}
      try {
        storage = capturedContext.read<StorageSettingsProvider>();
      } catch (_) {}
    }

    // 1. Adopt pre-login onboarding appearance before switching active user state.
    await SettingsService().adoptDeviceOnboardingAppearanceIfUnset(userId);
    await TheavThemeService().adoptDeviceOnboardingAppearanceIfUnset(userId);
    await ThemeProvider.adoptDeviceOnboardingAppearanceIfUnset(userId);

    // 2. Capture outgoing account BEFORE mutating AccountManager or DB, then
    //    tear down any outgoing session state (mirroring AccountSwitchOrchestrator).
    final accountManager = AccountManager();
    await accountManager.init();
    final prevUserId = accountManager.currentAccount?.userId;
    final prevToken = accountManager.currentAccount?.token;
    final keepPrevAccountPush =
        SettingsService().notificationSettings.accountNotifications;

    try {
      WebSocketService().disconnect();
    } catch (_) {}
    SyncService().onAccountSwitch();
    MediaSendCoordinator.instance.cancelAllForAccountSwitch();
    try {
      await CallStateProvider.activeInstance?.resetForAccountSwitch(userId);
    } catch (_) {}
    UnreadCountProvider.activeInstance?.clearForAccountSwitch();
    PresenceStore.instance.clear();
    TilingLayoutController.instance.closeAllChats();
    PrivateChatScreen.clearPendingCrossChatReplies();
    MiniAppSessionController.instance.closeAllMinimized();
    BrowserVaultAuthGate.instance.invalidateGrant();
    ChatInstantCache.instance.clearMemory();
    ProfileInstantCache.instance.clearMemory();
    PeerCustomizationCache.instance.clearMemory();
    TranscriptCacheService.instance.clearMemory();
    NotificationDedupStore.instance.clear();
    await AccountSwitchOrchestrator.stopMediaPlaybackAndClearCache();

    if (prevUserId != null && prevUserId.isNotEmpty && prevUserId != userId) {
      try {
        await BrowserCookieJarVault.instance
            .snapshotAndClearForOutgoingAccount(prevUserId);
      } catch (_) {}
      if (!skipBackgroundNetworkSyncInTests) {
        try {
          await NotificationService().cancelAllNotifications();
          await NotificationService().removeAllCustomChatChannels();
        } catch (_) {}
        if (prevToken != null &&
            prevToken.isNotEmpty &&
            !keepPrevAccountPush) {
          try {
            unawaited(
              NotificationService().unregisterPushToken(
                authToken: prevToken,
                clearNativeAuth: false,
              ),
            );
          } catch (_) {}
        }
      }
    }

    // 3. Switch user-scoped local services, SQLite DB, and SharedPreferences
    //    credentials BEFORE activating AccountManager so MainScreen._onAccountChanged()
    //    never observes stale outgoing-account state.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
    await prefs.setString('user_id', userId);
    await prefs.setBool(onboardingCompletedPrefKey, true);

    AppDatabase.setActiveUser(userId);
    debugCallOrderLog?.add('setActiveUser:$userId');
    if (debugEnsureSavedChatOverride != null) {
      await debugEnsureSavedChatOverride!(userId);
      debugCallOrderLog?.add('ensureSavedChatExists:$userId');
    } else {
      await AppDatabase(userId).ensureSavedChatExists(userId);
      debugCallOrderLog?.add('ensureSavedChatExists:$userId');
    }

    await SettingsService().reloadForUser(userId);
    try {
      await DraftService().switchAccount(userId);
    } catch (_) {}
    try {
      await ContactsService.switchAccount(userId);
    } catch (_) {}
    try {
      await PowerSavingProvider.instance.reloadForUser();
    } catch (_) {}
    try {
      await NetworkUsageService.instance.reloadForUser(userId);
    } catch (_) {}
    storage?.clearForAccountSwitch();

    if (liquidGlass != null) {
      try {
        liquidGlass.init();
      } catch (_) {}
    }

    // 4. Persist account credentials & full profile into AccountManager and activate.
    final username = userMap?['username']?.toString() ?? fallbackUsername;
    final firstName =
        userMap?['first_name']?.toString() ??
        userMap?['name']?.toString() ??
        fallbackFirstName;
    final lastName =
        userMap?['last_name']?.toString() ??
        userMap?['surname']?.toString() ??
        fallbackLastName;
    final displayName =
        userMap?['display_name']?.toString() ?? fallbackDisplayName;
    final avatarUrl = userMap?['avatar_url']?.toString() ?? fallbackAvatarUrl;
    final email = userMap?['email']?.toString() ?? fallbackEmail;
    final emailVerified = userMap?['email_verified'] == true;
    final phone = userMap?['phone']?.toString() ?? fallbackPhone;

    await TheavThemeService().runWithoutAccountListener(() async {
      final existingIdx = accountManager.accounts.indexWhere(
        (a) => a.userId == userId,
      );
      if (existingIdx == -1) {
        await accountManager.addAccount(
          Account(
            userId: userId,
            token: token,
            username: username,
            displayName: displayName,
            avatarUrl: avatarUrl,
            lastLogin: DateTime.now(),
            name: firstName,
            surname: lastName,
            email: email,
            emailVerified: emailVerified,
            phone: phone,
          ),
        );
      } else {
        await accountManager.updateAccountToken(userId, token);
        await accountManager.updateAccountProfile(
          userId,
          username: username,
          displayName: displayName,
          avatarUrl: avatarUrl,
          name: firstName,
          surname: lastName,
          email: email,
          emailVerified: emailVerified ? true : null,
          phone: phone,
        );
      }

      if (accountManager.currentAccount?.userId != userId) {
        await accountManager.setCurrentAccount(userId);
      }
    });
    try {
      await accountManager.registerDeviceSession(userId);
    } catch (_) {}

    // 5. Restore incoming-account themes, browser state, providers, caches, and
    //    network sync that depend on AccountManager().currentAccount.
    await TheavThemeService().switchUser(
      userId,
      force: true,
      syncCloud: !skipBackgroundNetworkSyncInTests,
    );
    if (themeProvider != null) {
      try {
        await themeProvider.reloadForUser(userId);
      } catch (_) {}
    }
    try {
      await BrowserCookieJarVault.instance.restoreForIncomingAccount(userId);
    } catch (_) {}
    try {
      unawaited(
        BrowserDataService.instance
            .ensureLoaded(forceReload: true)
            .catchError((_) {}),
      );
      unawaited(
        BrowserVaultService.instance
            .ensureLoaded(forceReload: true)
            .catchError((_) {}),
      );
      unawaited(
        BrowserSiteSettingsService.instance
            .ensureLoaded(forceReload: true)
            .catchError((_) {}),
      );
    } catch (_) {}

    if (CampaignProvider.activeInstance != null) {
      try {
        unawaited(
          CampaignProvider.activeInstance!
              .switchUser(userId)
              .catchError((_) {}),
        );
      } catch (_) {}
    }
    if (ChatEffectsProvider.activeInstance != null) {
      try {
        unawaited(
          ChatEffectsProvider.activeInstance!
              .switchUser(userId)
              .catchError((_) {}),
        );
      } catch (_) {}
    }

    if (privacy != null) {
      try {
        await privacy.reloadForUser();
      } catch (_) {}
    }
    if (notif != null) {
      try {
        await notif.reloadForUser();
      } catch (_) {}
    }

    if (!skipBackgroundNetworkSyncInTests) {
      try {
        await NotificationService().configureNativeNotifications();
      } catch (_) {}
      unawaited(ChatInstantCache.instance.init(userId: userId));
      unawaited(ProfileInstantCache.instance.init(viewerUserId: userId));
      unawaited(PeerCustomizationCache.instance.init(userId: userId));
      unawaited(TranscriptCacheService.instance.init(userId: userId));
      unawaited(
        ContactsService.getContacts(forceRefresh: true, includeOverrides: true),
      );
      unawaited(WebSocketService().updateUserId(userId));

      final savedLang = prefs.getString('selected_language');
      if (savedLang != null && savedLang.isNotEmpty) {
        unawaited(AuthService.syncSessionLocale(savedLang));
      }
      unawaited(NotificationService().registerCurrentToken());
      if (capturedContext != null && capturedContext.mounted) {
        unawaited(
          ProfileInstantCache.instance.warmupSelf(context: capturedContext),
        );
      } else {
        unawaited(ProfileInstantCache.instance.warmupSelf());
      }
    }
  }
}
