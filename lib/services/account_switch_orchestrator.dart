import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../screens/auth/login_screen.dart';
import '../screens/chat/private_chat_screen.dart';
import '../utils/swipe_back_route.dart';
import 'account_manager.dart';
import 'auth_service.dart';
import 'browser_cookie_jar_vault.dart';
import 'browser_data_service.dart';
import 'browser_site_settings_service.dart';
import 'browser_vault_auth_gate.dart';
import 'browser_vault_service.dart';
import 'cache_service.dart';
import 'call_state_provider.dart';
import 'chat_instant_cache.dart';
import 'contacts_service.dart';
import 'campaign_provider.dart';
import 'chat_effects_provider.dart';
import 'database/app_database.dart';
import 'deep_link_service.dart';
import 'draft_service.dart';
import 'liquid_glass_provider.dart';
import 'media_cache_manager.dart';
import 'media_playback_coordinator.dart';
import 'media_send_coordinator.dart';
import 'network_usage_service.dart';
import 'notification_service.dart';
import 'notification_settings_provider.dart';
import 'notifications/notification_dedup_store.dart';
import 'notifications/notification_history_store.dart';
import 'peer_customization_cache.dart';
import 'power_saving_provider.dart';
import 'presence_store.dart';
import 'privacy_settings_provider.dart';
import 'profile_instant_cache.dart';
import 'settings_service.dart';
import 'storage_settings_provider.dart';
import 'sync_service.dart';
import 'tiling_layout_controller.dart';
import 'transcript_cache_service.dart';
import 'unread_count_provider.dart';
import 'video_note_playback_service.dart';
import 'video_pip_service.dart';
import 'voice_playback_service.dart';
import 'websocket_service.dart';
import '../widgets/bot/mini_app_webview_sheet.dart';

enum AccountSwitchStatus {
  alreadyActive,
  switched,
  switchedOffline,
  sessionExpired,
  failed,
}

class AccountSwitchResult {
  final AccountSwitchStatus status;
  final String? message;

  const AccountSwitchResult({
    required this.status,
    this.message,
  });

  bool get isSuccess =>
      status == AccountSwitchStatus.switched ||
      status == AccountSwitchStatus.switchedOffline ||
      status == AccountSwitchStatus.alreadyActive;
}

/// Coordinates safe multi-account switching without mutating active account
/// or database state before token validation succeeds.
class AccountSwitchOrchestrator {
  AccountSwitchOrchestrator._internal();
  static final AccountSwitchOrchestrator _instance =
      AccountSwitchOrchestrator._internal();
  factory AccountSwitchOrchestrator() => _instance;

  final AccountManager _accountManager = AccountManager();

  /// Stops all active media playback (voice notes, audio tracks, video notes,
  /// floating video PiP) and clears volatile in-memory media caches so audio/video
  /// or presigned URLs from an outgoing account never leak across account changes.
  static Future<void> stopMediaPlaybackAndClearCache() async {
    try {
      await MediaPlaybackCoordinator.instance
          .stopAll()
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      await VoicePlaybackService()
          .stopVoice()
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      VideoNotePlaybackService().stopActivePlayback();
    } catch (_) {}
    try {
      await VideoPipService.instance
          .close()
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      MediaCacheManager.instance.clearMemoryCache();
    } catch (_) {}
  }

