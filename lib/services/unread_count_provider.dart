import 'dart:async';
import 'package:flutter/foundation.dart';
import 'database/app_database.dart';
import 'websocket_service.dart';
import 'chat_service.dart';
import 'community_service.dart';
import 'notification_service.dart';
import 'settings_service.dart';

/// Provider that manages unread message counts per chat.
/// It is the single source of truth for unread counts on the client.
/// Updates come from:
///   1. Server via WebSocket (unread_count_updated) — authoritative
///   2. Initial load from server API (getChats)
///   3. Optimistic local updates (increment on new_message, decrement on mark-as-read)
class UnreadCountProvider extends ChangeNotifier {
  static UnreadCountProvider? _activeInstance;
  static UnreadCountProvider? get activeInstance => _activeInstance;

  UnreadCountProvider() {
    _activeInstance = this;
  }

  final WebSocketService _wsService = WebSocketService();

  /// Map of chatId -> unreadCount
  final Map<String, int> _counts = {};

  /// Map of chatId -> chatType ('private', 'group', 'channel', ...)
  final Map<String, String> _chatTypes = {};

  /// Set of archived chatIds (excluded from main badge count to match "All" tab)
  final Set<String> _archivedChatIds = {};

  /// Set of chatIds that have received an explicit count update before full initial load
  final Set<String> _knownChatIds = {};

  /// Whether loadFromChats has been called at least once for the active session
  bool _hasLoadedInitialChats = false;

  /// Map of chatId -> reference count of mounted chat tiles showing this chat.
  /// Messages in any open chat should NOT increment unread badges.
  final Map<String, int> _openChatCounts = {};

  /// Legacy single-chat tracker fallback when setOpenChat(null) is called without chatId
  String? _lastSetOpenChatId;

  /// Stream subscription for WebSocket events
  StreamSubscription<WebSocketEvent>? _wsSubscription;
  bool _disposed = false;

  static int _normalizeCount(int count) =>
      count == -1 ? -1 : (count < 0 ? 0 : count);

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Whether initial chat unread counts have been hydrated from Drift/server.
  bool get hasLoadedInitialChats => _hasLoadedInitialChats;

  /// Whether the provider has authoritative count data for [chatId]
  bool hasAuthoritativeCount(String chatId) => chatId.startsWith('community_')
      ? _knownChatIds.contains(chatId)
      : (_hasLoadedInitialChats || _knownChatIds.contains(chatId));

  /// Get unread count for a specific chat
  int getCount(String chatId) => _counts[chatId] ?? 0;

  /// Known chat type for [chatId] if loaded
  String? getChatType(String chatId) => _chatTypes[chatId];

  /// Check whether a chat is currently open in any tile
  bool isChatOpen(String chatId) => (_openChatCounts[chatId] ?? 0) > 0;

  /// Check whether a chat is manually marked as unread
  bool isMarkedUnread(String chatId) => _counts[chatId] == -1;

  /// Check whether a chat has unread messages or is marked as unread
  bool hasUnread(String chatId) => (_counts[chatId] ?? 0) > 0 || _counts[chatId] == -1;

  /// Get total unread count across all chats (marked unread chats count as +1)
  int get totalUnread => _counts.values.fold(
        0,
        (sum, count) => sum + (count == -1 ? 1 : (count > 0 ? count : 0)),
      );

  /// Compute badge count honoring badge visibility, messages vs chats mode,
  /// muted chats, and archived-chat exclusion (matching the "All" tab).
  int getBadgeCount({
    required bool badgeEnabled,
    required BadgeMode badgeMode,
    required bool includeMutedChats,
    bool includeArchivedChats = false,
    bool Function(String chatId, String? chatType)? isMutedResolver,
  }) {
    if (!badgeEnabled) return 0;
    int total = 0;
    _counts.forEach((chatId, count) {
      if (count <= 0 && count != -1) return;
      if (!includeArchivedChats && _archivedChatIds.contains(chatId)) return;
      if (!includeMutedChats && (isMutedResolver?.call(chatId, _chatTypes[chatId]) ?? false)) {
        return;
      }
      if (badgeMode == BadgeMode.chats) {
        total += 1;
      } else {
        total += (count == -1 ? 1 : count);
      }
    });
    return total;
  }

