import '../services/chat_service.dart';
import '../services/peer_customization_cache.dart';

/// Homogeneous album kind matching Telegram-style message grouping rules.
enum MediaAlbumKind {
  /// Photos and videos (2–10 items) rendered in an aspect-ratio mosaic.
  visual,

  /// Documents / generic files (2–10 items) stacked inside one shared bubble.
  documents,

  /// Music / audio tracks (2–10 items) stacked inside one shared playlist bubble.
  audio,
}

/// Returns the homogeneous [MediaAlbumKind] for a message type, or `null` if
/// that message type cannot participate in grouped albums (e.g. voice, text,
/// round video note, sticker, poll).
MediaAlbumKind? albumKindForMessageType(
  String messageType, {
  bool isRound = false,
}) {
  if (isRound) return null;
  switch (messageType.trim().toLowerCase()) {
    case 'image':
    case 'photo':
    case 'video':
    case 'gif':
    case 'animation':
      return MediaAlbumKind.visual;
    case 'file':
    case 'document':
      return MediaAlbumKind.documents;
    case 'audio':
    case 'music':
      return MediaAlbumKind.audio;
    default:
      return null;
  }
}

/// Returns the homogeneous [MediaAlbumKind] for [message], or `null` if not groupable.
/// Ephemeral media (view-once, burned, or TTL > 0) must never be grouped into an
/// unsealed [MediaAlbumWidget] so it always renders sealed via `ViewOnceMediaWidget`.
MediaAlbumKind? albumKindForMessage(Message message) {
  if (message.isViewOnce || message.isBurned || message.ttlSeconds > 0) {
    return null;
  }
  return albumKindForMessageType(message.messageType, isRound: message.isRound);
}

/// Single item within a grouped album (visual, documents, or audio).
class MediaAlbumItem {
  final Message message;
  final int index;
  final int totalCount;

  const MediaAlbumItem({
    required this.message,
    required this.index,
    required this.totalCount,
  });

  String get id => message.id;
  String? get fileUrl => message.fileUrl;
  String? get fileName => message.fileName ?? mediaPayload['file_name']?.toString();
  String get messageType => message.messageType;

  bool get isDocument =>
      messageType == 'file' || messageType == 'document';

  bool get isAudio =>
      messageType == 'audio' || messageType == 'music';

  bool get isVideo {
    if (isDocument || isAudio) return false;
    if (messageType == 'video') return true;
    final url = (message.fileUrl ?? '').toLowerCase().split('?').first;
    return url.endsWith('.mp4') ||
        url.endsWith('.mov') ||
        url.endsWith('.webm') ||
        url.endsWith('.mkv');
  }

  bool get isImage => !isDocument && !isAudio && !isVideo;

  Map<String, dynamic> get mediaPayload => message.mediaPayload ?? {};

  String? get thumbBase64 => mediaPayload['thumb_base64'] as String?;
  String? get thumbUrl =>
      mediaPayload['thumb_url'] as String? ??
      mediaPayload['thumbnail_url'] as String?;
  int? get width => (mediaPayload['width'] as num?)?.toInt();
  int? get height => (mediaPayload['height'] as num?)?.toInt();
  int? get duration =>
      (mediaPayload['duration'] as num?)?.toInt() ?? message.duration;
  int? get fileSize => (mediaPayload['file_size'] as num?)?.toInt();
  String? get mimeType => message.mediaMimeType;
  String? get artist => message.mediaArtist;
  String? get title => message.mediaTitle;
  String? get albumName => message.mediaAlbum;
  int? get bitrate => message.mediaBitrate;
  String? get codec => message.mediaCodec;
  String? get sha256 => message.mediaSha256;

  double get aspectRatio {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w > 0 && h > 0) {
      return (w / h).clamp(0.4, 2.5);
    }
    return 1.0;
  }
}

/// A collection of 2–10 homogeneous media, document, or audio messages grouped
/// together under a common `grouped_id`.
class MediaAlbum {
  final String groupedId;
  final List<MediaAlbumItem> items;
  final Message primaryMessage;
  final MediaAlbumKind kind;
  final String? caption;
  final List<MessageEntity> entities;

  MediaAlbum({
    required this.groupedId,
    required this.items,
    required this.primaryMessage,
    MediaAlbumKind? kind,
    this.caption,
    this.entities = const [],
  }) : kind = kind ??
            (items.isNotEmpty
                ? (albumKindForMessage(items.first.message) ??
                    MediaAlbumKind.visual)
                : MediaAlbumKind.visual);

  bool get isVisual => kind == MediaAlbumKind.visual;
  bool get isDocuments => kind == MediaAlbumKind.documents;
  bool get isAudio => kind == MediaAlbumKind.audio;

