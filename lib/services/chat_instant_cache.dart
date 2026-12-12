import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_service.dart';
import 'chat_service.dart';
import 'database/app_database.dart';
import 'dm_parity_service.dart';

/// Instant synchronous snapshot for zero-jank Frame-0 rendering when opening a chat.
class ChatInstantSnapshot {
  final String chatId;
  final Chat? chat;
  final List<Message>? messages;
  final ChatDetails? chatDetails;
  final List<Message>? pinnedMessages;
  final ChatAppearanceConfig? appearance;
  final double? keyboardHeight;
  final double? inputHeight;

  // Lightweight persistent chrome metadata (restored from SharedPreferences on cold boot)
  final bool? isBot;
  final bool? isVerified;
  final String? username;
  final String? bio;
  final String? myRole;
  final bool? isMember;
  final int? memberCount;
  final int? subscriberCount;
  final LinkedChatSummary? linkedChat;
  final int? pinnedMessagesCount;
  final int? messageAutoDeleteTime;
  final bool? hasProtectedContent;
  final bool? otherUserIsDeleted;
  final bool? isBlockedByMe;
  final bool? canSendMessages;

  const ChatInstantSnapshot({
    required this.chatId,
    this.chat,
    this.messages,
    this.chatDetails,
    this.pinnedMessages,
    this.appearance,
    this.keyboardHeight,
    this.inputHeight,
    this.isBot,
    this.isVerified,
    this.username,
    this.bio,
    this.myRole,
    this.isMember,
    this.memberCount,
    this.subscriberCount,
    this.linkedChat,
    this.pinnedMessagesCount,
    this.messageAutoDeleteTime,
    this.hasProtectedContent,
    this.otherUserIsDeleted,
    this.isBlockedByMe,
    this.canSendMessages,
  });

  bool get hasMessages => messages != null && messages!.isNotEmpty;

  bool get _chatDetailsExplicitlyEmptyPins =>
      chatDetails != null &&
      chatDetails!.pinnedMessage == null &&
      (chatDetails!.pinnedMessageId == null ||
          chatDetails!.pinnedMessageId! <= 0) &&
      chatDetails!.pinnedMessageIds.isEmpty;

  Message? get effectivePinnedMessage {
    if (pinnedMessages != null) {
      if (pinnedMessages!.isEmpty) return null;
      final first = pinnedMessages!.first;
      if (chatDetails != null) {
        if (_chatDetailsExplicitlyEmptyPins) return null;
        final firstId = int.tryParse(first.id);
        var matchesChatDetails = true;
        if (chatDetails!.pinnedMessageIds.isNotEmpty) {
          if (firstId == null ||
              !chatDetails!.pinnedMessageIds.contains(firstId)) {
            matchesChatDetails = false;
          }
        } else {
          final detailSingle = chatDetails!.pinnedMessageId;
          if (detailSingle != null &&
              detailSingle > 0 &&
              firstId != detailSingle) {
            matchesChatDetails = false;
          }
        }
        if (!matchesChatDetails) {
          if (chatDetails?.pinnedMessage != null) {
            return chatDetails!.pinnedMessage;
          }
          return null;
        }
      }
      return first;
    }
    if (chatDetails?.pinnedMessage != null) return chatDetails!.pinnedMessage;
    if (_chatDetailsExplicitlyEmptyPins) return null;
    final chatPinned = chat?.pinnedMessage;
    if (chatPinned != null && chatDetails != null) {
      final topExpectedId = chatDetails!.pinnedMessageIds.isNotEmpty
          ? chatDetails!.pinnedMessageIds.first
          : (chatDetails!.pinnedMessageId != null &&
                  chatDetails!.pinnedMessageId! > 0
              ? chatDetails!.pinnedMessageId
              : null);
      final chatPinnedId = int.tryParse(chatPinned.id);
      if (topExpectedId != null && chatPinnedId != topExpectedId) {
        return null;
      }
      if (chatDetails!.pinnedMessageIds.isNotEmpty &&
          (chatPinnedId == null ||
              !chatDetails!.pinnedMessageIds.contains(chatPinnedId))) {
        return null;
      }
    }
    return chatPinned;
  }

  List<int> get effectivePinnedIds {
    if (pinnedMessages != null) {
      if (pinnedMessages!.isEmpty) return const <int>[];
      final derived = pinnedMessages!
          .map((m) => int.tryParse(m.id))
          .whereType<int>()
          .where((id) => id > 0)
          .toList();
      if (chatDetails != null &&
          chatDetails!.pinnedMessageIds.length > derived.length &&
          pinnedMessagesCount != null &&
          pinnedMessagesCount! >= chatDetails!.pinnedMessageIds.length) {
        final detailSet = chatDetails!.pinnedMessageIds.toSet();
        if (derived.isNotEmpty && derived.every(detailSet.contains)) {
          return chatDetails!.pinnedMessageIds;
        }
      }
      return derived;
    }
    if (chatDetails != null) {
      if (chatDetails!.pinnedMessageIds.isNotEmpty) {
        return chatDetails!.pinnedMessageIds;
      }
      final detailSingle = chatDetails!.pinnedMessageId;
      if (detailSingle != null && detailSingle > 0) return <int>[detailSingle];
      return const <int>[];
    }
    if (chat != null && chat!.pinnedMessageIds.isNotEmpty) {
      return chat!.pinnedMessageIds;
    }
    final single = chat?.pinnedMessageId;
    if (single != null && single > 0) return <int>[single];
    return const <int>[];
  }

  int get effectivePinnedCount {
    if (pinnedMessages != null) {
      if (pinnedMessages!.isEmpty) return 0;
      if (pinnedMessagesCount != null &&
          pinnedMessagesCount! > pinnedMessages!.length) {
        return pinnedMessagesCount!;
      }
      return pinnedMessages!.length;
    }
    if (pinnedMessagesCount != null) {
      return pinnedMessagesCount!;
    }
    final ids = effectivePinnedIds;
    if (ids.isNotEmpty) return ids.length;
    return effectivePinnedMessage != null ? 1 : 0;
  }

