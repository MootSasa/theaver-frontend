import 'dart:convert';
import '../../l10n/app_localizations.dart';

bool _isPayloadEn() {
  final code = AppLocalizations.current?.locale.languageCode ?? 'ru';
  return code.toLowerCase().startsWith('en');
}

/// Normalizes push / local-notification payloads into a flat `Map<String, dynamic>`.
///
/// HMS delivers tap data in several shapes depending on EMUI version and plugin
/// path (`extras`, `remoteMessage.dataOfMap`, JSON strings). FCM delivers a flat
/// `data` map. Local notifications carry a JSON string payload.
Map<String, dynamic> normalizePushPayload(dynamic raw) {
  final Map<String, dynamic> result = <String, dynamic>{};
  _mergeInto(result, raw, depth: 0);
  return result;
}

void _mergeInto(Map<String, dynamic> target, dynamic raw, {required int depth}) {
  if (raw == null || depth > 4) return;

  if (raw is String) {
    if (raw.isEmpty) return;
    dynamic decoded;
    try {
      decoded = json.decode(raw);
    } catch (_) {
      decoded = null;
    }
    if (decoded is Map) {
      _mergeInto(target, decoded, depth: depth + 1);
    } else if (depth == 0 && target.isEmpty) {
      // Legacy local payload: a bare chat ID (e.g. "15").
      target['chat_id'] = raw;
      target['type'] = 'new_message';
    }
    return;
  }

  if (raw is! Map) return;
  final map = Map<String, dynamic>.from(raw);

  // Copy scalar top-level values (do not let nested containers shadow them).
  map.forEach((key, value) {
    if (value is! Map && !(key == 'data' && value is String && _looksLikeJson(value))) {
      target.putIfAbsent(key, () => value);
    }
  });

  for (final nestedKey in const <String>['remoteMessage', 'extras', 'dataOfMap', 'data']) {
    final nested = map[nestedKey];
    if (nested is Map || (nested is String && _looksLikeJson(nested))) {
      _mergeInto(target, nested, depth: depth + 1);
    }
  }
}

bool _looksLikeJson(String s) {
  final t = s.trimLeft();
  return t.startsWith('{');
}

bool payloadBool(dynamic v) => v == true || v == 'true' || v == 1 || v == '1';

String payloadString(Map<String, dynamic> data, List<String> keys, [String fallback = '']) {
  for (final key in keys) {
    final value = data[key];
    if (value == null) continue;
    final s = value.toString();
    if (s.isNotEmpty && s != 'null') return s;
  }
  return fallback;
}

/// A chat message notification extracted from a WebSocket event or a push payload.
class ChatMessageNotification {
  const ChatMessageNotification({
    required this.chatId,
    required this.chatName,
    required this.senderName,
    required this.text,
    this.senderId = '',
    this.messageId,
    this.avatarUrl,
    this.senderAvatarUrl,
    this.mediaUrl,
    this.isGroup = false,
    this.isChannel = false,
    this.isMention = false,
    this.isKeywordMatch = false,
    this.isReaction = false,
    this.isSilent = false,
    this.soundDisabled = false,
    this.isOwn = false,
    this.messageType = '',
    this.chatType = '',
    this.notificationType = 'new_message',
    this.topicId,
    this.threadRootMessageId,
    this.isCommunityChannel = false,
    this.mentionedUserIds = const <String>[],
    this.replyToSenderId,
    this.targetUserId,
  });

  final String chatId;
  final String chatName;
  final String senderName;
  final String senderId;
  final String text;
  final String? messageId;
  final String? avatarUrl;
  final String? senderAvatarUrl;
  final String? mediaUrl;
  final bool isGroup;
  final bool isChannel;
  final bool isMention;
  final bool isKeywordMatch;
  final bool isReaction;
  final bool isSilent;
  final bool soundDisabled;
  final bool isOwn;
  final String messageType;
  final String chatType;
  final String notificationType;
  final String? topicId;
  final String? threadRootMessageId;
  final bool isCommunityChannel;
  final List<String> mentionedUserIds;
  final String? replyToSenderId;
  final String? targetUserId;

  String get resolvedChatType {
    if (chatType.isNotEmpty) return chatType;
    if (isChannel) return 'channel';
    if (isGroup) return 'group';
    return 'private';
  }

