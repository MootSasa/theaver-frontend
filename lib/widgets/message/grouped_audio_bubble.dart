import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../models/media_album.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/media_playback_coordinator.dart';
import '../chat/reactions_panel.dart';
import '../theme/viewport_gradient_box.dart';
import '../tiling/tile_viewport_scope.dart';
import 'audio_message_widget.dart';
import 'bubble_tail_painter.dart';
import 'group_message_avatar_row.dart' show GroupMessageAvatarRow;
import 'message_bubble.dart';
import 'message_interactive_state.dart';
import 'message_status_widget.dart';
import 'text_message_widget.dart';

/// Telegram-style shared bubble stacking 2–10 grouped audio/music tracks
/// (`MediaAlbumKind.audio`) with cover art, Play/Pause + seekbar, sequential
/// playlist autoplay via [MediaPlaybackCoordinator], per-row selection circles,
/// single shared caption, footer, and reactions.
class GroupedAudioBubble extends StatelessWidget {
  final MediaAlbum album;
  final bool isMe;
  final String currentUserId;
  final String? chatType;
  final String? chatTitle;
  final String? senderName;
  final Widget? senderHeaderWidget;
  final Widget? headerWidget;
  final Widget? replyOrForwardWidget;
  final Map<String, int>? reactions;
  final Set<String>? myReactions;
  final Map<String, List<ReactionUser>>? reactionUsers;
  final Map<String, ReactionCustomMeta>? reactionCustomMeta;
  final ValueChanged<String>? onReactionTap;
  final bool hasAvatarGutter;
  final String Function(String)? formatTime;
  final bool isHighlighted;
  final bool isSelected;
  final bool isSelectionMode;
  final Set<String>? selectedMessageIds;
  final ValueChanged<Message>? onToggleItemSelect;
  final String? highlightItemId;
  final bool isFirstInCluster;
  final bool isLastInCluster;
  final bool isChannelCard;
  final bool suppressMargin;
  final bool suppressFooter;
  final double? overrideWidth;
  final BorderRadius? overrideBorderRadius;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onCommandTap;
  final ValueChanged<String>? onHashtagTap;

  const GroupedAudioBubble({
    super.key,
    required this.album,
    required this.isMe,
    required this.currentUserId,
    this.chatType,
    this.chatTitle,
    this.senderName,
    this.senderHeaderWidget,
    this.headerWidget,
    this.replyOrForwardWidget,
    this.reactions,
    this.myReactions,
    this.reactionUsers,
    this.reactionCustomMeta,
    this.onReactionTap,
    this.hasAvatarGutter = false,
    this.formatTime,
    this.isHighlighted = false,
    this.isSelected = false,
    this.isSelectionMode = false,
    this.selectedMessageIds,
    this.onToggleItemSelect,
    this.highlightItemId,
    this.isFirstInCluster = true,
    this.isLastInCluster = true,
    this.isChannelCard = false,
    this.suppressMargin = false,
    this.suppressFooter = false,
    this.overrideWidth,
    this.overrideBorderRadius,
    this.onMentionTap,
    this.onCommandTap,
    this.onHashtagTap,
  });

  PlaybackTrack _trackForItem(MediaAlbumItem item) {
    final msg = item.message;
    final durSec = item.duration ?? msg.duration;
    return PlaybackTrack(
      messageId: msg.id,
      chatId: msg.chatId,
      chatType: chatType ?? 'private',
      mediaType: 'audio',
      mediaUrl: msg.fileUrl ?? '',
      senderId: msg.senderId,
      senderName: senderName ?? msg.senderName,
      chatTitle: chatTitle,
      title: item.title ?? item.fileName,
      artist: item.artist,
      coverUrl: item.thumbUrl,
      duration:
          durSec != null && durSec > 0 ? Duration(seconds: durSec) : null,
      isMe: isMe,
    );
  }