  ChatInstantSnapshot copyWith({
    Chat? chat,
    List<Message>? messages,
    ChatDetails? chatDetails,
    List<Message>? pinnedMessages,
    bool clearPinnedMessages = false,
    ChatAppearanceConfig? appearance,
    bool clearAppearance = false,
    double? keyboardHeight,
    double? inputHeight,
    bool? isBot,
    bool? isVerified,
    String? username,
    String? bio,
    String? myRole,
    bool? isMember,
    int? memberCount,
    int? subscriberCount,
    LinkedChatSummary? linkedChat,
    int? pinnedMessagesCount,
    int? messageAutoDeleteTime,
    bool? hasProtectedContent,
    bool? otherUserIsDeleted,
    bool? isBlockedByMe,
    bool? canSendMessages,
  }) {
    return ChatInstantSnapshot(
      chatId: chatId,
      chat: chat ?? this.chat,
      messages: messages ?? this.messages,
      chatDetails: chatDetails ?? this.chatDetails,
      pinnedMessages:
          clearPinnedMessages ? null : (pinnedMessages ?? this.pinnedMessages),
      appearance: clearAppearance ? null : (appearance ?? this.appearance),
      keyboardHeight: keyboardHeight ?? this.keyboardHeight,
      inputHeight: inputHeight ?? this.inputHeight,
      isBot: isBot ?? this.isBot,
      isVerified: isVerified ?? this.isVerified,
      username: username ?? this.username,
      bio: bio ?? this.bio,
      myRole: myRole ?? this.myRole,
      isMember: isMember ?? this.isMember,
      memberCount: memberCount ?? this.memberCount,
      subscriberCount: subscriberCount ?? this.subscriberCount,
      linkedChat: linkedChat ?? this.linkedChat,
      pinnedMessagesCount: pinnedMessagesCount ?? this.pinnedMessagesCount,
      messageAutoDeleteTime:
          messageAutoDeleteTime ?? this.messageAutoDeleteTime,
      hasProtectedContent: hasProtectedContent ?? this.hasProtectedContent,
      otherUserIsDeleted: otherUserIsDeleted ?? this.otherUserIsDeleted,
      isBlockedByMe: isBlockedByMe ?? this.isBlockedByMe,
      canSendMessages: canSendMessages ?? this.canSendMessages,
    );
  }
}

/// Process-wide synchronous RAM cache backed by Drift & SharedPreferences.
///
/// Populated during `main()` startup and as chats/messages flow through
/// [MainScreen], WebSocket events, and chat screens, allowing `initState()` in
/// [PrivateChatScreen], [GroupChatScreen], and [ChannelScreen] to render the
/// exact final Frame-0 structure without loading spinners or post-open shifts.
class ChatInstantCache {
  ChatInstantCache._();
  static final ChatInstantCache instance = ChatInstantCache._();

  static const String _legacyMetaPrefix = 'instant_chat_meta_v1_';
  static const String _legacyAppearancePrefix = 'instant_chat_appearance_v1_';
  static const String _legacyInputHeightPrefix = 'instant_chat_input_h_v1_';
  static const int _maxCachedMessagesPerChat = 50;

  static String _metaPrefixFor(String uid) => 'instant_chat_meta_v2_${uid}_';
  static String _appearancePrefixFor(String uid) =>
      'instant_chat_appearance_v2_${uid}_';
  static String _inputHeightPrefixFor(String uid) =>
      'instant_chat_input_h_v2_${uid}_';

  static bool _reactionMapsEqual(Map<String, int> a, Map<String, int> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static bool _reactionSetsEqual(Set<String> a, Set<String> b) {
    if (a.length != b.length) return false;
    for (final item in a) {
      if (!b.contains(item)) return false;
    }
    return true;
  }

  /// Shallow structural comparison of two ordered message lists to avoid
  /// redundant `setState` rebuilds after Frame-0 cache hydration.
  static bool messagesEqual(List<Message> a, List<Message> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      final ma = a[i];
      final mb = b[i];
      if (ma.id != mb.id ||
          ma.localId != mb.localId ||
          ma.content != mb.content ||
          ma.isEdited != mb.isEdited ||
          ma.sendStatus != mb.sendStatus ||
          ma.isRead != mb.isRead ||
          ma.isListened != mb.isListened ||
          !_reactionMapsEqual(ma.reactions, mb.reactions) ||
          !_reactionSetsEqual(ma.myReactions, mb.myReactions) ||
          ma.reactionUsers.length != mb.reactionUsers.length ||
          ma.commentsCount != mb.commentsCount ||
          ma.viewsCount != mb.viewsCount) {
        return false;
      }
    }
    return true;
  }

  final Map<String, ChatInstantSnapshot> _snapshots = {};
  final Map<String, int> _persistSeq = {};
  double _globalKeyboardHeight = 280.0;
  bool _initialized = false;
  String? _activeUserId;
  int _accountEpoch = 0;

  int get accountEpoch => _accountEpoch;

  double get globalKeyboardHeight => _globalKeyboardHeight;

  int _bumpPersistSeq(String key) =>
      _persistSeq[key] = (_persistSeq[key] ?? 0) + 1;

  static ChatInstantSnapshot _mergeDiskUnderneathLive(
    ChatInstantSnapshot existing,
    ChatInstantSnapshot restored,
  ) {
    return restored.copyWith(
      chat: existing.chat,
      messages: existing.messages,
      chatDetails: existing.chatDetails,
      pinnedMessages: existing.pinnedMessages,
      pinnedMessagesCount: existing.pinnedMessagesCount,
      appearance: existing.appearance,
      inputHeight: existing.inputHeight,
      keyboardHeight: existing.keyboardHeight,
      isBot: existing.isBot,
      isVerified: existing.isVerified,
      username: existing.username,
      bio: existing.bio,
      myRole: existing.myRole,
      isMember: existing.isMember,
      memberCount: existing.memberCount,
      subscriberCount: existing.subscriberCount,
      linkedChat: existing.linkedChat,
      messageAutoDeleteTime: existing.messageAutoDeleteTime,
      hasProtectedContent: existing.hasProtectedContent,
      otherUserIsDeleted: existing.otherUserIsDeleted,
      isBlockedByMe: existing.isBlockedByMe,
      canSendMessages: existing.canSendMessages,
    );
  }

  String _resolveUserId([String? explicit]) {
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final dbUid = AppDatabase.activeUserId;
    if (dbUid.isNotEmpty && dbUid != 'default') return dbUid;
    return _activeUserId ?? 'default';
  }