  /// Whether [chatId] is currently tracked as archived.
  bool isArchived(String chatId) => _archivedChatIds.contains(chatId);

  /// Updates the archived flag for [chatId] so badge totals stay consistent.
  void setArchived(String chatId, bool archived) {
    if (chatId.isEmpty) return;
    final changed = archived
        ? _archivedChatIds.add(chatId)
        : _archivedChatIds.remove(chatId);
    if (changed) {
      _safeNotify();
    }
  }

  /// Get unread count for a specific folder/tab filter, optionally honoring
  /// muted-chat filtering and badge mode (`chats` vs `messages`).
  int getUnreadChatCountForFilter(
    bool Function(String chatId, String chatType) matchesFilter, {
    bool includeMutedChats = true,
    BadgeMode badgeMode = BadgeMode.chats,
    bool Function(String chatId, String? chatType)? isMutedResolver,
  }) {
    int count = 0;
    _counts.forEach((chatId, unreadCount) {
      if (unreadCount <= 0 && unreadCount != -1) return;
      final cType = _chatTypes[chatId] ?? 'private';
      if (!matchesFilter(chatId, cType)) return;
      if (!includeMutedChats && (isMutedResolver?.call(chatId, cType) ?? false)) {
        return;
      }
      if (badgeMode == BadgeMode.messages) {
        count += unreadCount == -1 ? 1 : unreadCount;
      } else {
        count += 1;
      }
    });
    return count;
  }

  /// Register a chat as open in a tile/screen.
  /// Only transitions 0 -> 1 register with [NotificationService] so refcounts stay balanced.
  void openChat(String chatId) {
    if (chatId.isEmpty) return;
    final prev = _openChatCounts[chatId] ?? 0;
    _openChatCounts[chatId] = prev + 1;
    _lastSetOpenChatId = chatId;
    if (prev == 0) {
      NotificationService().addActiveChat(chatId);
    }
  }

  /// Unregister a chat when its tile/screen is closed or disposed.
  void closeChat(String chatId) {
    if (chatId.isEmpty) return;
    final current = _openChatCounts[chatId] ?? 0;
    if (current <= 0) return;
    if (current == 1) {
      _openChatCounts.remove(chatId);
      NotificationService().removeActiveChat(chatId);
    } else {
      _openChatCounts[chatId] = current - 1;
    }
    if (_lastSetOpenChatId == chatId && !_openChatCounts.containsKey(chatId)) {
      _lastSetOpenChatId = _openChatCounts.keys.lastOrNull;
    }
  }

  /// Set currently open chat (compatible with both single-screen and multi-tile callers)
  void setOpenChat(String? chatId, {String? previousChatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      openChat(chatId);
    } else {
      final toClose = previousChatId ?? _lastSetOpenChatId;
      if (toClose != null) {
        closeChat(toClose);
      }
    }
  }

  /// Initialize: load counts from server and subscribe to WebSocket
  Future<void> initialize() async {
    await _wsSubscription?.cancel();
    _wsService.unsubscribe(WebSocketEventType.unreadCountUpdated, _onUnreadCountUpdated);
    _wsService.unsubscribe(WebSocketEventType.newMessage, _onNewMessage);
    _wsService.unsubscribe(WebSocketEventType.chatUnreadMarked, _onChatUnreadMarked);
    _wsService.unsubscribe(WebSocketEventType.chatArchiveUpdated, _onChatArchiveUpdated);
    _wsService.unsubscribe(WebSocketEventType.chatDeleted, _onChatDeletedOrCleared);
    _wsService.unsubscribe(WebSocketEventType.chatHistoryCleared, _onChatDeletedOrCleared);
    // Subscribe to WebSocket events
    _wsSubscription = _wsService.eventStream.listen(_handleWebSocketEvent);
    _wsService.subscribe(WebSocketEventType.unreadCountUpdated, _onUnreadCountUpdated);
    _wsService.subscribe(WebSocketEventType.newMessage, _onNewMessage);
    _wsService.subscribe(WebSocketEventType.chatUnreadMarked, _onChatUnreadMarked);
    _wsService.subscribe(WebSocketEventType.chatArchiveUpdated, _onChatArchiveUpdated);
    _wsService.subscribe(WebSocketEventType.chatDeleted, _onChatDeletedOrCleared);
    _wsService.subscribe(WebSocketEventType.chatHistoryCleared, _onChatDeletedOrCleared);
  }

