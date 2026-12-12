import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/media_album.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/glass_toast_service.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_send_coordinator.dart';
import '../chat/reactions_panel.dart';
import '../theme/viewport_gradient_box.dart';
import '../tiling/tile_viewport_scope.dart';
import 'bubble_tail_painter.dart';
import 'group_message_avatar_row.dart' show GroupMessageAvatarRow;
import 'message_bubble.dart';
import 'message_interactive_state.dart';
import 'message_status_widget.dart';
import 'text_message_widget.dart';
import 'theav_upload_progress.dart';

/// Telegram-style shared bubble stacking 2–10 grouped documents (`MediaAlbumKind.documents`)
/// with thin dividers, extension badges / mini thumbnails, per-file download & upload progress,
/// per-row selection circles in selection mode, single shared caption, footer, and reactions.
class GroupedDocumentsBubble extends StatelessWidget {
  final MediaAlbum album;
  final bool isMe;
  final String currentUserId;
  final String? chatType;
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
  final bool hasProtectedContent;

  const GroupedDocumentsBubble({
    super.key,
    required this.album,
    required this.isMe,
    required this.currentUserId,
    this.chatType,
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
    this.hasProtectedContent = false,
  });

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
    final double minWidth = math.min(240.0, math.max(200.0, screenWidth - 20.0));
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
              indent: 62,
              endIndent: 12,
              color: onBubbleColor.withValues(alpha: 0.14),
            ),
          _GroupedDocumentRow(
            key: ValueKey(
              'gdoc_${album.items[i].message.localId ?? album.items[i].id}',
            ),
            item: album.items[i],
            isMe: isMe,
            onBubbleColor: onBubbleColor,
            chatType: chatType,
            isHighlighted: highlightItemId != null &&
                album.items[i].id == highlightItemId,
            isSelectionMode: usePerRowSelection,
            isItemSelected: usePerRowSelection &&
                (selectedMessageIds?.contains(album.items[i].id) ?? false),
            onToggleSelect: usePerRowSelection
                ? () => onToggleItemSelect!(album.items[i].message)
                : null,
            onFileTap: onFileTap,
            hasProtectedContent: hasProtectedContent,
          ),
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
                : 'doc_album_${primaryMsg.createdAt}');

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
}

class _GroupedDocumentRow extends StatefulWidget {
  final MediaAlbumItem item;
  final bool isMe;
  final Color onBubbleColor;
  final String? chatType;
  final bool isHighlighted;
  final bool isSelectionMode;
  final bool isItemSelected;
  final VoidCallback? onToggleSelect;
  final Function(String url, String name, String type)? onFileTap;
  final bool hasProtectedContent;

  const _GroupedDocumentRow({
    super.key,
    required this.item,
    required this.isMe,
    required this.onBubbleColor,
    this.chatType,
    this.isHighlighted = false,
    this.isSelectionMode = false,
    this.isItemSelected = false,
    this.onToggleSelect,
    this.onFileTap,
    this.hasProtectedContent = false,
  });

  @override
  State<_GroupedDocumentRow> createState() => _GroupedDocumentRowState();
}

class _GroupedDocumentRowState extends State<_GroupedDocumentRow> {
  bool _isDownloaded = false;
  bool _isDownloading = false;
  double _progress = 0.0;
  String? _cachedPath;
  int _resolvedSize = 0;
  Uint8List? _decodedThumbBytes;
  ValueNotifier<DownloadByteProgress>? _byteNotifier;

  bool get _isUploadingOrFailed => widget.item.message.sendStatus != 1;

  String get _resolvedUrl {
    final raw = widget.item.fileUrl ?? '';
    return AppConfig.resolveMediaUrl(raw) ?? raw;
  }

  String get _fileName {
    final fn = widget.item.fileName?.trim() ?? '';
    if (fn.isNotEmpty) return fn;
    final url = widget.item.fileUrl ?? '';
    final base = p.basename(url.split('?').first);
    return base.isNotEmpty ? base : 'Документ';
  }

  @override
  void initState() {
    super.initState();
    _resolvedSize = widget.item.fileSize ?? 0;
    _decodeThumb();
    if (!_isUploadingOrFailed) {
      _syncCacheImmediate();
      _checkCache();
    }
  }

