import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../models/community_models.dart';
import 'auth_service.dart';
import 'chat_service.dart';
import 'community_service.dart';
import 'network_usage_service.dart';
import 'notification_settings_provider.dart';
import 'privacy_settings_provider.dart';
import 'settings_service.dart';
import 'sticker_service.dart';
import 'storage_settings_provider.dart';
import 'account_manager.dart';
import 'draft_service.dart';
import 'glass_toast_service.dart';
import 'tiling_layout_controller.dart';
import 'websocket_service.dart';
import '../l10n/app_localizations.dart';
import '../widgets/auth/theav_auth_primitives.dart';
import '../widgets/bot/mini_app_webview_sheet.dart';
import '../widgets/bot/thv_invoice_sheet.dart';
import '../widgets/campaigns/campaign_modal_sheet.dart';
import '../widgets/design_system/theav_design_system.dart';
import '../widgets/profile/user_profile_popup.dart';
import '../widgets/qr/qr_login_confirm_sheet.dart';
import '../widgets/tiling/tiling_workspace_scaffold.dart';
import '../screens/chat/private_chat_screen.dart';
import '../screens/chat/group_chat_screen.dart';
import '../screens/chat/channel_screen.dart';
import '../screens/community/community_screen.dart';
import '../screens/settings/theme_preview_screen.dart';
import '../screens/stickers/sticker_pack_detail_sheet.dart';
import '../utils/swipe_back_route.dart';

/// Supported types of deep links
enum DeepLinkType {
  handle,
  invite,
  addTheme,
  addStickers,
  addEmoji,
  qrLogin,
  qrGrant,
  miniApp,
  invoice,
  oauthCallback,
  campaign,
}

/// Event emitted when `theaver://oauth-callback` returns from an external browser.
class OAuthCallbackEvent {
  final String sessionId;
  final String? provider;
  final String? error;

  const OAuthCallbackEvent({
    required this.sessionId,
    this.provider,
    this.error,
  });
}

/// Parsed deep link metadata
class ParsedDeepLink {
  final DeepLinkType type;
  final String identifier;
  final String? messageId;
  final String? botUsername;
  final String? appShortName;
  final String? startParam;
  final String? invoiceSlug;
  final String? startChatParam;

  const ParsedDeepLink(
    this.type,
    this.identifier, {
    this.messageId,
    this.botUsername,
    this.appShortName,
    this.startParam,
    this.invoiceSlug,
    this.startChatParam,
  });
}

/// DeepLinkService handles deep link routing for handles (`/@username`),
/// private invites (`/+code`), themes, sticker/emoji packs, invoices, campaigns,
/// QR logins, Mini Apps, and custom `theaver://` links.
class DeepLinkService with WidgetsBindingObserver {
  DeepLinkService._();
  static final DeepLinkService _instance = DeepLinkService._();
  factory DeepLinkService() => _instance;

  static const MethodChannel _deepLinksChannel =
      MethodChannel('app.theaver.messenger/deep_links');

  /// Global navigator key to access current context
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  bool _observerAdded = false;
  Uri? _pendingUri;

  /// Pending link queued while user was unauthenticated or navigator unmounted.
  Uri? get pendingUri => _pendingUri;

  final StreamController<OAuthCallbackEvent> _oauthCallbackController =
      StreamController<OAuthCallbackEvent>.broadcast();

  /// Broadcast stream of OAuth callback events (`theaver://oauth-callback`).
  Stream<OAuthCallbackEvent> get oauthCallbacks =>
      _oauthCallbackController.stream;

  ParsedDeepLink? parseUriWithDetails(Uri uri) => parseUri(uri);

  void _emitOAuthUri(Uri uri) {
    final sessionId = (uri.queryParameters['session_id'] ?? '').trim();
    final provider = (uri.queryParameters['provider'] ?? '').trim();
    final err = (uri.queryParameters['error'] ?? '').trim();
    if (sessionId.isNotEmpty || err.isNotEmpty) {
      _oauthCallbackController.add(
        OAuthCallbackEvent(
          sessionId: sessionId,
          provider: provider.isNotEmpty ? provider : null,
          error: err.isNotEmpty ? err : null,
        ),
      );
    }
  }

  /// Initializes deep link handling, platform method channel, and captures initial startup link.
  Future<void> init() async {
    debugPrint('DeepLinkService: initialized');
    if (!_observerAdded) {
      WidgetsBinding.instance.addObserver(this);
      _observerAdded = true;
    }

    // Capture Web Uri.base or non-Web defaultRouteName synchronously before awaiting platform channels
    // so SplashScreen._navigateToMain() calling consumePendingLink() never misses a cold-start URI.
    try {
      Uri? syncInitialUri;
      if (kIsWeb) {
        syncInitialUri = Uri.base;
      } else {
        final route =
            WidgetsBinding.instance.platformDispatcher.defaultRouteName;
        if (route.isNotEmpty && route != '/') {
          syncInitialUri = Uri.tryParse(route);
        }
      }
      if (syncInitialUri != null && parseUri(syncInitialUri) != null) {
        _pendingUri ??= syncInitialUri;
      }
    } catch (e) {
      debugPrint('DeepLinkService: initial sync link error: $e');
    }

    if (!kIsWeb) {
      _deepLinksChannel.setMethodCallHandler((call) async {
        if (call.method == 'onDeepLink' && call.arguments is String) {
          final uri = Uri.tryParse((call.arguments as String).trim());
          if (uri != null && parseUri(uri) != null) {
            await handleLink(uri);
          }
        }
      });

      try {
        final rawInitial =
            await _deepLinksChannel.invokeMethod<String>('getInitialLink');
        if (rawInitial != null && rawInitial.trim().isNotEmpty) {
          final initialUri = Uri.tryParse(rawInitial.trim());
          if (initialUri != null && parseUri(initialUri) != null) {
            if (TilingLayoutController.instance.isWorkspaceMounted &&
                _pendingUri == null) {
              unawaited(handleLink(initialUri));
            } else {
              _pendingUri ??= initialUri;
            }
          }
        }
      } catch (_) {
        // Platform does not implement native deep_links channel yet or test env.
      }
    }
  }