  /// Load counts from the server (getChats API returns unread_count per chat)
  void loadFromChats(List<Chat> chats) {
    // Preserve synthetic community_<id> entries (managed by CommunityService / MainScreen)
    // so concurrent _loadChats() never wipes community badges or persisted -1 markers.
    final preservedCounts = <String, int>{};
    final preservedTypes = <String, String>{};
    for (final entry in _counts.entries) {
      if (entry.key.startsWith('community_')) {
        preservedCounts[entry.key] = entry.value;
        preservedTypes[entry.key] = _chatTypes[entry.key] ?? 'community';
      }
    }
    _counts.clear();
    _chatTypes.clear();
    _archivedChatIds.clear();
    _knownChatIds.clear();
    _hasLoadedInitialChats = true;
    _counts.addAll(preservedCounts);
    _chatTypes.addAll(preservedTypes);
    _knownChatIds.addAll(preservedCounts.keys);
    for (final chat in chats) {
      if (CommunityService.isCommunityChannelId(chat.id)) continue;
      _knownChatIds.add(chat.id);
      _chatTypes[chat.id] = chat.chatType;
      if (chat.isArchived) {
        _archivedChatIds.add(chat.id);
      }
      if (chat.unreadCount > 0 || chat.unreadCount == -1) {
        _counts[chat.id] = chat.unreadCount;
      } else {
        _counts.remove(chat.id);
      }
    }
    _safeNotify();
  }

  /// Reset in-memory unread counts when switching accounts
  void clearForAccountSwitch() {
    _counts.clear();
    _chatTypes.clear();
    _archivedChatIds.clear();
    _knownChatIds.clear();
    _hasLoadedInitialChats = false;
    _openChatCounts.clear();
    _lastSetOpenChatId = null;
    NotificationService().clearAllActiveChats();
    _safeNotify();
  }

  /// Set count for a specific chat (from server response)
  void setCount(String chatId, int count, {String? chatType}) {
    if (chatId.isEmpty || CommunityService.isCommunityChannelId(chatId)) return;
    final safeCount = _normalizeCount(count);
    final prevCount = _counts[chatId] ?? 0;
    _knownChatIds.add(chatId);
    if (chatType != null && chatType.isNotEmpty) {
      _chatTypes[chatId] = chatType;
    } else if (chatId.startsWith('community_')) {
      _chatTypes[chatId] = 'community';
    }
    if (safeCount == 0) {
      _counts.remove(chatId);
      if (prevCount != 0) {
        NotificationService().cancelChatNotifications(chatId);
      }
    } else {
      _counts[chatId] = safeCount;
    }
    _persistCountToDb(chatId, safeCount);
    _safeNotify();
  }

  /// Optimistically increment unread count for a chat (when new message arrives)
  void increment(String chatId) {
    // Don't increment if user is actively viewing this chat in foreground or for raw community channel IDs
    if (chatId.isEmpty ||
        (isChatOpen(chatId) && NotificationService().isAppInForeground) ||
        CommunityService.isCommunityChannelId(chatId)) {
      return;
    }
    _knownChatIds.add(chatId);
    final current = _counts[chatId] ?? 0;
    final nextCount = current == -1 ? 1 : current + 1;
    _counts[chatId] = nextCount;
    _persistCountToDb(chatId, nextCount);
    _safeNotify();
  }

  /// Optimistically decrement unread count for a chat (when messages marked as read)
  void decrement(String chatId, int count) {
    if (chatId.isEmpty ||
        count <= 0 ||
        CommunityService.isCommunityChannelId(chatId)) {
      return;
    }
    _knownChatIds.add(chatId);
    final current = _counts[chatId] ?? 0;
    if (current == -1) {
      _counts.remove(chatId);
      _persistCountToDb(chatId, 0);
      NotificationService().cancelChatNotifications(chatId);
      _safeNotify();
      return;
    }
    if (current <= 0) {
      _counts.remove(chatId);
      _persistCountToDb(chatId, 0);
      _safeNotify();
      return;
    }
    final newCount = (current - count).clamp(0, current);
    if (newCount == 0) {
      _counts.remove(chatId);
      NotificationService().cancelChatNotifications(chatId);
    } else {
      _counts[chatId] = newCount;
    }
    _persistCountToDb(chatId, newCount);
    _safeNotify();
  }

