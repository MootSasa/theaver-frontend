import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';
import 'auth_service.dart';
import 'avatar_sync_service.dart';
import 'chat_folder_service.dart';
import 'chat_instant_cache.dart';
import 'chat_service.dart';
import 'community_service.dart';
import 'contacts_service.dart';
import 'draft_service.dart';
import 'file_service.dart';
import 'media_cache_manager.dart';
import 'media_send_coordinator.dart';
import 'notification_service.dart';
import 'notification_settings_provider.dart';
import 'peer_customization_cache.dart';
import 'presence_store.dart';
import 'profile_instant_cache.dart';
import 'unread_count_provider.dart';
import 'websocket_service.dart';
import 'database/app_database.dart';
import '../models/profile_customization.dart';

/// Сервис синхронизации данных между сервером и локальной БД (Drift/SQLite)
class SyncService {
  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal();

  AppDatabase get _db => AppDatabase();
  // ignore: unused_field — будет использоваться для real-time sync через WebSocket
  final WebSocketService _ws = WebSocketService();
  final _uuid = const Uuid();

  Timer? _notifSettingsSyncTimer;
  bool _pendingNotifSettingsGlobal = false;
  bool _pendingNotifSettingsExceptions = false;
  Future<void>? _syncInFlight;
  bool _syncPendingAgain = false;
  int _accountEpoch = 0;

  /// Invalidates in-flight delta syncs and timers on account switch or logout.
  void onAccountSwitch() {
    _accountEpoch++;
    _notifSettingsSyncTimer?.cancel();
    _notifSettingsSyncTimer = null;
    _pendingNotifSettingsGlobal = false;
    _pendingNotifSettingsExceptions = false;
    _syncPendingAgain = false;
    _syncInFlight = null;
  }

  bool _isStaleSync(int epoch, String userId) =>
      epoch != _accountEpoch || AppDatabase.activeUserId != userId;

  void _scheduleNotificationSettingsRefresh(String scope) {
    if (scope == 'global' || scope == 'all') {
      _pendingNotifSettingsGlobal = true;
    }
    if (scope == 'chat' || scope == 'exceptions' || scope == 'all') {
      _pendingNotifSettingsExceptions = true;
    }
    final epoch = _accountEpoch;
    _notifSettingsSyncTimer?.cancel();
    _notifSettingsSyncTimer = Timer(const Duration(milliseconds: 300), () {
      if (epoch != _accountEpoch) return;
      final loadGlobal = _pendingNotifSettingsGlobal;
      final loadExceptions = _pendingNotifSettingsExceptions;
      _pendingNotifSettingsGlobal = false;
      _pendingNotifSettingsExceptions = false;
      final provider = NotificationSettingsProvider.instance;
      if (loadGlobal) {
        unawaited(provider.loadSettingsFromServer());
      }
      if (loadExceptions) {
        unawaited(provider.loadExceptionsFromServer());
      }
    });
  }