  /// Replays a cold-start or pre-login deep link once workspace/auth are ready.
  Future<void> consumePendingLink() async {
    final pending = _pendingUri;
    if (pending == null) return;
    _pendingUri = null;
    await handleLink(pending);
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final uri = routeInformation.uri;
    if (parseUri(uri) != null) {
      unawaited(handleLink(uri));
      return true;
    }
    return false;
  }

  /// Pending `@bot query` prefill queued for cross-chat `switch_inline_query`.
  static final ValueNotifier<({String chatId, String text, int seq})?>
      pendingInlinePrefill =
      ValueNotifier<({String chatId, String text, int seq})?>(null);

  /// Saves an immediate draft and notifies any mounted chat screen for [chatId]
  /// to prefill its composer with [text] and open inline results.
  static void queueInlinePrefill(String chatId, String text) {
    final trimmedChatId = chatId.trim();
    if (trimmedChatId.isEmpty) return;
    DraftService().saveDraft(trimmedChatId, text: text, immediate: true);
    pendingInlinePrefill.value = (
      chatId: trimmedChatId,
      text: text,
      seq: (pendingInlinePrefill.value?.seq ?? 0) + 1,
    );
  }

  /// Consumes a queued inline prefill if it targets [chatId].
  static String? consumeInlinePrefill(String chatId) {
    final pending = pendingInlinePrefill.value;
    if (pending != null && pending.chatId == chatId) {
      final txt = pending.text;
      pendingInlinePrefill.value = null;
      return txt;
    }
    return null;
  }

  /// Parses allowed peer chat-type flags from either a top-level prepared-message
  /// map (`allow_user_chats`, `allow_bot_chats`, `allow_group_chats`,
  /// `allow_channel_chats`), a nested `chat_types` map, or a `chat_types` string
  /// list (`['users', 'bots', 'groups', 'channels']`).
  static ({
    bool allowUsers,
    bool allowBots,
    bool allowGroups,
    bool allowChannels,
  }) resolveAllowedChatTypes(dynamic source) {
    bool allowUsers = true;
    bool allowBots = true;
    bool allowGroups = true;
    bool allowChannels = true;

    if (source is Map) {
      final nested = source['chat_types'];
      if (nested is Map || (nested is List && nested.isNotEmpty)) {
        return resolveAllowedChatTypes(nested);
      }
      if (source.containsKey('allow_user_chats')) {
        allowUsers = source['allow_user_chats'] == true;
      }
      if (source.containsKey('allow_bot_chats')) {
        allowBots = source['allow_bot_chats'] == true;
      }
      if (source.containsKey('allow_group_chats')) {
        allowGroups = source['allow_group_chats'] == true;
      }
      if (source.containsKey('allow_channel_chats')) {
        allowChannels = source['allow_channel_chats'] == true;
      }
    } else if (source is List && source.isNotEmpty) {
      final set = source.map((e) => e.toString().trim().toLowerCase()).toSet();
      allowUsers = set.contains('users') || set.contains('user');
      allowBots = set.contains('bots') || set.contains('bot');
      allowGroups = set.contains('groups') || set.contains('group');
      allowChannels = set.contains('channels') || set.contains('channel');
    }

    return (
      allowUsers: allowUsers,
      allowBots: allowBots,
      allowGroups: allowGroups,
      allowChannels: allowChannels,
    );
  }

  /// Queues [prefillText] and navigates to [targetChatId] so inline results open immediately.
  static Future<void> navigateToChatWithInlinePrefill(
    BuildContext context, {
    required String targetChatId,
    required String prefillText,
  }) async {
    queueInlinePrefill(targetChatId, prefillText);

    String chatType = 'private';
    String chatName = '';
    String? avatarUrl;
    String? otherUserId;
    try {
      final res = await ChatService.getChat(targetChatId);
      if (res['success'] == true && res['chat'] is ChatDetails) {
        final details = res['chat'] as ChatDetails;
        chatType = details.chatType;
        chatName = details.name;
        avatarUrl = details.avatarUrl;
        if (chatType == 'private' && details.participants.isNotEmpty) {
          otherUserId = details.participants.first.id;
        }
      }
    } catch (_) {}

    if (!context.mounted) return;
    if (TilingLayoutController.instance.isWorkspaceMounted) {
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: targetChatId,
        chatType: chatType,
        chatName: chatName,
        avatarUrl: avatarUrl,
        otherUserId: otherUserId,
      );
      return;
    }