  /// Clear unread count for a chat (optimistically)
  void clear(String chatId) {
    if (chatId.isEmpty || CommunityService.isCommunityChannelId(chatId)) return;
    _knownChatIds.add(chatId);
    _counts.remove(chatId);
    _persistCountToDb(chatId, 0);
    NotificationService().cancelChatNotifications(chatId);
    _safeNotify();
  }

  /// Removes a synthetic `community_<id>` entry completely from unread tracking
  /// without writing back to Drift (used when a community is deleted/left).
  void removeCommunity(String communityChatId) {
    if (communityChatId.isEmpty) return;
    final removedCount = _counts.remove(communityChatId) != null;
    final removedType = _chatTypes.remove(communityChatId) != null;
    final removedKnown = _knownChatIds.remove(communityChatId);
    NotificationService().cancelChatNotifications(communityChatId);
    if (removedCount || removedType || removedKnown) {
      _safeNotify();
    }
  }

  /// Removes any `community_*` entries not present in [activeCommunityChatIds],
  /// preventing ghost unread badges when communities are deleted, left, or removed.
  void pruneStaleCommunities(Set<String> activeCommunityChatIds) {
    final staleKeys = <String>{
      ..._counts.keys.where(
        (k) => k.startsWith('community_') && !activeCommunityChatIds.contains(k),
      ),
      ..._chatTypes.keys.where(
        (k) => k.startsWith('community_') && !activeCommunityChatIds.contains(k),
      ),
      ..._knownChatIds.where(
        (k) => k.startsWith('community_') && !activeCommunityChatIds.contains(k),
      ),
    };
    if (staleKeys.isEmpty) return;
    for (final key in staleKeys) {
      _counts.remove(key);
      _chatTypes.remove(key);
      _archivedChatIds.remove(key);
      _knownChatIds.remove(key);
      NotificationService().cancelChatNotifications(key);
    }
    _safeNotify();
  }

  /// Removes raw community channel IDs that may have entered [_counts] during a
  /// cold-start race before [CommunityService] finished hydrating its channel cache.
  void pruneCommunityChannelIds(Set<String> channelIds) {
    if (channelIds.isEmpty) return;
    bool changed = false;
    for (final id in channelIds) {
      if (_counts.remove(id) != null) changed = true;
      if (_chatTypes.remove(id) != null) changed = true;
      if (_archivedChatIds.remove(id)) changed = true;
      if (_knownChatIds.remove(id)) changed = true;
    }
    if (changed) {
      _safeNotify();
    }
  }

  /// Handle WebSocket events
  void _handleWebSocketEvent(WebSocketEvent event) {
    // General handler — specific events are handled via subscribe()
  }

  /// Handle unread_count_updated from server — AUTHORITATIVE source
  void _onUnreadCountUpdated(WebSocketEvent event) {
    final chatId = event.data['chat_id']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    // Individual community channel unread counts are aggregated into `community_<id>`
    // so tracking raw channel IDs here would double-count them in total badges.
    if (CommunityService.isCommunityChannelId(chatId)) return;
    final rawCount = event.data['unread_count'];
    final unreadCount = _normalizeCount(
      rawCount is num ? rawCount.toInt() : (int.tryParse(rawCount?.toString() ?? '') ?? 0),
    );

    _knownChatIds.add(chatId);
    if (unreadCount == 0) {
      _counts.remove(chatId);
      NotificationService().cancelChatNotifications(chatId);
    } else {
      _counts[chatId] = unreadCount;
    }
    _persistCountToDb(chatId, unreadCount);
    _safeNotify();
  }