  @override
  void didUpdateWidget(covariant _GroupedDocumentRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.thumbBase64 != widget.item.thumbBase64) {
      _decodeThumb();
    }
    if ((widget.item.fileSize ?? 0) > 0 &&
        widget.item.fileSize != _resolvedSize) {
      _resolvedSize = widget.item.fileSize!;
    }
    if (oldWidget.item.fileUrl != widget.item.fileUrl ||
        oldWidget.item.message.sendStatus != widget.item.message.sendStatus) {
      _detachByteNotifier();
      _isDownloaded = false;
      _isDownloading = false;
      _cachedPath = null;
      _progress = 0.0;
      if (!_isUploadingOrFailed) {
        _syncCacheImmediate();
        _checkCache();
      }
    }
  }

  @override
  void dispose() {
    _detachByteNotifier();
    super.dispose();
  }

  void _decodeThumb() {
    final raw = widget.item.thumbBase64?.trim() ?? '';
    if (raw.isEmpty) {
      _decodedThumbBytes = null;
      return;
    }
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      _decodedThumbBytes = base64Decode(clean);
    } catch (_) {
      _decodedThumbBytes = null;
    }
  }

  void _attachByteNotifier() {
    if (kIsWeb || _resolvedUrl.isEmpty) return;
    _detachByteNotifier();
    _byteNotifier =
        MediaCacheManager.instance.getByteProgressNotifier(_resolvedUrl);
    _byteNotifier?.addListener(_onByteProgress);
  }

  void _detachByteNotifier() {
    _byteNotifier?.removeListener(_onByteProgress);
    _byteNotifier = null;
  }

  void _onByteProgress() {
    if (!mounted || _byteNotifier == null) return;
    final bp = _byteNotifier!.value;
    final downloading = MediaCacheManager.instance.isDownloading(_resolvedUrl);
    if (bp.fraction >= 1.0 && !downloading) {
      _checkCache();
      return;
    }
    setState(() {
      _isDownloading = downloading;
      _progress = bp.fraction;
      if (bp.totalBytes > 0 && _resolvedSize <= 0) {
        _resolvedSize = bp.totalBytes;
      }
    });
  }

  void _syncCacheImmediate() {
    if (kIsWeb || _isUploadingOrFailed || _resolvedUrl.isEmpty) return;
    final syncFile = MediaCacheManager.instance.getCachedFileSync(_resolvedUrl);
    if (syncFile != null) {
      _isDownloaded = true;
      _cachedPath = syncFile.path;
      _progress = 1.0;
      if (_resolvedSize <= 0) {
        try {
          _resolvedSize = syncFile.lengthSync();
        } catch (_) {}
      }
    }
  }

  Future<void> _checkCache() async {
    if (kIsWeb || _isUploadingOrFailed || _resolvedUrl.isEmpty) return;
    final checkedUrl = _resolvedUrl;
    try {
      final cached = await MediaCacheManager.instance.getCachedFile(checkedUrl);
      if (!mounted || _resolvedUrl != checkedUrl || _isUploadingOrFailed) {
        return;
      }
      if (cached != null && await cached.exists()) {
        final len = await cached.length();
        if (len > 0) {
          _detachByteNotifier();
          setState(() {
            _isDownloaded = true;
            _isDownloading = false;
            _cachedPath = cached.path;
            _progress = 1.0;
            if (_resolvedSize <= 0) _resolvedSize = len;
          });
          return;
        }
      }
      if (MediaCacheManager.instance.isDownloading(checkedUrl)) {
        _attachByteNotifier();
        setState(() {
          _isDownloading = true;
          _progress = _byteNotifier?.value.fraction ?? _progress;
        });
      }
    } catch (_) {}
  }

  Future<void> _handleTap() async {
    if (widget.isSelectionMode && widget.onToggleSelect != null) {
      widget.onToggleSelect!();
      return;
    }
    if (_isUploadingOrFailed) return;
    if (widget.hasProtectedContent) {
      GlassToastService().show(
        context,
        'Сохранение и пересылка запрещены в этом чате',
        icon: Icons.lock_outline_rounded,
      );
      return;
    }
    if (kIsWeb) {
      final uri = Uri.tryParse(_resolvedUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }
    if (_isDownloading) {
      MediaCacheManager.instance.cancelDownload(_resolvedUrl);
      _detachByteNotifier();
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _progress = 0.0;
        });
      }
      return;
    }
    if (_isDownloaded && _cachedPath != null) {
      if (widget.onFileTap != null) {
        widget.onFileTap!(_resolvedUrl, _fileName, widget.item.messageType);
        return;
      }
      final res = await OpenFile.open(_cachedPath!);
      if (res.type != ResultType.done && mounted) {
        GlassToastService().showError(
          context,
          'Не удалось открыть файл: ${res.message}',
        );
      }
      return;
    }

    _attachByteNotifier();
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
    });
    final file = await MediaCacheManager.instance.downloadFile(
      _resolvedUrl,
      expectedTotalSize: _resolvedSize > 0 ? _resolvedSize : null,
    );
    if (!mounted) return;
    _detachByteNotifier();
    if (file != null && await file.exists()) {
      setState(() {
        _isDownloaded = true;
        _isDownloading = false;
        _cachedPath = file.path;
        _progress = 1.0;
      });
    } else {
      setState(() {
        _isDownloading = false;
        _progress = 0.0;
      });
    }
  }

  Color _badgeColorForExt(String ext) {
    switch (ext) {
      case 'PDF':
        return const Color(0xFFE53935);
      case 'DOC':
      case 'DOCX':
      case 'RTF':
      case 'ODT':
        return const Color(0xFF1E88E5);
      case 'XLS':
      case 'XLSX':
      case 'CSV':
      case 'ODS':
        return const Color(0xFF43A047);
      case 'PPT':
      case 'PPTX':
      case 'ODP':
        return const Color(0xFFFB8C00);
      case 'ZIP':
      case 'RAR':
      case '7Z':
      case 'TAR':
      case 'GZ':
        return const Color(0xFF8E24AA);
      case 'APK':
        return const Color(0xFF00897B);
      default:
        return const Color(0xFF546E7A);
    }
  }

  Widget _buildLeadingBadge(BuildContext context, OutgoingUploadProgress? uploadProg) {
    final extRaw = p.extension(_fileName).replaceFirst('.', '').toUpperCase();
    final ext = extRaw.length > 4 ? extRaw.substring(0, 4) : extRaw;

    if (uploadProg != null) {
      final lid = widget.item.message.localId ?? widget.item.id;
      return TheavRadialUploadIndicator(
        progress: uploadProg,
        size: 42,
        onCancel: () => MediaSendCoordinator.instance.cancelUpload(lid),
        onRetry: () {
          final gid = widget.item.message.groupedId;
          if (gid != null && gid.isNotEmpty) {
            MediaSendCoordinator.instance.retryAlbum(
              widget.item.message.chatId,
              gid,
            );
          } else {
            MediaSendCoordinator.instance.retryMessage(lid);
          }
        },
      );
    }

    final resolvedThumbUrl = (widget.item.thumbUrl != null &&
            widget.item.thumbUrl!.trim().isNotEmpty)
        ? (AppConfig.resolveMediaUrl(widget.item.thumbUrl!) ??
            widget.item.thumbUrl!)
        : null;
    final hasPreview =
        (resolvedThumbUrl != null && resolvedThumbUrl.isNotEmpty) ||
            _decodedThumbBytes != null;

    return SizedBox(
      width: 42,
      height: 42,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasPreview) ...[
              if (_decodedThumbBytes != null)
                Image.memory(
                  _decodedThumbBytes!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              if (resolvedThumbUrl != null && resolvedThumbUrl.isNotEmpty)
                RemoteVideoThumbnailImage(
                  thumbUrl: resolvedThumbUrl,
                  cacheWidth: 140,
                ),
              Container(color: Colors.black.withValues(alpha: 0.34)),
            ] else
              Container(
                color: _badgeColorForExt(ext),
                alignment: Alignment.center,
                child: Text(
                  ext.isNotEmpty ? ext : 'FILE',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            if (_isDownloading)
              Container(
                color: Colors.black.withValues(alpha: 0.48),
                alignment: Alignment.center,
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(
                        value: _progress > 0 ? _progress : null,
                        strokeWidth: 2.2,
                        valueColor:
                            const AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                      const Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
              )
            else if (!_isDownloaded && !kIsWeb)
              Positioned(
                right: 3,
                bottom: 3,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_downward_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRowBody(BuildContext context, OutgoingUploadProgress? uploadProg) {
    final extRaw = p.extension(_fileName).replaceFirst('.', '').toUpperCase();
    String subtitle;
    if (uploadProg != null) {
      if (uploadProg.isFailed) {
        subtitle = AppLocalizations.trStatic('upload_retry', 'Повторить');
      } else {
        final tot = uploadProg.totalBytes > 0
            ? uploadProg.totalBytes
            : _resolvedSize;
        subtitle = tot > 0
            ? '${MediaCacheManager.formatBytes(uploadProg.sentBytes.clamp(0, tot))} / ${MediaCacheManager.formatBytes(tot)}'
            : 'Загрузка...';
      }
    } else if (_isDownloading && _resolvedSize > 0) {
      final done = (_resolvedSize * _progress).round();
      subtitle =
          '${MediaCacheManager.formatBytes(done)} / ${MediaCacheManager.formatBytes(_resolvedSize)}';
    } else {
      final parts = <String>[];
      if (_resolvedSize > 0) {
        parts.add(MediaCacheManager.formatBytes(_resolvedSize));
      }
      if (extRaw.isNotEmpty) {
        parts.add(extRaw);
      }
      subtitle = parts.isNotEmpty ? parts.join(' • ') : 'Файл';
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _handleTap,
      child: Container(
        color: widget.isHighlighted
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.22)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            _buildLeadingBadge(context, uploadProg),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.onBubbleColor,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: uploadProg?.isFailed == true
                          ? const Color(0xFFFF6B6B)
                          : widget.onBubbleColor.withValues(alpha: 0.72),
                      fontSize: 11.5,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.isSelectionMode) ...[
              const SizedBox(width: 8),
              MessageSelectionCheckbox(isSelected: widget.isItemSelected),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isUploadingOrFailed) {
      final lid = widget.item.message.localId ?? widget.item.id;
      return ValueListenableBuilder<OutgoingUploadProgress>(
        valueListenable: MediaSendCoordinator.instance.progressFor(
          lid,
          totalBytes: _resolvedSize,
          sendStatus: widget.item.message.sendStatus,
        ),
        builder: (context, progress, _) => _buildRowBody(context, progress),
      );
    }
    return _buildRowBody(context, null);
  }
}