  ChatMessageNotification copyWith({
    String? chatName,
    String? senderName,
    String? avatarUrl,
    String? senderAvatarUrl,
    bool? isMention,
    bool? isKeywordMatch,
    bool? isReaction,
    String? notificationType,
    String? targetUserId,
  }) =>
      ChatMessageNotification(
        chatId: chatId,
        chatName: chatName ?? this.chatName,
        senderName: senderName ?? this.senderName,
        senderId: senderId,
        text: text,
        messageId: messageId,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        senderAvatarUrl: senderAvatarUrl ?? this.senderAvatarUrl,
        mediaUrl: mediaUrl,
        isGroup: isGroup,
        isChannel: isChannel,
        isMention: isMention ?? this.isMention,
        isKeywordMatch: isKeywordMatch ?? this.isKeywordMatch,
        isReaction: isReaction ?? this.isReaction,
        isSilent: isSilent,
        soundDisabled: soundDisabled,
        isOwn: isOwn,
        messageType: messageType,
        chatType: chatType,
        notificationType: notificationType ?? this.notificationType,
        topicId: topicId,
        threadRootMessageId: threadRootMessageId,
        isCommunityChannel: isCommunityChannel,
        mentionedUserIds: mentionedUserIds,
        replyToSenderId: replyToSenderId,
        targetUserId: targetUserId ?? this.targetUserId,
      );

  /// Fallback text for media messages without a caption.
  static String describeMedia(String msgType, {bool? isEn}) {
    final en = isEn ?? _isPayloadEn();
    switch (msgType) {
      case 'voice':
        return en ? '🎤 Voice message' : '🎤 Голосовое сообщение';
      case 'video_note':
      case 'round':
        return en ? '📹 Video message' : '📹 Видеосообщение';
      case 'audio':
        return en ? '🎵 Audio' : '🎵 Аудиозапись';
      case 'image':
      case 'photo':
        return en ? '📷 Photo' : '📷 Фотография';
      case 'video':
        return en ? '🎥 Video' : '🎥 Видео';
      case 'file':
        return en ? '📎 File' : '📎 Файл';
      case 'poll':
        return en ? '📊 Poll' : '📊 Опрос';
      case 'location':
        return en ? '📍 Location' : '📍 Геопозиция';
      case 'live_location':
        return en ? '📍 Live location' : '📍 Трансляция геопозиции';
      case 'venue':
        return en ? '📍 Place' : '📍 Место';
      case 'contact':
        return en ? '👤 Contact' : '👤 Контакт';
      case 'sticker':
        return en ? '😊 Sticker' : '😊 Стикер';
      case 'gif':
      case 'animation':
        return '🎞 GIF';
      case 'dice':
        return en ? '🎲 Dice' : '🎲 Игра';
      default:
        return en ? 'New message' : 'Новое сообщение';
    }
  }