  /// Validates the target account token before mutating active account or DB
  /// state, then reloads user-scoped services and providers.
  Future<AccountSwitchResult> switchToAccount(
    BuildContext context,
    Account account,
  ) async {
    if (_accountManager.currentAccount?.userId == account.userId) {
      return const AccountSwitchResult(
        status: AccountSwitchStatus.alreadyActive,
      );
    }

    LiquidGlassProvider? liquidGlass;
    UnreadCountProvider? unread;
    NotificationSettingsProvider? notif;
    PrivacySettingsProvider? privacy;
    StorageSettingsProvider? storage;
    try {
      liquidGlass = context.read<LiquidGlassProvider>();
    } catch (_) {}
    try {
      unread = context.read<UnreadCountProvider>();
    } catch (_) {}
    try {
      notif = context.read<NotificationSettingsProvider>();
    } catch (_) {}
    try {
      privacy = context.read<PrivacySettingsProvider>();
    } catch (_) {}
    try {
      storage = context.read<StorageSettingsProvider>();
    } catch (_) {}

    try {
      final verification = await AuthService.verifyToken(account.token);
      final status = verification['status'] as String? ?? 'offline';
      if (status == 'expired') {
        return const AccountSwitchResult(
          status: AccountSwitchStatus.sessionExpired,
        );
      }

      if (verification['user'] is Map<String, dynamic>) {
        final u = verification['user'] as Map<String, dynamic>;
        final birthdayStr = u['birthday'] as String?;
        final parsedBirthday =
            birthdayStr != null ? DateTime.tryParse(birthdayStr) : null;
        await _accountManager.updateAccountProfile(
          account.userId,
          username: u['username'] as String?,
          displayName: u['display_name'] as String?,
          avatarUrl: u['avatar_url'] as String?,
          name: u['name'] as String?,
          surname: u['surname'] as String?,
          email: u['email'] as String?,
          emailVerified: u['email_verified'] as bool?,
          phone: u['phone'] as String?,
          bio: u['bio'] as String?,
          birthday: parsedBirthday,
          clearBirthday: u.containsKey('birthday') && parsedBirthday == null,
        );
      }

      final prevUserId = _accountManager.currentAccount?.userId;
      final prevToken = _accountManager.currentAccount?.token;
      final keepPrevAccountPush =
          SettingsService().notificationSettings.accountNotifications;

      // 1. Disconnect outgoing account's WebSocket immediately so no stale
      //    frames arrive during teardown or service switching.
      WebSocketService().disconnect();

      await NotificationService().cancelAllNotifications();
      await NotificationService().removeAllCustomChatChannels();
      if (prevToken != null &&
          prevToken.isNotEmpty &&
          !keepPrevAccountPush) {
        unawaited(
          NotificationService().unregisterPushToken(
            authToken: prevToken,
            clearNativeAuth: false,
          ),
        );
      }

      SyncService().onAccountSwitch();
      MediaSendCoordinator.instance.cancelAllForAccountSwitch();
      try {
        await CallStateProvider.activeInstance?.resetForAccountSwitch(
          account.userId,
        );
      } catch (_) {}
      await stopMediaPlaybackAndClearCache();
      ChatInstantCache.instance.clearMemory();
      ProfileInstantCache.instance.clearMemory();
      PeerCustomizationCache.instance.clearMemory();
      TranscriptCacheService.instance.clearMemory();
      NotificationDedupStore.instance.clear();

      TilingLayoutController.instance.closeAllChats();
      PrivateChatScreen.clearPendingCrossChatReplies();
      MiniAppSessionController.instance.closeAllMinimized();
      BrowserVaultAuthGate.instance.invalidateGrant();
      await BrowserCookieJarVault.instance
          .snapshotAndClearForOutgoingAccount(prevUserId);

      // 2. Switch user-parameterized local services BEFORE activating the new
      //    account in AccountManager so MainScreen._onAccountChanged() never
      //    observes stale outgoing-account state.
      AppDatabase.setActiveUser(account.userId);
      await DraftService().switchAccount(account.userId);
      await ContactsService.switchAccount(account.userId);
      await SettingsService().reloadForUser(account.userId);
      await PowerSavingProvider.instance.reloadForUser();
      await NetworkUsageService.instance.reloadForUser(account.userId);
      storage?.clearForAccountSwitch();
      liquidGlass?.init();
      unread?.clearForAccountSwitch();
      PresenceStore.instance.clear();

      // 3. Activate target account (notifies MainScreen._onAccountChanged).
      await _accountManager.setCurrentAccount(account.userId);

      // 4. Reload services & providers that depend on AccountManager().currentAccount
      //    (auth token / active account API calls). Reload NotificationSettingsProvider
      //    before configureNativeNotifications so native config sees the new settings.
      if (notif != null) {
        unawaited(notif.reloadForUser());
      }
      if (privacy != null) {
        unawaited(privacy.reloadForUser());
      }
      await NotificationService().configureNativeNotifications();
      unawaited(ChatInstantCache.instance.init(userId: account.userId));
      unawaited(ProfileInstantCache.instance.init(viewerUserId: account.userId));
      unawaited(PeerCustomizationCache.instance.init(userId: account.userId));
      unawaited(TranscriptCacheService.instance.init(userId: account.userId));
      unawaited(
        ContactsService.getContacts(forceRefresh: true, includeOverrides: true),
      );
      await _accountManager.registerDeviceSession(account.userId);
      await BrowserCookieJarVault.instance
          .restoreForIncomingAccount(account.userId);
      unawaited(BrowserDataService.instance.ensureLoaded(forceReload: true));
      unawaited(BrowserVaultService.instance.ensureLoaded(forceReload: true));
      unawaited(
        BrowserSiteSettingsService.instance.ensureLoaded(forceReload: true),
      );
      if (CampaignProvider.activeInstance != null) {
        unawaited(CampaignProvider.activeInstance!.switchUser(account.userId));
      }
      if (ChatEffectsProvider.activeInstance != null) {
        unawaited(ChatEffectsProvider.activeInstance!.switchUser(account.userId));
      }

      // 5. Re-bind WebSocket to the newly active user so any prior
      //    _isSessionTerminated flag (e.g. from remote termination of the
      //    previous account) is cleared and the surviving account reconnects.
      await WebSocketService().updateUserId(account.userId);

      unawaited(NotificationService().registerCurrentToken());
      unawaited(
        _accountManager.trySyncPendingProfile(userId: account.userId),
      );

      return AccountSwitchResult(
        status: status == 'valid'
            ? AccountSwitchStatus.switched
            : AccountSwitchStatus.switchedOffline,
      );
    } catch (e) {
      return AccountSwitchResult(
        status: AccountSwitchStatus.failed,
        message: e.toString(),
      );
    }
  }