  String get id => primaryMessage.id;
  String get senderId => primaryMessage.senderId;
  String get chatId => primaryMessage.chatId;
  String get createdAt => primaryMessage.createdAt;
  bool get isRead =>
      items.isNotEmpty && items.every((item) => item.message.isRead);
  int get sendStatus {
    if (items.any((item) => item.message.sendStatus == 2)) return 2;
    if (items.any((item) => item.message.sendStatus == 0)) return 0;
    return primaryMessage.sendStatus;
  }
  bool get hasCaption => caption != null && caption!.trim().isNotEmpty;
  bool get hasMediaSpoiler =>
      items.any((item) => item.message.hasMediaSpoiler);
}

/// Abstract representation of an item in the chat feed
abstract class FeedItem {
  String get id;
  String get createdAt;
}

/// A standalone single message
class FeedSingleItem extends FeedItem {
  final Message message;

  FeedSingleItem(this.message);

  @override
  String get id => message.id;

  @override
  String get createdAt => message.createdAt;
}

/// A grouped media album item containing 2-10 media messages
class FeedAlbumItem extends FeedItem {
  final MediaAlbum album;

  FeedAlbumItem(this.album);

  @override
  String get id => album.id;

  @override
  String get createdAt => album.createdAt;
}

/// Utility to group consecutive messages sharing the same grouped_id into MediaAlbums.
/// [isReversed] indicates if the feed is ordered newest first (index 0 is newest).
List<FeedItem> groupMessagesIntoFeedItems(
  List<Message> messages, {
  bool isReversed = true,
}) {
  if (messages.isEmpty) return const [];

  final byId = <String, Message>{};
  for (final m in messages) {
    if (m.id.isNotEmpty) {
      byId[m.id] = m;
    }
    if (m.localId != null && m.localId!.isNotEmpty) {
      byId[m.localId!] = m;
    }
  }

  final seenIds = <String>{};
  final dedupedMessages = <Message>[];
  for (var m in messages) {
    if (seenIds.add(m.id)) {
      if (m.replyToMessageId != null && m.replyToMessageId!.isNotEmpty) {
        final orig = byId[m.replyToMessageId!];
        if (orig != null &&
            orig.entities.isNotEmpty &&
            (m.replyInfo == null || m.replyInfo!.entities.isEmpty)) {
          final existingInfo = m.replyInfo;
          m = m.copyWith(
            replyInfo: existingInfo != null
                ? existingInfo.copyWith(
                    entities: orig.entities,
                    content: existingInfo.content.isNotEmpty
                        ? existingInfo.content
                        : orig.content,
                  )
                : ReplyInfo(
                    messageId: orig.id,
                    senderId: orig.senderId,
                    senderName: orig.senderName,
                    content: orig.content,
                    messageType: orig.messageType,
                    nameColorPresetId: orig.senderNameColorId,
                    replyStripStyle: orig.senderReplyStripStyle,
                    replyEmoji: orig.senderCustomization?.replyEmoji ??
                        PeerCustomizationCache.instance
                            .getSync(orig.senderId)
                            ?.replyEmoji,
                    entities: orig.entities,
                  ),
          );
        }
      }
      dedupedMessages.add(m);
    }
  }

  final List<FeedItem> result = [];
  int i = 0;

  while (i < dedupedMessages.length) {
    final current = dedupedMessages[i];
    final gid = current.groupedId;
    final currentKind = albumKindForMessage(current);

    if (gid == null || gid.isEmpty || currentKind == null) {
      result.add(FeedSingleItem(current));
      i++;
      continue;
    }

    // Collect consecutive messages sharing the same groupedId AND homogeneous MediaAlbumKind
    // (splitting legacy mixed-type groups safely without corrupting tiles).
    final List<Message> group = [current];
    int j = i + 1;
    while (j < dedupedMessages.length &&
        dedupedMessages[j].groupedId == gid &&
        albumKindForMessage(dedupedMessages[j]) == currentKind) {
      group.add(dedupedMessages[j]);
      j++;
    }

    if (group.length == 1) {
      // Single message with groupedId is displayed as normal message
      result.add(FeedSingleItem(current));
      i = j;
      continue;
    }

    // When the feed is reversed (newest first), the group has messages in reverse order.
    // In albums, we want items in chronological order: oldest to newest.
    final orderedGroup = isReversed ? group.reversed.toList() : group;

    // Find caption and entities: the item that has non-empty text
    String? caption;
    List<MessageEntity> entities = const [];
    Message primary = orderedGroup.first;

    for (final m in orderedGroup) {
      final content = m.content.trim();
      final isFilename = m.fileName != null && content == m.fileName;
      final isFileurl = m.fileUrl != null && content == m.fileUrl;
      if (content.isNotEmpty && !isFilename && !isFileurl) {
        caption = m.content;
        entities = m.entities;
        primary = m;
        break;
      }
    }

    final albumItems = List.generate(orderedGroup.length, (idx) {
      return MediaAlbumItem(
        message: orderedGroup[idx],
        index: idx,
        totalCount: orderedGroup.length,
      );
    });

    final album = MediaAlbum(
      groupedId: gid,
      items: albumItems,
      primaryMessage: primary,
      kind: currentKind,
      caption: caption,
      entities: entities,
    );

    result.add(FeedAlbumItem(album));
    i = j;
  }

  return result;
}