    if (chatType == 'channel') {
      await Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => ChannelScreen(
            channelId: targetChatId,
            channelName: chatName.isNotEmpty ? chatName : null,
            channelAvatar: avatarUrl,
          ),
        ),
      );
    } else if (chatType == 'group') {
      await Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => GroupChatScreen(
            chatId: targetChatId,
            groupName: chatName.isNotEmpty ? chatName : null,
            groupAvatar: avatarUrl,
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => PrivateChatScreen(
            chatId: targetChatId,
            otherUserId: otherUserId,
            otherUserName: chatName.isNotEmpty ? chatName : null,
            otherUserAvatar: avatarUrl,
          ),
        ),
      );
    }
  }

  static const Set<String> _telegramBotHosts = {
    't.me',
    'www.t.me',
    'telegram.me',
    'www.telegram.me',
  };

  static const Set<String> _trustedExactHosts = {
    'theaver.app',
    'www.theaver.app',
    'app.theaver.app',
    'beta.theaver.app',
    'alpha.theaver.app',
    'localhost',
    '127.0.0.1',
  };

  static final RegExp _privateLanIpv4Regex = RegExp(
    r'^(10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}|127\.\d{1,3}\.\d{1,3}\.\d{1,3})$',
  );

  static final RegExp _handleCharsRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{1,63}$');
  static final RegExp _inviteCodeRegex = RegExp(r'^[A-Za-z0-9_-]+$');

  /// Returns true only for Theaver's own domains, configured server hosts,
  /// localhost, or private LAN hosts (never arbitrary third-party websites).
  static bool isTrustedDeepLinkHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return false;
    if (_trustedExactHosts.contains(h)) return true;
    if (_privateLanIpv4Regex.hasMatch(h)) return true;
    final configuredApiHost = Uri.tryParse(AppConfig.baseUrl)?.host.toLowerCase();
    if (configuredApiHost != null &&
        configuredApiHost.isNotEmpty &&
        h == configuredApiHost) {
      return true;
    }
    final configuredWebHost =
        Uri.tryParse(AppConfig.webBaseUrl)?.host.toLowerCase();
    if (configuredWebHost != null &&
        configuredWebHost.isNotEmpty &&
        h == configuredWebHost) {
      return true;
    }
    return false;
  }

  static ParsedDeepLink? _parseQrLink(
    Map<String, String> query, {
    String? fallbackSegment,
  }) {
    final tok = (query['token'] ?? fallbackSegment ?? '').trim();
    if (tok.isEmpty) return null;
    final mode = (query['mode'] ?? '').trim().toLowerCase();
    return ParsedDeepLink(
      mode == 'grant' ? DeepLinkType.qrGrant : DeepLinkType.qrLogin,
      tok,
    );
  }

  static ParsedDeepLink? _parseResolveQuery(Map<String, String> query) {
    final domain = (query['domain'] ?? '')
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');
    if (domain.isEmpty || !_handleCharsRegex.hasMatch(domain)) return null;
    final appName = (query['appname'] ?? '').trim();
    final hasStartAppKey = query.containsKey('startapp');
    final startApp = (query['startapp'] ?? '').trim();
    final start = (query['start'] ?? '').trim();
    final postRaw = (query['post'] ?? query['post_id'] ?? '').trim();
    final postId = RegExp(r'^\d+$').hasMatch(postRaw) ? postRaw : null;

    if (appName.isNotEmpty || hasStartAppKey) {
      final id = appName.isNotEmpty ? '$domain/$appName' : domain;
      return ParsedDeepLink(
        DeepLinkType.miniApp,
        id,
        botUsername: domain,
        appShortName: appName.isNotEmpty ? appName : null,
        startParam: startApp.isNotEmpty ? startApp : null,
        startChatParam: start.isNotEmpty ? start : null,
      );
    }

    return ParsedDeepLink(
      DeepLinkType.handle,
      domain,
      botUsername: domain,
      messageId: postId,
      startChatParam: start.isNotEmpty ? start : null,
    );
  }

  /// Parses an incoming URI into a structured ParsedDeepLink or null if unrecognized.
  static ParsedDeepLink? parseUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    // 1. Check fragment first (only for trusted web hosts or internal relative routes)
    final canInspectFragment =
        isTrustedDeepLinkHost(host) || (scheme.isEmpty && host.isEmpty);
    if (canInspectFragment && uri.fragment.isNotEmpty) {
      final fragmentPath =
          uri.fragment.startsWith('/') ? uri.fragment : '/${uri.fragment}';
      try {
        final fragmentUri = Uri.parse('https://theaver.app$fragmentPath');
        final fromFragment = _extractFromSegments(
          fragmentUri.pathSegments,
          fragmentUri.queryParameters,
        );
        if (fromFragment != null) return fromFragment;
      } catch (_) {}
    }

    // 2. Check custom schemes: tg:// and theaver://
    if (scheme == 'tg') {
      if (host == 'resolve') {
        return _parseResolveQuery(uri.queryParameters);
      }
      if (host == 'join') {
        final code = (uri.queryParameters['invite'] ??
                (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : ''))
            .trim()
            .replaceFirst(RegExp(r'^\++'), '');
        if (code.isNotEmpty && _inviteCodeRegex.hasMatch(code)) {
          return ParsedDeepLink(DeepLinkType.invite, code);
        }
      }
      if (host == 'invoice' || host == 'invoices') {
        final slug = (uri.queryParameters['slug'] ??
                (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : ''))
            .trim();
        if (slug.isNotEmpty) {
          return ParsedDeepLink(
            DeepLinkType.invoice,
            slug,
            invoiceSlug: slug,
          );
        }
      }
      if (host == 'addstickers') {
        final slug = (uri.queryParameters['set'] ??
                (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : ''))
            .trim();
        if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addStickers, slug);
      }
      if (host == 'addemoji') {
        final slug = (uri.queryParameters['set'] ??
                (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : ''))
            .trim();
        if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addEmoji, slug);
      }
      return null;
    }

    if (scheme == 'theaver') {
      if (host.isEmpty) {
        return _extractFromSegments(uri.pathSegments, uri.queryParameters);
      }
      if (host == 'resolve') {
        return _parseResolveQuery(uri.queryParameters);
      }
      if (host == 'join' || host == 'invite') {
        final rawCode = (uri.queryParameters['invite'] ??
                (uri.pathSegments.isNotEmpty
                    ? uri.pathSegments.first
                    : (uri.queryParameters['code'] ?? '')))
            .trim()
            .replaceFirst(RegExp(r'^\++'), '');
        if (rawCode.isNotEmpty && _inviteCodeRegex.hasMatch(rawCode)) {
          return ParsedDeepLink(DeepLinkType.invite, rawCode);
        }
        return null;
      }
      if (host == 'addtheme' || host == 'theme') {
        final code = (uri.pathSegments.isNotEmpty
                ? uri.pathSegments.first
                : (uri.queryParameters['code'] ?? ''))
            .trim();
        if (code.isNotEmpty) return ParsedDeepLink(DeepLinkType.addTheme, code);
        return null;
      }
      if (host == 'addstickers') {
        final slug = (uri.pathSegments.isNotEmpty
                ? uri.pathSegments.first
                : (uri.queryParameters['set'] ?? uri.queryParameters['slug'] ?? ''))
            .trim();
        if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addStickers, slug);
        return null;
      }
      if (host == 'addemoji') {
        final slug = (uri.pathSegments.isNotEmpty
                ? uri.pathSegments.first
                : (uri.queryParameters['set'] ?? uri.queryParameters['slug'] ?? ''))
            .trim();
        if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addEmoji, slug);
        return null;
      }
      if (host == 'invoice' || host == 'invoices') {
        final slug = (uri.pathSegments.isNotEmpty
                ? uri.pathSegments.first
                : (uri.queryParameters['slug'] ?? ''))
            .trim();
        if (slug.isNotEmpty) {
          return ParsedDeepLink(
            DeepLinkType.invoice,
            slug,
            invoiceSlug: slug,
          );
        }
        return null;
      }
      if (host == 'qr-login' || host == 'qrlogin') {
        final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
        return _parseQrLink(uri.queryParameters, fallbackSegment: seg);
      }
      if (host == 'oauth-callback') {
        final sid = (uri.queryParameters['session_id'] ?? '').trim();
        return ParsedDeepLink(
          DeepLinkType.oauthCallback,
          sid,
          botUsername: uri.queryParameters['provider']?.trim(),
          startParam: uri.queryParameters['error']?.trim(),
        );
      }
      if (host == 'campaign' || host == 'campaigns') {
        final slug = (uri.pathSegments.isNotEmpty
                ? uri.pathSegments.first
                : (uri.queryParameters['slug'] ?? ''))
            .trim()
            .toLowerCase();
        if (slug.isNotEmpty) {
          return ParsedDeepLink(DeepLinkType.campaign, slug);
        }
      }
      return null;
    }

    // 3. External Telegram bot links (e.g. t.me/<bot>/<app>?startapp=...)
    if ((scheme == 'http' || scheme == 'https') &&
        _telegramBotHosts.contains(host)) {
      return _extractTelegramBotLink(uri.pathSegments, uri.queryParameters);
    }

    // 4. Reject untrusted HTTP/HTTPS origins
    if (scheme == 'http' || scheme == 'https') {
      if (!isTrustedDeepLinkHost(host)) return null;
      return _extractFromSegments(uri.pathSegments, uri.queryParameters);
    }

    // 5. Internal relative route URIs without scheme/host (e.g. from Flutter Navigator)
    if (scheme.isEmpty && host.isEmpty) {
      return _extractFromSegments(uri.pathSegments, uri.queryParameters);
    }

    return null;
  }

  static ParsedDeepLink? _extractTelegramBotLink(
    List<String> segments,
    Map<String, String> query,
  ) {
    final cleanSegments = segments
        .map((s) => Uri.decodeComponent(s).trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (cleanSegments.isEmpty) return null;
    final firstRaw = cleanSegments.first;
    final botUsername = firstRaw.replaceFirst(RegExp(r'^@+'), '');
    if (botUsername.isEmpty || !_handleCharsRegex.hasMatch(botUsername)) {
      return null;
    }
    final hasStartAppKey = query.containsKey('startapp');
    final startApp = (query['startapp'] ?? '').trim();
    final start = (query['start'] ?? '').trim();
    if (cleanSegments.length >= 2) {
      final secondRaw = cleanSegments[1];
      final isPostNumericId = RegExp(r'^\d+$').hasMatch(secondRaw);
      if (secondRaw.isNotEmpty &&
          !secondRaw.startsWith('+') &&
          (!isPostNumericId || hasStartAppKey)) {
        return ParsedDeepLink(
          DeepLinkType.miniApp,
          '$botUsername/$secondRaw',
          botUsername: botUsername,
          appShortName: secondRaw,
          startParam: startApp.isNotEmpty ? startApp : null,
          startChatParam: start.isNotEmpty ? start : null,
        );
      }
    }
    if (cleanSegments.length == 1 && hasStartAppKey) {
      return ParsedDeepLink(
        DeepLinkType.miniApp,
        botUsername,
        botUsername: botUsername,
        startParam: startApp.isNotEmpty ? startApp : null,
        startChatParam: start.isNotEmpty ? start : null,
      );
    }
    if (cleanSegments.length == 1 && query.containsKey('start')) {
      return ParsedDeepLink(
        DeepLinkType.handle,
        botUsername,
        botUsername: botUsername,
        startChatParam: start.isNotEmpty ? start : null,
      );
    }
    return null;
  }

  static ParsedDeepLink? _extractFromSegments(
    List<String> segments,
    Map<String, String> query,
  ) {
    final cleanSegments = segments
        .map((s) => Uri.decodeComponent(s).trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (cleanSegments.isEmpty) return null;

    final firstRaw = cleanSegments.first;
    final first = firstRaw.toLowerCase();

    // Public handle: /@<username>, /@<username>/<msgId>, /@<bot>[/<app>]?start|startapp
    if (firstRaw.startsWith('@')) {
      final handle = firstRaw.substring(1).trim();
      if (handle.isEmpty || !_handleCharsRegex.hasMatch(handle)) return null;

      final hasStartAppKey = query.containsKey('startapp');
      final startApp = (query['startapp'] ?? '').trim();
      final start = (query['start'] ?? '').trim();

      if (cleanSegments.length >= 2) {
        final secondRaw = cleanSegments[1];
        final isPostNumericId = RegExp(r'^\d+$').hasMatch(secondRaw);
        if (isPostNumericId && !hasStartAppKey) {
          return ParsedDeepLink(
            DeepLinkType.handle,
            handle,
            botUsername: handle,
            messageId: secondRaw,
          );
        }
        if (secondRaw.isNotEmpty && !secondRaw.startsWith('+')) {
          return ParsedDeepLink(
            DeepLinkType.miniApp,
            '$handle/$secondRaw',
            botUsername: handle,
            appShortName: secondRaw,
            startParam: startApp.isNotEmpty ? startApp : null,
            startChatParam: start.isNotEmpty ? start : null,
          );
        }
        return null;
      }

      if (hasStartAppKey) {
        return ParsedDeepLink(
          DeepLinkType.miniApp,
          handle,
          botUsername: handle,
          startParam: startApp.isNotEmpty ? startApp : null,
          startChatParam: start.isNotEmpty ? start : null,
        );
      }

      return ParsedDeepLink(
        DeepLinkType.handle,
        handle,
        botUsername: handle,
        startChatParam: start.isNotEmpty ? start : null,
      );
    }

    // Private invite: /+<code>
    if (firstRaw.startsWith('+')) {
      final code = firstRaw.substring(1).trim();
      if (code.isNotEmpty && _inviteCodeRegex.hasMatch(code)) {
        return ParsedDeepLink(DeepLinkType.invite, code);
      }
      return null;
    }

    if ((first == 'addtheme' || first == 'theme') && cleanSegments.length >= 2) {
      final code = cleanSegments[1];
      if (code.isNotEmpty) return ParsedDeepLink(DeepLinkType.addTheme, code);
    }
    if (first == 'addstickers' && cleanSegments.length >= 2) {
      final slug = cleanSegments[1];
      if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addStickers, slug);
    }
    if (first == 'addemoji' && cleanSegments.length >= 2) {
      final slug = cleanSegments[1];
      if (slug.isNotEmpty) return ParsedDeepLink(DeepLinkType.addEmoji, slug);
    }
    if (first == 'qr-login' || first == 'qrlogin') {
      final seg = cleanSegments.length >= 2 ? cleanSegments[1] : null;
      final qr = _parseQrLink(query, fallbackSegment: seg);
      if (qr != null) return qr;
    }
    if (first == 'oauth-callback') {
      final sid = (query['session_id'] ?? '').trim();
      return ParsedDeepLink(
        DeepLinkType.oauthCallback,
        sid,
        botUsername: query['provider']?.trim(),
        startParam: query['error']?.trim(),
      );
    }
    if (first == 'invoice' || first == 'invoices') {
      final slug = cleanSegments.length >= 2
          ? cleanSegments[1]
          : (query['slug'] ?? '').trim();
      if (slug.isNotEmpty) {
        return ParsedDeepLink(
          DeepLinkType.invoice,
          slug,
          invoiceSlug: slug,
        );
      }
    }
    if (first == 'campaign' || first == 'campaigns') {
      final slug = cleanSegments.length >= 2
          ? cleanSegments[1].toLowerCase()
          : (query['slug'] ?? '').trim().toLowerCase();
      if (slug.isNotEmpty) {
        return ParsedDeepLink(DeepLinkType.campaign, slug);
      }
    }
    if (first == 'resolve') {
      final resolved = _parseResolveQuery(query);
      if (resolved != null) return resolved;
    }

    return null;
  }

  /// Optional test hook overriding [ChatService.resolveHandle] inside [_handlePublicHandle].
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String handle, {String? postId})?
      debugResolveHandleOverrideForTest;

  /// Processes an incoming deep link URI.
  Future<void> handleLink(Uri uri, {BuildContext? context}) async {
    debugPrint('DeepLink: received $uri');

    final parsed = parseUri(uri);
    if (parsed == null) {
      debugPrint('DeepLink: unsupported or non-deep-link URI: $uri');
      return;
    }

    if (parsed.type == DeepLinkType.oauthCallback) {
      _emitOAuthUri(uri);
      return;
    }

    final navCtx = _resolveContext(fallbackContext: context);
    if (navCtx == null) {
      _pendingUri = uri;
      debugPrint('DeepLink: queued pending link (no mounted context): $uri');
      return;
    }

    if (debugResolveHandleOverrideForTest == null) {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) {
        _pendingUri = uri;
        debugPrint('DeepLink: queued pending link (unauthenticated): $uri');
        return;
      }
    }

    switch (parsed.type) {
      case DeepLinkType.handle:
        await _handlePublicHandle(
          parsed.identifier,
          postId: parsed.messageId,
          startParam: parsed.startChatParam,
          fallbackContext:
              (context != null && context.mounted) ? context : null,
        );
        break;
      case DeepLinkType.invite:
        await _handleInvite(parsed.identifier);
        break;
      case DeepLinkType.addTheme:
        await _handleThemeLink(parsed.identifier);
        break;
      case DeepLinkType.addStickers:
        await _handleStickerOrEmojiPack(parsed.identifier, isEmoji: false);
        break;
      case DeepLinkType.addEmoji:
        await _handleStickerOrEmojiPack(parsed.identifier, isEmoji: true);
        break;
      case DeepLinkType.qrLogin:
        await _handleQrLogin(parsed.identifier);
        break;
      case DeepLinkType.qrGrant:
        await _handleQrGrant(parsed.identifier);
        break;
      case DeepLinkType.miniApp:
        await _handleMiniApp(parsed);
        break;
      case DeepLinkType.invoice:
        await _handleInvoice(parsed);
        break;
      case DeepLinkType.oauthCallback:
        _emitOAuthUri(uri);
        break;
      case DeepLinkType.campaign:
        final campaignCtx = _resolveContext(
          fallbackContext:
              (context != null && context.mounted) ? context : null,
        );
        if (campaignCtx != null && campaignCtx.mounted) {
          await CampaignLauncher.openBySlug(campaignCtx, parsed.identifier);
        }
        break;
    }
  }

  BuildContext? _resolveContext({BuildContext? fallbackContext}) {
    if (fallbackContext != null && fallbackContext.mounted) {
      return fallbackContext;
    }
    final overlayCtx = navigatorKey.currentState?.overlay?.context;
    if (overlayCtx != null && overlayCtx.mounted) {
      return overlayCtx;
    }
    final navCtx = navigatorKey.currentContext;
    if (navCtx != null && navCtx.mounted) {
      return navCtx;
    }
    return null;
  }

  /// Handles sticker or custom emoji pack link (`/addstickers/<slug>`, `/addemoji/<slug>`).
  Future<void> _handleStickerOrEmojiPack(
    String slug, {
    required bool isEmoji,
  }) async {
    final ctx = _resolveContext();
    if (ctx == null || !ctx.mounted) return;
    final cleanSlug = slug.trim();
    if (cleanSlug.isEmpty) return;

    final pack = await StickerService.instance.getPackBySlugOrId(cleanSlug);
    final freshCtx = _resolveContext();
    if (freshCtx == null || !freshCtx.mounted) return;
    if (pack == null) {
      GlassToastService().show(
        freshCtx,
        isEmoji ? 'Набор эмодзи не найден' : 'Набор стикеров не найден',
      );
      return;
    }
    await StickerPackDetailSheet.show(
      freshCtx,
      packIdOrSlug: pack.id,
      initialPack: pack,
    );
  }

  /// Handles Mini App deep link (`t.me/<bot>/<short_name>?startapp=...`, `tg://resolve?...`).
  Future<void> _handleMiniApp(ParsedDeepLink parsed) async {
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      debugPrint('DeepLink: no navigator context for Mini App');
      return;
    }
    final botUsername = (parsed.botUsername ?? parsed.identifier).trim();
    if (botUsername.isEmpty) return;

    await openMiniAppSheet(
      context,
      botId: botUsername,
      botUsername: botUsername,
      appShortName: parsed.appShortName,
      startParam: parsed.startParam,
      mode: 'compact',
    );
  }

  /// Handles THV invoice deep link (`theaver.app/invoice/<slug>`, `tg://invoice?slug=<slug>`).
  Future<void> _handleInvoice(ParsedDeepLink parsed) async {
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      debugPrint('DeepLink: no navigator context for invoice');
      return;
    }
    final slug = (parsed.invoiceSlug ?? parsed.identifier).trim();
    if (slug.isEmpty) return;
    await openThvInvoiceSheet(context, slugOrUrl: slug);
  }

  /// Handles theme preview deep link (`/addtheme/{code}`).
  Future<void> _handleThemeLink(String code) async {
    final context = navigatorKey.currentContext;
    if (context == null) {
      debugPrint('DeepLink: no navigator context for theme preview');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ThemePreviewScreen(themeCode: code),
      ),
    );
  }

  /// Handles public `@username` deep links (user, bot, channel, group, and `/@username/<postId>`).
  Future<void> _handlePublicHandle(
    String rawHandle, {
    String? postId,
    String? startParam,
    BuildContext? fallbackContext,
  }) async {
    final openCtx = _resolveContext(fallbackContext: fallbackContext);
    if (openCtx == null) {
      debugPrint('DeepLink: no navigator context');
      return;
    }

    final cleanHandle = rawHandle.trim().replaceFirst(RegExp(r'^@+'), '');
    if (cleanHandle.isEmpty) return;

    Map<String, dynamic> resolved;
    try {
      resolved = debugResolveHandleOverrideForTest != null
          ? await debugResolveHandleOverrideForTest!(cleanHandle, postId: postId)
          : await ChatService.resolveHandle(cleanHandle, postId: postId);
    } catch (e) {
      debugPrint('DeepLink: resolveHandle error for @$cleanHandle: $e');
      resolved = {'success': false};
    }

    final currentCtx = _resolveContext(
      fallbackContext:
          (fallbackContext != null && fallbackContext.mounted)
              ? fallbackContext
              : null,
    );
    if (currentCtx == null || !currentCtx.mounted) return;

    if (resolved['success'] != true) {
      final message = currentCtx.trOr(
        'about_link_not_ready',
        'Канал или чат @{handle} пока недоступен',
        {'handle': cleanHandle},
      );
      GlassToastService().show(currentCtx, message);
      return;
    }

    final entityType = (resolved['entity_type'] ?? '').toString().toLowerCase();
    if (entityType == 'channel' || entityType == 'group') {
      final chatId = (resolved['chat_id'] ?? '').toString();
      if (chatId.isEmpty) return;
      final chatName = (resolved['name'] ?? '@$cleanHandle').toString();
      final chatAvatar = resolved['avatar_url']?.toString();
      final postExists = resolved['post_exists'] == true;
      if (postId != null && postId.isNotEmpty && !postExists) {
        GlassToastService().show(currentCtx, 'Сообщение не найдено');
      }
      _openGroupOrChannel(
        currentCtx,
        chatId,
        entityType,
        chatName,
        avatarUrl: chatAvatar,
        initialMessageId: (postId != null && postId.isNotEmpty && postExists)
            ? postId
            : null,
      );
      return;
    }

    final resolvedUserId = (resolved['user_id'] ?? '').toString();
    if (resolvedUserId.isEmpty) return;

    final currentAccount = AccountManager().currentAccount;
    if (currentAccount != null && currentAccount.userId == resolvedUserId) {
      debugPrint('DeepLink: own profile, ignoring');
      return;
    }

    final resolvedName = (resolved['display_name'] ?? cleanHandle).toString();
    final resolvedAvatar = resolved['avatar_url']?.toString();
    var existingChatId = resolved['existing_private_chat_id']?.toString();

    if (startParam != null && startParam.isNotEmpty) {
      String? targetChatId = existingChatId;
      if (targetChatId == null || targetChatId.isEmpty) {
        final createRes = await ChatService.createChat(
          chatType: 'private',
          participantIds: [resolvedUserId],
        );
        if (createRes['success'] == true) {
          final created = createRes['chat'];
          if (created is Chat) {
            targetChatId = created.id;
          } else {
            targetChatId = createRes['chat_id']?.toString();
          }
        }
      }
      if (targetChatId != null && targetChatId.isNotEmpty) {
        await ChatService.sendMessage(
          chatId: targetChatId,
          content: '/start $startParam',
        );
        final ctxAfter = _resolveContext(
          fallbackContext:
              (fallbackContext != null && fallbackContext.mounted)
                  ? fallbackContext
                  : null,
        );
        if (ctxAfter != null && ctxAfter.mounted) {
          _navigateToPrivateChat(
            ctxAfter,
            targetChatId,
            otherUserId: resolvedUserId,
            otherUserName: resolvedName,
            otherUserAvatar: resolvedAvatar,
          );
        }
        return;
      }
    }

    if (!currentCtx.mounted) return;

    if (existingChatId != null && existingChatId.isNotEmpty) {
      _navigateToPrivateChat(
        currentCtx,
        existingChatId,
        otherUserId: resolvedUserId,
        otherUserName: resolvedName,
        otherUserAvatar: resolvedAvatar,
      );
      return;
    }

    await _showUserProfilePopup(
      currentCtx,
      resolvedUserId,
      preloadedDisplayName: resolvedName,
      preloadedUsername: (resolved['username'] ?? cleanHandle).toString(),
      preloadedAvatarUrl: resolvedAvatar,
    );
  }

  /// Handles private invite deep links (`/+<code>` for group, channel, or community).
  Future<void> _handleInvite(String inviteCode) async {
    final context = _resolveContext();
    if (context == null) {
      debugPrint('DeepLink: no navigator context');
      return;
    }
    final cleanCode = inviteCode.trim().replaceFirst(RegExp(r'^\++'), '');
    if (cleanCode.isEmpty) return;

    final previewRes = await ChatService.checkInviteLink(cleanCode);
    if (!context.mounted) return;

    if (previewRes['success'] != true) {
      GlassToastService().show(
        context,
        previewRes['message']?.toString() ?? 'Ссылка-приглашение недействительна',
      );
      return;
    }

    final l10n = context.l10n;
    final preview = previewRes['chat'] is Map
        ? Map<String, dynamic>.from(previewRes['chat'] as Map)
        : previewRes;

    final entityType =
        (previewRes['entity_type'] ?? preview['chat_type'] ?? 'group')
            .toString()
            .toLowerCase();
    final chatName = preview['name']?.toString() ??
        (entityType == 'community'
            ? 'Сообщество по приглашению'
            : 'Чат по приглашению');
    final chatDesc = preview['description']?.toString() ?? '';
    final chatType = preview['chat_type']?.toString() ?? entityType;
    final memberCount = preview['member_count'] ?? preview['participants_count'];
    final alreadyMember =
        previewRes['already_member'] == true || preview['already_member'] == true;
    final isBanned =
        previewRes['is_banned'] == true || preview['is_banned'] == true;
    final requiresApproval = previewRes['requires_approval'] == true ||
        preview['requires_approval'] == true;
    final pendingApproval = previewRes['pending_approval'] == true;
    final previewChatId =
        preview['id']?.toString() ?? preview['chat_id']?.toString() ?? '';
    final communityId = previewRes['community_id']?.toString() ??
        preview['community_id']?.toString() ??
        '';

    if (alreadyMember) {
      if (entityType == 'community' && communityId.isNotEmpty) {
        final comm = await CommunityService.getCommunity(communityId);
        if (!context.mounted) return;
        if (comm != null) {
          _openCommunity(context, comm);
          return;
        }
      }
      if (!context.mounted) return;
      if (previewChatId.isNotEmpty) {
        _openGroupOrChannel(context, previewChatId, chatType, chatName);
        return;
      }
    }

    if (!context.mounted) return;

    if (isBanned) {
      GlassToastService().show(context, 'Вы заблокированы в этом чате');
      return;
    }

    if (pendingApproval) {
      GlassToastService().show(context, 'Заявка на вступление уже отправлена');
      return;
    }

    final subtitle = memberCount != null
        ? (entityType == 'community'
            ? 'Сообщество • $memberCount участников'
            : chatType == 'channel'
                ? 'Канал • $memberCount подписчиков'
                : 'Группа • $memberCount участников')
        : null;

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(chatName),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (chatDesc.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(chatDesc),
              )
            else
              Text(
                requiresApproval
                    ? 'Для вступления потребуется одобрение администратора.'
                    : l10n.translate('invite_join_prompt'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.translate('profile_cancel')),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              final joinRes = await ChatService.joinByInviteLink(cleanCode);
              if (!context.mounted) return;
              if (joinRes['success'] == true) {
                if (joinRes['pending_approval'] == true) {
                  GlassToastService()
                      .show(context, 'Заявка на вступление отправлена');
                  return;
                }
                if ((joinRes['entity_type'] ?? '').toString() == 'community' &&
                    joinRes['community'] is Map) {
                  final comm = Community.fromJson(
                    Map<String, dynamic>.from(joinRes['community'] as Map),
                  ).copyWith(isMember: true);
                  CommunityService.cacheCommunity(comm);
                  _openCommunity(context, comm);
                  return;
                }
                final joinedChat = joinRes['chat'];
                final joinedId = joinedChat is Chat
                    ? joinedChat.id
                    : (joinedChat is Map
                        ? (joinedChat['id']?.toString() ?? previewChatId)
                        : (joinRes['chat_id']?.toString() ?? previewChatId));
                final joinedType = joinedChat is Chat
                    ? joinedChat.chatType
                    : (joinedChat is Map
                        ? (joinedChat['chat_type']?.toString() ?? chatType)
                        : chatType);
                final joinedName = joinedChat is Chat
                    ? joinedChat.name
                    : (joinedChat is Map
                        ? (joinedChat['name']?.toString() ?? chatName)
                        : chatName);
                if (joinedId.isNotEmpty) {
                  _openGroupOrChannel(
                    context,
                    joinedId,
                    joinedType,
                    joinedName,
                  );
                }
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      joinRes['message']?.toString() ??
                          'Не удалось присоединиться по ссылке',
                    ),
                  ),
                );
              }
            },
            child: Text(requiresApproval ? 'Подать заявку' : l10n.translate('join')),
          ),
        ],
      ),
    );
  }

  void _openCommunity(BuildContext context, Community community) {
    if (TilingLayoutController.instance.isWorkspaceMounted) {
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: 'community_${community.id}',
        chatType: 'community',
        chatName: community.name,
        avatarUrl: community.avatarUrl,
        otherUserId: community.id,
      );
      return;
    }
    Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => CommunityScreen(community: community),
      ),
    );
  }

  void _openGroupOrChannel(
    BuildContext context,
    String chatId,
    String chatType,
    String chatName, {
    String? avatarUrl,
    String? initialMessageId,
  }) {
    if (TilingLayoutController.instance.isWorkspaceMounted) {
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: chatId,
        chatType: chatType,
        chatName: chatName,
        avatarUrl: avatarUrl,
        initialMessageId: initialMessageId,
      );
      return;
    }
    if (chatType == 'channel') {
      Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => ChannelScreen(
            channelId: chatId,
            channelName: chatName,
            channelAvatar: avatarUrl,
            highlightMessageId: initialMessageId,
          ),
        ),
      );
    } else {
      Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => GroupChatScreen(
            chatId: chatId,
            groupName: chatName,
            groupAvatar: avatarUrl,
            initialMessageId: initialMessageId,
          ),
        ),
      );
    }
  }

  /// Navigates to existing private chat.
  void _navigateToPrivateChat(
    BuildContext context,
    String chatId, {
    String? otherUserId,
    String? otherUserName,
    String? otherUserAvatar,
  }) {
    if (TilingLayoutController.instance.isWorkspaceMounted) {
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: chatId,
        chatType: 'private',
        chatName: otherUserName ?? '',
        avatarUrl: otherUserAvatar,
        otherUserId: otherUserId,
      );
      return;
    }
    Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => PrivateChatScreen(
          chatId: chatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
          otherUserAvatar: otherUserAvatar,
        ),
      ),
    );
  }

  /// Shows user profile popup dialog.
  Future<void> _showUserProfilePopup(
    BuildContext context,
    String userId, {
    String? preloadedDisplayName,
    String? preloadedUsername,
    String? preloadedAvatarUrl,
  }) async {
    final l10n = context.l10n;

    String displayName = (preloadedDisplayName ?? '').trim().isNotEmpty
        ? preloadedDisplayName!.trim()
        : userId;
    String username = (preloadedUsername ?? '').trim();
    String? avatarUrl = preloadedAvatarUrl;

    if (username.isEmpty) {
      try {
        final result = await AuthService.getUserProfile(userId);
        if (result['success'] == true && result['user'] != null) {
          final user = result['user'] as Map<String, dynamic>;
          displayName = user['display_name']?.toString() ?? displayName;
          username = user['username']?.toString() ?? '';
          avatarUrl = user['avatar_url']?.toString() ?? avatarUrl;
        }
      } catch (e) {
        debugPrint('DeepLink: error loading user profile: $e');
      }
    }

    if (!context.mounted) return;

    UserProfilePopup.show(
      context,
      userId: userId,
      displayName: displayName,
      username: username.isNotEmpty ? username : userId,
      avatarUrl: avatarUrl,
      startChatLabel: l10n.translate('profile_start_chat_with')
          .replaceAll('{name}', displayName),
      closeLabel: l10n.translate('profile_cancel'),
      onStartChat: () async {
        final result = await ChatService.createChat(
          chatType: 'private',
          participantIds: [userId],
        );

        if (result['success'] == true && context.mounted) {
          Navigator.of(context).pop();
          final chat = result['chat'];
          if (chat != null) {
            _navigateToPrivateChat(context, chat.id);
          }
        } else if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.translate('profile_chat_create_error')
                  .replaceAll('{error}', result['message'] ?? '')),
            ),
          );
        }
      },
    );
  }

  /// Confirms a pending QR login request scanned by an already authenticated device.
  Future<void> _handleQrLogin(String token) async {
    final context = navigatorKey.currentContext;
    if (context == null) return;
    final authToken = await AuthService.getToken();
    if (!context.mounted) return;
    final l10n = context.l10n;
    if (authToken == null || authToken.isEmpty) {
      GlassToastService().showError(
        context,
        l10n.trOr(
          'qr_error_login_required',
          'Войдите в аккаунт на этом устройстве, чтобы подтвердить вход по QR-коду.',
        ),
      );
      return;
    }

    await confirmQrLoginWithPreview(
      context,
      rawInput: 'theaver://qr-login?token=${Uri.encodeQueryComponent(token)}',
      showToastOnResult: true,
    );
  }

  /// Claims a QR grant generated on an authenticated device (`mode=grant`).
  Future<void> _handleQrGrant(String token) async {
    final context = navigatorKey.currentContext;
    if (context == null) return;
    final l10n = context.l10n;

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.trOr('qr_grant_dialog_title', 'Вход на этом устройстве'),
      message: l10n.trOr(
        'qr_grant_dialog_body',
        'Войти в аккаунт Theaver на этом устройстве по QR-коду?',
      ),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('confirm'),
          result: true,
          isPrimary: true,
        ),
      ],
    );
    if (confirmed != true || !context.mounted) return;

    var res = await AuthService.claimQrGrantSession(token: token);
    if (!context.mounted) return;

    while (res['requires_2fa'] == true) {
      final hint = res['password_hint']?.toString();
      final pwd = await _promptTwoFactorSheet(context, passwordHint: hint);
      if (!context.mounted || pwd == null || pwd.isEmpty) return;
      res = await AuthService.claimQrGrantSession(
        token: token,
        twoFactorPassword: pwd,
      );
      if (!context.mounted) return;
      if (res['success'] == true && res['auth_token'] != null) break;
      if (res['error'] == 'invalid_2fa_password') {
        GlassToastService().showError(
          context,
          formatQrAuthError(context, res, isClaimFlow: true),
        );
        continue;
      }
      break;
    }

    if (res['success'] == true && res['auth_token'] != null) {
      final authToken = res['auth_token'].toString();
      final userId = res['user_id']?.toString() ?? '';
      final userMap = res['user'] is Map
          ? Map<String, dynamic>.from(res['user'] as Map)
          : null;
      await AuthService.completeExternalLoginSession(
        authToken: authToken,
        userId: userId,
        user: userMap,
        context: context,
      );
      await SettingsService().reloadForUser(userId);
      await NetworkUsageService.instance.reloadForUser(userId);
      if (context.mounted) {
        try {
          context.read<StorageSettingsProvider>().clearForAccountSwitch();
        } catch (_) {}
      }
      if (context.mounted) {
        try {
          await context.read<PrivacySettingsProvider>().reloadForUser();
        } catch (_) {}
      }
      if (context.mounted) {
        try {
          await context.read<NotificationSettingsProvider>().reloadForUser();
        } catch (_) {}
      }
      await WebSocketService().updateUserId(userId);
      TilingLayoutController.instance.closeAllChats();
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        SwipeBackPageRoute(builder: (_) => const TilingWorkspaceScaffold()),
        (route) => false,
      );
      return;
    }

    GlassToastService().showError(
      context,
      formatQrAuthError(context, res, isClaimFlow: true),
    );
  }

  Future<String?> _promptTwoFactorSheet(
    BuildContext context, {
    String? passwordHint,
  }) async {
    final l10n = context.l10n;
    final ctrl = TextEditingController();
    final result = await showTheavModalSheet<String>(
      context: context,
      useRootNavigator: true,
      title: l10n.translate('security_2fa'),
      showCloseButton: true,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (sheetCtx) {
        final palette = sheetCtx.theav;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (passwordHint != null && passwordHint.trim().isNotEmpty) ...[
              Text(
                '${l10n.trOr('two_factor_hint_label', 'Подсказка')}: ${passwordHint.trim()}',
                style: TextStyle(color: palette.subtext, fontSize: 13),
              ),
              const SizedBox(height: 10),
            ],
            TheavInsetGroup(
              margin: EdgeInsets.zero,
              children: [
                TheavInlineTextField(
                  controller: ctrl,
                  autofocus: true,
                  obscureText: true,
                  label: l10n.translate('email_2fa_password_label'),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) =>
                      Navigator.of(sheetCtx).pop(ctrl.text.trim()),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TheavSpringButton(
              variant: TheavSpringButtonVariant.primary,
              label: l10n.translate('confirm'),
              onPressed: () => Navigator.of(sheetCtx).pop(ctrl.text.trim()),
            ),
          ],
        );
      },
    );
    ctrl.dispose();
    return result;
  }
}