  /// Removes [account], switching seamlessly to another saved account when
  /// removing the active one, or navigating to [LoginScreen] if none remain.
  Future<void> removeAccountAndRecover(
    BuildContext context,
    Account account,
  ) async {
    final isCurrent = account.userId == _accountManager.currentAccount?.userId;
    if (!isCurrent) {
      if (account.token.isNotEmpty) {
        unawaited(
          NotificationService().unregisterPushToken(
            authToken: account.token,
            clearNativeAuth: false,
          ),
        );
      }
      await _accountManager.removeAccount(account.userId);
      await BrowserVaultService.instance.wipeAccountVault(account.userId);
      await BrowserSiteSettingsService.instance.wipeAccount(account.userId);
      await BrowserDataService.instance.wipeAccountData(account.userId);
      await BrowserCookieJarVault.instance.wipeAccountCookies(
        account.userId,
        isCurrentAccount: false,
      );
      try {
        await ContactsService.clearCache(clearDisk: true, userId: account.userId);
      } catch (_) {}
      try {
        await DraftService().clearAllLocalDrafts(userId: account.userId);
      } catch (_) {}
      try {
        await CacheService().clearUserPermanentData(account.userId);
      } catch (_) {}
      try {
        await ChatInstantCache.instance.clearUserDisk(account.userId);
      } catch (_) {}
      try {
        await ProfileInstantCache.instance.clearUserDisk(account.userId);
      } catch (_) {}
      try {
        await PeerCustomizationCache.instance.clearUserDisk(account.userId);
      } catch (_) {}
      try {
        await TranscriptCacheService.instance.clearUserDisk(account.userId);
      } catch (_) {}
      try {
        await NotificationHistoryStore.clearForUser(account.userId);
      } catch (_) {}
      try {
        await AppDatabase.removeUserDatabase(account.userId);
      } catch (_) {}
      return;
    }

    TilingLayoutController.instance.closeAllChats();
    final remaining = _accountManager.accounts
        .where((a) => a.userId != account.userId)
        .toList();

    await AuthService.logout();

    for (final candidate in remaining) {
      if (!context.mounted) return;
      final res = await switchToAccount(context, candidate);
      if (res.isSuccess) {
        return;
      }
    }

    if (!context.mounted) return;
    final nav = DeepLinkService().navigatorKey.currentState ??
        Navigator.of(context, rootNavigator: true);
    nav.pushAndRemoveUntil(
      SwipeBackPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }
}
