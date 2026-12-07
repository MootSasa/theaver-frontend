import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/community_models.dart';
import '../models/profile_customization.dart';
import 'auth_service.dart';
import 'chat_instant_cache.dart';
import 'chat_service.dart';
import 'community_service.dart';
import 'contacts_service.dart';
import 'database/app_database.dart';
import 'notification_service.dart';
import 'peer_customization_cache.dart';
import 'presence_store.dart';
import 'profile_instant_cache.dart';
import 'sync_service.dart';
import 'unread_count_provider.dart';
import 'websocket_service.dart';

/// Subscription handle for a specific chat.
class ChatSubscription {
  final String chatId;
  final void Function(WebSocketEvent event)? onNewMessage;
  final void Function(WebSocketEvent event)? onNewAlbum;
  final void Function(WebSocketEvent event)? onMessageEdited;
  final void Function(WebSocketEvent event)? onMessageDeleted;
  final void Function(WebSocketEvent event)? onReactionUpdated;
  final void Function(WebSocketEvent event)? onMessageRead;
  final void Function(WebSocketEvent event)? onMessageListened;
  final void Function(WebSocketEvent event)? onTyping;
  final void Function(WebSocketEvent event)? onEmojiInteraction;
  final void Function(WebSocketEvent event)? onUserStatus;
  final void Function(WebSocketEvent event)? onUserAvatarUpdated;
  final void Function(WebSocketEvent event)? onUserAppearanceUpdated;
  final void Function(WebSocketEvent event)? onUnreadCountUpdated;
  final void Function(WebSocketEvent event)? onMessagePinned;
  final void Function(WebSocketEvent event)? onMessageUnpinned;
  final void Function(WebSocketEvent event)? onCallbackQueryAnswer;
  final void Function(WebSocketEvent event)? onMessageViewsUpdated;
  final void Function(WebSocketEvent event)? onPostCommentsUpdated;
  final void Function(WebSocketEvent event)? onChatSettingsUpdated;
  final void Function(WebSocketEvent event)? onMemberUpdated;
  final void Function(WebSocketEvent event)? onChatDeleted;
  final void Function(WebSocketEvent event)? onChatHistoryCleared;
  final void Function(WebSocketEvent event)? onScheduledMessagesUpdated;
  final void Function(WebSocketEvent event)? onJoinRequestsUpdated;
  final void Function(WebSocketEvent event)? onMessageBurned;
  final void Function(WebSocketEvent event)? onChatAutoDeleteUpdated;
  final void Function(WebSocketEvent event)? onChatAppearanceUpdated;
  final void Function(WebSocketEvent event)? onScreenshotTaken;
  final void Function(WebSocketEvent event)? onForumTopicUpdated;
  final void Function(WebSocketEvent event)? onUnreadBadgesUpdated;
  final VoidCallback? onReconnect;

  ChatSubscription({
    required this.chatId,
    this.onNewMessage,
    this.onNewAlbum,
    this.onMessageEdited,
    this.onMessageDeleted,
    this.onReactionUpdated,
    this.onMessageRead,
    this.onMessageListened,
    this.onTyping,
    this.onEmojiInteraction,
    this.onUserStatus,
    this.onUserAvatarUpdated,
    this.onUserAppearanceUpdated,
    this.onUnreadCountUpdated,
    this.onMessagePinned,
    this.onMessageUnpinned,
    this.onCallbackQueryAnswer,
    this.onMessageViewsUpdated,
    this.onPostCommentsUpdated,
    this.onChatSettingsUpdated,
    this.onMemberUpdated,
    this.onChatDeleted,
    this.onChatHistoryCleared,
    this.onScheduledMessagesUpdated,
    this.onJoinRequestsUpdated,
    this.onMessageBurned,
    this.onChatAutoDeleteUpdated,
    this.onChatAppearanceUpdated,
    this.onScreenshotTaken,
    this.onForumTopicUpdated,
    this.onUnreadBadgesUpdated,
    this.onReconnect,
  });

  /// Cancels this subscription.
  void cancel() {
    ChatRealtimeManager().unbindChat(this);
  }
}

/// Central manager for WebSocket real-time chat events and local Drift synchronization.
class ChatRealtimeManager {
  static final ChatRealtimeManager _instance = ChatRealtimeManager._internal();
  factory ChatRealtimeManager() => _instance;
  ChatRealtimeManager._internal();

  final _uuid = const Uuid();
  StreamSubscription<WebSocketEvent>? _wsSubscription;
  final Map<String, Set<ChatSubscription>> _subscriptions = {};

  bool _isInitialized = false;

  /// Initializes the real-time manager and begins listening to WebSocket events.
  void init() {
    if (_isInitialized) return;
    _isInitialized = true;
    _wsSubscription =
        WebSocketService().eventStream.listen(_handleWebSocketEvent);
  }

  /// Disposes active subscriptions and cleans up.
  void dispose() {
    _wsSubscription?.cancel();
    _wsSubscription = null;
    _subscriptions.clear();
    _isInitialized = false;
  }

  /// Binds a screen/listener to a specific chat and returns a cancelable subscription.
  ChatSubscription bindChat({
    required String chatId,
    void Function(WebSocketEvent event)? onNewMessage,
    void Function(WebSocketEvent event)? onNewAlbum,
    void Function(WebSocketEvent event)? onMessageEdited,
    void Function(WebSocketEvent event)? onMessageDeleted,
    void Function(WebSocketEvent event)? onReactionUpdated,
    void Function(WebSocketEvent event)? onMessageRead,
    void Function(WebSocketEvent event)? onMessageListened,
    void Function(WebSocketEvent event)? onTyping,
    void Function(WebSocketEvent event)? onEmojiInteraction,
    void Function(WebSocketEvent event)? onUserStatus,
    void Function(WebSocketEvent event)? onUserAvatarUpdated,
    void Function(WebSocketEvent event)? onUserAppearanceUpdated,
    void Function(WebSocketEvent event)? onUnreadCountUpdated,
    void Function(WebSocketEvent event)? onMessagePinned,
    void Function(WebSocketEvent event)? onMessageUnpinned,
    void Function(WebSocketEvent event)? onCallbackQueryAnswer,
    void Function(WebSocketEvent event)? onMessageViewsUpdated,
    void Function(WebSocketEvent event)? onPostCommentsUpdated,
    void Function(WebSocketEvent event)? onChatSettingsUpdated,
    void Function(WebSocketEvent event)? onMemberUpdated,
    void Function(WebSocketEvent event)? onChatDeleted,
    void Function(WebSocketEvent event)? onChatHistoryCleared,
    void Function(WebSocketEvent event)? onScheduledMessagesUpdated,
    void Function(WebSocketEvent event)? onJoinRequestsUpdated,
    void Function(WebSocketEvent event)? onMessageBurned,
    void Function(WebSocketEvent event)? onChatAutoDeleteUpdated,
    void Function(WebSocketEvent event)? onChatAppearanceUpdated,
    void Function(WebSocketEvent event)? onScreenshotTaken,
    void Function(WebSocketEvent event)? onForumTopicUpdated,
    void Function(WebSocketEvent event)? onUnreadBadgesUpdated,
    VoidCallback? onReconnect,
  }) {
    if (!_isInitialized) {
      init();
    }

    final sub = ChatSubscription(
      chatId: chatId,
      onNewMessage: onNewMessage,
      onNewAlbum: onNewAlbum,
      onMessageEdited: onMessageEdited,
      onMessageDeleted: onMessageDeleted,
      onReactionUpdated: onReactionUpdated,
      onMessageRead: onMessageRead,
      onMessageListened: onMessageListened,
      onTyping: onTyping,
      onEmojiInteraction: onEmojiInteraction,
      onUserStatus: onUserStatus,
      onUserAvatarUpdated: onUserAvatarUpdated,
      onUserAppearanceUpdated: onUserAppearanceUpdated,
      onUnreadCountUpdated: onUnreadCountUpdated,
      onMessagePinned: onMessagePinned,
      onMessageUnpinned: onMessageUnpinned,
      onCallbackQueryAnswer: onCallbackQueryAnswer,
      onMessageViewsUpdated: onMessageViewsUpdated,
      onPostCommentsUpdated: onPostCommentsUpdated,
      onChatSettingsUpdated: onChatSettingsUpdated,
      onMemberUpdated: onMemberUpdated,
      onChatDeleted: onChatDeleted,
      onChatHistoryCleared: onChatHistoryCleared,
      onScheduledMessagesUpdated: onScheduledMessagesUpdated,
      onJoinRequestsUpdated: onJoinRequestsUpdated,
      onMessageBurned: onMessageBurned,
      onChatAutoDeleteUpdated: onChatAutoDeleteUpdated,
      onChatAppearanceUpdated: onChatAppearanceUpdated,
      onScreenshotTaken: onScreenshotTaken,
      onForumTopicUpdated: onForumTopicUpdated,
      onUnreadBadgesUpdated: onUnreadBadgesUpdated,
      onReconnect: onReconnect,
    );

    _subscriptions.putIfAbsent(chatId, () => <ChatSubscription>{}).add(sub);
    return sub;
  }

