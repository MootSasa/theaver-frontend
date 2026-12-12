import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import '../../config/app_config.dart';
import '../../models/media_album.dart';
import '../../models/theav_media_item.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/glass_toast_service.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_send_coordinator.dart';
import '../media_viewer/theav_media_viewer.dart';
import '../theme/viewport_gradient_box.dart';
import 'blurred_media_placeholder.dart';
import 'bubble_tail_painter.dart';
import 'group_message_avatar_row.dart' show GroupMessageAvatarRow;
import 'grouped_audio_bubble.dart';
import 'grouped_documents_bubble.dart';
import 'media_album_layout.dart';
import 'media_download_button.dart';
import 'media_spoiler_overlay.dart';
import 'message_bubble.dart';
import 'message_interactive_state.dart';
import 'message_status_widget.dart';
import 'theav_upload_progress.dart';
import 'text_message_widget.dart';
import '../chat/reactions_panel.dart';
import '../tiling/tile_viewport_scope.dart';

/// Widget rendering a Theaver collage bubble for 2–10 media items.
class MediaAlbumWidget extends StatelessWidget {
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
  final Function(String url, String name, String type)? onFileTap;
  final void Function(MediaAlbum album, int itemIndex, MediaAlbumItem item)?
      onAlbumItemTap;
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
  final bool hasProtectedContent;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onCommandTap;
  final ValueChanged<String>? onHashtagTap;

  const MediaAlbumWidget({
    Key? key,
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
    this.onFileTap,
    this.onAlbumItemTap,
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
    this.hasProtectedContent = false,
    this.onMentionTap,
    this.onCommandTap,
    this.onHashtagTap,
  }) : super(key: key);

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
    if (!canResolveSender) {
      return buildText(senderName!);
    }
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

  MediaAlbumWidget copyWithKey(Key? newKey) {
    return MediaAlbumWidget(
      key: newKey,
      album: album,
      isMe: isMe,
      currentUserId: currentUserId,
      chatType: chatType,
      chatTitle: chatTitle,
      senderName: senderName,
      senderHeaderWidget: senderHeaderWidget,
      headerWidget: headerWidget,
      replyOrForwardWidget: replyOrForwardWidget,
      reactions: reactions,
      myReactions: myReactions,
      reactionUsers: reactionUsers,
      reactionCustomMeta: reactionCustomMeta,
      onReactionTap: onReactionTap,
      hasAvatarGutter: hasAvatarGutter,
      formatTime: formatTime,
      onFileTap: onFileTap,
      onAlbumItemTap: onAlbumItemTap,
      isHighlighted: false,
      isSelected: false,
      isSelectionMode: false,
      highlightItemId: null,
      isFirstInCluster: isFirstInCluster,
      isLastInCluster: isLastInCluster,
      isChannelCard: isChannelCard,
      suppressMargin: suppressMargin,
      suppressFooter: suppressFooter,
      overrideWidth: overrideWidth,
      overrideBorderRadius: overrideBorderRadius,
      hasProtectedContent: hasProtectedContent,
      onMentionTap: onMentionTap,
      onCommandTap: onCommandTap,
      onHashtagTap: onHashtagTap,
    );
  }

  void _openViewer(BuildContext context, int index) {
    if (onAlbumItemTap != null) {
      onAlbumItemTap!(album, index, album.items[index]);
      return;
    }
    final items = album.items
        .map(
          (it) => TheavMediaItem.fromMessage(
            it.message,
            fallbackCaption: album.caption,
            fallbackEntities: album.entities,
            hasProtectedContent: hasProtectedContent,
          ),
        )
        .toList(growable: false);
    TheavMediaViewer.open<void>(
      context,
      items: items,
      initialIndex: index,
    );
  }