  static int? _parseNullableInt(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString().trim());
  }

  static int _parseInt(dynamic raw, [int fallback = 0]) =>
      _parseNullableInt(raw) ?? fallback;

  /// Syncs [ChatInstantCache] and [ProfileInstantCache] after [ContactsService.applyRemoteContactEvent].
  static Future<void> syncInstantCachesAfterContactEvent(
    WebSocketEventType type,
    Map<String, dynamic> data,
  ) async {
    if (type == WebSocketEventType.contactUpdated) {
      final rawMap = data['contact'] is Map
          ? Map<String, dynamic>.from(data['contact'] as Map)
          : data;
      final uid = (rawMap['contact_user_id'] ??
              rawMap['user_id'] ??
              rawMap['id'] ??
              '')
          .toString()
          .trim();
      if (uid.isEmpty) return;
      final item = ContactsService.getCached(uid);
      if (item == null) return;
      ChatInstantCache.instance.applyUserContactOverride(
        uid,
        effectiveName: item.effectiveName,
        effectiveAvatarUrl: item.effectiveAvatarUrl,
      );
      ProfileInstantCache.instance.applyUserContactOverride(
        uid,
        customName: item.hasCustomName ? item.customName : '',
        customAvatarUrl: item.hasCustomAvatar ? item.customAvatarUrl : '',
        originalDisplayName: item.originalDisplayName ??
            (item.displayName.trim().isNotEmpty ? item.displayName : null),
        originalAvatarUrl: item.originalAvatarUrl ??
            (!item.hasCustomAvatar && item.avatarUrl.trim().isNotEmpty
                ? item.avatarUrl
                : null),
      );
      return;
    }

    if (type == WebSocketEventType.contactDeleted) {
      final uid = (data['contact_user_id'] ??
              data['deleted_user_id'] ??
              data['user_id'] ??
              data['id'] ??
              '')
          .toString()
          .trim();
      if (uid.isEmpty) return;
      final remaining = ContactsService.getCached(uid);
      if (remaining != null) {
        ChatInstantCache.instance.applyUserContactOverride(
          uid,
          effectiveName: remaining.effectiveName,
          effectiveAvatarUrl: remaining.effectiveAvatarUrl,
        );
        ProfileInstantCache.instance.applyUserContactOverride(
          uid,
          customName: remaining.hasCustomName ? remaining.customName : '',
          customAvatarUrl:
              remaining.hasCustomAvatar ? remaining.customAvatarUrl : '',
          originalDisplayName: remaining.originalDisplayName ??
              (remaining.displayName.trim().isNotEmpty
                  ? remaining.displayName
                  : null),
          originalAvatarUrl: remaining.originalAvatarUrl ??
              (!remaining.hasCustomAvatar &&
                      remaining.avatarUrl.trim().isNotEmpty
                  ? remaining.avatarUrl
                  : null),
        );
        return;
      }

      String origName =
          (data['original_display_name'] ?? data['display_name'] ?? '')
              .toString()
              .trim();
      if (origName.isEmpty) {
        final rawUsername = (data['username'] ?? '').toString().trim();
        if (rawUsername.isNotEmpty) {
          origName = '@$rawUsername';
        }
      }
      String origAvatar =
          (data['original_avatar_url'] ?? data['avatar_url'] ?? '')
              .toString()
              .trim();
      final cacheEpoch = ChatInstantCache.instance.accountEpoch;
      final activeUid = AppDatabase.activeUserId;
      if (origName.isEmpty || origAvatar.isEmpty) {
        try {
          final dbChat = await AppDatabase().getPrivateChatWithUser(uid);
          if (ChatInstantCache.instance.accountEpoch != cacheEpoch ||
              AppDatabase.activeUserId != activeUid) {
            return;
          }
          if (dbChat != null) {
            if (origName.isEmpty && dbChat.name.trim().isNotEmpty) {
              origName = dbChat.name.trim();
            }
            if (origAvatar.isEmpty &&
                dbChat.avatarUrl != null &&
                dbChat.avatarUrl!.trim().isNotEmpty) {
              origAvatar = dbChat.avatarUrl!.trim();
            }
          }
        } catch (_) {}
      }
      if (ChatInstantCache.instance.accountEpoch != cacheEpoch ||
          AppDatabase.activeUserId != activeUid) {
        return;
      }
      ChatInstantCache.instance.applyUserContactOverride(
        uid,
        effectiveName: origName.isNotEmpty ? origName : null,
        effectiveAvatarUrl: origAvatar,
      );
      ProfileInstantCache.instance.applyUserContactOverride(
        uid,
        customName: '',
        customAvatarUrl: '',
        originalDisplayName: origName.isNotEmpty ? origName : null,
        originalAvatarUrl: origAvatar.isNotEmpty ? origAvatar : null,
      );
    }
  }

  /// Инициализация: открыть БД, запустить первичную синхронизацию
  Future<void> initialize() async {
    await _db.initialize();
    await sweepInterruptedPendingMessages();
    await syncFromServer();
  }

  /// Marks any orphaned `sendStatus == 0` rows from previous killed runs as failed.
  Future<void> sweepInterruptedPendingMessages() async {
    try {
      await _db.markInterruptedPendingMessagesFailed(
        activeLocalIds: MediaSendCoordinator.instance.activeLocalIds,
      );
    } catch (e) {
      debugPrint('SyncService: sweepInterruptedPendingMessages failed: $e');
    }
  }

  /// Delta Sync: получить обновления с сервера и применить к локальной БД.
  /// Коалесцирует параллельные вызовы, чтобы не проигрывать пачку событий несколько раз.
  Future<void> syncFromServer() {
    final existing = _syncInFlight;
    if (existing != null) {
      _syncPendingAgain = true;
      return existing;
    }
    final launchEpoch = _accountEpoch;
    final future = _runSyncLoop();
    _syncInFlight = future;
    future.whenComplete(() {
      if (identical(_syncInFlight, future) && launchEpoch == _accountEpoch) {
        _syncInFlight = null;
      }
    });
    return future;
  }

  Future<void> _runSyncLoop() async {
    final loopEpoch = _accountEpoch;
    try {
      do {
        if (loopEpoch != _accountEpoch) return;
        _syncPendingAgain = false;
        await _doDeltaSync();
      } while (_syncPendingAgain && loopEpoch == _accountEpoch);
    } finally {
      if (loopEpoch == _accountEpoch) {
        _syncPendingAgain = false;
      }
    }
  }

  Future<void> _doDeltaSync() async {
    final epoch = _accountEpoch;
    final userId = await AuthService.getUserId();
    if (userId == null || _isStaleSync(epoch, userId)) return;

    // Запуск отложенной синхронизации аватарок
    AvatarSyncService().syncPendingAvatar(userId);

    final lastUsn = await _db.getLastKnownUsn(userId);
    if (_isStaleSync(epoch, userId)) return;
    debugPrint('SyncService: Starting delta sync from USN $lastUsn');

    try {
      final result = await ChatService.getUpdates(sinceUsn: lastUsn);
      if (_isStaleSync(epoch, userId)) return;
      if (result['success'] != true) {
        debugPrint('SyncService: Delta sync failed: ${result['message']}');
        return;
      }

      final tooLong = result['too_long'] == true;
      final events = result['events'] as List<dynamic>? ?? [];
      final maxUsn = _parseNullableInt(result['max_usn']) ??
          _parseNullableInt(result['current_usn']) ??
          lastUsn;
      final hasMore = result['has_more'] as bool? ?? false;

      if (tooLong) {
        debugPrint(
            'SyncService: Server returned too_long=true, refreshing chats & advancing USN to $maxUsn');
        var refreshedChats = false;
        try {
          final chatsRes = await ChatService.getChats();
          if (_isStaleSync(epoch, userId)) return;
          if (chatsRes['success'] == true && chatsRes['chats'] is List<Chat>) {
            final serverChats = (chatsRes['chats'] as List<Chat>)
                .where((c) => !c.isCommunityChannel)
                .toList();
            final serverIds = serverChats.map((c) => c.id).toSet();
            final existingLocal = await _db.getChats();
            if (_isStaleSync(epoch, userId)) return;
            final staleIds = existingLocal
                .where((c) =>
                    !serverIds.contains(c.chatId) &&
                    !c.chatId.startsWith('saved_') &&
                    c.chatType != 'community')
                .map((c) => c.chatId)
                .toList();
            if (staleIds.isNotEmpty) {
              if (_isStaleSync(epoch, userId)) return;
              await _db.batchDeleteChats(staleIds);
            }
            if (serverChats.isNotEmpty) {
              if (_isStaleSync(epoch, userId)) return;
              await _db.saveChats(
                serverChats.map((c) => c.toCompanion()).toList(),
              );
            }
            if (_isStaleSync(epoch, userId)) return;
            UnreadCountProvider.activeInstance?.loadFromChats(serverChats);
            refreshedChats = true;
          }
          if (_isStaleSync(epoch, userId)) return;
          await CommunityService.getCommunities();
        } catch (e) {
          debugPrint('SyncService: too_long getChats refresh failed: $e');
        }
        if (refreshedChats && !_isStaleSync(epoch, userId)) {
          await _db.setLastKnownUsn(userId, maxUsn);
        }
        return;
      }

      for (final event in events) {
        if (_isStaleSync(epoch, userId)) return;
        if (event is Map<String, dynamic>) {
          await _applyEvent(event, epoch: epoch, userId: userId);
        } else if (event is Map) {
          await _applyEvent(
            Map<String, dynamic>.from(event),
            epoch: epoch,
            userId: userId,
          );
        }
        if (_isStaleSync(epoch, userId)) return;
      }

      if (_isStaleSync(epoch, userId)) return;
      // Обновить USN
      await _db.setLastKnownUsn(userId, maxUsn);
      debugPrint(
          'SyncService: Applied ${events.length} events, new USN=$maxUsn, hasMore=$hasMore');

      // Если есть ещё события — продолжить синхронизацию
      if (hasMore && !_isStaleSync(epoch, userId)) {
        await _doDeltaSync();
      }
    } catch (e) {
      debugPrint('SyncService: Error during delta sync: $e');
    }
  }

  /// Применить одно событие обновления к локальной БД
  Future<void> _applyEvent(
    Map<String, dynamic> event, {
    required int epoch,
    required String userId,
  }) async {
    if (_isStaleSync(epoch, userId)) return;
    final eventType = event['event_type'] as String?;
    final rawPayload = event['payload'] as Map<String, dynamic>? ?? {};
    final chatId =
        event['chat_id']?.toString() ?? rawPayload['chat_id']?.toString();
    final payload = (chatId != null &&
            chatId.isNotEmpty &&
            (rawPayload['chat_id'] == null ||
                rawPayload['chat_id'].toString().isEmpty))
        ? <String, dynamic>{...rawPayload, 'chat_id': chatId}
        : rawPayload;

    switch (eventType) {
      case 'new_message':
        await _applyNewMessage(payload, epoch: epoch, userId: userId);
        break;
      case 'new_album':
        final rawMsgs = payload['messages'];
        if (rawMsgs is List) {
          for (final item in rawMsgs) {
            if (_isStaleSync(epoch, userId)) return;
            if (item is Map) {
              final m = Map<String, dynamic>.from(item);
              if (chatId != null &&
                  (m['chat_id'] == null || m['chat_id'].toString().isEmpty)) {
                m['chat_id'] = chatId;
              }
              await _applyNewMessage(m, epoch: epoch, userId: userId);
              if (_isStaleSync(epoch, userId)) return;
            }
          }
        }
        break;
      case 'edit_message':
      case 'message_edited':
        await _applyEditMessage(payload, epoch: epoch, userId: userId);
        break;
      case 'delete_message':
      case 'message_deleted':
        await _applyDeleteMessage(payload, epoch: epoch, userId: userId);
        break;
      case 'read_status':
      case 'message_read':
      case 'unread_count_updated':
        await _applyReadStatus(payload, epoch: epoch, userId: userId);
        break;
      case 'message_listened':
        final listenedMsgId = payload['message_id']?.toString();
        if (listenedMsgId != null && listenedMsgId.isNotEmpty) {
          await _db.markMessageListened(
            listenedMsgId,
            listenedAt: payload['listened_at']?.toString(),
          );
        }
        break;
      case 'message_pinned':
      case 'pin_message':
        final pinChatId = payload['chat_id']?.toString() ?? chatId;
        final rawPinId = payload['pinned_message_id'] ?? payload['message_id'];
        final pinId = rawPinId is num
            ? rawPinId.toInt()
            : int.tryParse(rawPinId?.toString() ?? '');
        final hasPinIds = payload.containsKey('pinned_message_ids');
        final pinIds = _extractSyncPinnedIds(payload['pinned_message_ids']);
        if (pinChatId != null) {
          await _db.updateChatPinnedMessageId(
            pinChatId,
            pinId,
            pinnedMessageIds: pinIds,
            updatePinnedMessageIds: hasPinIds,
          );
        }
        break;
      case 'message_unpinned':
      case 'unpin_message':
        final unpinChatId = payload['chat_id']?.toString() ?? chatId;
        final rawNextPinId = payload['pinned_message_id'];
        final nextPinId = rawNextPinId is num
            ? rawNextPinId.toInt()
            : int.tryParse(rawNextPinId?.toString() ?? '');
        final hasUnpinIds = payload.containsKey('pinned_message_ids');
        final unpinIds = _extractSyncPinnedIds(payload['pinned_message_ids']);
        if (unpinChatId != null) {
          await _db.updateChatPinnedMessageId(
            unpinChatId,
            nextPinId,
            pinnedMessageIds: unpinIds,
            updatePinnedMessageIds: hasUnpinIds,
          );
        }
        break;
      case 'new_chat':
        await _applyNewChat(payload, epoch: epoch, userId: userId);
        break;
      case 'chat_update':
      case 'chat_updated':
      case 'chat_pinned':
        await _applyChatUpdate(
          {
            if (chatId != null) 'chat_id': chatId,
            ...payload,
          },
          epoch: epoch,
          userId: userId,
        );
        break;
      case 'chat_archive_updated':
        final archiveChatId = payload['chat_id']?.toString() ?? chatId;
        final isArchived =
            payload['is_archived'] == true || payload['is_archived'] == 1;
        if (archiveChatId != null && archiveChatId.isNotEmpty) {
          await _db.setChatArchived(archiveChatId, isArchived);
          if (_isStaleSync(epoch, userId)) return;
          UnreadCountProvider.activeInstance?.setArchived(
            archiveChatId,
            isArchived,
          );
        }
        break;
      case 'chat_unread_marked':
        final rawTopicId = payload['topic_id']?.toString().trim() ?? '';
        if (rawTopicId.isNotEmpty && rawTopicId != '0') {
          break;
        }
        final markChatId = payload['chat_id']?.toString() ?? chatId;
        final isMarked = payload['is_marked_unread'] == true ||
            payload['is_marked_unread'] == 1;
        if (markChatId != null &&
            markChatId.isNotEmpty &&
            !CommunityService.isCommunityChannelId(markChatId)) {
          final existingChat = await _db.getChat(markChatId);
          if (_isStaleSync(epoch, userId)) return;
          final provider = UnreadCountProvider.activeInstance;
          if (isMarked &&
              existingChat != null &&
              existingChat.unreadCount == 0) {
            await _db.updateUnreadCount(markChatId, -1);
            if (_isStaleSync(epoch, userId)) return;
            provider?.setCount(markChatId, -1, chatType: existingChat.chatType);
          } else if (!isMarked &&
              (existingChat?.unreadCount == -1 ||
                  (provider?.isMarkedUnread(markChatId) ?? false))) {
            if (existingChat != null) {
              await _db.updateUnreadCount(markChatId, 0);
              if (_isStaleSync(epoch, userId)) return;
            }
            provider?.setCount(markChatId, 0);
          }
        }
        break;
      case 'delete_chat':
      case 'chat_deleted':
        if (chatId != null) {
          await _db.deleteChat(chatId);
          if (_isStaleSync(epoch, userId)) return;
          await _db.deleteMessagesForChat(chatId);
          if (_isStaleSync(epoch, userId)) return;
          if (CommunityService.isCommunityChannelId(chatId)) {
            CommunityService.clearChannelAllUnread(chatId);
          } else {
            UnreadCountProvider.activeInstance?.clear(chatId);
          }
          ChatInstantCache.instance.clearChat(chatId);
          NotificationService().cancelChatNotifications(chatId);
        }
        break;
      case 'history_cleared':
      case 'chat_history_cleared':
        if (chatId != null) {
          await _db.deleteMessagesForChat(chatId);
          if (_isStaleSync(epoch, userId)) return;
          await _db.updateChatPinnedMessageId(
            chatId,
            null,
            pinnedMessageIds: const [],
            updatePinnedMessageIds: true,
          );
          if (_isStaleSync(epoch, userId)) return;
          await _db.updateUnreadCount(chatId, 0);
          if (_isStaleSync(epoch, userId)) return;
          await _db.updateChatUnreadBadges(
            chatId,
            unreadMentionsCount: 0,
            unreadReactionsCount: 0,
          );
          if (_isStaleSync(epoch, userId)) return;
          await _db.refreshChatLastMessageFromDb(chatId, allowClear: true);
          if (_isStaleSync(epoch, userId)) return;
          if (CommunityService.isCommunityChannelId(chatId)) {
            CommunityService.clearChannelAllUnread(chatId);
          } else {
            UnreadCountProvider.activeInstance?.clear(chatId);
          }
          ChatInstantCache.instance.clearChat(chatId);
          NotificationService().cancelChatNotifications(chatId);
        }
        break;
      case 'unread_badges_updated':
        final badgeChatId = payload['chat_id']?.toString() ?? chatId;
        final hasTopicScope =
            payload['topic_id'] != null &&
            payload['topic_id'].toString().trim().isNotEmpty;
        if (badgeChatId != null && badgeChatId.isNotEmpty && !hasTopicScope) {
          final int? mentionsCnt = payload.containsKey('unread_mentions_count')
              ? _parseInt(payload['unread_mentions_count'])
              : null;
          final int? reactionsCnt = payload.containsKey('unread_reactions_count')
              ? _parseInt(payload['unread_reactions_count'])
              : null;
          if (mentionsCnt != null || reactionsCnt != null) {
            if (CommunityService.isCommunityChannelId(badgeChatId)) {
              CommunityService.updateChannelBadges(
                badgeChatId,
                unreadMentionsCount: mentionsCnt,
                unreadReactionsCount: reactionsCnt,
              );
            } else {
              await _db.updateChatUnreadBadges(
                badgeChatId,
                unreadMentionsCount: mentionsCnt,
                unreadReactionsCount: reactionsCnt,
              );
            }
          }
        }
        break;
      case 'notification_settings_updated':
        final scope = payload['scope']?.toString() ?? 'all';
        _scheduleNotificationSettingsRefresh(scope);
        break;
      case 'draft_updated':
        final draftChatId = payload['chat_id']?.toString() ?? chatId ?? '';
        if (draftChatId.isNotEmpty) {
          DraftService().applyServerDraftSyncEvent(
            draftChatId,
            payload['draft'],
          );
        }
        break;
      case 'message_burned':
        final burnMsgId = payload['message_id']?.toString();
        if (burnMsgId != null && burnMsgId.isNotEmpty) {
          await _db.markMessageBurned(
            burnMsgId,
            viewedAt: payload['viewed_at']?.toString(),
            expiresAt: payload['expires_at']?.toString(),
            isBurned: payload['is_burned'] == true,
          );
          if (_isStaleSync(epoch, userId)) return;
        }
        break;
      case 'chat_auto_delete_updated':
        final autoChatId = payload['chat_id']?.toString() ?? chatId;
        final rawTtl = payload['message_auto_delete_time'] ??
            payload['ttl_seconds'];
        final ttlSec = rawTtl is num
            ? rawTtl.toInt()
            : int.tryParse(rawTtl?.toString() ?? '') ?? 0;
        if (autoChatId != null && autoChatId.isNotEmpty) {
          await _db.updateChatAutoDeleteTime(autoChatId, ttlSec);
        }
        break;
      case 'chat_appearance_updated':
        final appChatId = payload['chat_id']?.toString() ?? chatId;
        final rawApp = payload['appearance'];
        if (appChatId != null && appChatId.isNotEmpty) {
          await _db.updateChatAppearanceJson(
            appChatId,
            rawApp is Map ? jsonEncode(rawApp) : null,
          );
        }
        break;
      case 'user_appearance_updated':
        final targetUserId = payload['user_id']?.toString();
        if (targetUserId != null && targetUserId.isNotEmpty) {
          PeerCustomizationCache.instance.mergeFromJson(targetUserId, payload);
          final cachedJson =
              PeerCustomizationCache.instance.getSync(targetUserId)?.toJsonString();
          await _db.updateUserCustomizationJson(targetUserId, cachedJson);
        }
        break;
      case 'folders_updated':
        unawaited(ChatFolderService().syncFromCloud());
        break;
      case 'user_blocked':
      case 'user_unblocked':
        final blockedUid = (payload['blocked_user_id'] ??
                payload['target_user_id'] ??
                payload['user_id'])
            ?.toString()
            .trim();
        final isBlocked = eventType == 'user_blocked';
        if (blockedUid != null && blockedUid.isNotEmpty) {
          ProfileInstantCache.instance.setUserBlocked(blockedUid, isBlocked);
          final privateChat = await _db.getPrivateChatWithUser(blockedUid);
          if (_isStaleSync(epoch, userId)) return;
          ChatInstantCache.instance.updatePrivatePeerState(
            blockedUid,
            chatId: privateChat?.chatId,
            isBlockedByMe: isBlocked,
          );
        }
        break;
      case 'user_profile_updated':
        final updatedUid =
            (payload['user_id'] ?? payload['id'])?.toString().trim();
        if (updatedUid != null && updatedUid.isNotEmpty) {
          final isDeleted =
              payload['is_deleted'] == true || payload['is_deleted'] == 1;
          final hasAvatar = payload.containsKey('avatar_url') || isDeleted;
          final rawAvatar = isDeleted ? '' : payload['avatar_url']?.toString();
          final rawDisplayName =
              (payload['display_name'] ?? payload['name'])?.toString().trim();
          final rawFirstName = payload['first_name']?.toString().trim();
          final rawLastName = payload['last_name']?.toString().trim();
          final rawUsername = payload['username']?.toString().trim();
          final hasUsername =
              payload.containsKey('username') && rawUsername != null;
          final hasBio = payload.containsKey('bio') || isDeleted;
          final rawBio = isDeleted ? '' : payload['bio']?.toString();

          final combinedFirstLast = [
            if (rawFirstName != null && rawFirstName.isNotEmpty) rawFirstName,
            if (rawLastName != null && rawLastName.isNotEmpty) rawLastName,
          ].join(' ').trim();
          final computedName =
              (rawDisplayName != null && rawDisplayName.isNotEmpty)
                  ? rawDisplayName
                  : (combinedFirstLast.isNotEmpty
                      ? combinedFirstLast
                      : (isDeleted ? 'Удалённый аккаунт' : ''));

          final existingProfile =
              ProfileInstantCache.instance.getUserSnapshotSync(updatedUid);
          if (isDeleted) {
            final deletedSnap = (existingProfile ??
                    CachedUserProfileSnapshot(userId: updatedUid))
                .copyWith(
              name: (rawFirstName != null && rawFirstName.isNotEmpty)
                  ? rawFirstName
                  : 'Удалённый',
              surname: (rawLastName != null && rawLastName.isNotEmpty)
                  ? rawLastName
                  : 'аккаунт',
              username: rawUsername ?? existingProfile?.username ?? '',
              bio: '',
              clearAvatarUrl: true,
              avatarUrls: const <String>[],
              isOnline: false,
              clearLastSeen: true,
              lastSeenStatus: 'long_time_ago',
            );
            ProfileInstantCache.instance.putUserSnapshot(deletedSnap);
            ProfileInstantCache.instance.updateUserAvatar(updatedUid, '');
            ProfileInstantCache.instance.updateUserPresence(
              updatedUid,
              isOnline: false,
              lastSeenUtc: null,
              lastSeenStatus: 'long_time_ago',
            );
            PresenceStore.instance.ingest(
              updatedUid,
              isOnline: false,
              lastSeen: null,
              lastSeenStatus: 'long_time_ago',
            );
          } else {
            if (hasAvatar) {
              ContactsService.applyRemoteUserAvatarUpdate(updatedUid, rawAvatar);
              ProfileInstantCache.instance.updateUserAvatar(
                updatedUid,
                rawAvatar,
              );
            }
            final contactOverride = ContactsService.getCached(updatedUid);
            final hasCustomName =
                contactOverride != null && contactOverride.hasCustomName;
            if (existingProfile != null ||
                computedName.isNotEmpty ||
                hasUsername ||
                hasBio) {
              String nextName = existingProfile?.name ?? '';
              String nextSurname = existingProfile?.surname ?? '';
              if (!hasCustomName) {
                if ((rawFirstName != null && rawFirstName.isNotEmpty) ||
                    (rawLastName != null && rawLastName.isNotEmpty)) {
                  nextName = rawFirstName ?? '';
                  nextSurname = rawLastName ?? '';
                } else if (computedName.isNotEmpty) {
                  final parts = computedName.split(RegExp(r'\s+'));
                  nextName = parts.first;
                  nextSurname =
                      parts.length > 1 ? parts.sublist(1).join(' ') : '';
                }
              }
              final updatedProfile = (existingProfile ??
                      CachedUserProfileSnapshot(userId: updatedUid))
                  .copyWith(
                name: nextName,
                surname: nextSurname,
                username: hasUsername ? rawUsername : existingProfile?.username,
                bio: hasBio ? rawBio : existingProfile?.bio,
              );
              ProfileInstantCache.instance.putUserSnapshot(updatedProfile);
            }
          }

          final effectiveName = computedName.isNotEmpty
              ? (isDeleted
                  ? computedName
                  : ContactsService.resolvePeerName(updatedUid, computedName))
              : '';
          final effectiveAvatar = isDeleted
              ? ''
              : ContactsService.resolvePeerAvatarUrl(updatedUid, rawAvatar);

          if (hasAvatar) {
            await _db.updateUserAvatarInChats(updatedUid, effectiveAvatar);
            if (_isStaleSync(epoch, userId)) return;
          }
          final privateChat = await _db.getPrivateChatWithUser(updatedUid);
          if (_isStaleSync(epoch, userId)) return;
          if (privateChat != null) {
            await _db.updateChat(
              privateChat.chatId,
              ChatsCompanion(
                name: effectiveName.isNotEmpty
                    ? Value(effectiveName)
                    : const Value.absent(),
                avatarUrl: hasAvatar
                    ? Value(
                        (effectiveAvatar != null && effectiveAvatar.isNotEmpty)
                            ? effectiveAvatar
                            : null,
                      )
                    : const Value.absent(),
                username: hasUsername
                    ? Value(rawUsername.isNotEmpty ? rawUsername : null)
                    : const Value.absent(),
                isOnline:
                    isDeleted ? const Value(false) : const Value.absent(),
                lastSeen: isDeleted ? const Value(null) : const Value.absent(),
                lastSeenStatus: isDeleted
                    ? const Value('long_time_ago')
                    : const Value.absent(),
              ),
            );
            if (_isStaleSync(epoch, userId)) return;
          }
          if (effectiveName.isNotEmpty || hasAvatar) {
            ChatInstantCache.instance.applyUserContactOverride(
              updatedUid,
              effectiveName: effectiveName.isNotEmpty ? effectiveName : null,
              effectiveAvatarUrl: hasAvatar ? (effectiveAvatar ?? '') : null,
              updateAvatar: hasAvatar,
            );
          }
          ChatInstantCache.instance.updatePrivatePeerState(
            updatedUid,
            chatId: privateChat?.chatId,
            username: hasUsername ? rawUsername : null,
            bio: hasBio ? rawBio : null,
            otherUserIsDeleted: isDeleted ? true : null,
            canSendMessages: isDeleted ? false : null,
          );
        }
        break;
      case 'contact_updated':
        await ContactsService.applyRemoteContactEvent(
          WebSocketEventType.contactUpdated,
          payload,
        );
        if (_isStaleSync(epoch, userId)) return;
        await syncInstantCachesAfterContactEvent(
          WebSocketEventType.contactUpdated,
          payload,
        );
        break;
      case 'contact_deleted':
        await ContactsService.applyRemoteContactEvent(
          WebSocketEventType.contactDeleted,
          payload,
        );
        if (_isStaleSync(epoch, userId)) return;
        await syncInstantCachesAfterContactEvent(
          WebSocketEventType.contactDeleted,
          payload,
        );
        break;
      case 'message_reaction_updated':
        final msgId = payload['message_id']?.toString();
        if (msgId != null && msgId.isNotEmpty) {
          final currentUserId =
              WebSocketService().currentUserId ?? await AuthService.getUserId();
          if (_isStaleSync(epoch, userId)) return;
          final existingMine = await _db.getMessageMyReactions(msgId);
          if (_isStaleSync(epoch, userId)) return;
          final merged = ParsedMessageReactions.mergeFromWebSocket(
            payload,
            currentUserId: currentUserId,
            existingMyReactions: existingMine,
          );
          await _db.updateMessageReactionsJson(msgId, merged.toDriftJson());
        }
        break;
      case 'chat_settings_updated':
      case 'message_views_updated':
      case 'post_comments_updated':
      case 'member_updated':
      case 'scheduled_messages_updated':
      case 'join_requests_updated':
        await ChatService.handleWebSocketEvent(
          WebSocketEvent(
            type: WebSocketEvent.fromJson({'type': eventType}).type,
            rawType: eventType ?? '',
            data: {
              if (chatId != null) 'chat_id': chatId,
              ...payload,
            },
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
          db: _db,
        );
        break;
      default:
        debugPrint('SyncService: Unknown event type: $eventType');
    }
  }

  List<int> _extractSyncPinnedIds(dynamic raw) {
    if (raw is! List) return const [];
    final ids = <int>[];
    for (final item in raw) {
      final parsed = item is num ? item.toInt() : int.tryParse(item.toString());
      if (parsed != null && parsed > 0) ids.add(parsed);
    }
    return ids;
  }

  Future<void> _applyNewMessage(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    if (_isStaleSync(epoch, userId)) return;
    final serverId =
        (payload['message_id'] ?? payload['id'])?.toString();
    final chatId = payload['chat_id']?.toString();
    if (serverId == null || chatId == null) return;

    // If this WebSocket/Sync event echoes an optimistic local message, confirm it
    // in place instead of inserting a duplicate `srv_<id>` row.
    final echoLocalId =
        (payload['local_id'] ?? payload['client_message_id'])?.toString().trim();
    if (echoLocalId != null && echoLocalId.isNotEmpty) {
      final pendingByLocal = await _db.getMessageByLocalId(echoLocalId);
      if (_isStaleSync(epoch, userId)) return;
      if (pendingByLocal != null) {
        final echoFileUrl = payload['file_url']?.toString();
        final rawPayload = payload['media_payload'];
        String? echoMediaPayloadStr;
        if (rawPayload is Map) {
          echoMediaPayloadStr = jsonEncode(Map<String, dynamic>.from(rawPayload));
        } else if (rawPayload is String && rawPayload.isNotEmpty) {
          echoMediaPayloadStr = rawPayload;
        }
        await confirmMessageSent(
          echoLocalId,
          serverId,
          remoteFileUrl: (echoFileUrl != null && echoFileUrl.isNotEmpty)
              ? echoFileUrl
              : null,
          mediaPayload: echoMediaPayloadStr,
        );
        if (_isStaleSync(epoch, userId)) return;
        if (payload['community_id'] == null &&
            !CommunityService.isCommunityChannelId(chatId)) {
          await _db.refreshChatLastMessageFromDb(chatId);
          if (_isStaleSync(epoch, userId)) return;
        }
        return;
      }
    }

    // Проверить, есть ли уже это сообщение (по serverId)
    final existing = await _db.getMessageByServerId(serverId);
    if (_isStaleSync(epoch, userId)) return;
    if (existing != null) return; // Уже есть — пропускаем

    String? entitiesStr;
    if (payload['entities'] != null) {
      if (payload['entities'] is String) {
        entitiesStr = payload['entities'] as String;
      } else {
        entitiesStr = jsonEncode(payload['entities']);
      }
    }
    String? linkPreviewOptionsStr;
    final msgType = payload['message_type']?.toString() ?? 'text';
    if (msgType == 'voice' && (payload['waveform'] != null || payload['duration'] != null)) {
      linkPreviewOptionsStr = jsonEncode({
        if (payload['waveform'] != null) 'waveform': payload['waveform'],
        if (payload['duration'] != null) 'duration': payload['duration'],
      });
    } else if (payload['link_preview_options'] != null) {
      if (payload['link_preview_options'] is String) {
        linkPreviewOptionsStr = payload['link_preview_options'] as String;
      } else {
        linkPreviewOptionsStr = jsonEncode(payload['link_preview_options']);
      }
    }
    final bool invertMedia = payload['invert_media'] == true ||
        payload['invert_media'] == 1 ||
        payload['invert_media'] == 'true';
    final String? groupedId = payload['grouped_id']?.toString();
    Map<String, dynamic> mediaPayloadMap = {};
    if (payload['media_payload'] is Map) {
      mediaPayloadMap =
          Map<String, dynamic>.from(payload['media_payload'] as Map);
    } else if (payload['media_payload'] is String &&
        (payload['media_payload'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(payload['media_payload'] as String);
        if (decoded is Map) {
          mediaPayloadMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    if (payload['reply_markup'] != null) {
      mediaPayloadMap['reply_markup'] = payload['reply_markup'];
    }
    if (payload['via_bot_id'] != null) {
      mediaPayloadMap['via_bot_id'] = payload['via_bot_id'];
    }
    if (payload['via_bot_username'] != null) {
      mediaPayloadMap['via_bot_username'] = payload['via_bot_username'];
    }
    if (payload['can_comment'] == true) {
      mediaPayloadMap['can_comment'] = true;
    }
    if (payload['is_own'] == true || payload['is_own'] == 1) {
      mediaPayloadMap['is_own'] = true;
    }
    if (payload['channel_post_id'] != null &&
        payload['channel_post_id'].toString().isNotEmpty) {
      mediaPayloadMap['channel_post_id'] =
          payload['channel_post_id'].toString();
    }
    String? nonEmptyStr(dynamic v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }
    final int? parsedTopicId = _parseNullableInt(payload['topic_id']);
    final int parsedForwardsCount = _parseInt(payload['forwards_count']);
    final String? parsedSenderChatId = nonEmptyStr(payload['sender_chat_id']);
    final String? parsedSenderChatName =
        nonEmptyStr(payload['sender_chat_name']);
    final String? parsedSenderChatAvatarUrl =
        nonEmptyStr(payload['sender_chat_avatar_url']);
    final String? mediaPayloadStr =
        mediaPayloadMap.isNotEmpty ? jsonEncode(mediaPayloadMap) : null;
    final recentRepliersList =
        RecentReplier.parseList(payload['recent_repliers']);
    final String? recentRepliersStr = recentRepliersList.isNotEmpty
        ? jsonEncode(recentRepliersList.map((r) => r.toJson()).toList())
        : null;
    final String? rawThreadRootId =
        payload['thread_root_message_id']?.toString().trim();
    final bool isThreadComment =
        rawThreadRootId != null && rawThreadRootId.isNotEmpty;

    final String? senderCustJsonStr = () {
      final raw = payload['sender_customization'];
      if (raw is Map) {
        final cust = PeerCustomization.fromJson(Map<String, dynamic>.from(raw));
        final sid = payload['sender_id']?.toString() ?? '';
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
        (payload['forwarded_from_avatar_url'] ?? payload['forward_from_avatar_url'])
            ?.toString();
    final String syncSenderId = payload['sender_id']?.toString() ?? '';
    final bool syncIsAnon = payload['is_from_anonymous_admin'] == true ||
        payload['is_from_anonymous_admin'] == 1;
    final bool syncIsMirrored =
        (payload['channel_post_id']?.toString().trim() ?? '').isNotEmpty;
    final bool syncSenderIsBot = payload['sender_is_bot'] == true ||
        payload['sender_is_bot'] == 1 ||
        payload['is_bot'] == true ||
        payload['is_bot'] == 1;
    final bool isHumanSyncSender = ContactsService.shouldResolveUserIdentity(
      syncSenderId,
      senderChatId: parsedSenderChatId,
      isAnonymousAdmin: syncIsAnon,
      isMirroredChannelPost: syncIsMirrored,
      isBot: syncSenderIsBot,
    );
    final String? resolvedSyncSenderName = isHumanSyncSender
        ? ContactsService.resolvePeerName(
            syncSenderId,
            payload['sender_name']?.toString() ?? '',
            senderChatId: parsedSenderChatId,
            isAnonymousAdmin: syncIsAnon,
            isMirroredChannelPost: syncIsMirrored,
            isBot: syncSenderIsBot,
          )
        : payload['sender_name']?.toString();
    final String? resolvedSyncSenderAvatar = isHumanSyncSender
        ? ContactsService.resolvePeerAvatarUrl(
            syncSenderId,
            payload['sender_avatar_url']?.toString(),
            senderChatId: parsedSenderChatId,
            isAnonymousAdmin: syncIsAnon,
            isMirroredChannelPost: syncIsMirrored,
            isBot: syncSenderIsBot,
          )
        : payload['sender_avatar_url']?.toString();

    final Map<String, dynamic>? replyInfoMap = payload['reply_info'] is Map
        ? Map<String, dynamic>.from(payload['reply_info'] as Map)
        : null;
    final String? syncReplyMsgId =
        (payload['reply_to_message_id'] ?? replyInfoMap?['message_id'])
            ?.toString();
    final String? syncReplySenderId =
        (payload['reply_to_sender_id'] ?? replyInfoMap?['sender_id'])
            ?.toString();
    final String? syncReplySenderChatId = nonEmptyStr(
      payload['reply_to_sender_chat_id'] ?? replyInfoMap?['sender_chat_id'],
    );
    final bool syncReplyIsAnon =
        payload['reply_to_is_from_anonymous_admin'] == true ||
            payload['reply_to_is_from_anonymous_admin'] == 1 ||
            replyInfoMap?['is_from_anonymous_admin'] == true ||
            replyInfoMap?['is_from_anonymous_admin'] == 1;
    final bool syncReplyIsChannel =
        payload['reply_to_chat_type']?.toString().trim() == 'channel';
    final bool syncReplyIsBot = payload['reply_to_sender_is_bot'] == true ||
        payload['reply_to_sender_is_bot'] == 1 ||
        replyInfoMap?['is_bot'] == true ||
        replyInfoMap?['is_bot'] == 1;
    final String? rawSyncReplySenderName =
        (payload['reply_to_sender_name'] ?? replyInfoMap?['sender_name'])
            ?.toString();
    final String? resolvedSyncReplySenderName =
        (rawSyncReplySenderName != null &&
                ContactsService.shouldResolveUserIdentity(
                  syncReplySenderId,
                  senderChatId: syncReplySenderChatId,
                  isAnonymousAdmin: syncReplyIsAnon,
                  isMirroredChannelPost: syncReplyIsChannel,
                  isBot: syncReplyIsBot,
                ))
            ? ContactsService.resolvePeerName(
                syncReplySenderId,
                rawSyncReplySenderName,
                senderChatId: syncReplySenderChatId,
                isAnonymousAdmin: syncReplyIsAnon,
                isMirroredChannelPost: syncReplyIsChannel,
                isBot: syncReplyIsBot,
              )
            : rawSyncReplySenderName;

    final String? rawSyncFwdUserId =
        nonEmptyStr(payload['forwarded_from_user_id']);
    final String? rawSyncFwdChatId =
        nonEmptyStr(payload['forwarded_from_chat_id']);
    final String? rawSyncFwdId = nonEmptyStr(payload['forward_from_id']);
    final bool syncFwdIsBot = payload['forwarded_from_is_bot'] == true ||
        payload['forwarded_from_is_bot'] == 1 ||
        payload['forward_from_is_bot'] == true ||
        payload['forward_from_is_bot'] == 1;
    String? syncFwdId;
    bool isUserSyncFwd = false;
    if (rawSyncFwdUserId != null && rawSyncFwdUserId != '0') {
      syncFwdId = rawSyncFwdUserId;
      isUserSyncFwd = true;
    } else if (rawSyncFwdChatId != null && rawSyncFwdChatId != '0') {
      syncFwdId = rawSyncFwdChatId.startsWith('chat:')
          ? rawSyncFwdChatId
          : 'chat:$rawSyncFwdChatId';
    } else if (rawSyncFwdId != null && rawSyncFwdId != '0') {
      syncFwdId = rawSyncFwdId;
      if (!rawSyncFwdId.startsWith('chat:')) {
        isUserSyncFwd = true;
      }
    }
    final String? rawSyncFwdName =
        (payload['forward_from_name'] ?? payload['forwarded_from_name'])
            ?.toString();
    final String? resolvedSyncFwdName = isUserSyncFwd && rawSyncFwdName != null
        ? ContactsService.resolvePeerName(
            syncFwdId,
            rawSyncFwdName,
            isBot: syncFwdIsBot,
          )
        : rawSyncFwdName;
    final String? resolvedSyncFwdAvatar = isUserSyncFwd
        ? ContactsService.resolvePeerAvatarUrl(
            syncFwdId,
            fwdAvatarUrl,
            isBot: syncFwdIsBot,
          )
        : fwdAvatarUrl;

    await _db.saveMessage(MessagesCompanion(
      serverId: Value(serverId),
      localId: Value(_uuid.v4()),
      chatId: Value(chatId),
      senderId: Value(syncSenderId),
      content: Value(payload['content']?.toString() ?? ''),
      messageType: Value(payload['message_type']?.toString() ?? 'text'),
      fileUrl: Value(() {
        final raw = payload['file_url']?.toString().trim();
        return (raw != null && raw.isNotEmpty) ? raw : null;
      }()),
      fileName: Value(() {
        final raw = payload['file_name']?.toString().trim();
        return (raw != null && raw.isNotEmpty) ? raw : null;
      }()),
      replyToMessageId: Value(syncReplyMsgId),
      isQuote: Value(payload['is_quote'] as bool? ?? false),
      quoteText: Value(payload['quote_text']?.toString()),
      quoteOffset: Value(payload['quote_offset'] as int? ?? 0),
      quoteLength: Value(payload['quote_length'] as int? ?? 0),
      replyToSenderId: Value(syncReplySenderId),
      replyToSenderName: Value(resolvedSyncReplySenderName),
      replyToContent: Value(
        (payload['reply_to_content'] ?? replyInfoMap?['content'])?.toString(),
      ),
      replyToMessageType: Value(
        (payload['reply_to_message_type'] ??
                replyInfoMap?['message_type'] ??
                'text')
            .toString(),
      ),
      isRead: Value(payload['is_read'] == true || payload['is_read'] == 1),
      isEdited: Value(payload['is_edited'] == true || payload['is_edited'] == 1),
      sendStatus: Value(MessageSendStatus.sent.index),
      senderName: Value(resolvedSyncSenderName),
      senderAvatarUrl: Value(resolvedSyncSenderAvatar),
      createdAt: Value(payload['created_at']?.toString() ??
          DateTime.now().toUtc().toIso8601String()),
      isForward: Value(payload['is_forward'] == true ||
          payload['is_forwarded'] == true ||
          payload['forward_from_id'] != null ||
          payload['forwarded_from_user_id'] != null ||
          payload['forwarded_from_chat_id'] != null ||
          (payload['forward_from_name'] != null &&
              payload['forward_from_name'].toString().isNotEmpty) ||
          (payload['forwarded_from_name'] != null &&
              payload['forwarded_from_name'].toString().isNotEmpty)),
      forwardFromId: Value(syncFwdId),
      forwardFromName: Value(resolvedSyncFwdName),
      forwardFromAvatarUrl: Value(resolvedSyncFwdAvatar),
      senderCustomizationJson: Value(senderCustJsonStr),
      entities: Value(entitiesStr),
      linkPreviewOptions: Value(linkPreviewOptionsStr),
      mediaPayload: Value(mediaPayloadStr),
      invertMedia: Value(invertMedia),
      isRound: Value(payload['is_round'] == true ||
          payload['message_type'] == 'round'),
      groupedId: Value(groupedId),
      viewsCount: Value(_parseInt(payload['views_count'])),
      authorSignature: Value(payload['author_signature']?.toString()),
      postAuthorId: Value(payload['post_author_id']?.toString()),
      senderRole: Value(payload['sender_role']?.toString()),
      senderAdminTitle: Value(payload['sender_admin_title']?.toString()),
      isFromAnonymousAdmin: Value(
        payload['is_from_anonymous_admin'] == true ||
            payload['is_from_anonymous_admin'] == 1,
      ),
      isSilent: Value(payload['is_silent'] == true || payload['is_silent'] == 1),
      commentsCount: Value(_parseInt(payload['comments_count'])),
      recentRepliersJson: Value(recentRepliersStr),
      threadRootMessageId: Value(isThreadComment ? rawThreadRootId : null),
      hasMediaSpoiler: Value(
        payload['has_media_spoiler'] == true ||
            payload['has_media_spoiler'] == 1 ||
            mediaPayloadMap['has_media_spoiler'] == true,
      ),
      expiresAt: Value(payload['expires_at']?.toString()),
      ttlSeconds: Value(_parseInt(payload['ttl_seconds'])),
      isViewOnce: Value(
        payload['is_view_once'] == true || payload['is_view_once'] == 1,
      ),
      viewedAt: Value(payload['viewed_at']?.toString()),
      isBurned: Value(payload['is_burned'] == true ||
          ((payload['is_view_once'] == true || payload['is_view_once'] == 1) &&
              payload['viewed_at'] != null &&
              payload['viewed_at'].toString().isNotEmpty)),
      replyToChatId: Value(payload['reply_to_chat_id']?.toString()),
      replyToChatName: Value(payload['reply_to_chat_name']?.toString()),
      replyToChatType: Value(payload['reply_to_chat_type']?.toString()),
      effectId: Value(payload['effect_id']?.toString()),
      topicId: Value(parsedTopicId),
      forwardsCount: Value(parsedForwardsCount),
      senderChatId: Value(parsedSenderChatId),
      senderChatName: Value(parsedSenderChatName),
      senderChatAvatarUrl: Value(parsedSenderChatAvatarUrl),
      savedTagsJson: payload['saved_tags'] is List
          ? Value(jsonEncode(payload['saved_tags']))
          : const Value.absent(),
    ));
    if (_isStaleSync(epoch, userId)) return;

    final isCommunityChannel =
        payload['community_id'] != null ||
        CommunityService.isCommunityChannelId(chatId);

    // Also update chat's last message if message is newer (only for standalone chats, not community channels)
    final chat = await _db.getChat(chatId);
    if (_isStaleSync(epoch, userId)) return;
    final msgCreatedAt = payload['created_at']?.toString() ?? '';
    final safeCreatedAt = msgCreatedAt.isNotEmpty
        ? msgCreatedAt
        : DateTime.now().toUtc().toIso8601String();
    final isRound = payload['is_round'] == true ||
        payload['message_type'] == 'round';
    final messageType = payload['message_type']?.toString() ?? 'text';
    final content = payload['content']?.toString() ?? '';
    final myUid = await AuthService.getUserId();
    if (_isStaleSync(epoch, userId)) return;
    final isOwnSyncMsg = payload['is_own'] == true ||
        payload['is_own'] == 1 ||
        (myUid != null && myUid.isNotEmpty && syncSenderId == myUid);
    final shouldIncUnread =
        !isOwnSyncMsg && messageType != 'system' && !isThreadComment;

    if (isCommunityChannel) {
      if (chat != null) {
        await _db.deleteChat(chatId);
        if (_isStaleSync(epoch, userId)) return;
      }
      if (shouldIncUnread && !NotificationService().isChatActive(chatId)) {
        CommunityService.incrementChannelUnread(chatId);
      }
      return;
    }

    if (chat != null) {
      bool isNewer = true;
      if (chat.lastMessageTime != null) {
        final newTime = DateTime.tryParse(safeCreatedAt);
        final oldTime = DateTime.tryParse(chat.lastMessageTime!);
        if (newTime != null && oldTime != null) {
          isNewer = newTime.isAfter(oldTime) || newTime.isAtSameMomentAs(oldTime);
        } else {
          isNewer = safeCreatedAt.compareTo(chat.lastMessageTime!) >= 0;
        }
      }
      if (isNewer) {
        final effectiveIncUnread =
            shouldIncUnread && !NotificationService().isChatActive(chatId);
        await _db.updateChatLastMessage(
          chatId: chatId,
          content: content,
          createdAt: safeCreatedAt,
          messageType: messageType,
          isRound: isRound,
          fileUrl: payload['file_url']?.toString(),
          groupedId: groupedId,
          senderId: syncSenderId.isNotEmpty ? syncSenderId : null,
          senderName: resolvedSyncSenderName,
          incrementUnread: effectiveIncUnread,
        );
        if (_isStaleSync(epoch, userId)) return;
        if (effectiveIncUnread) {
          final provider = UnreadCountProvider.activeInstance;
          if (provider != null) {
            if (provider.hasAuthoritativeCount(chatId)) {
              provider.increment(chatId);
            } else {
              final nextUnread =
                  (chat.unreadCount < 0 ? 0 : chat.unreadCount) + 1;
              provider.setCount(chatId, nextUnread, chatType: chat.chatType);
            }
          }
        }
      }
    } else if (!isThreadComment) {
      final rawType = payload['chat_type']?.toString().trim() ?? '';
      final stubChatType = rawType.isNotEmpty ? rawType : 'private';
      final effectiveIncUnread =
          shouldIncUnread && !NotificationService().isChatActive(chatId);
      final payloadOtherUid = payload['other_user_id']?.toString().trim();
      final String? safeOtherUid = stubChatType == 'private'
          ? ((payloadOtherUid != null &&
                  payloadOtherUid.isNotEmpty &&
                  payloadOtherUid != myUid)
              ? payloadOtherUid
              : (!isOwnSyncMsg &&
                      syncSenderId.isNotEmpty &&
                      syncSenderId != myUid
                  ? syncSenderId
                  : null))
          : null;
      final payloadChatName = payload['chat_name']?.toString().trim();
      final stubName = (payloadChatName != null && payloadChatName.isNotEmpty)
          ? payloadChatName
          : (stubChatType == 'private' &&
                  !isOwnSyncMsg &&
                  resolvedSyncSenderName != null &&
                  resolvedSyncSenderName.isNotEmpty
              ? resolvedSyncSenderName
              : 'Чат');
      final payloadChatAvatar = payload['chat_avatar_url']?.toString().trim();
      final String? stubAvatar =
          (payloadChatAvatar != null && payloadChatAvatar.isNotEmpty)
              ? payloadChatAvatar
              : (stubChatType == 'private' && !isOwnSyncMsg
                  ? resolvedSyncSenderAvatar
                  : null);
      // Upsert chat stub so it immediately appears in the chat list
      await _db.saveChat(ChatsCompanion(
        chatId: Value(chatId),
        chatType: Value(stubChatType),
        name: Value(stubName),
        avatarUrl: Value(stubAvatar),
        lastMessage: Value(content),
        lastMessageTime: Value(safeCreatedAt),
        lastMessageType: Value(messageType),
        lastMessageIsRound: Value(isRound),
        lastMessageFileUrl: Value(payload['file_url']?.toString()),
        lastMessageGroupedId: Value(groupedId),
        lastMessageSenderId: Value(syncSenderId.isNotEmpty ? syncSenderId : null),
        lastMessageSenderName: Value(resolvedSyncSenderName),
        otherUserId: Value(safeOtherUid),
        updatedAt: Value(safeCreatedAt),
        unreadCount: Value(effectiveIncUnread ? 1 : 0),
        showAuthorProfiles: Value(stubChatType != 'channel'),
      ));
      if (_isStaleSync(epoch, userId)) return;
      if (effectiveIncUnread &&
          !CommunityService.isCommunityChannelId(chatId)) {
        UnreadCountProvider.activeInstance?.setCount(
          chatId,
          1,
          chatType: stubChatType,
        );
      }
      _hydrateStubChatInBackground(chatId, epoch: epoch, userId: userId);
    }
  }

  void _hydrateStubChatInBackground(
    String chatId, {
    required int epoch,
    required String userId,
  }) {
    unawaited(() async {
      try {
        if (_isStaleSync(epoch, userId)) return;
        final res = await ChatService.getChat(chatId);
        if (_isStaleSync(epoch, userId)) return;
        if (res['success'] == true && res['chat'] is ChatDetails) {
          final details = res['chat'] as ChatDetails;
          final existing = await _db.getChat(chatId);
          if (_isStaleSync(epoch, userId)) return;
          if (existing == null) return;
          ChatInstantCache.instance.putChatDetails(details);
          String? peerUid;
          if (details.chatType == 'private') {
            for (final p in details.participants) {
              if (p.id.isNotEmpty && p.id != userId) {
                peerUid = p.id;
                break;
              }
            }
          }
          await _db.updateChat(
            chatId,
            ChatsCompanion(
              chatType: Value(details.chatType),
              name: Value(details.name),
              avatarUrl: Value(details.avatarUrl),
              otherUserId:
                  peerUid != null ? Value(peerUid) : const Value.absent(),
            ),
          );
        }
      } catch (_) {}
    }());
  }

  Future<void> _applyEditMessage(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    final serverId = payload['message_id']?.toString();
    if (serverId == null) return;

    String? entitiesStr;
    if (payload['entities'] != null) {
      if (payload['entities'] is String) {
        entitiesStr = payload['entities'] as String;
      } else {
        entitiesStr = jsonEncode(payload['entities']);
      }
    }

    Map<String, dynamic>? incomingMediaMap;
    if (payload['media_payload'] is Map) {
      incomingMediaMap =
          Map<String, dynamic>.from(payload['media_payload'] as Map);
    } else if (payload['media_payload'] is String &&
        (payload['media_payload'] as String).isNotEmpty) {
      try {
        final dec = jsonDecode(payload['media_payload'] as String);
        if (dec is Map) incomingMediaMap = Map<String, dynamic>.from(dec);
      } catch (_) {}
    } else if (payload['poll'] is Map) {
      incomingMediaMap = Map<String, dynamic>.from(payload['poll'] as Map);
    }

    final existingMsg = await _db.getMessageByServerId(serverId);
    if (_isStaleSync(epoch, userId)) return;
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
      replyMarkup: payload['reply_markup'],
    );
    final String? mediaPayloadStr =
        mergedMedia != null ? jsonEncode(mergedMedia) : null;

    final isPollUpdate = payload['message_type'] == 'poll' ||
        existingMsg?.messageType == 'poll';
    final bool? hasMediaSpoiler = payload.containsKey('has_media_spoiler')
        ? (payload['has_media_spoiler'] == true ||
            payload['has_media_spoiler'] == 1)
        : null;
    final bool effectiveIsEdited = payload.containsKey('is_edited')
        ? (payload['is_edited'] == true
            ? true
            : (existingMsg?.isEdited ?? false))
        : (isPollUpdate ? (existingMsg?.isEdited ?? false) : true);
    final bool? invertMedia = payload.containsKey('invert_media')
        ? (payload['invert_media'] == true || payload['invert_media'] == 1)
        : null;
    final String? editedFileUrl = payload.containsKey('file_url')
        ? payload['file_url']?.toString()
        : null;
    final String? editedFileName = payload.containsKey('file_name')
        ? payload['file_name']?.toString()
        : null;
    final String? editedMessageType = payload.containsKey('message_type')
        ? payload['message_type']?.toString()
        : null;
    await _db.updateMessageContent(
      serverId,
      payload['content']?.toString() ?? existingMsg?.content ?? '',
      entitiesStr,
      mediaPayloadStr,
      effectiveIsEdited,
      hasMediaSpoiler,
      editedFileUrl,
      editedFileName,
      editedMessageType,
      invertMedia,
    );
    if (_isStaleSync(epoch, userId)) return;
    final chatId = payload['chat_id']?.toString();
    if (chatId != null) {
      await _db.refreshChatLastMessageFromDb(chatId);
    }
  }

  Future<void> _applyDeleteMessage(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    final serverId = payload['message_id']?.toString();
    final rawBatch = payload['message_ids'];
    final ids = <String>[
      if (rawBatch is List)
        ...rawBatch.map((e) => e.toString()).where((e) => e.isNotEmpty),
      if (serverId != null && serverId.isNotEmpty) serverId,
    ];
    if (ids.isEmpty) return;
    if (ids.length == 1) {
      await _db.deleteMessage(ids.first);
    } else {
      await _db.deleteMessagesBatch(ids);
    }
    if (_isStaleSync(epoch, userId)) return;
    final chatId = payload['chat_id']?.toString();
    if (chatId != null) {
      await _db.refreshChatLastMessageFromDb(chatId, allowClear: true);
      if (_isStaleSync(epoch, userId)) return;
      ChatInstantCache.instance.removeMessages(chatId, ids);
      final updatedChat = await _db.getChat(chatId);
      if (_isStaleSync(epoch, userId)) return;
      if (updatedChat != null) {
        ChatInstantCache.instance.putChatSummaries([Chat.fromDbChat(updatedChat)]);
      }
    }
  }

  Future<void> _applyReadStatus(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    final chatId = payload['chat_id']?.toString();
    if (chatId == null) return;

    final unreadCount = _parseNullableInt(payload['unread_count']);
    final rawInboxHwm = payload['last_read_inbox_message_id'];
    final inboxHwm = rawInboxHwm is num
        ? rawInboxHwm.toInt()
        : int.tryParse(rawInboxHwm?.toString() ?? '');
    final rawOutboxHwm =
        payload['up_to_message_id'] ??
        payload['last_read_outbox_message_id'] ??
        payload['max_id'];
    final outboxHwm = rawOutboxHwm is num
        ? rawOutboxHwm.toInt()
        : int.tryParse(rawOutboxHwm?.toString() ?? '');
    final topicId = _parseNullableInt(payload['topic_id']);
    final threadRootId = _parseNullableInt(payload['thread_root_message_id']);
    final isTopicScoped = topicId != null && topicId > 0;
    final myUserId = await AuthService.getUserId() ?? '';
    if (_isStaleSync(epoch, userId)) return;

    if (outboxHwm != null && outboxHwm > 0) {
      await _db.markOutboxMessagesReadUpTo(
        chatId,
        myUserId,
        outboxHwm,
        readAt: payload['read_at']?.toString(),
        topicId: topicId,
        threadRootMessageId: threadRootId,
      );
      if (_isStaleSync(epoch, userId)) return;
    }
    if (inboxHwm != null && inboxHwm > 0) {
      await _db.markIncomingMessagesReadUpTo(
        chatId,
        myUserId.isNotEmpty ? myUserId : null,
        inboxHwm,
        topicId: topicId,
      );
      if (_isStaleSync(epoch, userId)) return;
    }
    if ((inboxHwm != null && inboxHwm > 0 && !isTopicScoped) ||
        unreadCount != null) {
      await _db.updateChatReadHwm(
        chatId,
        lastReadInboxMessageId: isTopicScoped ? null : inboxHwm,
        lastReadOutboxMessageId: isTopicScoped ? null : outboxHwm,
        unreadCount: unreadCount,
      );
      if (_isStaleSync(epoch, userId)) return;
      if (unreadCount != null) {
        if (CommunityService.isCommunityChannelId(chatId)) {
          CommunityService.incrementChannelUnread(chatId, absoluteUnread: unreadCount);
        } else {
          UnreadCountProvider.activeInstance?.setCount(chatId, unreadCount);
        }
      }
      if (unreadCount == 0) {
        if (CommunityService.isCommunityChannelId(chatId)) {
          CommunityService.updateChannelBadges(chatId, unreadMentionsCount: 0);
        } else {
          await _db.updateChatUnreadBadges(
            chatId,
            unreadMentionsCount: 0,
          );
          if (_isStaleSync(epoch, userId)) return;
        }
        NotificationService().cancelChatNotifications(chatId);
      }
    }
  }

  Future<void> _applyNewChat(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    final chatId = payload['chat_id']?.toString();
    if (chatId == null) return;

    final chatType = payload['chat_type']?.toString() ?? 'private';
    if (payload['community_id'] != null ||
        chatType == 'community_channel' ||
        CommunityService.isCommunityChannelId(chatId)) {
      return;
    }

    final existing = await _db.getChat(chatId);
    if (_isStaleSync(epoch, userId)) return;
    if (existing != null) return;
    String name = payload['name']?.toString() ?? '';
    if (name.trim().isEmpty || name.trim() == '?') {
      if (chatType == 'saved') {
        name = 'Избранное';
      } else if (chatType == 'private') {
        name = 'Пользователь';
      } else {
        name = 'Чат';
      }
    }

    final showAuthor = payload.containsKey('show_author_profiles')
        ? (payload['show_author_profiles'] == true ||
            payload['show_author_profiles'] == 1)
        : (chatType != 'channel');
    final perms = GroupDefaultPermissions.tryParse(
      payload['default_permissions'] ?? payload['chat_permissions'],
    );
    final reactions = ReactionSettings.fromChatJson(payload);
    final linkedChatId = payload['linked_chat_id']?.toString().trim();

    final otherUid = payload['other_user_id']?.toString();
    final isBot = payload['is_bot'] == true || payload['is_bot'] == 1;
    final isPrivatePeer = chatType == 'private' &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(otherUid, isBot: isBot);
    final resolvedChatName = isPrivatePeer
        ? ContactsService.resolvePeerName(otherUid, name, isBot: isBot)
        : name;
    final resolvedChatAvatar = isPrivatePeer
        ? ContactsService.resolvePeerAvatarUrl(
            otherUid,
            payload['avatar_url']?.toString(),
            isBot: isBot,
          )
        : payload['avatar_url']?.toString();

    final rawNewChatUnread = _parseNullableInt(payload['unread_count']) ?? 0;
    final newChatMarkedUnread = payload['is_marked_unread'] == true ||
        payload['is_marked_unread'] == 1;
    final effectiveNewChatUnread =
        (newChatMarkedUnread && rawNewChatUnread == 0) ? -1 : rawNewChatUnread;
    final isPinned = payload['is_pinned'] == true || payload['is_pinned'] == 1;
    final isArchived =
        payload['is_archived'] == true || payload['is_archived'] == 1;

    await _db.saveChat(ChatsCompanion(
      chatId: Value(chatId),
      chatType: Value(chatType),
      name: Value(resolvedChatName),
      avatarUrl: Value(resolvedChatAvatar),
      otherUserId: Value(otherUid),
      updatedAt: Value(payload['updated_at']?.toString() ??
          DateTime.now().toIso8601String()),
      unreadCount: Value(effectiveNewChatUnread),
      isOnline: const Value(false),
      isPinned: Value(isPinned),
      isArchived: Value(isArchived),
      showAuthorProfiles: Value(showAuthor),
      signMessages: Value(
        payload['sign_messages'] == true || payload['sign_messages'] == 1,
      ),
      linkedChatId: Value(
        (linkedChatId != null && linkedChatId.isNotEmpty) ? linkedChatId : null,
      ),
      myRole: Value(payload['my_role']?.toString()),
      hasActiveCall: Value(
        payload['has_active_call'] == true || payload['has_active_call'] == 1,
      ),
      chatPermissionsJson: perms != null
          ? Value(jsonEncode(perms.toJson()))
          : const Value.absent(),
      reactionSettingsJson: reactions != null
          ? Value(jsonEncode(reactions.toJson()))
          : const Value.absent(),
      peerCustomizationJson: Value(payload['peer_customization'] is Map
          ? jsonEncode(payload['peer_customization'])
          : payload['peer_customization']?.toString()),
      hasProtectedContent: Value(
        payload['has_protected_content'] == true ||
            payload['has_protected_content'] == 1,
      ),
      pinnedMessageIdsJson: payload['pinned_message_ids'] is List
          ? Value(jsonEncode(
              _extractSyncPinnedIds(payload['pinned_message_ids'])))
          : const Value.absent(),
    ));
    if (_isStaleSync(epoch, userId)) return;
    if (chatType != 'community') {
      if (isArchived) {
        UnreadCountProvider.activeInstance?.setArchived(chatId, true);
      }
      if (effectiveNewChatUnread != 0) {
        UnreadCountProvider.activeInstance?.setCount(
          chatId,
          effectiveNewChatUnread,
          chatType: chatType,
        );
      }
    }
  }

  Future<void> _applyChatUpdate(
    Map<String, dynamic> payload, {
    required int epoch,
    required String userId,
  }) async {
    final chatId = payload['chat_id']?.toString();
    if (chatId == null) return;

    final chat = await _db.getChat(chatId);
    if (_isStaleSync(epoch, userId)) return;
    if (chat == null) return;

    final perms = GroupDefaultPermissions.tryParse(
      payload['default_permissions'] ?? payload['chat_permissions'],
    );
    final reactions = ReactionSettings.fromChatJson(payload);
    final rawLinked = payload['linked_chat_id']?.toString().trim();

    final peerUid =
        (payload['other_user_id'] ?? chat.otherUserId)?.toString();
    final isBot = payload.containsKey('is_bot')
        ? (payload['is_bot'] == true || payload['is_bot'] == 1)
        : chat.isBot;
    final isPrivatePeer = chat.chatType == 'private' &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(peerUid, isBot: isBot);
    final resolvedName = payload.containsKey('name')
        ? (isPrivatePeer
            ? ContactsService.resolvePeerName(
                peerUid,
                payload['name'].toString(),
                isBot: isBot,
              )
            : payload['name'].toString())
        : chat.name;
    final resolvedAvatar = payload.containsKey('avatar_url')
        ? (isPrivatePeer
            ? ContactsService.resolvePeerAvatarUrl(
                peerUid,
                payload['avatar_url']?.toString(),
                isBot: isBot,
              )
            : payload['avatar_url']?.toString())
        : chat.avatarUrl;

    final parsedChatUnread = payload.containsKey('unread_count')
        ? _parseNullableInt(payload['unread_count'])
        : null;
    final parsedIsArchived = payload.containsKey('is_archived')
        ? (payload['is_archived'] == true || payload['is_archived'] == 1)
        : chat.isArchived;
    // Build companion with only updated fields
    final companion = ChatsCompanion(
      name: Value(resolvedName),
      avatarUrl: Value(resolvedAvatar),
      unreadCount: parsedChatUnread != null
          ? Value(parsedChatUnread)
          : Value(chat.unreadCount),
      isPinned: payload.containsKey('is_pinned')
          ? Value(payload['is_pinned'] == true || payload['is_pinned'] == 1)
          : Value(chat.isPinned),
      isArchived: Value(parsedIsArchived),
      updatedAt: payload.containsKey('updated_at')
          ? Value(payload['updated_at'].toString())
          : Value(chat.updatedAt),
      showAuthorProfiles: payload.containsKey('show_author_profiles')
          ? Value(
              payload['show_author_profiles'] == true ||
                  payload['show_author_profiles'] == 1,
            )
          : Value(chat.showAuthorProfiles),
      signMessages: payload.containsKey('sign_messages')
          ? Value(
              payload['sign_messages'] == true || payload['sign_messages'] == 1,
            )
          : Value(chat.signMessages),
      linkedChatId: payload.containsKey('linked_chat_id')
          ? Value((rawLinked != null && rawLinked.isNotEmpty) ? rawLinked : null)
          : Value(chat.linkedChatId),
      myRole: payload.containsKey('my_role')
          ? Value(payload['my_role']?.toString())
          : Value(chat.myRole),
      hasActiveCall: payload.containsKey('has_active_call')
          ? Value(
              payload['has_active_call'] == true ||
                  payload['has_active_call'] == 1,
            )
          : Value(chat.hasActiveCall),
      chatPermissionsJson: perms != null
          ? Value(jsonEncode(perms.toJson()))
          : Value(chat.chatPermissionsJson),
      reactionSettingsJson: reactions != null
          ? Value(jsonEncode(reactions.toJson()))
          : Value(chat.reactionSettingsJson),
      peerCustomizationJson: payload.containsKey('peer_customization')
          ? Value(payload['peer_customization'] is Map
              ? jsonEncode(payload['peer_customization'])
              : payload['peer_customization']?.toString())
          : Value(chat.peerCustomizationJson),
      hasProtectedContent: payload.containsKey('has_protected_content')
          ? Value(
              payload['has_protected_content'] == true ||
                  payload['has_protected_content'] == 1,
            )
          : Value(chat.hasProtectedContent),
      pinnedMessageIdsJson: payload.containsKey('pinned_message_ids')
          ? Value(jsonEncode(
              _extractSyncPinnedIds(payload['pinned_message_ids'])))
          : Value(chat.pinnedMessageIdsJson),
    );

    await _db.updateChat(chatId, companion);
    if (_isStaleSync(epoch, userId)) return;
    if (payload.containsKey('is_pinned')) {
      final pinnedVal =
          payload['is_pinned'] == true || payload['is_pinned'] == 1;
      final existingSnap = ChatInstantCache.instance.getSync(chatId);
      if (existingSnap?.chat != null) {
        ChatInstantCache.instance.putChatSummaries([
          existingSnap!.chat!.copyWith(isPinned: pinnedVal),
        ]);
      }
    }
    if (parsedChatUnread != null) {
      if (CommunityService.isCommunityChannelId(chatId)) {
        CommunityService.incrementChannelUnread(
          chatId,
          absoluteUnread: parsedChatUnread,
        );
      } else {
        UnreadCountProvider.activeInstance?.setCount(
          chatId,
          parsedChatUnread,
          chatType: chat.chatType,
        );
      }
    }
    if (payload.containsKey('is_archived') &&
        !CommunityService.isCommunityChannelId(chatId)) {
      UnreadCountProvider.activeInstance?.setArchived(chatId, parsedIsArchived);
    }
  }

  /// Создать локальное pending-сообщение (оптимистичный UI)
  Future<DbMessage> createPendingMessage({
    String? localIdOverride,
    required String chatId,
    required String senderId,
    required String content,
    String messageType = 'text',
    String? fileUrl,
    String? fileName,
    String? replyToMessageId,
    bool isQuote = false,
    String? quoteText,
    int quoteOffset = 0,
    int quoteLength = 0,
    String? replyToSenderId,
    String? replyToSenderName,
    String? replyToContent,
    String replyToMessageType = 'text',
    dynamic entities,
    dynamic linkPreviewOptions,
    bool invertMedia = false,
    bool isRound = false,
    List<int>? waveform,
    int? duration,
    String? groupedId,
    dynamic mediaPayload,
    bool isSilent = false,
    String? threadRootMessageId,
    bool hasMediaSpoiler = false,
    String? replyToChatId,
    String? replyToChatName,
    String? replyToChatType,
    String? effectId,
    bool isViewOnce = false,
    int ttlSeconds = 0,
    String? senderName,
    String? senderAvatarUrl,
    bool isFromAnonymousAdmin = false,
    int? topicId,
    int forwardsCount = 0,
    String? senderChatId,
    String? senderChatName,
    String? senderChatAvatarUrl,
    bool isOwn = true,
  }) async {
    final localId = (localIdOverride != null && localIdOverride.isNotEmpty)
        ? localIdOverride
        : _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    final String? entitiesStr = entities is List
        ? jsonEncode(entities.map((e) => e is MessageEntity ? e.toJson() : e).toList())
        : (entities is String ? entities : null);
    String? linkPreviewOptionsStr =
        (messageType == 'voice' || messageType == 'video' || isRound) &&
                (waveform != null || duration != null)
            ? jsonEncode({
                if (waveform != null) 'waveform': waveform,
                if (duration != null) 'duration': duration,
              })
            : (linkPreviewOptions is LinkPreviewOptions
                ? jsonEncode(linkPreviewOptions.toJson())
                : (linkPreviewOptions is Map
                    ? jsonEncode(linkPreviewOptions)
                    : (linkPreviewOptions is String ? linkPreviewOptions : null)));
    final Map<String, dynamic> pendingMediaMap = <String, dynamic>{};
    if (mediaPayload is Map) {
      pendingMediaMap.addAll(Map<String, dynamic>.from(mediaPayload));
    } else if (mediaPayload is String && mediaPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(mediaPayload);
        if (decoded is Map) {
          pendingMediaMap.addAll(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    if (waveform != null && waveform.isNotEmpty) {
      pendingMediaMap.putIfAbsent('waveform', () => waveform);
    }
    if (duration != null && duration > 0) {
      pendingMediaMap.putIfAbsent('duration', () => duration);
    }
    if (isOwn) {
      pendingMediaMap['is_own'] = true;
    }
    final String? mediaPayloadStr =
        pendingMediaMap.isNotEmpty ? jsonEncode(pendingMediaMap) : null;
    if (linkPreviewOptionsStr == null && mediaPayload != null) {
      linkPreviewOptionsStr = mediaPayload is String
          ? mediaPayload
          : jsonEncode(mediaPayload);
    }

    final pendingChat = await _db.getChat(chatId);
    final isSavedChat =
        pendingChat?.chatType == 'saved' || chatId.startsWith('saved_');
    await _db.saveMessage(MessagesCompanion(
      serverId: const Value.absent(), // Нет серверного ID пока
      localId: Value(localId),
      chatId: Value(chatId),
      senderId: Value(senderId),
      content: Value(content),
      messageType: Value(messageType),
      fileUrl: Value(fileUrl),
      fileName: Value(fileName),
      replyToMessageId: Value(replyToMessageId),
      isQuote: Value(isQuote),
      quoteText: Value(quoteText),
      quoteOffset: Value(quoteOffset),
      quoteLength: Value(quoteLength),
      replyToSenderId: Value(replyToSenderId),
      replyToSenderName: Value(replyToSenderName),
      replyToContent: Value(replyToContent),
      replyToMessageType: Value(replyToMessageType),
      isRead: Value(isSavedChat), // Only Saved Messages start read; others await peer receipt
      isEdited: const Value(false),
      sendStatus: Value(MessageSendStatus.sending.index),
      senderName: Value(senderName),
      senderAvatarUrl: Value(senderAvatarUrl),
      createdAt: Value(now),
      entities: Value(entitiesStr),
      linkPreviewOptions: Value(linkPreviewOptionsStr),
      mediaPayload: Value(mediaPayloadStr),
      invertMedia: Value(invertMedia),
      isRound: Value(isRound),
      groupedId: Value(groupedId),
      isFromAnonymousAdmin: Value(isFromAnonymousAdmin),
      isSilent: Value(isSilent),
      threadRootMessageId: Value(threadRootMessageId),
      hasMediaSpoiler: Value(hasMediaSpoiler),
      ttlSeconds: Value(ttlSeconds),
      isViewOnce: Value(isViewOnce),
      isBurned: const Value(false),
      replyToChatId: Value(replyToChatId),
      replyToChatName: Value(replyToChatName),
      replyToChatType: Value(replyToChatType),
      effectId: Value(effectId),
      topicId: Value(topicId),
      forwardsCount: Value(forwardsCount),
      senderChatId: Value(senderChatId),
      senderChatName: Value(senderChatName),
      senderChatAvatarUrl: Value(senderChatAvatarUrl),
    ));

    if (threadRootMessageId == null || threadRootMessageId.isEmpty) {
      final previewContent = content.isNotEmpty ? content : (fileName ?? '');
      await _db.updateChatLastMessage(
        chatId: chatId,
        content: previewContent,
        createdAt: now,
        messageType: messageType,
        isRound: isRound,
        fileUrl: fileUrl,
        groupedId: groupedId,
        senderId: senderId,
        senderName: senderName,
        incrementUnread: false,
      );
    }

    // Return the saved message as DbMessage
    return DbMessage(
      serverId: null,
      localId: localId,
      chatId: chatId,
      senderId: senderId,
      content: content,
      messageType: messageType,
      fileUrl: fileUrl,
      fileName: fileName,
      replyToMessageId: replyToMessageId,
      isQuote: isQuote,
      quoteText: quoteText,
      quoteOffset: quoteOffset,
      quoteLength: quoteLength,
      replyToSenderId: replyToSenderId,
      replyToSenderName: replyToSenderName,
      replyToContent: replyToContent,
      replyToMessageType: replyToMessageType,
      isRead: isSavedChat,
      isEdited: false,
      sendStatus: MessageSendStatus.sending.index,
      senderName: senderName,
      senderAvatarUrl: senderAvatarUrl,
      createdAt: now,
      isForward: false,
      forwardFromId: null,
      forwardFromName: null,
      groupedId: groupedId,
      entities: entitiesStr,
      reactions: null,
      linkPreviewOptions: linkPreviewOptionsStr,
      mediaPayload: mediaPayloadStr,
      invertMedia: invertMedia,
      isRound: isRound,
      viewsCount: 0,
      authorSignature: null,
      postAuthorId: null,
      senderRole: null,
      senderAdminTitle: null,
      isFromAnonymousAdmin: isFromAnonymousAdmin,
      isSilent: isSilent,
      commentsCount: 0,
      recentRepliersJson: null,
      threadRootMessageId: threadRootMessageId,
      hasMediaSpoiler: hasMediaSpoiler,
      expiresAt: null,
      ttlSeconds: ttlSeconds,
      isViewOnce: isViewOnce,
      viewedAt: null,
      isBurned: false,
      replyToChatId: replyToChatId,
      replyToChatName: replyToChatName,
      replyToChatType: replyToChatType,
      effectId: effectId,
      savedTagsJson: null,
      topicId: topicId,
      forwardsCount: forwardsCount,
      senderChatId: senderChatId,
      senderChatName: senderChatName,
      senderChatAvatarUrl: senderChatAvatarUrl,
    );
  }

  /// Подтвердить отправку — заменить localId на serverId
  Future<void> confirmMessageSent(String localId, String serverId,
      {String? remoteFileUrl, String? mediaPayload}) async {
    await _db.updateMessageSendStatus(
      localId,
      serverId,
      MessageSendStatus.sent.index,
      fileUrl: remoteFileUrl,
      mediaPayload: mediaPayload,
    );
  }

  /// Пометить сообщение как failed
  Future<void> markMessageFailed(String localId) async {
    await _db.updateMessageStatus(localId, MessageSendStatus.failed.index);
  }

  /// Повторить отправку failed-сообщения
  Future<void> retryFailedMessage(String localId) async {
    final epoch = _accountEpoch;
    final userId = AppDatabase.activeUserId;
    final msg = await _db.getMessageByLocalId(localId);
    if (_isStaleSync(epoch, userId)) return;
    if (msg == null || msg.sendStatus != MessageSendStatus.failed.index) return;

    if (msg.messageType != 'text' ||
        (msg.fileUrl != null && msg.fileUrl!.isNotEmpty) ||
        (msg.groupedId != null && msg.groupedId!.isNotEmpty)) {
      await MediaSendCoordinator.instance.retryMessage(localId);
      return;
    }

    await _db.updateMessageStatus(localId, MessageSendStatus.sending.index);
    if (_isStaleSync(epoch, userId)) return;

    try {
      String? remoteFileUrl = msg.fileUrl;
      Map<String, dynamic>? mediaPayload;
      List<int>? waveform;
      int? duration;
      List<MessageEntity>? entities;
      LinkPreviewOptions? linkPreviewOptions;

      if (msg.entities != null && msg.entities!.isNotEmpty) {
        try {
          final decoded = jsonDecode(msg.entities!);
          if (decoded is List) {
            entities = decoded
                .whereType<Map>()
                .map((e) => MessageEntity.fromJson(Map<String, dynamic>.from(e)))
                .toList();
          }
        } catch (_) {}
      }

      if (msg.mediaPayload != null && msg.mediaPayload!.isNotEmpty) {
        try {
          final decoded = jsonDecode(msg.mediaPayload!);
          if (decoded is Map) {
            mediaPayload = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      if (msg.linkPreviewOptions != null && msg.linkPreviewOptions!.isNotEmpty) {
        try {
          final decoded = jsonDecode(msg.linkPreviewOptions!);
          if (decoded is Map<String, dynamic>) {
            if (decoded['waveform'] is List) {
              waveform = (decoded['waveform'] as List).map((e) => (e as num).toInt()).toList();
            }
            if (decoded['duration'] is num) {
              duration = (decoded['duration'] as num).toInt();
            }
            if (decoded.containsKey('thumb_url') || decoded.containsKey('thumb_base64')) {
              mediaPayload ??= decoded;
            } else if (decoded.containsKey('is_disabled') ||
                decoded.containsKey('url') ||
                decoded.containsKey('prefer_small_media') ||
                decoded.containsKey('prefer_large_media') ||
                decoded.containsKey('show_above_text')) {
              linkPreviewOptions = LinkPreviewOptions.fromJson(decoded);
            }
          }
        } catch (_) {}
      }

      File? uploadedLocalFile;
      if (remoteFileUrl != null &&
          remoteFileUrl.isNotEmpty &&
          !remoteFileUrl.startsWith('http://') &&
          !remoteFileUrl.startsWith('https://') &&
          !remoteFileUrl.startsWith('/api/')) {
        final localPath = remoteFileUrl.startsWith('file://')
            ? Uri.parse(remoteFileUrl).toFilePath()
            : remoteFileUrl;
        final localFile = File(localPath);
        final fileService = FileService();
        final uploadResult = (msg.messageType == 'voice' || msg.messageType == 'audio')
            ? await fileService.uploadFile(
                localFile,
                compressImage: false,
                overrideFileName: msg.fileName,
              )
            : await fileService.uploadFileChunked(
                localFile,
                compressImage: msg.messageType == 'image',
                overrideFileName: msg.fileName,
              );
        if (_isStaleSync(epoch, userId)) return;

        uploadedLocalFile = localFile;
        remoteFileUrl = uploadResult.url;
        mediaPayload = uploadResult.toMediaPayload();
        if ((duration == null || duration <= 0) && uploadResult.duration > 0) {
          duration = uploadResult.duration;
        }
      }

      final result = await ChatService.sendMessage(
        chatId: msg.chatId,
        content: msg.content,
        messageType: msg.messageType,
        localId: msg.localId,
        fileUrl: remoteFileUrl,
        fileName: msg.fileName,
        replyToMessageId: msg.replyToMessageId,
        replyToChatId: msg.replyToChatId,
        isQuote: msg.isQuote,
        quoteText: msg.quoteText,
        quoteOffset: msg.quoteOffset,
        quoteLength: msg.quoteLength,
        entities: entities,
        linkPreviewOptions: linkPreviewOptions,
        invertMedia: msg.invertMedia,
        isRound: msg.isRound,
        waveform: waveform,
        duration: duration,
        mediaPayload: mediaPayload,
        isSilent: msg.isSilent,
        threadRootMessageId: msg.threadRootMessageId,
        effectId: msg.effectId,
        topicId: msg.topicId,
        ttlSeconds: msg.ttlSeconds,
        isViewOnce: msg.isViewOnce,
        hasMediaSpoiler: msg.hasMediaSpoiler,
        sendAsChatId: msg.senderChatId,
        sendAsAnonymous: msg.isFromAnonymousAdmin,
      );
      if (_isStaleSync(epoch, userId)) return;

      if (result['success'] == true) {
        final sentMessage = result['message'];
        final serverId = sentMessage is Message ? sentMessage.id : null;
        final finalRemoteUrl = (sentMessage is Message &&
                sentMessage.fileUrl != null &&
                sentMessage.fileUrl!.isNotEmpty)
            ? sentMessage.fileUrl!
            : remoteFileUrl;
        final isEphemeral = msg.isViewOnce || msg.ttlSeconds > 0;
        if (!kIsWeb &&
            !isEphemeral &&
            uploadedLocalFile != null &&
            finalRemoteUrl != null &&
            finalRemoteUrl.isNotEmpty &&
            MediaCacheManager.instance.canonicalCacheKey(finalRemoteUrl) !=
                MediaCacheManager.instance.canonicalCacheKey(remoteFileUrl ?? '')) {
          await MediaCacheManager.instance.seedCacheFromFile(
            finalRemoteUrl,
            uploadedLocalFile,
            deleteSourceIfTemp: true,
          );
          if (_isStaleSync(epoch, userId)) return;
        }
        if (serverId != null && serverId.isNotEmpty) {
          await confirmMessageSent(localId, serverId, remoteFileUrl: finalRemoteUrl);
        }
      } else {
        await markMessageFailed(localId);
      }
    } catch (e) {
      debugPrint('SyncService: Retry failed: $e');
      if (_isStaleSync(epoch, userId)) return;
      await markMessageFailed(localId);
    }
  }
}