  /// Unbinds a specific subscription.
  void unbindChat(ChatSubscription subscription) {
    final subs = _subscriptions[subscription.chatId];
    if (subs != null) {
      subs.remove(subscription);
      if (subs.isEmpty) {
        _subscriptions.remove(subscription.chatId);
      }
    }
  }

  /// Internal handler for incoming WebSocket events.
  Future<void> _handleWebSocketEvent(WebSocketEvent event) async {
    switch (event.type) {
      case WebSocketEventType.connected:
        _handleConnected();
        break;

      case WebSocketEventType.newMessage:
        await _handleNewMessage(event);
        break;

      case WebSocketEventType.newAlbum:
        await _handleNewAlbum(event);
        break;

      case WebSocketEventType.messageEdited:
        await _handleMessageEdited(event);
        break;

      case WebSocketEventType.messageDeleted:
        await _handleMessageDeleted(event);
        break;

      case WebSocketEventType.messageReactionUpdated:
        await _handleReactionUpdated(event);
        break;

      case WebSocketEventType.messageRead:
        final readChatId = event.data['chat_id']?.toString();
        final readerId = event.data['reader_id']?.toString();
        final readAt = event.data['read_at']?.toString();
        final rawOutboxHwm =
            event.data['up_to_message_id'] ??
            event.data['last_read_outbox_message_id'] ??
            event.data['max_id'];
        final outboxHwm = rawOutboxHwm is num
            ? rawOutboxHwm.toInt()
            : int.tryParse(rawOutboxHwm?.toString() ?? '');
        final rawTopicId = event.data['topic_id'];
        final topicId = rawTopicId is num
            ? rawTopicId.toInt()
            : int.tryParse(rawTopicId?.toString() ?? '');
        final rawThreadRoot = event.data['thread_root_message_id'];
        final threadRootId = rawThreadRoot is num
            ? rawThreadRoot.toInt()
            : int.tryParse(rawThreadRoot?.toString() ?? '');
        final myUserId = WebSocketService().currentUserId;
        if (readChatId != null &&
            myUserId != null &&
            readerId != myUserId) {
          try {
            if (outboxHwm != null && outboxHwm > 0) {
              await AppDatabase().markOutboxMessagesReadUpTo(
                readChatId,
                myUserId,
                outboxHwm,
                readAt: readAt,
                topicId: topicId,
                threadRootMessageId: threadRootId,
              );
            } else {
              await AppDatabase().markMessagesAsRead(
                readChatId,
                myUserId,
                readAt: readAt,
                topicId: topicId,
                threadRootMessageId: threadRootId,
              );
            }
          } catch (_) {}
        }
        _dispatchForChat(readChatId, (s) => s.onMessageRead?.call(event));
        break;

      case WebSocketEventType.messageListened:
        final listenedChatId = event.data['chat_id']?.toString();
        final listenedMsgId = event.data['message_id']?.toString();
        final listenedReadAt = event.data['read_at']?.toString();
        final listenedAt = event.data['listened_at']?.toString();
        if (listenedMsgId != null) {
          try {
            await AppDatabase().updateMessageReadAndListened(
              listenedMsgId,
              readAt: listenedReadAt,
              listenedAt: listenedAt,
            );
          } catch (_) {}
        }
        _dispatchForChat(
            listenedChatId, (s) => s.onMessageListened?.call(event));
        break;

      case WebSocketEventType.typing:
        _dispatchForChat(event.data['chat_id']?.toString(),
            (s) => s.onTyping?.call(event));
        break;

      case WebSocketEventType.emojiInteraction:
        if (event.data['action']?.toString() == '__webrtc_call__') {
          break;
        }
        _dispatchForChat(event.data['chat_id']?.toString(),
            (s) => s.onEmojiInteraction?.call(event));
        break;

      case WebSocketEventType.unreadCountUpdated:
        final unreadChatId = event.data['chat_id']?.toString();
        final rawUnread = event.data['unread_count'];
        final unreadCount = rawUnread is num
            ? rawUnread.toInt()
            : (int.tryParse(rawUnread?.toString() ?? '') ?? 0);
        final rawInboxHwm = event.data['last_read_inbox_message_id'];
        final inboxHwm = rawInboxHwm is num
            ? rawInboxHwm.toInt()
            : int.tryParse(rawInboxHwm?.toString() ?? '');
        if (unreadChatId != null) {
          if (CommunityService.isCommunityChannelId(unreadChatId)) {
            CommunityService.incrementChannelUnread(
              unreadChatId,
              absoluteUnread: unreadCount,
            );
          } else {
            try {
              if (inboxHwm != null && inboxHwm > 0) {
                final myUid = await AuthService.getUserId();
                await AppDatabase().updateChatReadHwm(
                  unreadChatId,
                  lastReadInboxMessageId: inboxHwm,
                  unreadCount: unreadCount,
                );
                await AppDatabase().markIncomingMessagesReadUpTo(
                  unreadChatId,
                  myUid,
                  inboxHwm,
                );
              } else {
                await AppDatabase()
                    .updateUnreadCount(unreadChatId, unreadCount);
              }
            } catch (_) {}
          }
        }
        _dispatchForChat(unreadChatId,
            (s) => s.onUnreadCountUpdated?.call(event));
        break;

      case WebSocketEventType.messagePinned:
        final pinChatId = event.data['chat_id']?.toString();
        final rawPinId =
            event.data['pinned_message_id'] ?? event.data['message_id'];
        final pinId = rawPinId is num
            ? rawPinId.toInt()
            : int.tryParse(rawPinId?.toString() ?? '');
        final hasPinIds = event.data.containsKey('pinned_message_ids');
        final pinIds = _extractPinnedIds(event.data['pinned_message_ids']);
        if (pinChatId != null) {
          try {
            await AppDatabase().updateChatPinnedMessageId(
              pinChatId,
              pinId,
              pinnedMessageIds: pinIds,
              updatePinnedMessageIds: hasPinIds,
            );
          } catch (_) {}
        }
        _dispatchForChat(pinChatId, (s) => s.onMessagePinned?.call(event));
        break;

      case WebSocketEventType.messageUnpinned:
        final unpinChatId = event.data['chat_id']?.toString();
        final rawNextPinId = event.data['pinned_message_id'];
        final nextPinId = rawNextPinId is num
            ? rawNextPinId.toInt()
            : int.tryParse(rawNextPinId?.toString() ?? '');
        final hasUnpinIds = event.data.containsKey('pinned_message_ids');
        final unpinIds = _extractPinnedIds(event.data['pinned_message_ids']);
        if (unpinChatId != null) {
          try {
            await AppDatabase().updateChatPinnedMessageId(
              unpinChatId,
              nextPinId,
              pinnedMessageIds: unpinIds,
              updatePinnedMessageIds: hasUnpinIds,
            );
          } catch (_) {}
        }
        _dispatchForChat(
            unpinChatId, (s) => s.onMessageUnpinned?.call(event));
        break;

      case WebSocketEventType.callbackQueryAnswer:
        final cbChatId = event.data['chat_id']?.toString();
        if (cbChatId != null) {
          _dispatchForChat(
              cbChatId, (s) => s.onCallbackQueryAnswer?.call(event));
        } else {
          _dispatchGlobal((s) => s.onCallbackQueryAnswer?.call(event));
        }
        break;

      case WebSocketEventType.newChat:
        await _handleNewChat(event);
        break;

      case WebSocketEventType.chatUpdate:
        await _handleChatUpdate(event);
        break;

      case WebSocketEventType.chatArchiveUpdated:
        final archiveChatId =
            event.data['chat_id']?.toString() ?? event.data['id']?.toString();
        final isArchived =
            event.data['is_archived'] == true || event.data['is_archived'] == 1;
        if (archiveChatId != null && archiveChatId.isNotEmpty) {
          try {
            await AppDatabase().setChatArchived(archiveChatId, isArchived);
          } catch (_) {}
        }
        break;

      case WebSocketEventType.userStatus:
        final updated = PresenceStore.instance.applyWebSocketStatus(event.data);
        if (updated != null) {
          ProfileInstantCache.instance.updateUserPresence(
            updated.userId,
            isOnline: updated.isOnline,
            lastSeenUtc: updated.lastSeenUtc,
            lastSeenStatus: updated.lastSeenStatus,
          );
          try {
            await AppDatabase().updateUserStatus(
              updated.userId,
              isOnline: updated.isOnline,
              lastSeen: updated.lastSeenIsoUtc,
              clearLastSeen: updated.lastSeenUtc == null,
              lastSeenStatus: updated.lastSeenStatus,
            );
          } catch (_) {}
        }
        _dispatchGlobal((s) => s.onUserStatus?.call(event));
        break;

      case WebSocketEventType.userAvatarUpdated:
        final resolvedAvatarEvent = await _handleUserAvatarUpdated(event);
        _dispatchGlobal(
          (s) => s.onUserAvatarUpdated?.call(resolvedAvatarEvent),
        );
        break;

      case WebSocketEventType.userAppearanceUpdated:
        final appUserId = event.data['user_id']?.toString();
        if (appUserId != null && appUserId.isNotEmpty) {
          PeerCustomizationCache.instance.mergeFromJson(appUserId, event.data);
          final cachedJson =
              PeerCustomizationCache.instance.getSync(appUserId)?.toJsonString();
          try {
            await AppDatabase().updateUserCustomizationJson(appUserId, cachedJson);
          } catch (_) {}
        }
        _dispatchGlobal((s) => s.onUserAppearanceUpdated?.call(event));
        break;

      case WebSocketEventType.messageViewsUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          event.data['chat_id']?.toString(),
          (s) => s.onMessageViewsUpdated?.call(event),
        );
        break;

      case WebSocketEventType.postCommentsUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          event.data['chat_id']?.toString(),
          (s) => s.onPostCommentsUpdated?.call(event),
        );
        break;