  AlbumTilePosition _resolveTilePosition({
    required AlbumTilePosition pos,
    required BorderRadius outerRadius,
    required bool applyTopCorners,
    required bool applyBottomCorners,
  }) {
    final BorderRadius base = pos.borderRadius;
    final BorderRadius resolved = BorderRadius.only(
      topLeft: applyTopCorners && base.topLeft != Radius.zero
          ? outerRadius.topLeft
          : Radius.zero,
      topRight: applyTopCorners && base.topRight != Radius.zero
          ? outerRadius.topRight
          : Radius.zero,
      bottomLeft: applyBottomCorners && base.bottomLeft != Radius.zero
          ? outerRadius.bottomLeft
          : Radius.zero,
      bottomRight: applyBottomCorners && base.bottomRight != Radius.zero
          ? outerRadius.bottomRight
          : Radius.zero,
    );
    if (resolved == base) return pos;
    return AlbumTilePosition(
      left: pos.left,
      top: pos.top,
      width: pos.width,
      height: pos.height,
      borderRadius: resolved,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (album.kind == MediaAlbumKind.documents) {
      return GroupedDocumentsBubble(
        album: album,
        isMe: isMe,
        currentUserId: currentUserId,
        chatType: chatType,
        senderName: senderName,
        senderHeaderWidget: senderHeaderWidget,
        headerWidget: headerWidget,
        replyOrForwardWidget: replyOrForwardWidget,
        reactions: reactions,
        myReactions: myReactions,
        reactionUsers: reactionUsers,
        reactionCustomMeta: reactionCustomMeta,
        onReactionTap: onReactionTap,
        hasAvatarGutter: hasAvatarGutter,
        formatTime: formatTime,
        onFileTap: hasProtectedContent
            ? (_, __, ___) {
                GlassToastService().show(
                  context,
                  'Сохранение и пересылка запрещены в этом чате',
                  icon: Icons.lock_outline_rounded,
                );
              }
            : onFileTap,
        isHighlighted: isHighlighted,
        isSelected: isSelected,
        isSelectionMode: isSelectionMode,
        selectedMessageIds: selectedMessageIds,
        onToggleItemSelect: onToggleItemSelect,
        highlightItemId: highlightItemId,
        isFirstInCluster: isFirstInCluster,
        isLastInCluster: isLastInCluster,
        isChannelCard: isChannelCard,
        suppressMargin: suppressMargin,
        suppressFooter: suppressFooter,
        overrideWidth: overrideWidth,
        overrideBorderRadius: overrideBorderRadius,
        onMentionTap: onMentionTap,
        onCommandTap: onCommandTap,
        onHashtagTap: onHashtagTap,
        hasProtectedContent: hasProtectedContent,
      );
    }

    if (album.kind == MediaAlbumKind.audio) {
      return GroupedAudioBubble(
        album: album,
        isMe: isMe,
        currentUserId: currentUserId,
        chatType: chatType,
        chatTitle: chatTitle,
        senderName: senderName,
        senderHeaderWidget: senderHeaderWidget,
        headerWidget: headerWidget,
        replyOrForwardWidget: replyOrForwardWidget,
        reactions: reactions,
        myReactions: myReactions,
        reactionUsers: reactionUsers,
        reactionCustomMeta: reactionCustomMeta,
        onReactionTap: onReactionTap,
        hasAvatarGutter: hasAvatarGutter,
        formatTime: formatTime,
        isHighlighted: isHighlighted,
        isSelected: isSelected,
        isSelectionMode: isSelectionMode,
        selectedMessageIds: selectedMessageIds,
        onToggleItemSelect: onToggleItemSelect,
        highlightItemId: highlightItemId,
        isFirstInCluster: isFirstInCluster,
        isLastInCluster: isLastInCluster,
        isChannelCard: isChannelCard,
        suppressMargin: suppressMargin,
        suppressFooter: suppressFooter,
        overrideWidth: overrideWidth,
        overrideBorderRadius: overrideBorderRadius,
        onMentionTap: onMentionTap,
        onCommandTap: onCommandTap,
        onHashtagTap: onHashtagTap,
      );
    }

    final screenWidth = TileViewportScope.widthOf(context) -
        (hasAvatarGutter ? GroupMessageAvatarRow.gutterWidth : 0.0);
    final double minAlbumWidth =
        math.min(220.0, math.max(180.0, screenWidth - 20.0));
    final double albumWidth = (overrideWidth != null && overrideWidth! > 0)
        ? overrideWidth!
        : (screenWidth * 0.76).clamp(minAlbumWidth, 380.0);

    final double frameInset = isChannelCard ? 0.0 : 2.0;
    final double mosaicWidth = math.max(120.0, albumWidth - frameInset * 2);

    final layoutResult = MediaAlbumLayoutCalculator.computeLayout(
      items: album.items,
      maxWidth: mosaicWidth,
      isMe: isMe,
    );
    final albumHeight = layoutResult.totalHeight;
    final positions = layoutResult.positions;

    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final bool anyTileSelected = selectedMessageIds != null &&
        album.items.any((it) => selectedMessageIds!.contains(it.id));
    final bool shouldHighlightAlbum = isSelected ||
        anyTileSelected ||
        isHighlighted ||
        (highlightItemId != null &&
            album.items.any((it) => it.id == highlightItemId));

    final Widget? resolvedHeaderWidget =
        headerWidget ?? senderHeaderWidget;
    final bool showSender = !isChannelCard &&
        (resolvedHeaderWidget != null ||
            (!isMe && senderName != null && senderName!.isNotEmpty));
    final bool showReplyOrForward =
        !isChannelCard && replyOrForwardWidget != null;
    final bool hasTopBubbleSection = showSender || showReplyOrForward;

    final BubbleSurfaceStyle surfaceStyle = BubbleSurfaceStyle.resolve(
      theme: theme,
      themeExt: themeExt,
      isMe: isMe,
      isHighlighted: shouldHighlightAlbum,
    );
    final Color onBubbleColor = isMe
        ? (themeExt?.palette.chatBubbleOutgoingText ?? theme.colorScheme.onPrimary)
        : (themeExt?.palette.chatBubbleIncomingText ??
            theme.colorScheme.onSecondaryContainer);

    final double baseBubbleRadius = themeExt?.bubbleRadius ?? 16.0;
    final bool showTail = !isChannelCard &&
        overrideBorderRadius == null &&
        isLastInCluster;
    final BorderRadius effectiveBorderRadius = overrideBorderRadius ??
        (isChannelCard
            ? BorderRadius.vertical(top: Radius.circular(baseBubbleRadius))
            : computeClusterBubbleBorderRadius(
                isMe: isMe,
                isFirstInCluster: isFirstInCluster,
                isLastInCluster: isLastInCluster,
                outerRadius: baseBubbleRadius,
                innerRadius: 5.0,
                tailCornerRadius: 4.0,
                hasTail: showTail,
              ));

    // Concentric inner tile corners so the 2dp bubble frame follows the exact
    // outer curvature without double-clipping fringes.
    Radius insetCorner(Radius r) {
      if (frameInset <= 0.0) return r;
      return Radius.circular(math.max(0.0, r.x - frameInset));
    }

    final Radius tailPhotoCorner = Radius.circular(
      math.min(10.0, math.max(4.0, baseBubbleRadius - 6.0)),
    );
    final BorderRadius mosaicOuterRadius = BorderRadius.only(
      topLeft: insetCorner(effectiveBorderRadius.topLeft),
      topRight: insetCorner(effectiveBorderRadius.topRight),
      bottomLeft: (!isMe && showTail && !album.hasCaption)
          ? tailPhotoCorner
          : insetCorner(effectiveBorderRadius.bottomLeft),
      bottomRight: (isMe && showTail && !album.hasCaption)
          ? tailPhotoCorner
          : insetCorner(effectiveBorderRadius.bottomRight),
    );

    final bool applyTopTileCorners = isChannelCard || !hasTopBubbleSection;
    final bool applyBottomTileCorners = isChannelCard || !album.hasCaption;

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
    final bool reactionsInsideAlbum = !isChannelCard;

    final Widget albumReactionsRow = MessageReactionsRow(
      messageId: primaryMsg.id,
      chatId: primaryMsg.chatId,
      reactions: effectiveReactions,
      myReactions: effectiveMyReactions,
      reactionUsers: effectiveReactionUsers,
      customMeta: effectiveReactionMeta,
      surfaceContext: reactionsInsideAlbum
          ? (isMe
              ? ReactionSurfaceContext.insideOutgoing
              : ReactionSurfaceContext.insideIncoming)
          : ReactionSurfaceContext.outsideMedia,
      bubbleBaseColor: surfaceStyle.backgroundColor,
      onBubbleColor: onBubbleColor,
      wrapEnd: false,
      showAvatars: showReactionAvatars,
      padding: album.hasCaption
          ? const EdgeInsets.only(top: 6.0)
          : const EdgeInsets.fromLTRB(8.0, 4.0, 8.0, 7.0),
      onTap: onReactionTap,
    );

    final Widget mosaicWidget = Padding(
      padding: EdgeInsets.fromLTRB(
        frameInset,
        (isChannelCard || hasTopBubbleSection) ? 0.0 : frameInset,
        frameInset,
        (isChannelCard || album.hasCaption) ? 0.0 : frameInset,
      ),
      child: SizedBox(
        width: mosaicWidth,
        height: albumHeight,
        child: Stack(
          children: [
            Positioned.fill(
              child: MediaSpoilerOverlay(
                messageId: primaryMsg.id,
                hasSpoiler: album.hasMediaSpoiler,
                borderRadius: 0.0,
                child: Stack(
                  children: [
                    for (int i = 0; i < positions.length; i++)
                      _buildTile(
                        context,
                        album.items[i],
                        _resolveTilePosition(
                          pos: positions[i],
                          outerRadius: mosaicOuterRadius,
                          applyTopCorners: applyTopTileCorners,
                          applyBottomCorners: applyBottomTileCorners,
                        ),
                        i,
                      ),
                  ],
                ),
              ),
            ),

            // Floating time pill if captionless
            if (!isChannelCard && !suppressFooter && !album.hasCaption)
              Positioned(
                bottom: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasEffect) ...[
                        const Icon(
                          Icons.auto_awesome,
                          size: 11,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 3),
                      ],
                      if (isEdited) ...[
                        const Text(
                          'изм.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 10.5,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        _getTimeString(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (isMe) ...[
                        const SizedBox(width: 3),
                        _buildStatusIcon(),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );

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
              showReplyOrForward ? 2 : 4,
            ),
            child: resolvedHeaderWidget ?? _buildFallbackSenderName(theme),
          ),
        if (showReplyOrForward)
          Padding(
            padding: EdgeInsets.fromLTRB(
              8,
              showSender ? 2 : 6,
              8,
              6,
            ),
            child: replyOrForwardWidget!,
          ),
        // 1. Mosaic Collage Container
        mosaicWidget,

        // 2. Caption Text & Meta (if present and not handled externally by ChannelPostCard)
        if (!isChannelCard && album.hasCaption)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MetaData(
                  metaData: 'message_selectable_content',
                  child: TextMessageWidget(
                    text: album.caption!,
                    entities: album.entities,
                    isMe: isMe,
                    style: TextStyle(
                      color: onBubbleColor,
                      fontSize: 15,
                    ),
                    onMentionTap: onMentionTap,
                    onCommandTap: onCommandTap,
                    onHashtagTap: onHashtagTap,
                  ),
                ),
                if (!suppressFooter) ...[
                  const SizedBox(height: 4),
                  Row(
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
                ],
                albumReactionsRow,
              ],
            ),
          )
        else if (!isChannelCard)
          albumReactionsRow,
      ],
    );

    final Widget albumBox = MetaData(
      metaData: 'message_bubble_box',
      child: SizedBox(
        width: albumWidth,
        child: isChannelCard
            ? ClipRRect(
                borderRadius: effectiveBorderRadius,
                child: ColoredBox(
                  color: themeExt?.palette.chatBubbleIncoming ??
                      theme.colorScheme.surfaceContainerHigh,
                  child: innerColumn,
                ),
              )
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

    final Widget albumContent = Padding(
      padding: effectiveMargin,
      child: albumBox,
    );

    final String interactiveAlbumKey =
        (primaryMsg.localId != null && primaryMsg.localId!.isNotEmpty)
            ? primaryMsg.localId!
            : (primaryMsg.id.isNotEmpty
                ? primaryMsg.id
                : 'album_${primaryMsg.createdAt}');

    if (isChannelCard) {
      return MessageInteractiveScope(
        messageKey: interactiveAlbumKey,
        child: albumContent,
      );
    }

    final Widget albumWithReactions = reactionsInsideAlbum
        ? albumContent
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              albumContent,
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: albumWidth + 20.0),
                child: albumReactionsRow,
              ),
            ],
          );

    final Widget alignedAlbum = Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: albumWithReactions,
    );

    final Color rowHighlightColor = themeExt?.palette.messageSelectionOverlay ??
        theme.colorScheme.primary.withValues(alpha: 0.18);

    final bool usePerTileSelection =
        isSelectionMode && onToggleItemSelect != null && !isChannelCard;
    Widget rowContent = alignedAlbum;
    if (isSelectionMode && !usePerTileSelection && !hasAvatarGutter) {
      rowContent = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 10.0, right: 2.0),
            child: MessageSelectionCheckbox(isSelected: isSelected),
          ),
          Expanded(child: alignedAlbum),
        ],
      );
    } else if (isSelectionMode && !usePerTileSelection) {
      rowContent = IgnorePointer(
        child: alignedAlbum,
      );
    }

    return MessageInteractiveScope(
      messageKey: interactiveAlbumKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        color: (!hasAvatarGutter && shouldHighlightAlbum)
            ? rowHighlightColor
            : Colors.transparent,
        child: rowContent,
      ),
    );
  }

  Widget _buildTile(
    BuildContext context,
    MediaAlbumItem item,
    AlbumTilePosition pos,
    int index,
  ) {
    final stableId = item.message.localId ?? item.id;
    final bool perTileSelect =
        isSelectionMode && onToggleItemSelect != null && !isChannelCard;
    final bool isTileSelected =
        perTileSelect && (selectedMessageIds?.contains(item.id) ?? false);
    return _AlbumTileWidget(
      key: ValueKey('album_tile_$stableId'),
      item: item,
      pos: pos,
      index: index,
      chatType: chatType,
      saveToGallery: !isMe && !hasProtectedContent,
      isHighlighted: highlightItemId != null && item.id == highlightItemId,
      isSelectionMode: perTileSelect,
      isTileSelected: isTileSelected,
      onTap: perTileSelect
          ? () => onToggleItemSelect!(item.message)
          : () => _openViewer(context, index),
    );
  }

  String _getTimeString() {
    try {
      if (formatTime != null) return formatTime!(album.createdAt);
      final dt = DateTime.parse(album.createdAt);
      final hour = dt.hour.toString().padLeft(2, '0');
      final minute = dt.minute.toString().padLeft(2, '0');
      return '$hour:$minute';
    } catch (_) {
      return '';
    }
  }

  Widget _buildStatusIcon({Color color = Colors.white}) {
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
}