  /// Loads persisted lightweight chrome metadata, appearance configs, keyboard
  /// height, and cached [BotInfo] into RAM at startup or after account switch.
  Future<void> init({String? userId}) async {
    final uid = _resolveUserId(userId);
    if (_initialized && _activeUserId == uid) return;
    if (_activeUserId != null && _activeUserId != uid) {
      _accountEpoch++;
      _snapshots.clear();
    }
    _initialized = true;
    _activeUserId = uid;
    final epoch = _accountEpoch;
    final metaPrefix = _metaPrefixFor(uid);
    final appearancePrefix = _appearancePrefixFor(uid);
    final inputHeightPrefix = _inputHeightPrefixFor(uid);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _accountEpoch ||
          _activeUserId != uid ||
          _resolveUserId() != uid) {
        return;
      }
      final kbdHeight = prefs.getDouble('keyboard_height') ??
          prefs.getDouble('cached_keyboard_height');
      if (kbdHeight != null && kbdHeight > 150 && kbdHeight < 600) {
        _globalKeyboardHeight = kbdHeight;
      }

      for (final key in prefs.getKeys()) {
        if (key.startsWith(metaPrefix)) {
          final chatId = key.substring(metaPrefix.length);
          final raw = prefs.getString(key);
          if (chatId.isEmpty || raw == null || raw.isEmpty) continue;
          final restored = _decodeMetaSnapshot(chatId, raw);
          if (restored != null) {
            final existing = _snapshots[chatId];
            _snapshots[chatId] = existing != null
                ? _mergeDiskUnderneathLive(existing, restored)
                : restored;
          }
        } else if (key.startsWith(appearancePrefix)) {
          final chatId = key.substring(appearancePrefix.length);
          final raw = prefs.getString(key);
          if (chatId.isEmpty || raw == null || raw.isEmpty) continue;
          final cfg = ChatAppearanceConfig.tryParseJsonString(raw);
          if (cfg != null) {
            final cur =
                _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
            if (cur.appearance == null) {
              _snapshots[chatId] = cur.copyWith(appearance: cfg);
            }
          }
        } else if (key.startsWith(inputHeightPrefix)) {
          final chatId = key.substring(inputHeightPrefix.length);
          final h = prefs.getDouble(key);
          if (chatId.isNotEmpty && h != null && h > 24 && h < 320) {
            final cur =
                _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
            if (cur.inputHeight == null) {
              _snapshots[chatId] = cur.copyWith(inputHeight: h);
            }
          }
        } else if (key.startsWith(BotService.persistedPrefix)) {
          final raw = prefs.getString(key);
          if (raw == null || raw.isEmpty) continue;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              final suffix = key.substring(BotService.persistedPrefix.length);
              final sepIdx = suffix.indexOf('_');
              final fallbackId =
                  sepIdx > 0 ? suffix.substring(0, sepIdx) : suffix;
              final ctxChatId =
                  sepIdx > 0 ? suffix.substring(sepIdx + 1) : null;
              final info = BotInfo.fromJson(
                Map<String, dynamic>.from(decoded),
                fallbackUserId: fallbackId,
              );
              BotService.seedBotInfoCache(info, chatId: ctxChatId);
            }
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('ChatInstantCache.init error: $e');
    }
  }

  /// Synchronous lookup guaranteed safe to call inside `State.initState()`.
  ChatInstantSnapshot? getSync(String chatId) {
    if (chatId.isEmpty) return null;
    final snap = _snapshots[chatId];
    if (snap == null) return null;
    if (snap.keyboardHeight == null) {
      return snap.copyWith(keyboardHeight: _globalKeyboardHeight);
    }
    return snap;
  }

  /// Prewarms RAM snapshots from Drift DB for top active chats.
  Future<void> prewarmFromDatabase(
    String? userId, {
    Iterable<String>? chatIds,
    int maxChats = 20,
  }) async {
    final targetUid = _resolveUserId(userId);
    final epoch = _accountEpoch;
    try {
      final db = AppDatabase(userId);
      await db.ensureInitialized();
      if (epoch != _accountEpoch || _resolveUserId() != targetUid) return;
      List<String> targetIds;
      if (chatIds != null) {
        targetIds = chatIds.where((id) => id.isNotEmpty).take(maxChats).toList();
      } else {
        final dbChats = await db.getChats();
        if (epoch != _accountEpoch || _resolveUserId() != targetUid) return;
        putChatSummaries(
          dbChats.map((c) => Chat.fromDbChat(c)).toList(),
        );
        targetIds = dbChats.take(maxChats).map((c) => c.chatId).toList();
      }

      for (final id in targetIds) {
        if (epoch != _accountEpoch || _resolveUserId() != targetUid) return;
        final existing = _snapshots[id];
        if (existing != null && existing.hasMessages) continue;
        final dbMsgs = await db.getMessages(id, limit: 35);
        if (epoch != _accountEpoch || _resolveUserId() != targetUid) return;
        if (dbMsgs.isNotEmpty) {
          final parsed = dbMsgs.map((m) => Message.fromDbMessage(m)).toList();
          putMessages(id, parsed);
        }
      }
    } catch (e) {
      debugPrint('ChatInstantCache.prewarmFromDatabase error: $e');
    }
  }

  void putChatSummaries(List<Chat> chats) {
    for (final chat in chats) {
      if (chat.id.isEmpty) continue;
      final cur = _snapshots[chat.id] ?? ChatInstantSnapshot(chatId: chat.id);
      ChatAppearanceConfig? parsedAppearance = cur.appearance;
      if (parsedAppearance == null && chat.appearance != null) {
        parsedAppearance = ChatAppearanceConfig.fromJson(chat.appearance!);
      }
      final bool useChatPeerState = chat.hasServerPeerState ||
          chat.otherUserIsDeleted ||
          chat.isBlockedByMe ||
          !chat.canSendMessages;
      final bool? nextOtherUserIsDeleted =
          useChatPeerState ? chat.otherUserIsDeleted : cur.otherUserIsDeleted;
      final bool? nextIsBlockedByMe =
          useChatPeerState ? chat.isBlockedByMe : cur.isBlockedByMe;
      final bool? nextCanSendMessages =
          useChatPeerState ? chat.canSendMessages : cur.canSendMessages;
      final effectiveChat = (!chat.hasServerPeerState &&
              (cur.otherUserIsDeleted != null ||
                  cur.isBlockedByMe != null ||
                  cur.canSendMessages != null))
          ? chat.copyWith(
              otherUserIsDeleted: nextOtherUserIsDeleted,
              isBlockedByMe: nextIsBlockedByMe,
              canSendMessages: nextCanSendMessages,
              hasServerPeerState: false,
            )
          : chat;
      final peerStateChanged = useChatPeerState &&
          (nextOtherUserIsDeleted != cur.otherUserIsDeleted ||
              nextIsBlockedByMe != cur.isBlockedByMe ||
              nextCanSendMessages != cur.canSendMessages);
      final updated = cur.copyWith(
        chat: effectiveChat,
        appearance: parsedAppearance,
        isBot: effectiveChat.isBot,
        isVerified: effectiveChat.isVerified,
        username: (effectiveChat.username != null &&
                effectiveChat.username!.isNotEmpty)
            ? effectiveChat.username
            : cur.username,
        myRole:
            (effectiveChat.myRole != null && effectiveChat.myRole!.isNotEmpty)
                ? effectiveChat.myRole
                : cur.myRole,
        isMember: effectiveChat.isMember,
        messageAutoDeleteTime: effectiveChat.messageAutoDeleteTime,
        hasProtectedContent: effectiveChat.hasProtectedContent,
        otherUserIsDeleted: nextOtherUserIsDeleted,
        isBlockedByMe: nextIsBlockedByMe,
        canSendMessages: nextCanSendMessages,
      );
      _snapshots[chat.id] = updated;
      if (peerStateChanged) {
        _persistMetaSnapshot(updated);
      }
    }
  }

  void putChatDetails(ChatDetails details) {
    if (details.id.isEmpty) return;
    final cur =
        _snapshots[details.id] ?? ChatInstantSnapshot(chatId: details.id);
    final parsedAppearance = details.appearance != null
        ? ChatAppearanceConfig.fromJson(details.appearance!)
        : cur.appearance;
    final serverHasPins = details.pinnedMessage != null ||
        (details.pinnedMessageId != null && details.pinnedMessageId! > 0) ||
        details.pinnedMessageIds.isNotEmpty;
    final topExpectedId = details.pinnedMessageIds.isNotEmpty
        ? details.pinnedMessageIds.first
        : ((details.pinnedMessageId != null && details.pinnedMessageId! > 0)
            ? details.pinnedMessageId
            : null);
    final List<Message>? pinnedList;
    final bool clearPinnedMessages;
    if (!serverHasPins) {
      pinnedList = const <Message>[];
      clearPinnedMessages = false;
    } else if (cur.pinnedMessages != null && cur.pinnedMessages!.isNotEmpty) {
      final reconciled = <Message>[];
      if (details.pinnedMessageIds.isNotEmpty) {
        final byId = <int, Message>{};
        for (final m in cur.pinnedMessages!) {
          final mid = int.tryParse(m.id);
          if (mid != null) {
            byId.putIfAbsent(mid, () => m);
          }
        }
        for (final id in details.pinnedMessageIds) {
          final matched = byId.remove(id);
          if (matched != null) {
            reconciled.add(matched);
          }
        }
      } else if (topExpectedId != null) {
        for (final m in cur.pinnedMessages!) {
          final mid = int.tryParse(m.id);
          if (mid == topExpectedId) {
            reconciled.add(m);
          }
        }
      } else {
        reconciled.addAll(cur.pinnedMessages!);
      }
      if (details.pinnedMessage != null) {
        final topPin = details.pinnedMessage!;
        reconciled.removeWhere((m) => m.id == topPin.id);
        reconciled.insert(0, topPin);
      }
      if (reconciled.isNotEmpty) {
        pinnedList = reconciled;
        clearPinnedMessages = false;
      } else {
        pinnedList = null;
        clearPinnedMessages = true;
      }
    } else if (details.pinnedMessage != null) {
      pinnedList = [details.pinnedMessage!];
      clearPinnedMessages = false;
    } else {
      pinnedList = null;
      clearPinnedMessages = cur.pinnedMessages != null;
    }
    final pinnedCount = !serverHasPins
        ? 0
        : (details.pinnedMessageIds.isNotEmpty
            ? details.pinnedMessageIds.length
            : (pinnedList != null && pinnedList.isNotEmpty
                ? pinnedList.length
                : 1));

    final updated = cur.copyWith(
      chat: cur.chat?.copyWith(
        pinnedMessage: details.pinnedMessage,
        clearPinnedMessage: !serverHasPins ||
            (details.pinnedMessage == null &&
                (cur.chat?.pinnedMessage == null ||
                    (topExpectedId != null &&
                        int.tryParse(cur.chat!.pinnedMessage!.id) !=
                            topExpectedId))),
        pinnedMessageId: details.pinnedMessageId ?? topExpectedId,
        clearPinnedMessageId: !serverHasPins,
        pinnedMessageIds: !serverHasPins
            ? const <int>[]
            : (details.pinnedMessageIds.isNotEmpty
                ? details.pinnedMessageIds
                : (topExpectedId != null
                    ? <int>[topExpectedId]
                    : cur.chat!.pinnedMessageIds)),
        otherUserIsDeleted: details.otherUserIsDeleted,
        isBlockedByMe: details.isBlockedByMe,
        canSendMessages: details.canSendMessages,
      ),
      chatDetails: details,
      pinnedMessages: pinnedList,
      clearPinnedMessages: clearPinnedMessages,
      pinnedMessagesCount: pinnedCount,
      appearance: parsedAppearance,
      isVerified: details.isVerified,
      username: details.username ?? cur.username,
      bio: details.description ?? cur.bio,
      myRole: details.myRole ?? cur.myRole,
      isMember: details.isMember,
      memberCount: details.memberCount,
      subscriberCount: details.subscriberCount,
      linkedChat: details.linkedChat ?? cur.linkedChat,
      messageAutoDeleteTime: details.messageAutoDeleteTime,
      hasProtectedContent: details.hasProtectedContent,
      otherUserIsDeleted: details.otherUserIsDeleted,
      isBlockedByMe: details.isBlockedByMe,
      canSendMessages: details.canSendMessages,
    );
    _snapshots[details.id] = updated;
    _persistMetaSnapshot(updated);
    if (parsedAppearance != null) {
      _persistAppearance(details.id, parsedAppearance);
    }
  }

  void putPrivatePeerMeta(
    String chatId, {
    bool? isBot,
    bool? isVerified,
    String? username,
    String? bio,
    bool? otherUserIsDeleted,
    bool? isBlockedByMe,
    bool? canSendMessages,
  }) {
    if (chatId.isEmpty) return;
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    final nextChat = (cur.chat != null &&
            (username != null ||
                otherUserIsDeleted != null ||
                isBlockedByMe != null ||
                canSendMessages != null))
        ? cur.chat!.copyWith(
            username: username ?? cur.chat!.username,
            otherUserIsDeleted:
                otherUserIsDeleted ?? cur.chat!.otherUserIsDeleted,
            isBlockedByMe: isBlockedByMe ?? cur.chat!.isBlockedByMe,
            canSendMessages: canSendMessages ?? cur.chat!.canSendMessages,
          )
        : cur.chat;
    final nextDetails = (cur.chatDetails != null &&
            (username != null ||
                bio != null ||
                otherUserIsDeleted != null ||
                isBlockedByMe != null ||
                canSendMessages != null))
        ? cur.chatDetails!.copyWith(
            username: username ?? cur.chatDetails!.username,
            description: bio ?? cur.chatDetails!.description,
            otherUserIsDeleted:
                otherUserIsDeleted ?? cur.chatDetails!.otherUserIsDeleted,
            isBlockedByMe: isBlockedByMe ?? cur.chatDetails!.isBlockedByMe,
            canSendMessages:
                canSendMessages ?? cur.chatDetails!.canSendMessages,
          )
        : cur.chatDetails;
    final updated = cur.copyWith(
      chat: nextChat,
      chatDetails: nextDetails,
      isBot: isBot ?? cur.isBot,
      isVerified: isVerified ?? cur.isVerified,
      username: username ?? cur.username,
      bio: bio ?? cur.bio,
      otherUserIsDeleted: otherUserIsDeleted ?? cur.otherUserIsDeleted,
      isBlockedByMe: isBlockedByMe ?? cur.isBlockedByMe,
      canSendMessages: canSendMessages ?? cur.canSendMessages,
    );
    _snapshots[chatId] = updated;
    _persistMetaSnapshot(updated);
  }

  /// Updates persisted private-peer state (`username`, `bio`, `otherUserIsDeleted`,
  /// `isBlockedByMe`, `canSendMessages`) for any cached private chat matching
  /// [userId] (and optionally an explicit [chatId] resolved from Drift).
  void updatePrivatePeerState(
    String userId, {
    String? chatId,
    String? username,
    String? bio,
    bool? otherUserIsDeleted,
    bool? isBlockedByMe,
    bool? canSendMessages,
  }) {
    final uid = userId.trim();
    final matchedIds = <String>{
      if (chatId != null && chatId.trim().isNotEmpty) chatId.trim(),
    };
    if (uid.isNotEmpty) {
      for (final entry in _snapshots.entries) {
        final c = entry.value.chat;
        if (c != null && c.chatType == 'private' && c.otherUserId == uid) {
          matchedIds.add(entry.key);
        }
      }
    }
    for (final cid in matchedIds) {
      final cur = _snapshots[cid];
      bool? effectiveCanSend = canSendMessages;
      if (effectiveCanSend == null && isBlockedByMe != null) {
        if (isBlockedByMe) {
          effectiveCanSend = false;
        } else {
          final isDeleted = otherUserIsDeleted ??
              cur?.otherUserIsDeleted ??
              cur?.chat?.otherUserIsDeleted ??
              false;
          if (!isDeleted) {
            effectiveCanSend = true;
          }
        }
      }
      putPrivatePeerMeta(
        cid,
        username: username,
        bio: bio,
        otherUserIsDeleted: otherUserIsDeleted,
        isBlockedByMe: isBlockedByMe,
        canSendMessages: effectiveCanSend,
      );
    }
  }

  void putMessages(String chatId, List<Message> messages) {
    if (chatId.isEmpty) return;
    final capped = messages.length > _maxCachedMessagesPerChat
        ? messages.sublist(0, _maxCachedMessagesPerChat)
        : List<Message>.from(messages);
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    _snapshots[chatId] = cur.copyWith(messages: capped);
  }

  void upsertMessage(String chatId, Message message) {
    if (chatId.isEmpty) return;
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    final list = List<Message>.from(cur.messages ?? const []);
    final idx = list.indexWhere(
      (m) =>
          m.id == message.id ||
          (message.localId != null &&
              message.localId!.isNotEmpty &&
              m.localId == message.localId),
    );
    if (idx >= 0) {
      list[idx] = message;
    } else {
      list.insert(0, message);
      if (list.length > _maxCachedMessagesPerChat) {
        list.removeRange(_maxCachedMessagesPerChat, list.length);
      }
    }
    _snapshots[chatId] = cur.copyWith(messages: list);
  }

  void removeMessages(String chatId, Iterable<String> messageIds) {
    if (chatId.isEmpty) return;
    final cur = _snapshots[chatId];
    if (cur?.messages == null) return;
    final idSet = messageIds.toSet();
    final filtered = cur!.messages!
        .where((m) => !idSet.contains(m.id) && !idSet.contains(m.localId))
        .toList();
    _snapshots[chatId] = cur.copyWith(messages: filtered);
  }

  void putPinnedMessages(String chatId, List<Message> pinned) {
    if (chatId.isEmpty) return;
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    final listCopy = List<Message>.from(pinned);
    final ids = listCopy
        .map((m) => int.tryParse(m.id))
        .whereType<int>()
        .where((id) => id > 0)
        .toList();
    final top = listCopy.isNotEmpty ? listCopy.first : null;
    final syncedChat = cur.chat?.copyWith(
      pinnedMessage: top,
      clearPinnedMessage: top == null,
      pinnedMessageId: ids.isNotEmpty ? ids.first : null,
      clearPinnedMessageId: ids.isEmpty,
      pinnedMessageIds: ids,
    );
    final syncedDetails = cur.chatDetails?.copyWith(
      pinnedMessage: top,
      clearPinnedMessage: top == null,
      pinnedMessageId: ids.isNotEmpty ? ids.first : null,
      clearPinnedMessageId: ids.isEmpty,
      pinnedMessageIds: ids,
    );
    final updated = cur.copyWith(
      chat: syncedChat,
      chatDetails: syncedDetails,
      pinnedMessages: listCopy,
      pinnedMessagesCount: listCopy.length,
    );
    _snapshots[chatId] = updated;
    _persistMetaSnapshot(updated);
  }

  void putAppearance(String chatId, ChatAppearanceConfig? config) {
    if (chatId.isEmpty) return;
    if (config == null) {
      unawaited(clearAppearance(chatId));
      return;
    }
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    _snapshots[chatId] = cur.copyWith(appearance: config);
    _persistAppearance(chatId, config);
  }

  Future<void> clearAppearance(String chatId) async {
    if (chatId.isEmpty) return;
    final cur = _snapshots[chatId];
    if (cur != null) {
      _snapshots[chatId] = cur.copyWith(clearAppearance: true);
    }
    final uid = _resolveUserId();
    final key = '${_appearancePrefixFor(uid)}$chatId';
    final seq = _bumpPersistSeq(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_persistSeq[key] == seq) {
        await prefs.remove(key);
      }
      await prefs.remove('$_legacyAppearancePrefix$chatId');
    } catch (_) {}
  }

  void setKeyboardHeight(double height, {String? chatId}) {
    if (height <= 150 || height >= 600) return;
    _globalKeyboardHeight = height;
    if (chatId != null && chatId.isNotEmpty) {
      final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
      _snapshots[chatId] = cur.copyWith(keyboardHeight: height);
    }
  }

  void setInputHeight(String chatId, double height) {
    if (chatId.isEmpty || height <= 24 || height >= 320) return;
    final cur = _snapshots[chatId] ?? ChatInstantSnapshot(chatId: chatId);
    if (cur.inputHeight != null && (cur.inputHeight! - height).abs() < 0.5) {
      return;
    }
    _snapshots[chatId] = cur.copyWith(inputHeight: height);
    final uid = _resolveUserId();
    final epoch = _accountEpoch;
    final key = '${_inputHeightPrefixFor(uid)}$chatId';
    final seq = _bumpPersistSeq(key);
    SharedPreferences.getInstance()
        .then((prefs) {
          if (epoch != _accountEpoch || _persistSeq[key] != seq) {
            return false;
          }
          return prefs.setDouble(key, height);
        })
        .catchError((_) => false);
  }

  /// Propagates a contact name/avatar override for [userId] into cached [Chat]
  /// summaries, [ChatDetails.participants], and cached [Message] entries
  /// (`senderId == userId && senderChatId == null`).
  void applyUserContactOverride(
    String userId, {
    String? effectiveName,
    String? effectiveAvatarUrl,
    bool updateAvatar = true,
  }) {
    final uid = userId.trim();
    if (uid.isEmpty || uid == '0') return;

    final trimmedName = effectiveName?.trim() ?? '';
    final hasName = trimmedName.isNotEmpty;
    final trimmedAvatar = effectiveAvatarUrl?.trim() ?? '';
    if (!hasName && !updateAvatar) return;

    Message? updateMessage(Message m) {
      bool changed = false;
      final bool isHumanSender = m.senderId == uid &&
          (m.senderChatId == null || m.senderChatId!.trim().isEmpty) &&
          !m.isFromAnonymousAdmin;

      String nextSenderName = m.senderName;
      String? nextSenderAvatar = m.senderAvatarUrl;
      if (isHumanSender) {
        if (hasName && m.senderName != trimmedName) {
          nextSenderName = trimmedName;
          changed = true;
        }
        if (updateAvatar && (m.senderAvatarUrl ?? '') != trimmedAvatar) {
          nextSenderAvatar = trimmedAvatar;
          changed = true;
        }
      }

      ReplyInfo? nextReply = m.replyInfo;
      if (hasName &&
          nextReply != null &&
          nextReply.senderId == uid &&
          nextReply.senderName != trimmedName) {
        nextReply = nextReply.copyWith(senderName: trimmedName);
        changed = true;
      }

      String? nextFwdName = m.forwardFromName;
      String? nextFwdAvatar = m.forwardFromAvatarUrl;
      if (m.isForward && m.forwardFromId == uid) {
        if (hasName && m.forwardFromName != trimmedName) {
          nextFwdName = trimmedName;
          changed = true;
        }
        if (updateAvatar && (m.forwardFromAvatarUrl ?? '') != trimmedAvatar) {
          nextFwdAvatar = trimmedAvatar;
          changed = true;
        }
      }

      if (!changed) return null;
      return m.copyWith(
        senderName: nextSenderName,
        senderAvatarUrl: nextSenderAvatar,
        replyInfo: nextReply,
        forwardFromName: nextFwdName,
        forwardFromAvatarUrl: nextFwdAvatar,
      );
    }

    for (final entry in _snapshots.entries.toList()) {
      final snap = entry.value;
      bool snapChanged = false;
      bool metaChanged = false;

      Chat? nextChat = snap.chat;
      if (nextChat != null) {
        bool chatChanged = false;
        String cName = nextChat.name;
        String? cAvatar = nextChat.avatarUrl;
        String? cLastSenderName = nextChat.lastMessageSenderName;
        Message? cPinned = nextChat.pinnedMessage;

        if (nextChat.chatType == 'private' && nextChat.otherUserId == uid) {
          if (hasName && nextChat.name != trimmedName) {
            cName = trimmedName;
            chatChanged = true;
          }
          if (updateAvatar && (nextChat.avatarUrl ?? '') != trimmedAvatar) {
            cAvatar = trimmedAvatar;
            chatChanged = true;
          }
        }
        if (hasName &&
            nextChat.lastMessageSenderId == uid &&
            nextChat.lastMessageSenderName != trimmedName) {
          cLastSenderName = trimmedName;
          chatChanged = true;
        }
        if (cPinned != null) {
          final updatedPinned = updateMessage(cPinned);
          if (updatedPinned != null) {
            cPinned = updatedPinned;
            chatChanged = true;
          }
        }
        if (chatChanged) {
          nextChat = nextChat.copyWith(
            name: cName,
            avatarUrl: cAvatar,
            lastMessageSenderName: cLastSenderName,
            pinnedMessage: cPinned,
          );
          snapChanged = true;
        }
      }

      ChatDetails? nextDetails = snap.chatDetails;
      if (nextDetails != null) {
        bool detailsChanged = false;
        String dName = nextDetails.name;
        String? dAvatar = nextDetails.avatarUrl;
        Message? dPinned = nextDetails.pinnedMessage;

        bool hasParticipantMatch = false;
        final nextParticipants = nextDetails.participants.map((p) {
          if (p.id != uid) return p;
          hasParticipantMatch = true;
          final pName = hasName ? trimmedName : p.displayName;
          final pAvatar = updateAvatar ? trimmedAvatar : p.avatarUrl;
          if (pName != p.displayName || (p.avatarUrl ?? '') != pAvatar) {
            detailsChanged = true;
            return p.copyWith(displayName: pName, avatarUrl: pAvatar);
          }
          return p;
        }).toList();

        if (nextDetails.chatType == 'private' &&
            (hasParticipantMatch || nextChat?.otherUserId == uid)) {
          if (hasName && nextDetails.name != trimmedName) {
            dName = trimmedName;
            detailsChanged = true;
          }
          if (updateAvatar && (nextDetails.avatarUrl ?? '') != trimmedAvatar) {
            dAvatar = trimmedAvatar;
            detailsChanged = true;
          }
        }
        if (dPinned != null) {
          final updatedPinned = updateMessage(dPinned);
          if (updatedPinned != null) {
            dPinned = updatedPinned;
            detailsChanged = true;
          }
        }
        if (detailsChanged) {
          nextDetails = nextDetails.copyWith(
            name: dName,
            avatarUrl: dAvatar,
            participants: nextParticipants,
            pinnedMessage: dPinned,
          );
          snapChanged = true;
          metaChanged = true;
        }
      }

      List<Message>? nextMessages = snap.messages;
      if (nextMessages != null && nextMessages.isNotEmpty) {
        bool msgsChanged = false;
        final updatedList = <Message>[];
        for (final m in nextMessages) {
          final u = updateMessage(m);
          if (u != null) {
            updatedList.add(u);
            msgsChanged = true;
          } else {
            updatedList.add(m);
          }
        }
        if (msgsChanged) {
          nextMessages = updatedList;
          snapChanged = true;
        }
      }

      List<Message>? nextPinnedList = snap.pinnedMessages;
      if (nextPinnedList != null && nextPinnedList.isNotEmpty) {
        bool pinnedChanged = false;
        final updatedPinnedList = <Message>[];
        for (final m in nextPinnedList) {
          final u = updateMessage(m);
          if (u != null) {
            updatedPinnedList.add(u);
            pinnedChanged = true;
          } else {
            updatedPinnedList.add(m);
          }
        }
        if (pinnedChanged) {
          nextPinnedList = updatedPinnedList;
          snapChanged = true;
          metaChanged = true;
        }
      }

      if (snapChanged) {
        final updatedSnap = snap.copyWith(
          chat: nextChat,
          chatDetails: nextDetails,
          messages: nextMessages,
          pinnedMessages: nextPinnedList,
        );
        _snapshots[entry.key] = updatedSnap;
        if (metaChanged) {
          _persistMetaSnapshot(updatedSnap);
        }
      }
    }
  }

  @visibleForTesting
  void seedSnapshotForTesting(ChatInstantSnapshot snapshot) {
    _snapshots[snapshot.chatId] = snapshot;
  }

  @visibleForTesting
  void clearForTesting() {
    clearMemory();
  }

  void clearChat(String chatId) {
    if (chatId.isEmpty) return;
    _snapshots.remove(chatId);
    final uid = _resolveUserId();
    _bumpPersistSeq('${_metaPrefixFor(uid)}$chatId');
    _bumpPersistSeq('${_appearancePrefixFor(uid)}$chatId');
    _bumpPersistSeq('${_inputHeightPrefixFor(uid)}$chatId');
    unawaited(clearChatDisk(chatId, userId: uid));
  }

  Future<void> clearChatDisk(String chatId, {String? userId}) async {
    if (chatId.isEmpty) return;
    final uid = _resolveUserId(userId);
    final metaKey = '${_metaPrefixFor(uid)}$chatId';
    final appearanceKey = '${_appearancePrefixFor(uid)}$chatId';
    final inputHeightKey = '${_inputHeightPrefixFor(uid)}$chatId';
    final metaSeq = _bumpPersistSeq(metaKey);
    final appearanceSeq = _bumpPersistSeq(appearanceKey);
    final inputHeightSeq = _bumpPersistSeq(inputHeightKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_persistSeq[metaKey] == metaSeq) {
        await prefs.remove(metaKey);
      }
      if (_persistSeq[appearanceKey] == appearanceSeq) {
        await prefs.remove(appearanceKey);
      }
      if (_persistSeq[inputHeightKey] == inputHeightSeq) {
        await prefs.remove(inputHeightKey);
      }
      await prefs.remove('$_legacyMetaPrefix$chatId');
      await prefs.remove('$_legacyAppearancePrefix$chatId');
      await prefs.remove('$_legacyInputHeightPrefix$chatId');
    } catch (_) {}
  }

  Future<void> clearUserDisk(String userId) async {
    if (userId.isEmpty) return;
    final metaPrefix = _metaPrefixFor(userId);
    final appearancePrefix = _appearancePrefixFor(userId);
    final inputPrefix = _inputHeightPrefixFor(userId);
    bool matchesUserKey(String k) =>
        k.startsWith(metaPrefix) ||
        k.startsWith(appearancePrefix) ||
        k.startsWith(inputPrefix) ||
        k.startsWith(_legacyMetaPrefix) ||
        k.startsWith(_legacyAppearancePrefix) ||
        k.startsWith(_legacyInputHeightPrefix);
    final bumpedSeqs = <String, int>{};
    for (final k in _persistSeq.keys.toList()) {
      if (matchesUserKey(k)) {
        bumpedSeqs[k] = _bumpPersistSeq(k);
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final keysToRemove = prefs.getKeys().where(matchesUserKey).toList();
      for (final k in keysToRemove) {
        final expectedSeq = bumpedSeqs[k];
        if (expectedSeq == null
            ? _persistSeq.containsKey(k)
            : _persistSeq[k] != expectedSeq) {
          continue;
        }
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  void clearMemory() {
    _accountEpoch++;
    _snapshots.clear();
    _initialized = false;
    _activeUserId = null;
  }

  void _persistAppearance(String chatId, ChatAppearanceConfig config) {
    final uid = _resolveUserId();
    final epoch = _accountEpoch;
    final key = '${_appearancePrefixFor(uid)}$chatId';
    final seq = _bumpPersistSeq(key);
    final raw = jsonEncode(config.toJson());
    SharedPreferences.getInstance()
        .then((prefs) {
          if (epoch != _accountEpoch || _persistSeq[key] != seq) {
            return false;
          }
          return prefs.setString(key, raw);
        })
        .catchError((_) => false);
  }

  void _persistMetaSnapshot(ChatInstantSnapshot snap) {
    final uid = _resolveUserId();
    final details = snap.chatDetails;
    final pinned = snap.effectivePinnedMessage;
    final pinnedIds = snap.effectivePinnedIds;
    final pinnedId = pinnedIds.isNotEmpty
        ? pinnedIds.first
        : (pinned != null ? int.tryParse(pinned.id) : null);
    final persistPinnedMessage = pinned != null &&
        (pinnedId == null ||
            pinnedId <= 0 ||
            int.tryParse(pinned.id) == pinnedId);
    final payload = <String, dynamic>{
      'id': snap.chatId,
      if (details != null) 'chat_type': details.chatType,
      if (details != null) 'name': details.name,
      if (details?.avatarUrl != null) 'avatar_url': details!.avatarUrl,
      if (details != null) 'created_by': details.createdBy,
      if (details != null) 'created_at': details.createdAt,
      if (details != null) 'updated_at': details.updatedAt,
      if (snap.isBot != null) 'is_bot': snap.isBot,
      if (snap.isVerified != null) 'is_verified': snap.isVerified,
      if (snap.username != null) 'username': snap.username,
      if (snap.bio != null) 'description': snap.bio,
      if (snap.myRole != null) 'my_role': snap.myRole,
      if (snap.isMember != null) 'is_member': snap.isMember,
      if (snap.memberCount != null) 'member_count': snap.memberCount,
      if (snap.subscriberCount != null)
        'subscriber_count': snap.subscriberCount,
      if (snap.linkedChat != null) 'linked_chat': snap.linkedChat!.toJson(),
      if (snap.pinnedMessagesCount != null)
        'pinned_messages_count': snap.pinnedMessagesCount,
      if (pinnedId != null && pinnedId > 0) 'pinned_message_id': pinnedId,
      if (pinnedIds.isNotEmpty) 'pinned_message_ids': pinnedIds,
      if (persistPinnedMessage)
        'pinned_message': _encodeLightweightMessage(pinned),
      if (snap.messageAutoDeleteTime != null)
        'message_auto_delete_time': snap.messageAutoDeleteTime,
      if (snap.hasProtectedContent != null)
        'has_protected_content': snap.hasProtectedContent,
      if (snap.otherUserIsDeleted != null)
        'other_user_is_deleted': snap.otherUserIsDeleted,
      if (snap.isBlockedByMe != null)
        'is_blocked_by_me': snap.isBlockedByMe,
      if (snap.canSendMessages != null)
        'can_send_messages': snap.canSendMessages,
      if (details != null) 'sign_messages': details.signMessages,
      if (details != null) 'show_author_profiles': details.showAuthorProfiles,
      if (details != null) 'is_public': details.isPublic,
      if (details != null) 'is_forum': details.isForum,
      if (details != null) 'participants_hidden': details.participantsHidden,
      if (details != null) 'slow_mode_interval': details.slowModeInterval,
      if (details != null)
        'slow_mode_wait_seconds': details.slowModeWaitSeconds,
      if (details != null)
        'slow_mode_next_send_date': details.slowModeNextSendDate,
      if (details != null) 'has_active_call': details.hasActiveCall,
      if (details?.activeCallId != null)
        'active_call_id': details!.activeCallId,
      if (details?.defaultPermissions != null)
        'default_permissions': details!.defaultPermissions!.toJson(),
      if (details?.myAdminPermissions != null)
        'my_admin_permissions': details!.myAdminPermissions!.toJson(),
      if (details?.myRestrictions != null)
        'my_restrictions': details!.myRestrictions!.toJson(),
      if (details?.restrictedUntil != null)
        'restricted_until': details!.restrictedUntil!.toUtc().toIso8601String(),
      if (details != null && details.myAdminTitle.isNotEmpty)
        'my_admin_title': details.myAdminTitle,
      if (details != null && details.myIsAnonymous) 'my_is_anonymous': true,
      if (details?.reactionSettings != null)
        'reaction_settings': details!.reactionSettings!.toJson(),
      if (details?.mySendAsChatId != null)
        'my_send_as_chat_id': details!.mySendAsChatId,
    };

    final epoch = _accountEpoch;
    final key = '${_metaPrefixFor(uid)}${snap.chatId}';
    final seq = _bumpPersistSeq(key);
    final raw = jsonEncode(payload);
    SharedPreferences.getInstance()
        .then((prefs) {
          if (epoch != _accountEpoch || _persistSeq[key] != seq) {
            return false;
          }
          return prefs.setString(key, raw);
        })
        .catchError((_) => false);
  }

  Map<String, dynamic> _encodeLightweightMessage(Message m) => {
        'id': m.id,
        'chat_id': m.chatId,
        'sender_id': m.senderId,
        'content': m.content,
        'message_type': m.messageType,
        'is_edited': m.isEdited,
        'created_at': m.createdAt,
        'sender_name': m.senderName,
        if (m.fileUrl != null) 'file_url': m.fileUrl,
        if (m.fileName != null) 'file_name': m.fileName,
        if (m.isSilent) 'is_silent': true,
        if (m.viewsCount > 0) 'views_count': m.viewsCount,
        if (m.authorSignature != null) 'author_signature': m.authorSignature,
      };

  ChatInstantSnapshot? _decodeMetaSnapshot(String chatId, String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final ChatDetails? details = map.containsKey('chat_type')
          ? ChatDetails.fromJson(map)
          : null;
      Message? pinned = details?.pinnedMessage;
      if (pinned == null && map['pinned_message'] is Map) {
        try {
          pinned = Message.fromJson(
            Map<String, dynamic>.from(map['pinned_message'] as Map),
          );
        } catch (_) {}
      }
      final decodedPinnedCount =
          (map['pinned_messages_count'] as num?)?.toInt();
      return ChatInstantSnapshot(
        chatId: chatId,
        chatDetails: details,
        pinnedMessages: pinned != null
            ? [pinned]
            : (decodedPinnedCount == 0 ? const <Message>[] : null),
        isBot: map['is_bot'] as bool?,
        isVerified: map['is_verified'] as bool?,
        username: map['username']?.toString(),
        bio: map['description']?.toString(),
        myRole: map['my_role']?.toString(),
        isMember: map['is_member'] as bool?,
        memberCount: (map['member_count'] as num?)?.toInt(),
        subscriberCount: (map['subscriber_count'] as num?)?.toInt(),
        linkedChat: LinkedChatSummary.tryParse(map['linked_chat']),
        pinnedMessagesCount: decodedPinnedCount,
        messageAutoDeleteTime:
            (map['message_auto_delete_time'] as num?)?.toInt(),
        hasProtectedContent: map['has_protected_content'] as bool?,
        otherUserIsDeleted: map['other_user_is_deleted'] as bool?,
        isBlockedByMe: map['is_blocked_by_me'] as bool?,
        canSendMessages: map['can_send_messages'] as bool?,
      );
    } catch (_) {
      return null;
    }
  }
}