      case WebSocketEventType.chatSettingsUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          (event.data['chat_id'] ?? event.data['id'])?.toString(),
          (s) => s.onChatSettingsUpdated?.call(event),
        );
        break;

      case WebSocketEventType.memberUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          event.data['chat_id']?.toString(),
          (s) => s.onMemberUpdated?.call(event),
        );
        break;

      case WebSocketEventType.chatDeleted:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          (event.data['chat_id'] ?? event.data['id'])?.toString(),
          (s) => s.onChatDeleted?.call(event),
        );
        break;

      case WebSocketEventType.chatHistoryCleared:
        final clearedChatId =
            (event.data['chat_id'] ?? event.data['id'])?.toString();
        if (clearedChatId != null && clearedChatId.isNotEmpty) {
          try {
            await AppDatabase().deleteMessagesForChat(clearedChatId);
            await AppDatabase().updateChatPinnedMessageId(
              clearedChatId,
              null,
              pinnedMessageIds: const [],
              updatePinnedMessageIds: true,
            );
            await AppDatabase().updateUnreadCount(clearedChatId, 0);
            await AppDatabase().updateChatUnreadBadges(
              clearedChatId,
              unreadMentionsCount: 0,
              unreadReactionsCount: 0,
            );
            await AppDatabase().refreshChatLastMessageFromDb(
              clearedChatId,
              allowClear: true,
            );
          } catch (_) {}
          if (CommunityService.isCommunityChannelId(clearedChatId)) {
            CommunityService.clearChannelAllUnread(clearedChatId);
          } else {
            UnreadCountProvider.activeInstance?.setCount(clearedChatId, 0);
          }
          ChatInstantCache.instance.clearChat(clearedChatId);
          unawaited(NotificationService().cancelChatNotifications(clearedChatId));
        }
        _dispatchForChat(
          clearedChatId,
          (s) => s.onChatHistoryCleared?.call(event),
        );
        break;

      case WebSocketEventType.scheduledMessagesUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          (event.data['chat_id'] ?? event.data['id'])?.toString(),
          (s) => s.onScheduledMessagesUpdated?.call(event),
        );
        break;

      case WebSocketEventType.joinRequestsUpdated:
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          (event.data['chat_id'] ?? event.data['id'])?.toString(),
          (s) => s.onJoinRequestsUpdated?.call(event),
        );
        break;

      case WebSocketEventType.chatUnreadMarked:
        final rawTopicId = event.data['topic_id']?.toString().trim() ?? '';
        if (rawTopicId.isNotEmpty && rawTopicId != '0') {
          break;
        }
        final markChatId = event.data['chat_id']?.toString();
        final isMarked = event.data['is_marked_unread'] == true ||
            event.data['is_marked_unread'] == 1;
        if (markChatId != null && markChatId.isNotEmpty) {
          try {
            final dbChat = await AppDatabase().getChat(markChatId);
            if (isMarked && (dbChat == null || dbChat.unreadCount == 0)) {
              await AppDatabase().updateUnreadCount(markChatId, -1);
            } else if (!isMarked && dbChat?.unreadCount == -1) {
              await AppDatabase().updateUnreadCount(markChatId, 0);
            }
          } catch (_) {}
        }
        // Do NOT forward chatUnreadMarked into onUnreadCountUpdated: this payload
        // omits `unread_count` and screens would otherwise parse `?? 0`, wiping -1 or >0!
        break;

      case WebSocketEventType.messageBurned:
        final burnChatId = event.data['chat_id']?.toString();
        final burnMsgId = event.data['message_id']?.toString();
        if (burnMsgId != null && burnMsgId.isNotEmpty) {
          try {
            await AppDatabase().markMessageBurned(
              burnMsgId,
              viewedAt: event.data['viewed_at']?.toString(),
              expiresAt: event.data['expires_at']?.toString(),
              isBurned: event.data['is_burned'] == true,
            );
          } catch (_) {}
        }
        _dispatchForChat(burnChatId, (s) => s.onMessageBurned?.call(event));
        break;

      case WebSocketEventType.chatAutoDeleteUpdated:
        final autoChatId = event.data['chat_id']?.toString();
        final rawTtl = event.data['message_auto_delete_time'] ??
            event.data['ttl_seconds'];
        final ttlSec = rawTtl is num
            ? rawTtl.toInt()
            : int.tryParse(rawTtl?.toString() ?? '') ?? 0;
        if (autoChatId != null && autoChatId.isNotEmpty) {
          try {
            await AppDatabase().updateChatAutoDeleteTime(autoChatId, ttlSec);
          } catch (_) {}
        }
        _dispatchForChat(
          autoChatId,
          (s) => s.onChatAutoDeleteUpdated?.call(event),
        );
        break;

      case WebSocketEventType.chatAppearanceUpdated:
        final appChatId = event.data['chat_id']?.toString();
        final rawApp = event.data['appearance'];
        if (appChatId != null && appChatId.isNotEmpty) {
          try {
            await AppDatabase().updateChatAppearanceJson(
              appChatId,
              rawApp is Map ? jsonEncode(rawApp) : null,
            );
          } catch (_) {}
        }
        _dispatchForChat(
          appChatId,
          (s) => s.onChatAppearanceUpdated?.call(event),
        );
        break;

      case WebSocketEventType.screenshotTaken:
        final scrChatId = event.data['chat_id']?.toString();
        _dispatchForChat(scrChatId, (s) => s.onScreenshotTaken?.call(event));
        break;

      case WebSocketEventType.forumTopicUpdated:
        final topicChatId = event.data['chat_id']?.toString();
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          topicChatId,
          (s) => s.onForumTopicUpdated?.call(event),
        );
        break;

      case WebSocketEventType.unreadBadgesUpdated:
        final badgeChatId = event.data['chat_id']?.toString();
        await ChatService.handleWebSocketEvent(event);
        _dispatchForChat(
          badgeChatId,
          (s) => s.onUnreadBadgesUpdated?.call(event),
        );
        break;

      case WebSocketEventType.contactUpdated:
      case WebSocketEventType.contactDeleted:
        await ContactsService.applyRemoteContactEvent(event.type, event.data);
        await SyncService.syncInstantCachesAfterContactEvent(
          event.type,
          event.data,
        );
        break;

      default:
        final rawNorm = (event.rawType.isNotEmpty
                ? event.rawType
                : (event.data['__raw_type'] ?? event.data['type'] ?? '')
                    .toString())
            .replaceAll('.', '_');
        final payload = event.data['payload'] is Map<String, dynamic>
            ? event.data['payload'] as Map<String, dynamic>
            : event.data;
        if (rawNorm == 'community_updated') {
          final commMap = payload['community'] is Map
              ? Map<String, dynamic>.from(payload['community'] as Map)
              : null;
          if (commMap != null) {
            CommunityService.cacheCommunity(Community.fromJson(commMap));
          }
        } else if (rawNorm == 'community_deleted') {
          final commId =
              (payload['community_id'] ?? payload['id'] ?? '').toString();
          if (commId.isNotEmpty) {
            CommunityService.removeCommunityFromCache(commId);
          }
        }
        break;
    }
  }

  void _handleConnected() {
    for (final subs in _subscriptions.values) {
      for (final s in List.of(subs)) {
        s.onReconnect?.call();
      }
    }
    try {
      SyncService().syncFromServer();
    } catch (_) {}
  }

  void _dispatchForChat(
      String? chatId, void Function(ChatSubscription) callback) {
    if (chatId == null) return;
    final subs = _subscriptions[chatId];
    if (subs != null) {
      for (final s in List.of(subs)) {
        callback(s);
      }
    }
  }

  void _dispatchGlobal(void Function(ChatSubscription) callback) {
    for (final subs in _subscriptions.values) {
      for (final s in List.of(subs)) {
        callback(s);
      }
    }
  }

  Map<String, dynamic> _resolveIncomingMessageData(Map<String, dynamic> raw) {
    final msgData = Map<String, dynamic>.from(raw);
    final senderId = msgData['sender_id']?.toString().trim() ?? '';
    final senderChatId = msgData['sender_chat_id']?.toString().trim() ?? '';
    final isAnon = msgData['is_from_anonymous_admin'] == true ||
        msgData['is_from_anonymous_admin'] == 1;
    final isMirrored =
        (msgData['channel_post_id']?.toString().trim() ?? '').isNotEmpty;
    final senderIsBot = msgData['sender_is_bot'] == true ||
        msgData['sender_is_bot'] == 1 ||
        msgData['is_bot'] == true ||
        msgData['is_bot'] == 1;
    final isHumanUser = ContactsService.shouldResolveUserIdentity(
      senderId,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: senderIsBot,
    );
    if (isHumanUser) {
      final rawName = msgData['sender_name']?.toString() ?? '';
      final resolvedName = ContactsService.resolvePeerName(
        senderId,
        rawName,
        senderChatId: senderChatId,
        isAnonymousAdmin: isAnon,
        isMirroredChannelPost: isMirrored,
        isBot: senderIsBot,
      );
      if (resolvedName.isNotEmpty || msgData.containsKey('sender_name')) {
        msgData['sender_name'] = resolvedName;
      }
      final rawAvatar = msgData['sender_avatar_url']?.toString();
      final resolvedAvatar = ContactsService.resolvePeerAvatarUrl(
        senderId,
        rawAvatar,
        senderChatId: senderChatId,
        isAnonymousAdmin: isAnon,
        isMirroredChannelPost: isMirrored,
        isBot: senderIsBot,
      );
      if (resolvedAvatar != null || msgData.containsKey('sender_avatar_url')) {
        msgData['sender_avatar_url'] = resolvedAvatar;
      }
    }

    final replySenderId = msgData['reply_to_sender_id']?.toString().trim() ?? '';
    final replySenderChatId =
        msgData['reply_to_sender_chat_id']?.toString().trim() ?? '';
    final replyIsAnon = msgData['reply_to_is_from_anonymous_admin'] == true ||
        msgData['reply_to_is_from_anonymous_admin'] == 1;
    final replyIsChannel =
        msgData['reply_to_chat_type']?.toString().trim() == 'channel';
    final replyIsBot = msgData['reply_to_sender_is_bot'] == true ||
        msgData['reply_to_sender_is_bot'] == 1;
    if (ContactsService.shouldResolveUserIdentity(
      replySenderId,
      senderChatId: replySenderChatId,
      isAnonymousAdmin: replyIsAnon,
      isMirroredChannelPost: replyIsChannel,
      isBot: replyIsBot,
    )) {
      final rawReplyName = msgData['reply_to_sender_name']?.toString() ?? '';
      final resolvedReplyName = ContactsService.resolvePeerName(
        replySenderId,
        rawReplyName,
        senderChatId: replySenderChatId,
        isAnonymousAdmin: replyIsAnon,
        isMirroredChannelPost: replyIsChannel,
        isBot: replyIsBot,
      );
      if (resolvedReplyName.isNotEmpty) {
        msgData['reply_to_sender_name'] = resolvedReplyName;
      }
    }
    if (msgData['reply_info'] is Map) {
      final replyMap = Map<String, dynamic>.from(msgData['reply_info'] as Map);
      final rSid = replyMap['sender_id']?.toString().trim() ?? '';
      final rScid =
          (replyMap['sender_chat_id'] ?? msgData['reply_to_sender_chat_id'])
              ?.toString()
              .trim();
      final rAnon = replyMap['is_from_anonymous_admin'] == true ||
          replyMap['is_from_anonymous_admin'] == 1 ||
          replyIsAnon;
      final rBot = replyMap['is_bot'] == true ||
          replyMap['is_bot'] == 1 ||
          replyIsBot;
      if (ContactsService.shouldResolveUserIdentity(
        rSid,
        senderChatId: rScid,
        isAnonymousAdmin: rAnon,
        isMirroredChannelPost: replyIsChannel,
        isBot: rBot,
      )) {
        final rName = replyMap['sender_name']?.toString() ?? '';
        replyMap['sender_name'] = ContactsService.resolvePeerName(
          rSid,
          rName,
          senderChatId: rScid,
          isAnonymousAdmin: rAnon,
          isMirroredChannelPost: replyIsChannel,
          isBot: rBot,
        );
        msgData['reply_info'] = replyMap;
      }
    }

    final rawFwdUserId =
        msgData['forwarded_from_user_id']?.toString().trim() ?? '';
    final rawFwdChatId =
        msgData['forwarded_from_chat_id']?.toString().trim() ?? '';
    final rawFwdId = msgData['forward_from_id']?.toString().trim() ?? '';
    final fwdIsBot = msgData['forwarded_from_is_bot'] == true ||
        msgData['forwarded_from_is_bot'] == 1 ||
        msgData['forward_from_is_bot'] == true ||
        msgData['forward_from_is_bot'] == 1;
    String? effectiveFwdId;
    bool isUserFwd = false;
    if (rawFwdUserId.isNotEmpty && rawFwdUserId != '0') {
      effectiveFwdId = rawFwdUserId;
      isUserFwd = true;
    } else if (rawFwdChatId.isNotEmpty && rawFwdChatId != '0') {
      effectiveFwdId = rawFwdChatId.startsWith('chat:')
          ? rawFwdChatId
          : 'chat:$rawFwdChatId';
    } else if (rawFwdId.isNotEmpty && rawFwdId != '0') {
      effectiveFwdId = rawFwdId;
      if (!rawFwdId.startsWith('chat:')) {
        isUserFwd = true;
      }
    }
    if (effectiveFwdId != null) {
      msgData['forward_from_id'] = effectiveFwdId;
    }
    if (isUserFwd &&
        ContactsService.shouldResolveUserIdentity(
          effectiveFwdId,
          isBot: fwdIsBot,
        )) {
      final rawFwdName =
          (msgData['forward_from_name'] ?? msgData['forwarded_from_name'])
              ?.toString();
      if (rawFwdName != null) {
        final resolvedFwdName = ContactsService.resolvePeerName(
          effectiveFwdId,
          rawFwdName,
          isBot: fwdIsBot,
        );
        msgData['forward_from_name'] = resolvedFwdName;
        if (msgData.containsKey('forwarded_from_name')) {
          msgData['forwarded_from_name'] = resolvedFwdName;
        }
      }
      final rawFwdAvatar = (msgData['forwarded_from_avatar_url'] ??
              msgData['forward_from_avatar_url'])
          ?.toString();
      final resolvedFwdAvatar = ContactsService.resolvePeerAvatarUrl(
        effectiveFwdId,
        rawFwdAvatar,
        isBot: fwdIsBot,
      );
      if (msgData.containsKey('forward_from_avatar_url')) {
        msgData['forward_from_avatar_url'] = resolvedFwdAvatar;
      }
      if (msgData.containsKey('forwarded_from_avatar_url')) {
        msgData['forwarded_from_avatar_url'] = resolvedFwdAvatar;
      }
    }
    return msgData;
  }

  Future<void> _handleNewMessage(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString();
    final rawMessageData =
        event.data['message'] as Map<String, dynamic>? ?? event.data;
    if (chatId == null) return;
    final messageData = _resolveIncomingMessageData(rawMessageData);
    final WebSocketEvent resolvedEvent = event.data['message'] is Map
        ? WebSocketEvent(
            type: event.type,
            rawType: event.rawType,
            data: <String, dynamic>{
              ...event.data,
              'message': messageData,
            },
            timestamp: event.timestamp,
          )
        : WebSocketEvent(
            type: event.type,
            rawType: event.rawType,
            data: messageData,
            timestamp: event.timestamp,
          );

    try {
      await _persistMessageToDrift(chatId, messageData);

      final content = messageData['content']?.toString() ?? '';
      final createdAt = messageData['created_at']?.toString() ??
          DateTime.now().toIso8601String();
      final messageType = messageData['message_type']?.toString() ?? 'text';
      final isRound = messageData['is_round'] == true || messageType == 'round';
      final fileUrl = messageData['file_url']?.toString();
      final groupedId = messageData['grouped_id']?.toString();

      final isCommunityChannel =
          event.data['community_id'] != null ||
          messageData['community_id'] != null ||
          CommunityService.isCommunityChannelId(chatId);

      final threadRootId =
          messageData['thread_root_message_id']?.toString().trim();
      final isThreadComment = threadRootId != null && threadRootId.isNotEmpty;

      final existing = await AppDatabase().getChat(chatId);
      if (isCommunityChannel) {
        if (existing != null) {
          await AppDatabase().deleteChat(chatId);
        }
        final isChatVisible = NotificationService().isChatActive(chatId);
        final senderId = messageData['sender_id']?.toString() ?? '';
        final currentUserId = await AuthService.getUserId();
        final isOwnMsg = messageData['is_own'] == true ||
            messageData['is_own'] == 1 ||
            (currentUserId != null &&
                currentUserId.isNotEmpty &&
                senderId == currentUserId);
        if (!isChatVisible &&
            !isOwnMsg &&
            !isThreadComment &&
            messageType != 'system') {
          CommunityService.incrementChannelUnread(chatId);
        }
      } else if (existing == null && !isThreadComment) {
        final chatType = event.data['chat_type']?.toString() ?? 'private';
        await AppDatabase().saveChat(ChatsCompanion(
          chatId: drift.Value(chatId),
          chatType: drift.Value(chatType),
          name: drift.Value(messageData['sender_name']?.toString() ?? ''),
          avatarUrl: drift.Value(messageData['sender_avatar_url']?.toString()),
          lastMessage: drift.Value(content),
          lastMessageTime: drift.Value(createdAt),
          lastMessageType: drift.Value(messageType),
          lastMessageIsRound: drift.Value(isRound),
          lastMessageFileUrl: drift.Value(fileUrl),
          lastMessageGroupedId: drift.Value(groupedId),
          lastMessageSenderId:
              drift.Value(messageData['sender_id']?.toString()),
          lastMessageSenderName:
              drift.Value(messageData['sender_name']?.toString()),
          otherUserId: drift.Value(messageData['sender_id']?.toString()),
          updatedAt: drift.Value(createdAt),
          unreadCount: const drift.Value(0),
          isOnline: const drift.Value(false),
          isPinned: const drift.Value(false),
          showAuthorProfiles: drift.Value(chatType != 'channel'),
        ));
      } else if (existing != null) {
        await AppDatabase().updateChatLastMessage(
          chatId: chatId,
          content: content,
          createdAt: createdAt,
          messageType: messageType,
          isRound: isRound,
          fileUrl: fileUrl,
          groupedId: groupedId,
          senderId: messageData['sender_id']?.toString(),
          senderName: messageData['sender_name']?.toString(),
          incrementUnread: false,
        );
      }
    } catch (e) {
      debugPrint('ChatRealtimeManager: Error saving message to Drift: $e');
    }

    _dispatchForChat(chatId, (s) => s.onNewMessage?.call(resolvedEvent));
  }

  Future<void> _handleNewAlbum(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString();
    final rawList = event.data['messages'];
    if (chatId == null || rawList is! List || rawList.isEmpty) return;

    final resolvedMessages = <Map<String, dynamic>>[];
    for (final rawItem in rawList) {
      if (rawItem is! Map) continue;
      final msgData = _resolveIncomingMessageData(
        Map<String, dynamic>.from(rawItem),
      );
      resolvedMessages.add(msgData);
      try {
        await _persistMessageToDrift(chatId, msgData);
      } catch (e) {
        debugPrint('ChatRealtimeManager: Error saving album item to Drift: $e');
      }
    }
    if (resolvedMessages.isEmpty) return;

    try {
      final lastMsg = resolvedMessages.last;
      final captionMsg = resolvedMessages.firstWhere(
        (m) => (m['content']?.toString().trim() ?? '').isNotEmpty,
        orElse: () => lastMsg,
      );
      final content = captionMsg['content']?.toString() ?? '';
      final createdAt = lastMsg['created_at']?.toString() ??
          DateTime.now().toIso8601String();
      final messageType = lastMsg['message_type']?.toString() ?? 'image';
      final isRound = lastMsg['is_round'] == true || messageType == 'round';
      final fileUrl = lastMsg['file_url']?.toString();
      final groupedId =
          event.data['grouped_id']?.toString() ?? lastMsg['grouped_id']?.toString();

      final isCommunityChannel =
          event.data['community_id'] != null ||
          lastMsg['community_id'] != null ||
          CommunityService.isCommunityChannelId(chatId);
      final threadRootId =
          lastMsg['thread_root_message_id']?.toString().trim();
      final isThreadComment = threadRootId != null && threadRootId.isNotEmpty;

      final existing = await AppDatabase().getChat(chatId);
      if (isCommunityChannel) {
        if (existing != null) {
          await AppDatabase().deleteChat(chatId);
        }
        // Note: backend also emits individual new_message frames right after
        // new_album; channel unread is updated when those arrive or via
        // unread_count_updated so we avoid double-counting here.
      } else if (existing == null && !isThreadComment) {
        final chatType = event.data['chat_type']?.toString() ?? 'private';
        await AppDatabase().saveChat(ChatsCompanion(
          chatId: drift.Value(chatId),
          chatType: drift.Value(chatType),
          name: drift.Value(lastMsg['sender_name']?.toString() ?? ''),
          avatarUrl: drift.Value(lastMsg['sender_avatar_url']?.toString()),
          lastMessage: drift.Value(content),
          lastMessageTime: drift.Value(createdAt),
          lastMessageType: drift.Value(messageType),
          lastMessageIsRound: drift.Value(isRound),
          lastMessageFileUrl: drift.Value(fileUrl),
          lastMessageGroupedId: drift.Value(groupedId),
          lastMessageSenderId: drift.Value(lastMsg['sender_id']?.toString()),
          lastMessageSenderName: drift.Value(lastMsg['sender_name']?.toString()),
          otherUserId: drift.Value(lastMsg['sender_id']?.toString()),
          updatedAt: drift.Value(createdAt),
          unreadCount: const drift.Value(0),
          isOnline: const drift.Value(false),
          isPinned: const drift.Value(false),
          showAuthorProfiles: drift.Value(chatType != 'channel'),
        ));
      } else if (existing != null && !isThreadComment) {
        await AppDatabase().updateChatLastMessage(
          chatId: chatId,
          content: content,
          createdAt: createdAt,
          messageType: messageType,
          isRound: isRound,
          fileUrl: fileUrl,
          groupedId: groupedId,
          senderId: lastMsg['sender_id']?.toString(),
          senderName: lastMsg['sender_name']?.toString(),
          incrementUnread: false,
        );
      }
    } catch (e) {
      debugPrint('ChatRealtimeManager: Error updating chat for new_album: $e');
    }

    final resolvedAlbumEvent = WebSocketEvent(
      type: event.type,
      rawType: event.rawType,
      data: <String, dynamic>{
        ...event.data,
        'messages': resolvedMessages,
      },
      timestamp: event.timestamp,
    );

    _dispatchForChat(chatId, (s) {
      if (s.onNewAlbum != null) {
        s.onNewAlbum!(resolvedAlbumEvent);
      } else if (s.onNewMessage != null) {
        for (final msgMap in resolvedMessages) {
          s.onNewMessage!(WebSocketEvent(
            type: WebSocketEventType.newMessage,
            rawType: 'new_message',
            data: <String, dynamic>{
              'chat_id': chatId,
              'message': msgMap,
            },
            timestamp: event.timestamp,
          ));
        }
      }
    });
  }

  List<int> _extractPinnedIds(dynamic raw) {
    if (raw is! List) return const [];
    final ids = <int>[];
    for (final item in raw) {
      final parsed = item is num ? item.toInt() : int.tryParse(item.toString());
      if (parsed != null && parsed > 0) ids.add(parsed);
    }
    return ids;
  }

  Future<void> _handleMessageEdited(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString();
    final messageId =
        event.data['message_id']?.toString() ?? event.data['id']?.toString();
    final content = event.data['content']?.toString();

    if (messageId != null) {
      String? entitiesStr;
      if (event.data['entities'] != null) {
        entitiesStr = event.data['entities'] is String
            ? event.data['entities'] as String
            : jsonEncode(event.data['entities']);
      }
      Map<String, dynamic>? incomingMediaMap;
      if (event.data['media_payload'] is Map) {
        incomingMediaMap =
            Map<String, dynamic>.from(event.data['media_payload'] as Map);
      } else if (event.data['media_payload'] is String &&
          (event.data['media_payload'] as String).isNotEmpty) {
        try {
          final dec = jsonDecode(event.data['media_payload'] as String);
          if (dec is Map) incomingMediaMap = Map<String, dynamic>.from(dec);
        } catch (_) {}
      } else if (event.data['poll'] is Map) {
        incomingMediaMap =
            Map<String, dynamic>.from(event.data['poll'] as Map);
      }

      DbMessage? existingMsg;
      try {
        existingMsg = await AppDatabase().getMessageByServerId(messageId);
      } catch (_) {}

      Map<String, dynamic>? existingMediaMap;
      if (existingMsg?.mediaPayload != null &&
          existingMsg!.mediaPayload!.isNotEmpty) {
        try {
          final dec = jsonDecode(existingMsg.mediaPayload!);
          if (dec is Map) existingMediaMap = Map<String, dynamic>.from(dec);
        } catch (_) {}
      }

      final mergedMedia = ChatService.mergeIncomingMediaPayload(
        existingMediaMap,
        incomingMediaMap,
        replyMarkup: event.data['reply_markup'],
      );
      final String? mediaPayloadStr =
          mergedMedia != null ? jsonEncode(mergedMedia) : null;

      final bool? hasMediaSpoiler = event.data.containsKey('has_media_spoiler')
          ? (event.data['has_media_spoiler'] == true ||
              event.data['has_media_spoiler'] == 1)
          : null;
      final isPollEvent = event.data['message_type'] == 'poll' ||
          existingMsg?.messageType == 'poll';
      final bool effectiveIsEdited = event.data.containsKey('is_edited')
          ? (event.data['is_edited'] == true
              ? true
              : (existingMsg?.isEdited ?? false))
          : (isPollEvent ? (existingMsg?.isEdited ?? false) : true);
      final effectiveContent = content ?? existingMsg?.content ?? '';

      final bool? invertMedia = event.data.containsKey('invert_media')
          ? (event.data['invert_media'] == true ||
              event.data['invert_media'] == 1)
          : null;
      final String? editedFileUrl = event.data.containsKey('file_url')
          ? event.data['file_url']?.toString()
          : null;
      final String? editedFileName = event.data.containsKey('file_name')
          ? event.data['file_name']?.toString()
          : null;
      final String? editedMessageType = event.data.containsKey('message_type')
          ? event.data['message_type']?.toString()
          : null;

      try {
        await AppDatabase().updateMessageContent(
          messageId,
          effectiveContent,
          entitiesStr,
          mediaPayloadStr,
          effectiveIsEdited,
          hasMediaSpoiler,
          editedFileUrl,
          editedFileName,
          editedMessageType,
          invertMedia,
        );
        if (chatId != null) {
          await AppDatabase().refreshChatLastMessageFromDb(chatId);
        }
      } catch (e) {
        debugPrint('ChatRealtimeManager: Error updating message in Drift: $e');
      }
    }

    _dispatchForChat(chatId, (s) => s.onMessageEdited?.call(event));
  }

  Future<void> _handleMessageDeleted(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString();
    final messageId =
        event.data['message_id']?.toString() ?? event.data['id']?.toString();
    final rawBatch = event.data['message_ids'];
    final batchIds = <String>[
      if (rawBatch is List)
        ...rawBatch.map((e) => e.toString()).where((e) => e.isNotEmpty),
      if (messageId != null && messageId.isNotEmpty) messageId,
    ];

    if (batchIds.isNotEmpty) {
      try {
        if (batchIds.length == 1) {
          await AppDatabase().deleteMessage(batchIds.first);
        } else {
          await AppDatabase().deleteMessagesBatch(batchIds);
        }
        if (chatId != null) {
          await AppDatabase().refreshChatLastMessageFromDb(chatId);
        }
      } catch (e) {
        debugPrint(
            'ChatRealtimeManager: Error deleting message from Drift: $e');
      }
    }

    _dispatchForChat(chatId, (s) => s.onMessageDeleted?.call(event));
  }

  Future<void> _handleNewChat(WebSocketEvent event) async {
    final chatData = event.data['chat'] as Map<String, dynamic>? ?? event.data;
    final chatId = chatData['chat_id']?.toString() ?? chatData['id']?.toString();
    if (chatId == null) return;
    final chatType = chatData['chat_type']?.toString() ?? 'private';
    if (chatData['community_id'] != null ||
        event.data['community_id'] != null ||
        chatType == 'community_channel' ||
        CommunityService.isCommunityChannelId(chatId)) {
      return;
    }
    try {
      final showAuthor = chatData.containsKey('show_author_profiles')
          ? (chatData['show_author_profiles'] == true ||
              chatData['show_author_profiles'] == 1)
          : (chatType != 'channel');
      final perms = GroupDefaultPermissions.tryParse(
        chatData['default_permissions'] ?? chatData['chat_permissions'],
      );
      final reactions = ReactionSettings.fromChatJson(chatData);
      final linkedChatId = chatData['linked_chat_id']?.toString().trim();

      final otherUid = chatData['other_user_id']?.toString();
      final isBot = chatData['is_bot'] == true || chatData['is_bot'] == 1;
      final isPrivatePeer = chatType == 'private' &&
          !isBot &&
          ContactsService.shouldResolveUserIdentity(otherUid, isBot: isBot);
      final rawName = chatData['name']?.toString() ?? '';
      final resolvedName = isPrivatePeer
          ? ContactsService.resolvePeerName(otherUid, rawName, isBot: isBot)
          : rawName;
      final resolvedAvatar = isPrivatePeer
          ? ContactsService.resolvePeerAvatarUrl(
              otherUid,
              chatData['avatar_url']?.toString(),
              isBot: isBot,
            )
          : chatData['avatar_url']?.toString();
      final lastSenderId = chatData['last_message_sender_id']?.toString();
      final rawLastSenderName = chatData['last_message_sender_name']?.toString();
      final resolvedLastSenderName = (chatType != 'channel' &&
              rawLastSenderName != null &&
              ContactsService.shouldResolveUserIdentity(lastSenderId))
          ? ContactsService.resolvePeerName(lastSenderId, rawLastSenderName)
          : rawLastSenderName;

      final existing = await AppDatabase().getChat(chatId);
      final parsedUnread = chatData['unread_count'] is num
          ? (chatData['unread_count'] as num).toInt()
          : (int.tryParse(chatData['unread_count']?.toString() ?? '') ?? 0);
      final isMarkedUnread = chatData['is_marked_unread'] == true ||
          chatData['is_marked_unread'] == 1;
      final effectiveNewChatUnread =
          (parsedUnread == 0 && isMarkedUnread) ? -1 : parsedUnread;
      final isArchived =
          chatData['is_archived'] == true || chatData['is_archived'] == 1;

      final incomingLastMsg = chatData['last_message']?.toString();
      final incomingLastMsgType = chatData['last_message_type']?.toString();
      final hasIncomingLastMsg =
          (incomingLastMsg != null && incomingLastMsg.isNotEmpty) ||
          (incomingLastMsgType != null && incomingLastMsgType.isNotEmpty);
      final preservedUnread = existing != null &&
              effectiveNewChatUnread == 0 &&
              existing.unreadCount != 0
          ? existing.unreadCount
          : effectiveNewChatUnread;

      await AppDatabase().saveChat(ChatsCompanion(
        chatId: drift.Value(chatId),
        chatType: drift.Value(chatType),
        name: drift.Value(resolvedName),
        avatarUrl: drift.Value(resolvedAvatar),
        lastMessage: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessage)
            : drift.Value(incomingLastMsg),
        lastMessageTime: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageTime)
            : drift.Value(chatData['last_message_time']?.toString()),
        lastMessageType: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageType)
            : drift.Value(chatData['last_message_type']?.toString()),
        lastMessageIsRound: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageIsRound)
            : drift.Value(chatData['last_message_is_round'] == true),
        lastMessageFileUrl: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageFileUrl)
            : drift.Value(chatData['last_message_file_url']?.toString()),
        lastMessageGroupedId: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageGroupedId)
            : drift.Value(chatData['last_message_grouped_id']?.toString()),
        otherUserId: drift.Value(otherUid),
        updatedAt: drift.Value(chatData['updated_at']?.toString() ?? DateTime.now().toIso8601String()),
        unreadCount: drift.Value(preservedUnread),
        isOnline: drift.Value(chatData['is_online'] == true),
        lastSeen: drift.Value(chatData['last_seen']?.toString()),
        isPinned: drift.Value(
          chatData['is_pinned'] == true || chatData['is_pinned'] == 1,
        ),
        isArchived: drift.Value(isArchived),
        showAuthorProfiles: drift.Value(showAuthor),
        signMessages: drift.Value(
          chatData['sign_messages'] == true || chatData['sign_messages'] == 1,
        ),
        linkedChatId: drift.Value(
          (linkedChatId != null && linkedChatId.isNotEmpty)
              ? linkedChatId
              : null,
        ),
        myRole: drift.Value(chatData['my_role']?.toString()),
        lastMessageSenderId: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageSenderId)
            : drift.Value(lastSenderId),
        lastMessageSenderName: existing != null && !hasIncomingLastMsg
            ? drift.Value(existing.lastMessageSenderName)
            : drift.Value(resolvedLastSenderName),
        hasActiveCall: drift.Value(
          chatData['has_active_call'] == true ||
              chatData['has_active_call'] == 1,
        ),
        chatPermissionsJson: perms != null
            ? drift.Value(jsonEncode(perms.toJson()))
            : const drift.Value.absent(),
        reactionSettingsJson: reactions != null
            ? drift.Value(jsonEncode(reactions.toJson()))
            : const drift.Value.absent(),
        peerCustomizationJson: drift.Value(chatData['peer_customization'] is Map
            ? jsonEncode(chatData['peer_customization'])
            : chatData['peer_customization']?.toString()),
        hasProtectedContent: drift.Value(
          chatData['has_protected_content'] == true ||
              chatData['has_protected_content'] == 1,
        ),
        pinnedMessageIdsJson: chatData['pinned_message_ids'] is List
            ? drift.Value(jsonEncode(
                _extractPinnedIds(chatData['pinned_message_ids'])))
            : const drift.Value.absent(),
      ));
      if (chatType != 'community') {
        UnreadCountProvider.activeInstance?.setArchived(chatId, isArchived);
        // Never zero-out an existing chat or cancel active notifications on a
        // new_chat frame; authoritative zeroing comes from unread_count_updated.
        if (effectiveNewChatUnread != 0) {
          UnreadCountProvider.activeInstance?.setCount(
            chatId,
            effectiveNewChatUnread,
            chatType: chatType,
          );
        }
      }
    } catch (e) {
      debugPrint('ChatRealtimeManager: Error saving new chat to Drift: $e');
    }
  }

  Future<void> _handleChatUpdate(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString() ?? event.data['id']?.toString();
    if (chatId == null) return;
    try {
      final existing = await AppDatabase().getChat(chatId);
      if (existing == null) return;

      final perms = GroupDefaultPermissions.tryParse(
        event.data['default_permissions'] ?? event.data['chat_permissions'],
      );
      final reactions = ReactionSettings.fromChatJson(event.data);
      final rawLinked = event.data['linked_chat_id']?.toString().trim();

      final peerUid =
          (event.data['other_user_id'] ?? existing.otherUserId)?.toString();
      final isBot = event.data.containsKey('is_bot')
          ? (event.data['is_bot'] == true || event.data['is_bot'] == 1)
          : existing.isBot;
      final isPrivatePeer = existing.chatType == 'private' &&
          !isBot &&
          ContactsService.shouldResolveUserIdentity(peerUid, isBot: isBot);
      final resolvedName = event.data.containsKey('name')
          ? (isPrivatePeer
              ? ContactsService.resolvePeerName(
                  peerUid,
                  event.data['name'].toString(),
                  isBot: isBot,
                )
              : event.data['name'].toString())
          : existing.name;
      final resolvedAvatar = event.data.containsKey('avatar_url')
          ? (isPrivatePeer
              ? ContactsService.resolvePeerAvatarUrl(
                  peerUid,
                  event.data['avatar_url']?.toString(),
                  isBot: isBot,
                )
              : event.data['avatar_url']?.toString())
          : existing.avatarUrl;

      final rawUnreadVal = event.data['unread_count'];
      final parsedUnreadCount = event.data.containsKey('unread_count')
          ? (rawUnreadVal is num
              ? rawUnreadVal.toInt()
              : (int.tryParse(rawUnreadVal?.toString() ?? '') ??
                  existing.unreadCount))
          : existing.unreadCount;
      final parsedIsArchived = event.data.containsKey('is_archived')
          ? (event.data['is_archived'] == true ||
              event.data['is_archived'] == 1)
          : existing.isArchived;

      final companion = ChatsCompanion(
        name: drift.Value(resolvedName),
        avatarUrl: drift.Value(resolvedAvatar),
        unreadCount: drift.Value(parsedUnreadCount),
        isPinned: event.data.containsKey('is_pinned')
            ? drift.Value(
                event.data['is_pinned'] == true || event.data['is_pinned'] == 1,
              )
            : drift.Value(existing.isPinned),
        isArchived: drift.Value(parsedIsArchived),
        updatedAt: event.data.containsKey('updated_at')
            ? drift.Value(event.data['updated_at'].toString())
            : drift.Value(existing.updatedAt),
        showAuthorProfiles: event.data.containsKey('show_author_profiles')
            ? drift.Value(
                event.data['show_author_profiles'] == true ||
                    event.data['show_author_profiles'] == 1,
              )
            : drift.Value(existing.showAuthorProfiles),
        signMessages: event.data.containsKey('sign_messages')
            ? drift.Value(
                event.data['sign_messages'] == true ||
                    event.data['sign_messages'] == 1,
              )
            : drift.Value(existing.signMessages),
        linkedChatId: event.data.containsKey('linked_chat_id')
            ? drift.Value(
                (rawLinked != null && rawLinked.isNotEmpty) ? rawLinked : null,
              )
            : drift.Value(existing.linkedChatId),
        myRole: event.data.containsKey('my_role')
            ? drift.Value(event.data['my_role']?.toString())
            : drift.Value(existing.myRole),
        hasActiveCall: event.data.containsKey('has_active_call')
            ? drift.Value(
                event.data['has_active_call'] == true ||
                    event.data['has_active_call'] == 1,
              )
            : drift.Value(existing.hasActiveCall),
        chatPermissionsJson: perms != null
            ? drift.Value(jsonEncode(perms.toJson()))
            : drift.Value(existing.chatPermissionsJson),
        reactionSettingsJson: reactions != null
            ? drift.Value(jsonEncode(reactions.toJson()))
            : drift.Value(existing.reactionSettingsJson),
        peerCustomizationJson: event.data.containsKey('peer_customization')
            ? drift.Value(event.data['peer_customization'] is Map
                ? jsonEncode(event.data['peer_customization'])
                : event.data['peer_customization']?.toString())
            : drift.Value(existing.peerCustomizationJson),
        hasProtectedContent: event.data.containsKey('has_protected_content')
            ? drift.Value(
                event.data['has_protected_content'] == true ||
                    event.data['has_protected_content'] == 1,
              )
            : drift.Value(existing.hasProtectedContent),
        pinnedMessageIdsJson: event.data.containsKey('pinned_message_ids')
            ? drift.Value(jsonEncode(
                _extractPinnedIds(event.data['pinned_message_ids'])))
            : drift.Value(existing.pinnedMessageIdsJson),
      );
      await AppDatabase().updateChat(chatId, companion);
      if (event.data.containsKey('unread_count') &&
          !CommunityService.isCommunityChannelId(chatId)) {
        UnreadCountProvider.activeInstance?.setCount(chatId, parsedUnreadCount);
      }
      if (event.data.containsKey('is_archived')) {
        UnreadCountProvider.activeInstance?.setArchived(
          chatId,
          parsedIsArchived,
        );
      }
    } catch (e) {
      debugPrint('ChatRealtimeManager: Error updating chat in Drift: $e');
    }
  }

  Future<WebSocketEvent> _handleUserAvatarUpdated(WebSocketEvent event) async {
    final userId = event.data['user_id']?.toString();
    final rawAvatarUrl = event.data['avatar_url']?.toString();
    if (userId == null) return event;
    ContactsService.applyRemoteUserAvatarUpdate(userId, rawAvatarUrl);
    final effectiveAvatar =
        ContactsService.resolveAvatarUrl(userId, rawAvatarUrl);
    ProfileInstantCache.instance.updateUserAvatar(userId, rawAvatarUrl);
    ChatInstantCache.instance.applyUserContactOverride(
      userId,
      effectiveAvatarUrl: effectiveAvatar ?? '',
    );
    try {
      await AppDatabase().updateUserAvatarInChats(userId, effectiveAvatar);
      final allChats = await AppDatabase().getChats();
      for (final chat in allChats) {
        if (chat.chatType == 'private' && chat.otherUserId == userId) {
          await AppDatabase().updateChatAvatar(chat.chatId, effectiveAvatar);
        }
      }
    } catch (e) {
      debugPrint('ChatRealtimeManager: Error updating user avatar in Drift: $e');
    }
    if (effectiveAvatar != rawAvatarUrl) {
      return WebSocketEvent(
        type: event.type,
        rawType: event.rawType,
        data: <String, dynamic>{
          ...event.data,
          'original_avatar_url': rawAvatarUrl,
          'avatar_url': effectiveAvatar,
        },
        timestamp: event.timestamp,
      );
    }
    return event;
  }

  Future<void> _handleReactionUpdated(WebSocketEvent event) async {
    final chatId = event.data['chat_id']?.toString();
    final messageId = event.data['message_id']?.toString();

    if (messageId != null && messageId.isNotEmpty) {
      try {
        final db = AppDatabase();
        final currentUserId =
            WebSocketService().currentUserId ?? await AuthService.getUserId();
        final existingMine = await db.getMessageMyReactions(messageId);
        final merged = ParsedMessageReactions.mergeFromWebSocket(
          event.data,
          currentUserId: currentUserId,
          existingMyReactions: existingMine,
        );
        await db.updateMessageReactionsJson(messageId, merged.toDriftJson());
      } catch (e) {
        debugPrint(
            'ChatRealtimeManager: Error updating reactions in Drift: $e');
      }
    }

    _dispatchForChat(chatId, (s) => s.onReactionUpdated?.call(event));
  }

  Future<void> _persistMessageToDrift(
      String chatId, Map<String, dynamic> rawMsgData) async {
    final msgData = _resolveIncomingMessageData(rawMsgData);
    final serverId =
        msgData['id']?.toString() ?? msgData['server_id']?.toString();
    if (serverId == null) return;

    String? entitiesStr;
    if (msgData['entities'] != null) {
      entitiesStr = msgData['entities'] is String
          ? msgData['entities'] as String
          : jsonEncode(msgData['entities']);
    }

    String? linkPreviewOptionsStr;
    final msgType = msgData['message_type']?.toString() ?? 'text';
    if (msgType == 'voice' &&
        (msgData['waveform'] != null || msgData['duration'] != null)) {
      linkPreviewOptionsStr = jsonEncode({
        if (msgData['waveform'] != null) 'waveform': msgData['waveform'],
        if (msgData['duration'] != null) 'duration': msgData['duration'],
      });
    } else if (msgData['link_preview_options'] != null) {
      linkPreviewOptionsStr = msgData['link_preview_options'] is String
          ? msgData['link_preview_options'] as String
          : jsonEncode(msgData['link_preview_options']);
    }

    final bool invertMedia = msgData['invert_media'] == true ||
        msgData['invert_media'] == 1 ||
        msgData['invert_media'] == 'true';
    final String? groupedId = msgData['grouped_id']?.toString();
    final bool isRound =
        msgData['is_round'] == true || msgType == 'round';

    Map<String, dynamic> mediaPayloadMap = {};
    if (msgData['media_payload'] is Map) {
      mediaPayloadMap = Map<String, dynamic>.from(msgData['media_payload'] as Map);
    } else if (msgData['media_payload'] is String &&
        (msgData['media_payload'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(msgData['media_payload'] as String);
        if (decoded is Map) {
          mediaPayloadMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    if (msgData['reply_markup'] != null) {
      mediaPayloadMap['reply_markup'] = msgData['reply_markup'];
    }
    if (msgData['via_bot_id'] != null) {
      mediaPayloadMap['via_bot_id'] = msgData['via_bot_id'];
    }
    if (msgData['via_bot_username'] != null) {
      mediaPayloadMap['via_bot_username'] = msgData['via_bot_username'];
    }
    if (msgData['can_comment'] == true) {
      mediaPayloadMap['can_comment'] = true;
    }
    if (msgData['channel_post_id'] != null &&
        msgData['channel_post_id'].toString().isNotEmpty) {
      mediaPayloadMap['channel_post_id'] =
          msgData['channel_post_id'].toString();
    }
    final String? mediaPayloadStr =
        mediaPayloadMap.isNotEmpty ? jsonEncode(mediaPayloadMap) : null;
    final recentRepliersList =
        RecentReplier.parseList(msgData['recent_repliers']);
    final String? recentRepliersStr = recentRepliersList.isNotEmpty
        ? jsonEncode(recentRepliersList.map((r) => r.toJson()).toList())
        : null;
    final String? rawThreadRootId =
        msgData['thread_root_message_id']?.toString().trim();

    final String? senderCustJsonStr = () {
      final raw = msgData['sender_customization'];
      if (raw is Map) {
        final cust = PeerCustomization.fromJson(Map<String, dynamic>.from(raw));
        final sid = msgData['sender_id']?.toString() ?? '';
        if (sid.isNotEmpty) {
          PeerCustomizationCache.instance.put(sid, cust, notify: false);
        }
        return cust.toJsonString();
      } else if (raw is String && raw.isNotEmpty) {
        return raw;
      }
      return null;
    }();
    final String? fwdAvatarUrl =
        (msgData['forwarded_from_avatar_url'] ?? msgData['forward_from_avatar_url'])
            ?.toString();
    final Map<String, dynamic>? replyInfoMap = msgData['reply_info'] is Map
        ? Map<String, dynamic>.from(msgData['reply_info'] as Map)
        : null;
    final String? fwdName =
        (msgData['forward_from_name'] ?? msgData['forwarded_from_name'])
            ?.toString();

    final String? echoedLocalId =
        (msgData['local_id'] ?? msgData['client_message_id'])?.toString().trim();
    final String resolvedLocalId =
        (echoedLocalId != null && echoedLocalId.isNotEmpty)
            ? echoedLocalId
            : _uuid.v4();

    await AppDatabase().saveMessage(MessagesCompanion(
      serverId: drift.Value(serverId),
      localId: drift.Value(resolvedLocalId),
      chatId: drift.Value(chatId),
      senderId: drift.Value(msgData['sender_id']?.toString() ?? ''),
      content: drift.Value(msgData['content']?.toString() ?? ''),
      messageType: drift.Value(msgType),
      fileUrl: drift.Value(msgData['file_url']?.toString()),
      fileName: drift.Value(msgData['file_name']?.toString()),
      replyToMessageId: drift.Value(
        (msgData['reply_to_message_id'] ?? replyInfoMap?['message_id'])
            ?.toString(),
      ),
      isQuote: drift.Value(msgData['is_quote'] as bool? ?? false),
      quoteText: drift.Value(msgData['quote_text']?.toString()),
      quoteOffset: drift.Value(msgData['quote_offset'] as int? ?? 0),
      quoteLength: drift.Value(msgData['quote_length'] as int? ?? 0),
      replyToSenderId: drift.Value(
        (msgData['reply_to_sender_id'] ?? replyInfoMap?['sender_id'])
            ?.toString(),
      ),
      replyToSenderName: drift.Value(
        (msgData['reply_to_sender_name'] ?? replyInfoMap?['sender_name'])
            ?.toString(),
      ),
      replyToContent: drift.Value(
        (msgData['reply_to_content'] ?? replyInfoMap?['content'])?.toString(),
      ),
      replyToMessageType: drift.Value(
        (msgData['reply_to_message_type'] ??
                replyInfoMap?['message_type'] ??
                'text')
            .toString(),
      ),
      isRead: drift.Value(msgData['is_read'] == true),
      isEdited: drift.Value(msgData['is_edited'] == true),
      sendStatus: drift.Value(MessageSendStatus.sent.index),
      senderName: drift.Value(msgData['sender_name']?.toString()),
      senderAvatarUrl: drift.Value(msgData['sender_avatar_url']?.toString()),
      createdAt: drift.Value(msgData['created_at']?.toString() ??
          DateTime.now().toIso8601String()),
      isForward: drift.Value(msgData['is_forward'] == true ||
          msgData['is_forwarded'] == true ||
          msgData['forward_from_id'] != null ||
          msgData['forwarded_from_user_id'] != null ||
          msgData['forwarded_from_chat_id'] != null ||
          (fwdName != null && fwdName.isNotEmpty)),
      forwardFromId: drift.Value(msgData['forward_from_id']?.toString()),
      forwardFromName: drift.Value(fwdName),
      entities: drift.Value(entitiesStr),
      linkPreviewOptions: drift.Value(linkPreviewOptionsStr),
      mediaPayload: drift.Value(mediaPayloadStr),
      invertMedia: drift.Value(invertMedia),
      isRound: drift.Value(isRound),
      groupedId: drift.Value(groupedId),
      forwardFromAvatarUrl: drift.Value(fwdAvatarUrl),
      senderCustomizationJson: drift.Value(senderCustJsonStr),
      viewsCount: drift.Value((msgData['views_count'] as num?)?.toInt() ?? 0),
      authorSignature: drift.Value(msgData['author_signature']?.toString()),
      postAuthorId: drift.Value(msgData['post_author_id']?.toString()),
      senderRole: drift.Value(msgData['sender_role']?.toString()),
      senderAdminTitle: drift.Value(msgData['sender_admin_title']?.toString()),
      isFromAnonymousAdmin:
          drift.Value(msgData['is_from_anonymous_admin'] == true),
      isSilent: drift.Value(msgData['is_silent'] == true),
      commentsCount:
          drift.Value((msgData['comments_count'] as num?)?.toInt() ?? 0),
      recentRepliersJson: drift.Value(recentRepliersStr),
      threadRootMessageId: drift.Value(
        (rawThreadRootId != null && rawThreadRootId.isNotEmpty)
            ? rawThreadRootId
            : null,
      ),
      hasMediaSpoiler: drift.Value(
        msgData['has_media_spoiler'] == true ||
            msgData['has_media_spoiler'] == 1 ||
            mediaPayloadMap['has_media_spoiler'] == true,
      ),
      expiresAt: drift.Value(msgData['expires_at']?.toString()),
      ttlSeconds: drift.Value((msgData['ttl_seconds'] as num?)?.toInt() ??
          int.tryParse(msgData['ttl_seconds']?.toString() ?? '') ??
          0),
      isViewOnce: drift.Value(
        msgData['is_view_once'] == true || msgData['is_view_once'] == 1,
      ),
      viewedAt: drift.Value(msgData['viewed_at']?.toString()),
      isBurned: drift.Value(msgData['is_burned'] == true ||
          ((msgData['is_view_once'] == true || msgData['is_view_once'] == 1) &&
              msgData['viewed_at'] != null &&
              msgData['viewed_at'].toString().isNotEmpty)),
      replyToChatId: drift.Value(msgData['reply_to_chat_id']?.toString()),
      replyToChatName: drift.Value(msgData['reply_to_chat_name']?.toString()),
      replyToChatType: drift.Value(msgData['reply_to_chat_type']?.toString()),
      effectId: drift.Value(msgData['effect_id']?.toString()),
      topicId: drift.Value(
        (msgData['topic_id'] as num?)?.toInt() ??
            int.tryParse(msgData['topic_id']?.toString() ?? ''),
      ),
      forwardsCount: drift.Value(
        (msgData['forwards_count'] as num?)?.toInt() ?? 0,
      ),
      senderChatId: drift.Value(msgData['sender_chat_id']?.toString()),
      senderChatName: drift.Value(msgData['sender_chat_name']?.toString()),
      senderChatAvatarUrl:
          drift.Value(msgData['sender_chat_avatar_url']?.toString()),
      savedTagsJson: msgData['saved_tags'] is List
          ? drift.Value(jsonEncode(msgData['saved_tags']))
          : const drift.Value.absent(),
    ));
  }
}