class _AlbumTileWidget extends StatefulWidget {
  final MediaAlbumItem item;
  final AlbumTilePosition pos;
  final int index;
  final String? chatType;
  final bool saveToGallery;
  final bool isHighlighted;
  final bool isSelectionMode;
  final bool isTileSelected;
  final VoidCallback onTap;

  const _AlbumTileWidget({
    Key? key,
    required this.item,
    required this.pos,
    required this.index,
    this.chatType,
    this.saveToGallery = false,
    this.isHighlighted = false,
    this.isSelectionMode = false,
    this.isTileSelected = false,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_AlbumTileWidget> createState() => _AlbumTileWidgetState();
}

class _AlbumTileWidgetState extends State<_AlbumTileWidget> {
  final GlobalKey<MediaDownloadButtonState> _downloadButtonKey =
      GlobalKey<MediaDownloadButtonState>();
  File? _cachedFile;
  Uint8List? _cachedFirstFrame;

  @override
  void initState() {
    super.initState();
    _syncCacheImmediate();
    _checkCache();
  }

  @override
  void didUpdateWidget(covariant _AlbumTileWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.fileUrl != widget.item.fileUrl) {
      final bool wasUploading =
          oldWidget.item.message.sendStatus != 1 &&
              widget.item.message.sendStatus == 1;
      final prevFile = _cachedFile;
      final prevThumb = _cachedFirstFrame;
      if (!wasUploading) {
        _cachedFile = null;
        _cachedFirstFrame = null;
      }
      _syncCacheImmediate();
      if (wasUploading) {
        if (_cachedFile == null &&
            prevFile != null &&
            prevFile.existsSync()) {
          _cachedFile = prevFile;
        }
        if (_cachedFirstFrame == null && prevThumb != null) {
          _cachedFirstFrame = prevThumb;
        }
      }
      _checkCache();
    }
  }

  void _syncCacheImmediate() {
    final rawUrl = widget.item.fileUrl ?? '';
    final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
    if (resolvedUrl.isEmpty) return;
    final syncFile =
        MediaCacheManager.instance.getCachedFileSync(resolvedUrl) ??
            MediaCacheManager.instance.getCachedFileSync(rawUrl);
    if (syncFile != null) {
      _cachedFile = syncFile;
      if (widget.item.isVideo) {
        _cachedFirstFrame = MediaCacheManager.instance
            .getCachedVideoThumbnailSync(syncFile.path);
      }
    }
  }

  Future<void> _checkCache() async {
    final rawUrl = widget.item.fileUrl ?? '';
    final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
    if (resolvedUrl.isNotEmpty) {
      final f = await MediaCacheManager.instance.getCachedFile(resolvedUrl);
      if (mounted && f != null) {
        if (_cachedFile?.path != f.path) {
          setState(() => _cachedFile = f);
        }
        if (widget.item.isVideo && _cachedFirstFrame == null) {
          final syncThumb =
              MediaCacheManager.instance.getCachedVideoThumbnailSync(f.path);
          if (syncThumb != null) {
            setState(() => _cachedFirstFrame = syncThumb);
          } else {
            _extractLocalFirstFrame(f.path);
          }
        }
      }
    }
  }

  Future<void> _extractLocalFirstFrame(String filePath) async {
    final bytes = await MediaCacheManager.instance.extractVideoThumbnail(filePath);
    if (bytes != null && mounted) {
      setState(() {
        _cachedFirstFrame = bytes;
      });
    }
  }

  String _formatDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final pos = widget.pos;
    final isCached = _cachedFile != null;
    final bool isUploadingOrFailed = item.message.sendStatus != 1;
    final String itemLocalId = item.message.localId ?? item.id;
    final rawUrl = item.fileUrl ?? '';
    final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
    final rawThumbUrl = item.thumbUrl ?? '';
    final resolvedThumbUrl = rawThumbUrl.isNotEmpty
        ? (AppConfig.resolveMediaUrl(rawThumbUrl) ?? rawThumbUrl)
        : null;
    final autoDownload = MediaCacheManager.instance.shouldAutoDownload(
      messageType: item.isVideo ? 'video' : 'image',
      fileSize: item.fileSize,
      chatType: widget.chatType,
    );

    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final Widget visualLayer = Hero(
      tag: TheavMediaItem.heroTagForMessage(
        messageId: item.id,
        rawOrResolvedUrl: resolvedUrl,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Blurred placeholder stays mounted underneath so sharp media crossfades
          // in seamlessly with zero black flash while async image decode completes.
          BlurredMediaPlaceholder(
            thumbBase64: item.thumbBase64,
            aspectRatio: item.aspectRatio,
          ),

          // 2. Real first frame / thumbnail for video (immediate, even before video cache finishes)
          if (item.isVideo) ...[
            if (_cachedFirstFrame != null)
              Image.memory(
                _cachedFirstFrame!,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.low,
                gaplessPlayback: true,
                frameBuilder: theavMediaFadeInFrameBuilder,
              )
            else if (resolvedThumbUrl != null && resolvedThumbUrl.isNotEmpty)
              RemoteVideoThumbnailImage(
                thumbUrl: resolvedThumbUrl,
                cacheWidth: 600,
              ),
          ],

          // 3. Display photo when cached or local file exists
          if (!item.isVideo && _cachedFile != null)
            Image.file(
              _cachedFile!,
              cacheWidth: (pos.width * dpr).round().clamp(180, 960),
              filterQuality: FilterQuality.low,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              frameBuilder: theavMediaFadeInFrameBuilder,
            ),
        ],
      ),
    );