  void _playFromIndex(int startIdx) {
    if (startIdx < 0 || startIdx >= album.items.length) return;
    final target = _trackForItem(album.items[startIdx]);
    final remaining = <PlaybackTrack>[];
    for (int i = startIdx + 1; i < album.items.length; i++) {
      final candidate = album.items[i];
      if ((candidate.fileUrl ?? '').isNotEmpty &&
          candidate.message.sendStatus == 1) {
        remaining.add(_trackForItem(candidate));
      }
    }
    unawaited(
      MediaPlaybackCoordinator.instance.startPlayback(
        track: target,
        remainingQueue: remaining,
      ),
    );
  }

  String _getTimeString() {
    try {
      if (formatTime != null) return formatTime!(album.createdAt);
      final dt = DateTime.parse(album.createdAt);
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  Widget _buildStatusIcon({required Color color}) {
    if (album.sendStatus == MessageSendStatus.sending.index) {
      return iconoir.Clock(width: 12, height: 12, color: color);
    }
    if (album.sendStatus == MessageSendStatus.failed.index) {
      return const iconoir.WarningCircle(
        width: 12,
        height: 12,
        color: Colors.redAccent,
      );
    }
    return MessageStatusWidget(
      isRead: album.isRead,
      isOutgoing: isMe,
      colorOverride: color,
    );
  }

  Widget _buildFallbackSenderName(ThemeData theme) {
    final primary = album.primaryMessage;
    final bool canResolveSender = !isMe &&
        !primary.isChannelOrPersonaAuthored &&
        !primary.isMirroredChannelPost &&
        ContactsService.shouldResolveUserIdentity(
          primary.senderId,
          senderChatId: primary.senderChatId,
          isAnonymousAdmin: primary.isFromAnonymousAdmin,
          isMirroredChannelPost: primary.isMirroredChannelPost,
        );
    Widget buildText(String name) => Text(
          name,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: theme.colorScheme.primary,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
    if (!canResolveSender) return buildText(senderName!);
    return ValueListenableBuilder<int>(
      valueListenable: ContactsService.revisionNotifier,
      builder: (_, __, ___) => buildText(
        ContactsService.resolvePeerName(
          primary.senderId,
          senderName!,
          senderChatId: primary.senderChatId,
          isAnonymousAdmin: primary.isFromAnonymousAdmin,
          isMirroredChannelPost: primary.isMirroredChannelPost,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = TileViewportScope.widthOf(context) -
        (hasAvatarGutter ? GroupMessageAvatarRow.gutterWidth : 0.0);
    final double minWidth = math.min(240.0, math.max(210.0, screenWidth - 20.0));
    final double bubbleWidth = (overrideWidth != null && overrideWidth! > 0)
        ? overrideWidth!
        : (screenWidth * 0.78).clamp(minWidth, 360.0);

    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final bool anyItemSelected = selectedMessageIds != null &&
        album.items.any((it) => selectedMessageIds!.contains(it.id));
    final bool shouldHighlight = isSelected ||
        anyItemSelected ||
        isHighlighted ||
        (highlightItemId != null &&
            album.items.any((it) => it.id == highlightItemId));

    final BubbleSurfaceStyle surfaceStyle = BubbleSurfaceStyle.resolve(
      theme: theme,
      themeExt: themeExt,
      isMe: isMe,
      isHighlighted: shouldHighlight,
    );
    final Color onBubbleColor = isChannelCard
        ? (themeExt?.palette.onSurface ?? theme.colorScheme.onSurface)
        : (isMe
            ? (themeExt?.palette.chatBubbleOutgoingText ??
                theme.colorScheme.onPrimary)
            : (themeExt?.palette.chatBubbleIncomingText ??
                theme.colorScheme.onSecondaryContainer));

    final Widget? resolvedHeaderWidget = headerWidget ?? senderHeaderWidget;
    final bool showSender = !isChannelCard &&
        (resolvedHeaderWidget != null ||
            (!isMe && senderName != null && senderName!.isNotEmpty));
    final bool showReplyOrForward =
        !isChannelCard && replyOrForwardWidget != null;

    final double baseBubbleRadius = themeExt?.bubbleRadius ?? 16.0;
    final bool showTail =
        !isChannelCard && overrideBorderRadius == null && isLastInCluster;
    final BorderRadius effectiveBorderRadius = overrideBorderRadius ??
        (isChannelCard
            ? BorderRadius.zero
            : computeClusterBubbleBorderRadius(
                isMe: isMe,
                isFirstInCluster: isFirstInCluster,
                isLastInCluster: isLastInCluster,
                outerRadius: baseBubbleRadius,
                innerRadius: 5.0,
                tailCornerRadius: 4.0,
                hasTail: showTail,
              ));

    final bool usePerRowSelection =
        isSelectionMode && onToggleItemSelect != null && !isChannelCard;
    final primaryMsg = album.primaryMessage;
    final bool isEdited = primaryMsg.isEdited;
    final String? effectId = primaryMsg.effectId;
    final bool hasEffect = effectId != null && effectId.isNotEmpty;
    final Map<String, int> effectiveReactions =
        reactions ?? primaryMsg.reactions;
    final Set<String> effectiveMyReactions =
        myReactions ?? primaryMsg.myReactions;
    final Map<String, List<ReactionUser>> effectiveReactionUsers =
        reactionUsers ?? primaryMsg.reactionUsers;
    final Map<String, ReactionCustomMeta> effectiveReactionMeta =
        reactionCustomMeta ?? primaryMsg.reactionCustomMeta;
    final bool showReactionAvatars =
        chatType != 'channel' && !primaryMsg.isMirroredChannelPost;

    final Widget innerColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSender)
          Padding(
            padding: EdgeInsets.fromLTRB(
              10,
              6,
              10,
              showReplyOrForward ? 2 : 2,
            ),
            child: resolvedHeaderWidget ?? _buildFallbackSenderName(theme),
          ),
        if (showReplyOrForward)
          Padding(
            padding: EdgeInsets.fromLTRB(
              8,
              showSender ? 2 : 6,
              8,
              4,
            ),
            child: replyOrForwardWidget!,
          ),
        for (int i = 0; i < album.items.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 0.6,
              indent: 64,
              endIndent: 12,
              color: onBubbleColor.withValues(alpha: 0.14),
            ),
          _buildTrackRow(context, i, usePerRowSelection),
        ],
        if (!isChannelCard && album.hasCaption)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            child: MetaData(
              metaData: 'message_selectable_content',
              child: TextMessageWidget(
                text: album.caption!,
                entities: album.entities,
                isMe: isMe,
                style: TextStyle(color: onBubbleColor, fontSize: 15),
                onMentionTap: onMentionTap,
                onCommandTap: onCommandTap,
                onHashtagTap: onHashtagTap,
              ),
            ),
          ),
        if (!isChannelCard)
          MessageReactionsRow(
            messageId: primaryMsg.id,
            chatId: primaryMsg.chatId,
            reactions: effectiveReactions,
            myReactions: effectiveMyReactions,
            reactionUsers: effectiveReactionUsers,
            customMeta: effectiveReactionMeta,
            surfaceContext: isMe
                ? ReactionSurfaceContext.insideOutgoing
                : ReactionSurfaceContext.insideIncoming,
            bubbleBaseColor: surfaceStyle.backgroundColor,
            onBubbleColor: onBubbleColor,
            showAvatars: showReactionAvatars,
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            onTap: onReactionTap,
          ),
        if (!isChannelCard && !suppressFooter)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (hasEffect) ...[
                  Icon(
                    Icons.auto_awesome,
                    size: 11,
                    color: onBubbleColor.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 3),
                ],
                if (isEdited) ...[
                  Text(
                    'изм.',
                    style: TextStyle(
                      color: onBubbleColor.withValues(alpha: 0.65),
                      fontSize: 10.5,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  _getTimeString(),
                  style: TextStyle(
                    color: onBubbleColor.withValues(alpha: 0.7),
                    fontSize: 11,
                  ),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  _buildStatusIcon(color: onBubbleColor),
                ],
              ],
            ),
          ),
      ],
    );

    final Widget bubbleBox = MetaData(
      metaData: 'message_bubble_box',
      child: SizedBox(
        width: bubbleWidth,
        child: isChannelCard
            ? innerColumn
            : ViewportGradientBox(
                borderRadius: effectiveBorderRadius,
                gradientColors: surfaceStyle.gradientColors,
                solidColor: surfaceStyle.backgroundColor,
                overlayTintColor: surfaceStyle.selectionOverlayTint,
                hasTail: showTail,
                isMe: isMe,
                child: innerColumn,
              ),
      ),
    );

    final EdgeInsets effectiveMargin = suppressMargin
        ? EdgeInsets.zero
        : EdgeInsets.only(
            top: isFirstInCluster ? 4.0 : 2.0,
            bottom: isLastInCluster ? 4.0 : 2.0,
            left: hasAvatarGutter ? 0.0 : 10.0,
            right: 10.0,
          );

    final Widget bubbleContent = Padding(
      padding: effectiveMargin,
      child: bubbleBox,
    );

    final String interactiveKey =
        (primaryMsg.localId != null && primaryMsg.localId!.isNotEmpty)
            ? primaryMsg.localId!
            : (primaryMsg.id.isNotEmpty
                ? primaryMsg.id
                : 'audio_album_${primaryMsg.createdAt}');

    if (isChannelCard) {
      return MessageInteractiveScope(
        messageKey: interactiveKey,
        child: bubbleContent,
      );
    }

    final Widget aligned = Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: bubbleContent,
    );