  /// From a `new_message` WebSocket event (`{chat_id, message: {...}, ...}`).
  static ChatMessageNotification? fromWebSocket(Map<String, dynamic> data) {
    final msg = data['message'] is Map
        ? Map<String, dynamic>.from(data['message'] as Map)
        : <String, dynamic>{};
    final chatId = payloadString(data, const ['chat_id'], payloadString(msg, const ['chat_id']));
    if (chatId.isEmpty) return null;
    final msgType = payloadString(msg, const ['message_type'], payloadString(data, const ['message_type']));
    final senderName = payloadString(
      msg,
      const ['sender_chat_name', 'sender_name'],
      payloadString(data, const ['sender_name']),
    );
    final chatType = payloadString(
      data,
      const ['chat_type'],
      payloadString(msg, const ['chat_type']),
    );
    final isChannel = chatType == 'channel' ||
        payloadBool(data['is_channel']) ||
        payloadBool(msg['is_channel']);
    final isGroup = !isChannel &&
        (payloadBool(data['is_group']) ||
            payloadBool(msg['is_group']) ||
            chatType == 'group' ||
            chatType == 'supergroup');
    final isCommunityChannel =
        data['community_id'] != null || msg['community_id'] != null;
    final chatName = payloadString(
      data,
      const ['chat_name'],
      payloadString(
        msg,
        const ['chat_name'],
        senderName.isNotEmpty ? senderName : 'Theaver',
      ),
    );
    var text = payloadString(msg, const ['content'], payloadString(data, const ['message_text', 'content']));
    if (text.isEmpty) text = describeMedia(msgType);

    final isViewOnceOrSpoiler = payloadBool(msg['is_view_once']) ||
        payloadBool(msg['has_media_spoiler']) ||
        payloadBool(data['is_view_once']) ||
        payloadBool(data['has_media_spoiler']);
    String? mediaUrl = isViewOnceOrSpoiler
        ? ''
        : payloadString(msg, const ['media_url', 'file_url'], payloadString(data, const ['media_url', 'file_url']));
    if (!isViewOnceOrSpoiler && mediaUrl.isEmpty) {
      final mp = msg['media_payload'] ?? data['media_payload'];
      mediaUrl = mp is Map
          ? payloadString(Map<String, dynamic>.from(mp), const ['thumb_url', 'thumbnail_url', 'photo'])
          : '';
    }
    final senderAvatar = payloadString(
      msg,
      const ['sender_chat_avatar_url', 'sender_avatar_url', 'sender_avatar'],
    );
    // Groups/channels: the chat avatar; private chats: the sender (= the chat) avatar.
    final chatAvatar = (isGroup || isChannel)
        ? payloadString(
            data,
            const ['chat_avatar_url', 'chat_avatar', 'avatar_url'],
            payloadString(msg, const ['chat_avatar_url']),
          )
        : payloadString(data, const ['avatar_url', 'chat_avatar_url', 'chat_avatar'], senderAvatar);
    final isSilent =
        payloadBool(msg['is_silent']) || payloadBool(data['is_silent']);
    final isOwn = payloadBool(msg['is_own']) || payloadBool(data['is_own']);
    final rawMentions = msg['mentioned_user_ids'] ?? data['mentioned_user_ids'];
    final mentionedUserIds = rawMentions is List
        ? rawMentions
            .map((e) => e?.toString().trim() ?? '')
            .where((s) => s.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    final replyToSenderId = _nullIfEmpty(
      payloadString(
        msg,
        const ['reply_to_sender_id'],
        payloadString(data, const ['reply_to_sender_id']),
      ),
    );
    final topicId = _nullIfEmpty(
      payloadString(msg, const ['topic_id'], payloadString(data, const ['topic_id'])),
    );
    final threadRootMessageId = _nullIfEmpty(
      payloadString(
        msg,
        const ['thread_root_message_id'],
        payloadString(data, const ['thread_root_message_id']),
      ),
    );
    final isScheduledReminder = payloadBool(data['is_scheduled_reminder']) ||
        payloadBool(msg['is_scheduled_reminder']);

    return ChatMessageNotification(
      chatId: chatId,
      chatName: chatName,
      senderName: senderName,
      senderId: payloadString(msg, const ['sender_id'], payloadString(data, const ['sender_id'])),
      text: text,
      messageId: _nullIfEmpty(payloadString(msg, const ['id'], payloadString(data, const ['id', 'message_id']))),
      avatarUrl: _nullIfEmpty(chatAvatar),
      senderAvatarUrl: _nullIfEmpty(senderAvatar),
      mediaUrl: _nullIfEmpty(mediaUrl),
      isGroup: isGroup,
      isChannel: isChannel,
      isSilent: isSilent,
      isOwn: isOwn,
      messageType: msgType,
      chatType: chatType,
      notificationType: isScheduledReminder ? 'scheduled_reminder' : 'new_message',
      topicId: topicId,
      threadRootMessageId: threadRootMessageId,
      isCommunityChannel: isCommunityChannel,
      mentionedUserIds: mentionedUserIds,
      replyToSenderId: replyToSenderId,
      targetUserId: _nullIfEmpty(
        payloadString(
          data,
          const ['target_user_id'],
          payloadString(msg, const ['target_user_id']),
        ),
      ),
    );
  }

  /// From a flat FCM/HMS `new_message` / `reaction` / alert data payload.
  static ChatMessageNotification? fromPush(Map<String, dynamic> data) {
    final pushType = payloadString(data, const ['type'], 'new_message');
    final senderId = payloadString(data, const ['sender_id']);
    var chatId = payloadString(data, const ['chat_id']);
    if (chatId.isEmpty && pushType == 'contact_added' && senderId.isNotEmpty) {
      chatId = 'contact_$senderId';
    }
    if (chatId.isEmpty) return null;
    final senderName = payloadString(data, const ['sender_name']);
    final chatType = payloadString(data, const ['chat_type']);
    final isChannel = chatType == 'channel' || payloadBool(data['is_channel']);
    final isSilent =
        payloadBool(data['silent']) || payloadBool(data['is_silent']);
    final soundDisabled = data['sound']?.toString().toLowerCase() == 'none';
    final isOwn = payloadBool(data['is_own']);
    final isReaction = pushType == 'reaction' || payloadBool(data['is_reaction']);
    final defaultBody = _isPayloadEn() ? 'New message' : 'Новое сообщение';
    return ChatMessageNotification(
      chatId: chatId,
      chatName: payloadString(data, const ['chat_name'], senderName.isNotEmpty ? senderName : 'Theaver'),
      senderName: senderName,
      senderId: senderId,
      text: payloadString(data, const ['message_text', 'content'], defaultBody),
      messageId: _nullIfEmpty(payloadString(data, const ['id', 'message_id'])),
      avatarUrl: _nullIfEmpty(payloadString(data, const ['chat_avatar_url', 'avatar_url', 'avatar'])),
      senderAvatarUrl: _nullIfEmpty(payloadString(data, const ['sender_avatar_url'])),
      mediaUrl: _nullIfEmpty(payloadString(data, const ['media_url', 'image', 'file_url'])),
      isGroup: !isChannel &&
          (payloadBool(data['is_group']) ||
              chatType == 'group' ||
              chatType == 'supergroup'),
      isChannel: isChannel,
      isMention: payloadBool(data['is_mention']),
      isKeywordMatch: payloadBool(data['is_keyword_match']),
      isReaction: isReaction,
      isSilent: isSilent,
      soundDisabled: soundDisabled,
      isOwn: isOwn,
      messageType: payloadString(data, const ['msg_type', 'message_type']),
      chatType: chatType,
      notificationType: pushType,
      topicId: _nullIfEmpty(payloadString(data, const ['topic_id'])),
      threadRootMessageId: _nullIfEmpty(payloadString(data, const ['thread_root_message_id'])),
      isCommunityChannel: data['community_id'] != null,
      targetUserId: _nullIfEmpty(payloadString(data, const ['target_user_id'])),
    );
  }

  /// Payload attached to the local notification (used on tap / actions).
  Map<String, dynamic> toTapPayload() => <String, dynamic>{
        'type': notificationType,
        'chat_id': chatId,
        'chat_name': chatName,
        'sender_name': senderName,
        'is_group': isGroup,
        'is_channel': isChannel,
        'chat_type': resolvedChatType,
        if (senderId.isNotEmpty) 'sender_id': senderId,
        if (topicId != null && topicId!.isNotEmpty) 'topic_id': topicId,
        if (threadRootMessageId != null && threadRootMessageId!.isNotEmpty)
          'thread_root_message_id': threadRootMessageId,
        if (isSilent) 'is_silent': true,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
        if (messageId != null) 'id': messageId,
        if (targetUserId != null && targetUserId!.isNotEmpty)
          'target_user_id': targetUserId,
      };

  static String? _nullIfEmpty(String s) => s.isEmpty ? null : s;
}

/// Extracts unique non-empty message IDs from `message_ids` (List or CSV) and `message_id`/`id`.
Set<String> parseNotificationMessageIds(Map<String, dynamic> data) {
  final ids = <String>{};
  final rawIds = data['message_ids'];
  if (rawIds is List) {
    for (final item in rawIds) {
      final s = item?.toString().trim() ?? '';
      if (s.isNotEmpty) ids.add(s);
    }
  } else if (rawIds is String && rawIds.trim().isNotEmpty) {
    for (final part in rawIds.split(',')) {
      final s = part.trim();
      if (s.isNotEmpty) ids.add(s);
    }
  }
  final singleId = payloadString(data, const ['message_id', 'id']);
  if (singleId.isNotEmpty) ids.add(singleId);
  return ids;
}