    return Positioned(
      left: pos.left,
      top: pos.top,
      width: pos.width,
      height: pos.height,
      child: ClipRRect(
        borderRadius: pos.borderRadius,
        child: Container(
          color: const Color(0xFF181818),
          child: GestureDetector(
            onTap: () {
              if (widget.isSelectionMode) {
                widget.onTap();
                return;
              }
              if (!isUploadingOrFailed && !isCached && !item.isVideo) {
                _downloadButtonKey.currentState?.handleTap();
                return;
              }
              widget.onTap();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                visualLayer,

                // 4a. Inline Theaver upload progress overlay per album tile
                if (isUploadingOrFailed)
                  TheavMediaUploadOverlay(
                    localId: itemLocalId,
                    chatId: item.message.chatId,
                    groupedId: item.message.groupedId,
                    fileSize: item.fileSize,
                    sendStatus: item.message.sendStatus,
                    indicatorSize: 40.0,
                    showSizeBadge: false,
                    onCancel: () =>
                        MediaSendCoordinator.instance.cancelUpload(itemLocalId),
                    onRetry: () {
                      final gid = item.message.groupedId;
                      if (gid != null && gid.isNotEmpty) {
                        MediaSendCoordinator.instance.retryAlbum(
                          item.message.chatId,
                          gid,
                        );
                      } else {
                        MediaSendCoordinator.instance.retryMessage(itemLocalId);
                      }
                    },
                  )
                // 4b. Download button / progress / size pill
                else if (resolvedUrl.isNotEmpty && (!isCached || item.isVideo))
                  MediaDownloadButton(
                    key: _downloadButtonKey,
                    url: resolvedUrl,
                    fileSize: item.fileSize,
                    isVideo: item.isVideo,
                    autoDownload: autoDownload,
                    chatType: widget.chatType,
                    saveToGallery: widget.saveToGallery,
                    onDownloaded: _checkCache,
                    onPlayVideo: widget.onTap,
                  ),

                // 5. Video duration badge (top-left)
                if (!isUploadingOrFailed && item.isVideo)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const iconoir.Play(
                            color: Colors.white,
                            width: 10,
                            height: 10,
                          ),
                          if (item.duration != null && item.duration! > 0) ...[
                            const SizedBox(width: 3),
                            Text(
                              _formatDuration(item.duration!),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                // 6. Per-tile selection circle (Telegram parity)
                if (widget.isSelectionMode)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: MessageSelectionCheckbox(
                        isSelected: widget.isTileSelected,
                      ),
                    ),
                  ),

                // 7. Highlight border & glow overlay when this specific tile is targeted
                if (widget.isHighlighted || widget.isTileSelected)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: widget.isHighlighted ? 0.35 : 0.18),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                            width: widget.isHighlighted ? 3.0 : 2.0,
                          ),
                          borderRadius: pos.borderRadius,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