    final Color rowHighlightColor = themeExt?.palette.messageSelectionOverlay ??
        theme.colorScheme.primary.withValues(alpha: 0.18);

    Widget rowContent = aligned;
    if (isSelectionMode && !usePerRowSelection && !hasAvatarGutter) {
      rowContent = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 10.0, right: 2.0),
            child: MessageSelectionCheckbox(isSelected: isSelected),
          ),
          Expanded(child: IgnorePointer(child: aligned)),
        ],
      );
    } else if (isSelectionMode && !usePerRowSelection) {
      rowContent = IgnorePointer(child: aligned);
    }

    return MessageInteractiveScope(
      messageKey: interactiveKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        color: (!hasAvatarGutter && shouldHighlight)
            ? rowHighlightColor
            : Colors.transparent,
        child: rowContent,
      ),
    );
  }

  Widget _buildTrackRow(
    BuildContext context,
    int index,
    bool usePerRowSelection,
  ) {
    final item = album.items[index];
    final msg = item.message;
    final durSec = item.duration ?? msg.duration;
    final isRowHighlighted = highlightItemId != null && item.id == highlightItemId;
    final isItemSelected =
        usePerRowSelection && (selectedMessageIds?.contains(item.id) ?? false);

    final Widget trackWidget = AudioMessageWidget(
      key: ValueKey('gaudio_${msg.localId ?? msg.id}'),
      messageId: msg.id,
      localId: msg.localId ?? msg.id,
      audioUrl: msg.fileUrl ?? '',
      fileName: item.fileName,
      title: item.title,
      artist: item.artist,
      albumName: item.albumName,
      thumbUrl: item.thumbUrl,
      thumbBase64: item.thumbBase64,
      codec: item.codec,
      bitrate: item.bitrate,
      duration: durSec != null && durSec > 0 ? Duration(seconds: durSec) : null,
      fileSize: item.fileSize,
      isMe: isMe,
      isRead: msg.isRead,
      sendStatus: msg.sendStatus,
      chatId: msg.chatId,
      chatType: chatType,
      chatTitle: chatTitle,
      senderId: msg.senderId,
      senderName: senderName ?? msg.senderName,
      isCompactRow: true,
      onPlayTap: usePerRowSelection
          ? () => onToggleItemSelect!(msg)
          : () => _playFromIndex(index),
    );

    if (!usePerRowSelection) {
      return Container(
        color: isRowHighlighted
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.22)
            : Colors.transparent,
        child: trackWidget,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onToggleItemSelect!(msg),
      child: Container(
        color: isRowHighlighted
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.22)
            : Colors.transparent,
        child: Row(
          children: [
            Expanded(child: trackWidget),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: MessageSelectionCheckbox(isSelected: isItemSelected),
            ),
          ],
        ),
      ),
    );
  }
}