  /// Handle new_message — authoritative count is managed by unread_count_updated event
  void _onNewMessage(WebSocketEvent event) {
    final chatId = event.data['chat_id']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    if (CommunityService.isCommunityChannelId(chatId)) return;

    // If payload contains authoritative unread_count, apply it.
    // Do NOT blindly increment here, as the server broadcasts unread_count_updated
    // with the exact count from PostgreSQL on every new message.
    if (event.data.containsKey('unread_count') && event.data['unread_count'] is num) {
      final unreadCount = _normalizeCount((event.data['unread_count'] as num).toInt());
      // Preserve manual "marked unread" (-1) if a zero count arrives from new_message.
      if (unreadCount == 0 && _counts[chatId] == -1) return;
      _knownChatIds.add(chatId);
      if (unreadCount == 0) {
        _counts.remove(chatId);
      } else {
        _counts[chatId] = unreadCount;
      }
      _persistCountToDb(chatId, unreadCount);
      _safeNotify();
    }
  }

  void _onChatArchiveUpdated(WebSocketEvent event) {
    final chatId =
        event.data['chat_id']?.toString() ?? event.data['id']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    final archived =
        event.data['is_archived'] == true || event.data['is_archived'] == 1;
    setArchived(chatId, archived);
  }

  void _onChatDeletedOrCleared(WebSocketEvent event) {
    final chatId =
        event.data['chat_id']?.toString() ?? event.data['id']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    final existed = _counts.remove(chatId) != null;
    if (event.type == WebSocketEventType.chatDeleted) {
      _chatTypes.remove(chatId);
      _archivedChatIds.remove(chatId);
    }
    NotificationService().cancelChatNotifications(chatId);
    if (existed) {
      _safeNotify();
    }
  }

  void _onChatUnreadMarked(WebSocketEvent event) {
    final rawTopicId = event.data['topic_id']?.toString().trim() ?? '';
    if (rawTopicId.isNotEmpty && rawTopicId != '0') {
      // Topic-scoped unread mark must never mutate the chat-wide manual unread marker.
      return;
    }
    final chatId = event.data['chat_id']?.toString();
    if (chatId == null ||
        chatId.isEmpty ||
        CommunityService.isCommunityChannelId(chatId)) {
      return;
    }
    final marked = event.data['is_marked_unread'] == true ||
        event.data['is_marked_unread'] == 1;
    final current = _counts[chatId] ?? 0;
    if (marked) {
      if (current == 0) {
        _knownChatIds.add(chatId);
        _counts[chatId] = -1;
        _persistCountToDb(chatId, -1);
        _safeNotify();
      }
    } else if (current == -1) {
      _knownChatIds.add(chatId);
      _counts.remove(chatId);
      _persistCountToDb(chatId, 0);
      NotificationService().cancelChatNotifications(chatId);
      _safeNotify();
    }
  }

  void _persistCountToDb(String chatId, int count) {
    try {
      AppDatabase().updateUnreadCount(chatId, count).catchError((_) {});
    } catch (_) {}
  }

  /// Sync counts from server on reconnect (reload chats)
  Future<void> syncFromServer() async {
    try {
      final result = await ChatService.getChats();
      if (result['success'] == true) {
        final chats = result['chats'] as List<Chat>;
        loadFromChats(chats);
      }
    } catch (e) {
      debugPrint('UnreadCountProvider: Failed to sync from server: $e');
    }
  }

  @override
  void dispose() {
    if (identical(_activeInstance, this)) {
      _activeInstance = null;
    }
    _disposed = true;
    _wsSubscription?.cancel();
    _wsService.unsubscribe(WebSocketEventType.unreadCountUpdated, _onUnreadCountUpdated);
    _wsService.unsubscribe(WebSocketEventType.newMessage, _onNewMessage);
    _wsService.unsubscribe(WebSocketEventType.chatUnreadMarked, _onChatUnreadMarked);
    _wsService.unsubscribe(WebSocketEventType.chatArchiveUpdated, _onChatArchiveUpdated);
    _wsService.unsubscribe(WebSocketEventType.chatDeleted, _onChatDeletedOrCleared);
    _wsService.unsubscribe(WebSocketEventType.chatHistoryCleared, _onChatDeletedOrCleared);
    super.dispose();
  }
}
