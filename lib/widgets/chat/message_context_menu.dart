import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import '../../l10n/app_localizations.dart';
import '../../screens/stickers/sticker_pack_detail_sheet.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/message_context_menu_service.dart';
import '../../services/sticker_service.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../theme/viewport_gradient_box.dart';
import '../tiling/static_tile_cache_boundary.dart';
import '../design_system/theav_design_system.dart';
import 'message_seen_view.dart';
import 'reactions_panel.dart';
import 'sticker_item_widget.dart';
import 'theav_avatar_stack.dart';

class MessageContextMenu extends StatefulWidget {
  /// Color matrix that unpremultiplies any partially-transparent edge samples
  /// produced by [ui.ImageFilter.blur] (when a tile or route subpass is
  /// surrounded by transparent pixels in the GPU texture) and forces the
  /// output alpha to `1.0` (`255`).
  ///
  /// Because [BackdropFilter] composites its blurred result over the unblurred
  /// canvas with [BlendMode.srcOver]:
  /// `Final = BlurredPremul + (1 - alpha_blur) * UnblurredCanvas`
  /// any pixel with `alpha_blur < 1.0` within `3 * sigma` of the left/right
  /// chat edges would otherwise let `(1 - alpha_blur)` of the sharp unblurred
  /// chat bleed straight through, making the blur appear weaker near the edges.
  static const ui.ColorFilter _kOpaqueBlurAlphaNormalizeFilter =
      ui.ColorFilter.matrix(<double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 0, 255,
  ]);

  /// Builds an opaque Gaussian blur [ui.ImageFilter] that normalizes edge
  /// alpha on desktop so [BackdropFilter] never blends sharp unblurred
  /// background pixels at the left/right edges of a chat or tile, while
  /// returning a standalone [ui.ImageFilter.blur] on mobile (Android / iOS) so
  /// Impeller's hardware bilinear upsampling (`MinMagFilter::kLinear`) is
  /// preserved.
  static ui.ImageFilter buildOpaqueBackdropBlurFilter(double sigma) {
    final blurFilter = ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.mirror,
    );
    final bool isMobile = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (isMobile) {
      return blurFilter;
    }
    return ui.ImageFilter.compose(
      outer: _kOpaqueBlurAlphaNormalizeFilter,
      inner: blurFilter,
    );
  }

  final Message? message;
  final String? chatType;
  final Offset messageOffset;
  final Size messageSize;
  final bool isMe;
  final int? sendStatus;
  final GlobalKey? messageKey;
  final String? activeBlurMessageId;
  final String messageContent;
  final Widget Function(GlobalKey focusedKey)? focusedMessageBuilder;
  final bool enableBlur;
  final bool hasProtectedContent;
  final Offset? initialDragStartGlobalPosition;
  final Offset? initialDragCurrentGlobalPosition;
  final VoidCallback? onReply;
  final VoidCallback? onQuote;
  final void Function(String selectedText, int offset, int length)? onQuotePartial;
  final VoidCallback onCopy;
  final VoidCallback? onCopyLink;
  final VoidCallback? onPin;
  final bool isPinned;
  final VoidCallback? onForward;
  final VoidCallback? onEdit;
  final VoidCallback? onSelect;
  final VoidCallback? onViewPollResults;
  final VoidCallback? onRetractVote;
  final VoidCallback? onStopPoll;
  final VoidCallback? onTranslate;
  final ValueChanged<String>? onSearchSelectedText;
  final bool isTranslated;
  final VoidCallback? onReport;
  final VoidCallback? onTagMessage;
  final VoidCallback? onReplyInAnotherChat;
  final VoidCallback? onViewStats;
  final VoidCallback? onDelete;
  final Function(String emoji) onReaction;
  final Set<String> selectedEmojis;
  final ReactionSettings? reactionSettings;
  final bool canReact;
  final Map<String, int> messageReactions;
  final Map<String, List<ReactionUser>> reactionUsers;
  final Map<String, ReactionCustomMeta> reactionCustomMeta;
  final ValueChanged<String>? onOpenReactionUser;

  const MessageContextMenu({
    Key? key,
    this.message,
    this.chatType,
    required this.messageOffset,
    required this.messageSize,
    required this.isMe,
    this.sendStatus,
    this.messageKey,
    this.activeBlurMessageId,
    this.messageContent = '',
    this.focusedMessageBuilder,
    this.enableBlur = true,
    this.hasProtectedContent = false,
    this.initialDragStartGlobalPosition,
    this.initialDragCurrentGlobalPosition,
    this.onReply,
    this.onQuote,
    this.onQuotePartial,
    required this.onCopy,
    this.onCopyLink,
    this.onPin,
    this.isPinned = false,
    this.onForward,
    this.onEdit,
    this.onSelect,
    this.onViewPollResults,
    this.onRetractVote,
    this.onStopPoll,
    this.onTranslate,
    this.onSearchSelectedText,
    this.isTranslated = false,
    this.onReport,
    this.onTagMessage,
    this.onReplyInAnotherChat,
    this.onViewStats,
    this.onDelete,
    required this.onReaction,
    this.selectedEmojis = const {},
    this.reactionSettings,
    this.canReact = true,
    this.messageReactions = const {},
    this.reactionUsers = const {},
    this.reactionCustomMeta = const {},
    this.onOpenReactionUser,
  }) : super(key: key);

  @override
  State<MessageContextMenu> createState() => MessageContextMenuState();
}

enum _MessageHandleDragMode {
  none,
  newRange,
  leftHandle,
  rightHandle,
}

class MessageContextMenuState extends State<MessageContextMenu>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  final GlobalKey _focusedBubbleKey = GlobalKey();
  final GlobalKey _stackKey = GlobalKey();
  Rect? _originGradientBounds;
  VoidCallback? _releaseBackdropIsolation;

  bool _isDismissing = false;
  bool _hideFocusedCloneForReaction = false;

  // Read / Listened status & group readers sub-view state
  bool _showingReadersList = false;
  bool _showingExpandedReactions = false;
  final TextEditingController _reactionSearchController = TextEditingController();
  String _reactionSearchQuery = '';
  bool _loadingReaders = false;
  List<Map<String, dynamic>> _readers = const [];
  int _readCount = 0;
  int _listenedCount = 0;
  String? _fetchedReadAt;
  String? _fetchedListenedAt;

  // Text selection state within the focused message
  RenderParagraph? _activeParagraph;
  TextSelection _selection = const TextSelection.collapsed(offset: -1);
  _MessageHandleDragMode _dragMode = _MessageHandleDragMode.none;

  // External LMB drag selection state (initiated directly from chat screen on PC/Web)
  bool _isExternalDragging = false;
  Offset? _pendingExternalStartPos;
  Offset? _pendingExternalCurrentPos;
  int? _externalBaseOffset;

  static const double _kHandleSize = 26.0;
  static const Color _kMintAccent = Color(0xFF7BE5DA);

  bool get _hasActiveSelection =>
      _selection.isValid && !_selection.isCollapsed && _activeParagraph != null;

  bool get _shouldShowReadStatus {
    final msg = widget.message;
    if (!widget.isMe || msg == null) return false;
    final effectiveSendStatus = widget.sendStatus ?? msg.sendStatus;
    if (effectiveSendStatus != 1) return false;
    if (msg.id.isEmpty || msg.id.startsWith('local_')) return false;
    if (widget.chatType == 'channel' || widget.chatType == 'saved') {
      return false;
    }
    return true;
  }

  bool get _isPlayableNote {
    final msg = widget.message;
    if (msg == null) return false;
    return msg.messageType == 'voice' ||
        msg.messageType == 'audio' ||
        msg.isRound ||
        (msg.messageType == 'video' && msg.isRound);
  }

  bool get _isVideoNote {
    final msg = widget.message;
    if (msg == null) return false;
    return msg.isRound || (msg.messageType == 'video' && msg.isRound);
  }

  bool get _canShowReactions {
    if (!widget.canReact) return false;
    if (widget.reactionSettings?.isNone == true) return false;
    if (widget.sendStatus == 0 || widget.sendStatus == 2) return false;
    final msg = widget.message;
    if (msg != null) {
      if (msg.id.isEmpty ||
          msg.id.startsWith('local_') ||
          msg.messageType == 'system') {
        return false;
      }
    }
    if (widget.reactionSettings?.isSelected == true &&
        widget.reactionSettings!.allowedReactions.isEmpty &&
        widget.selectedEmojis.isEmpty) {
      return false;
    }
    return true;
  }

  bool get _shouldShowReactorsRow {
    if (widget.chatType == 'channel') return false;
    if (widget.message?.isMirroredChannelPost == true) return false;
    final total = widget.messageReactions.values
        .fold<int>(0, (acc, v) => acc + (v > 0 ? v : 0));
    return total > 0;
  }

  List<String> get _customEmojiIds {
    final msg = widget.message;
    if (msg == null) return const [];
    final ids = <String>[];
    final seen = <String>{};
    for (final e in msg.entities) {
      if (e.type == 'custom_emoji') {
        final id = e.customEmojiId?.trim() ?? '';
        if (id.isNotEmpty && seen.add(id)) {
          ids.add(id);
        }
      }
    }
    for (final reactKey in widget.messageReactions.keys) {
      if (reactKey.startsWith('custom:')) {
        final id = reactKey.substring(7).trim();
        if (id.isNotEmpty && seen.add(id)) {
          ids.add(id);
        }
      }
    }
    return ids;
  }

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    ReactionRecentsService.instance.ensureLoaded().then((_) {
      if (mounted && !_isDismissing) setState(() {});
    });
    _originGradientBounds = ViewportGradientBoundsScope.resolveFromRenderObject(
      widget.messageKey?.currentContext?.findRenderObject(),
    );

    if (_shouldShowReadStatus) {
      _loadMessageReaders();
    }

    for (final id in _customEmojiIds) {
      if (StickerService.instance.getStickerByIdSync(id) == null) {
        StickerService.instance.getStickerById(id).then((item) {
          if (mounted && !_isDismissing && item != null) {
            setState(() {});
          }
        });
      }
    }

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );

    if (widget.initialDragStartGlobalPosition != null) {
      _isExternalDragging = true;
      _pendingExternalStartPos = widget.initialDragStartGlobalPosition;
      _pendingExternalCurrentPos =
          MessageContextMenuService().pendingExternalCurrentPos ??
              widget.initialDragCurrentGlobalPosition ??
              widget.initialDragStartGlobalPosition;
      _applyPendingExternalDrag(allowWithoutSetState: true);
    }

    // Wait until after Frame 0 has laid out and painted the focused message at
    // 100% opacity directly over the in-list message (with sigma == 0.0) before
    // hiding the in-list message and starting the blur animation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isDismissing) return;
      if (widget.activeBlurMessageId != null) {
        MessageContextMenuService().activeBlurMessageId.value =
            widget.activeBlurMessageId;
      }
      _controller.forward();

      if (widget.initialDragStartGlobalPosition != null) {
        final service = MessageContextMenuService();
        if (service.pendingExternalCurrentPos != null) {
          _pendingExternalCurrentPos = service.pendingExternalCurrentPos;
        }
        _applyPendingExternalDrag();
        if (!service.isExternalDragActive) {
          endExternalDrag();
        }
      }
    });
  }

  Future<void> _loadMessageReaders() async {
    final msg = widget.message;
    if (msg == null || msg.chatId.isEmpty || msg.id.isEmpty) return;
    setState(() => _loadingReaders = true);
    try {
      final res = await ChatService.getMessageReaders(
        chatId: msg.chatId,
        messageId: msg.id,
      );
      if (!mounted || _isDismissing) return;
      if (res['success'] == true) {
        final rawReaders = res['readers'] as List<dynamic>? ?? const [];
        final parsedReaders = rawReaders
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        String? firstReadAt;
        String? firstListenedAt;
        for (final r in parsedReaders) {
          final ra = r['read_at']?.toString();
          if (ra != null && ra.isNotEmpty && firstReadAt == null) {
            firstReadAt = ra;
          }
          final la = r['listened_at']?.toString();
          if (la != null && la.isNotEmpty && firstListenedAt == null) {
            firstListenedAt = la;
          }
        }
        setState(() {
          _readers = parsedReaders;
          _readCount = (res['read_count'] as num?)?.toInt() ?? parsedReaders.length;
          _listenedCount = (res['listened_count'] as num?)?.toInt() ?? 0;
          if (firstReadAt != null) _fetchedReadAt = firstReadAt;
          if (firstListenedAt != null) _fetchedListenedAt = firstListenedAt;
          _loadingReaders = false;
        });
      } else {
        setState(() => _loadingReaders = false);
      }
    } catch (_) {
      if (mounted && !_isDismissing) {
        setState(() => _loadingReaders = false);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.enableBlur) {
      _releaseBackdropIsolation ??=
          StaticTileCacheBoundary.acquireLiveBackdropIsolation(context);
    }
  }

  void updateExternalDrag(Offset globalPosition) {
    if (!mounted || _isDismissing) return;
    _isExternalDragging = true;
    _pendingExternalCurrentPos = globalPosition;
    _applyPendingExternalDrag();
  }

  void endExternalDrag() {
    if (!mounted || _isDismissing) return;
    _applyPendingExternalDrag();
    _isExternalDragging = false;
    _dragMode = _MessageHandleDragMode.none;

    // If the user dragged across a single character/word where baseOffset == extentOffset,
    // expand to the word at that position so direct LMB selection always succeeds.
    if (!_hasActiveSelection &&
        _activeParagraph != null &&
        _externalBaseOffset != null) {
      final p = _activeParagraph!;
      final plain = p.text.toPlainText();
      if (plain.trim().isNotEmpty) {
        final wordRange = p.getWordBoundary(
          TextPosition(offset: _externalBaseOffset!.clamp(0, plain.length)),
        );
        int start = wordRange.start.clamp(0, plain.length);
        int end = wordRange.end.clamp(start, plain.length);
        while (start < end && plain[start].trim().isEmpty) {
          start++;
        }
        while (end > start && plain[end - 1].trim().isEmpty) {
          end--;
        }
        if (start < end) {
          _selection = TextSelection(baseOffset: start, extentOffset: end);
        }
      }
    }

    if (!_hasActiveSelection) {
      _handleDismiss();
    } else {
      HapticUtils.selection();
      setState(() {});
    }
  }

  void _applyPendingExternalDrag({bool allowWithoutSetState = false}) {
    if (!mounted || _isDismissing) return;
    final focusedParagraph = _focusedBubbleKey.currentContext != null
        ? _resolveParagraphForGlobalOffset(_pendingExternalStartPos ?? Offset.zero)
        : null;
    if (focusedParagraph != null && _activeParagraph != focusedParagraph) {
      if (_externalBaseOffset == null && _pendingExternalStartPos != null) {
        final plainLen = focusedParagraph.text.toPlainText().length;
        if (plainLen > 0) {
          final localStart = focusedParagraph.globalToLocal(_pendingExternalStartPos!);
          final posStart = focusedParagraph.getPositionForOffset(localStart);
          _externalBaseOffset = posStart.offset.clamp(0, plainLen);
        }
      }
      _activeParagraph = focusedParagraph;
      _dragMode = _MessageHandleDragMode.newRange;
    } else if (_activeParagraph == null && _pendingExternalStartPos != null) {
      final p = _resolveParagraphForGlobalOffset(_pendingExternalStartPos!);
      if (p != null && p.hasSize) {
        final plainLen = p.text.toPlainText().length;
        if (plainLen > 0) {
          final localStart = p.globalToLocal(_pendingExternalStartPos!);
          final posStart = p.getPositionForOffset(localStart);
          _activeParagraph = p;
          _externalBaseOffset = posStart.offset.clamp(0, plainLen);
          _dragMode = _MessageHandleDragMode.newRange;
        }
      }
    }

    final p = _activeParagraph;
    final baseOffset = _externalBaseOffset;
    final currentPos = _pendingExternalCurrentPos;
    if (p == null || !p.hasSize || !p.attached || baseOffset == null || currentPos == null) {
      return;
    }

    final plainLen = p.text.toPlainText().length;
    if (plainLen == 0) return;

    final localCurrent = p.globalToLocal(currentPos);
    final posCurrent = p.getPositionForOffset(localCurrent);
    final extentOffset = posCurrent.offset.clamp(0, plainLen);

    final nextSelection = TextSelection(
      baseOffset: baseOffset,
      extentOffset: extentOffset,
    );
    if (allowWithoutSetState) {
      _selection = nextSelection;
    } else if (_selection != nextSelection) {
      setState(() {
        _selection = nextSelection;
      });
    }
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _reactionSearchController.dispose();
    _releaseBackdropIsolation?.call();
    _releaseBackdropIsolation = null;
    MessageContextMenuService().clearActiveBlurMessage();
    _controller.dispose();
    super.dispose();
  }

  void _onContactsRevisionChanged() {
    if (mounted && !_isDismissing) setState(() {});
  }

  void _handleDismiss([VoidCallback? onDismissed]) {
    if (_isDismissing) return;
    _isDismissing = true;
    _controller.reverse().then((_) {
      // Un-hide the in-list message while the focused message is still covering
      // it at sigma == 0.0, then remove the overlay on the next frame so there is zero blink.
      MessageContextMenuService().clearActiveBlurMessage();
      if (!mounted) {
        MessageContextMenuService().removeActiveOverlay();
        onDismissed?.call();
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (MessageContextMenuService().hasActiveOverlay) {
          MessageContextMenuService().removeActiveOverlay();
        } else if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        onDismissed?.call();
      });
    });
  }

  void _clearSelection() {
    if (!_hasActiveSelection) return;
    setState(() {
      _selection = const TextSelection.collapsed(offset: -1);
      _dragMode = _MessageHandleDragMode.none;
    });
  }

  /// Finds all selectable [RenderParagraph]s belonging to the message body
  /// (tagged with `MetaData('message_selectable_content')` or fallback paragraphs).
  List<RenderParagraph> _findSelectableParagraphs() {
    final focusedObj = _focusedBubbleKey.currentContext?.findRenderObject();
    final origObj = widget.messageKey?.currentContext?.findRenderObject();
    final rootObj = (focusedObj is RenderBox && focusedObj.hasSize && focusedObj.attached)
        ? focusedObj
        : origObj;
    if (rootObj == null || !rootObj.attached) return const [];

    final taggedParagraphs = <RenderParagraph>[];
    final allParagraphs = <RenderParagraph>[];

    void collectParagraphs(RenderObject node, bool insideSelectableTag) {
      bool tagged = insideSelectableTag;
      if (node is RenderMetaData &&
          node.metaData == 'message_selectable_content') {
        tagged = true;
      }
      if (node is RenderParagraph) {
        final plain = node.text.toPlainText();
        if (plain.trim().isNotEmpty) {
          allParagraphs.add(node);
          if (tagged) {
            taggedParagraphs.add(node);
          }
        }
        return;
      }
      node.visitChildren((child) => collectParagraphs(child, tagged));
    }

    collectParagraphs(rootObj, false);
    return taggedParagraphs.isNotEmpty ? taggedParagraphs : allParagraphs;
  }

  RenderParagraph? _resolveParagraphForGlobalOffset(Offset globalPos) {
    final paragraphs = _findSelectableParagraphs();
    if (paragraphs.isEmpty) return null;
    if (paragraphs.length == 1) return paragraphs.first;

    RenderParagraph? best;
    double bestDist = double.infinity;
    for (final p in paragraphs) {
      if (!p.hasSize) continue;
      final local = p.globalToLocal(globalPos);
      final rect = Offset.zero & p.size;
      if (rect.inflate(8.0).contains(local)) {
        return p;
      }
      final dy = local.dy < 0
          ? -local.dy
          : (local.dy > rect.height ? local.dy - rect.height : 0.0);
      if (dy < bestDist) {
        bestDist = dy;
        best = p;
      }
    }
    return best ?? paragraphs.first;
  }

  List<Rect> _getSelectionRectsInStack(RenderBox? stackBox) {
    final p = _activeParagraph;
    if (p == null || !p.hasSize || !p.attached || !_selection.isValid || _selection.isCollapsed) {
      return const [];
    }
    final plainLen = p.text.toPlainText().length;
    final start = math.min(_selection.start, _selection.end).clamp(0, plainLen);
    final end = math.max(_selection.start, _selection.end).clamp(start, plainLen);
    if (start >= end) return const [];

    final boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: end),
      boxHeightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
    );
    final rects = <Rect>[];
    for (final box in boxes) {
      final r = box.toRect();
      if (r.width <= 0 || r.height <= 0) continue;
      final globalTopLeft = p.localToGlobal(r.topLeft);
      final stackTopLeft = stackBox != null
          ? stackBox.globalToLocal(globalTopLeft)
          : globalTopLeft;
      rects.add(Rect.fromLTWH(stackTopLeft.dx, stackTopLeft.dy, r.width, r.height));
    }
    return rects;
  }

  double? _liveFocusedHeight;

  bool _isGlobalPointInsideFocusedBubble(Offset globalPosition) {
    final rootRender = _focusedBubbleKey.currentContext?.findRenderObject();
    if (rootRender == null || !rootRender.attached) {
      final fallbackRect = Rect.fromLTWH(
        widget.messageOffset.dx,
        widget.messageOffset.dy,
        widget.messageSize.width,
        _liveFocusedHeight ?? widget.messageSize.height,
      );
      return fallbackRect.contains(globalPosition);
    }

    bool foundBubbleMeta = false;
    bool hitInsideBubble = false;

    void visit(RenderObject node) {
      if (hitInsideBubble) return;
      if (node is RenderMetaData && node.metaData == 'message_bubble_box') {
        foundBubbleMeta = true;
        if (node.hasSize && node.attached) {
          try {
            final local = node.globalToLocal(globalPosition);
            if (local.dx >= 0.0 &&
                local.dy >= 0.0 &&
                local.dx <= node.size.width &&
                local.dy <= node.size.height) {
              hitInsideBubble = true;
              return;
            }
          } catch (_) {}
        }
      }
      node.visitChildren(visit);
    }

    visit(rootRender);
    if (foundBubbleMeta) {
      return hitInsideBubble;
    }

    if (rootRender is RenderBox && rootRender.hasSize) {
      try {
        final local = rootRender.globalToLocal(globalPosition);
        return (Offset.zero & rootRender.size).contains(local);
      } catch (_) {}
    }
    return false;
  }

  Rect _resolveVisualBubbleRect(BuildContext layoutContext) {
    final RenderBox? layoutBox =
        layoutContext.findRenderObject() as RenderBox?;
    final List<RenderObject?> candidateRoots = <RenderObject?>[
      _focusedBubbleKey.currentContext?.findRenderObject(),
      widget.messageKey?.currentContext?.findRenderObject(),
    ];

    for (final root in candidateRoots) {
      if (root == null || !root.attached) continue;
      Rect? foundRect;
      void visit(RenderObject node) {
        if (foundRect != null) return;
        if (node is RenderMetaData && node.metaData == 'message_bubble_box') {
          if (node.hasSize && node.attached) {
            try {
              final Offset topLeft = layoutBox != null && layoutBox.attached
                  ? node.localToGlobal(Offset.zero, ancestor: layoutBox)
                  : node.localToGlobal(Offset.zero);
              foundRect = topLeft & node.size;
              return;
            } catch (_) {}
          }
        }
        node.visitChildren(visit);
      }

      visit(root);
      if (foundRect != null) {
        return foundRect!;
      }
    }

    return widget.messageOffset & widget.messageSize;
  }

  void _handleMessageTapUp(TapUpDetails details) {
    // Tapping/clicking in the empty area beside the message bubble dismisses the blur/menu
    if (!_isGlobalPointInsideFocusedBubble(details.globalPosition)) {
      if (_hasActiveSelection) {
        _clearSelection();
      } else {
        _handleDismiss();
      }
      return;
    }

    // Inside the focused message bubble:
    // Do NOT automatically select a word on a simple tap.
    // If there is already an active selection, a simple tap clears it.
    if (_hasActiveSelection) {
      _clearSelection();
    }
  }

  void _handleMessageSecondaryTapUp(TapUpDetails details) {
    _handleDismiss();
  }

  void _handlePanStart(DragStartDetails details) {
    final platform = Theme.of(context).platform;
    final bool isDesktop = platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;

    if (!isDesktop) {
      final stackBox =
          _stackKey.currentContext?.findRenderObject() as RenderBox?;
      final currentRects = _getSelectionRectsInStack(stackBox);

      if (currentRects.isNotEmpty && stackBox != null) {
        final localInStack = stackBox.globalToLocal(details.globalPosition);
        final firstRect = currentRects.first;
        final lastRect = currentRects.last;
        final leftHandleTouchCenter =
            Offset(firstRect.left - 8, firstRect.bottom + 10);
        final rightHandleTouchCenter =
            Offset(lastRect.right + 8, lastRect.bottom + 10);

        if ((localInStack - leftHandleTouchCenter).distance <= 30.0) {
          _dragMode = _MessageHandleDragMode.leftHandle;
          return;
        }
        if ((localInStack - rightHandleTouchCenter).distance <= 30.0) {
          _dragMode = _MessageHandleDragMode.rightHandle;
          return;
        }
      }
    }

    if (!_isGlobalPointInsideFocusedBubble(details.globalPosition)) {
      _dragMode = _MessageHandleDragMode.none;
      return;
    }

    final p = _resolveParagraphForGlobalOffset(details.globalPosition);
    if (p == null || !p.hasSize) {
      _dragMode = _MessageHandleDragMode.none;
      return;
    }

    final local = p.globalToLocal(details.globalPosition);
    if (!(Offset.zero & p.size).inflate(16.0).contains(local)) {
      _dragMode = _MessageHandleDragMode.none;
      return;
    }

    final pos = p.getPositionForOffset(local);
    final offset = pos.offset.clamp(0, p.text.toPlainText().length);
    _activeParagraph = p;
    _dragMode = _MessageHandleDragMode.newRange;
    setState(() {
      _selection = TextSelection(baseOffset: offset, extentOffset: offset);
    });
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    final p = _activeParagraph;
    if (_dragMode == _MessageHandleDragMode.none || p == null || !p.hasSize) {
      return;
    }

    final plainLen = p.text.toPlainText().length;
    if (plainLen == 0) return;

    final local = p.globalToLocal(details.globalPosition);
    final pos = p.getPositionForOffset(local);
    final newOffset = pos.offset.clamp(0, plainLen);

    setState(() {
      switch (_dragMode) {
        case _MessageHandleDragMode.newRange:
          _selection = _selection.copyWith(extentOffset: newOffset);
          break;
        case _MessageHandleDragMode.leftHandle:
          final currentEnd = math.max(_selection.start, _selection.end);
          final clampedStart = math.min(newOffset, currentEnd - 1).clamp(0, plainLen);
          _selection = TextSelection(baseOffset: clampedStart, extentOffset: currentEnd);
          break;
        case _MessageHandleDragMode.rightHandle:
          final currentStart = math.min(_selection.start, _selection.end);
          final clampedEnd = math.max(newOffset, currentStart + 1).clamp(0, plainLen);
          _selection = TextSelection(baseOffset: currentStart, extentOffset: clampedEnd);
          break;
        case _MessageHandleDragMode.none:
          break;
      }
    });
  }

  void _handlePanEnd(DragEndDetails details) {
    _dragMode = _MessageHandleDragMode.none;
  }

  void _selectAllMessageText() {
    final p = _activeParagraph ?? _findSelectableParagraphs().firstOrNull;
    if (p == null) return;
    final plain = p.text.toPlainText();
    if (plain.isEmpty) return;
    HapticUtils.selection();
    setState(() {
      _activeParagraph = p;
      _selection = TextSelection(baseOffset: 0, extentOffset: plain.length);
    });
  }

  String _getSelectedPlainText() {
    final p = _activeParagraph;
    if (p == null || !_selection.isValid || _selection.isCollapsed) return '';
    final plain = p.text.toPlainText();
    final start = math.min(_selection.start, _selection.end).clamp(0, plain.length);
    final end = math.max(_selection.start, _selection.end).clamp(start, plain.length);
    if (start >= end) return '';
    return plain.substring(start, end).replaceAll('\uFFFC', '').trim();
  }

  (String, int, int) _getSelectedQuoteRange() {
    final p = _activeParagraph;
    if (p == null || !_selection.isValid || _selection.isCollapsed) {
      return (widget.messageContent, 0, widget.messageContent.length);
    }
    final plain = p.text.toPlainText();
    final start = math.min(_selection.start, _selection.end).clamp(0, plain.length);
    final end = math.max(_selection.start, _selection.end).clamp(start, plain.length);
    final selected = plain.substring(start, end).replaceAll('\uFFFC', '');

    if (widget.messageContent.isNotEmpty && selected.isNotEmpty) {
      final idx = widget.messageContent.indexOf(selected);
      if (idx != -1) {
        return (selected, idx, selected.length);
      }
    }
    return (selected, start, selected.length);
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final mediaSize = mediaQuery.size;
    final mediaPadding = mediaQuery.padding;
    final viewInsets = mediaQuery.viewInsets;
    final theme = Theme.of(context);
    final platform = theme.platform;
    final bool isDesktop = platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final Size size = (constraints.hasBoundedWidth &&
                  constraints.hasBoundedHeight &&
                  constraints.maxWidth > 0 &&
                  constraints.maxHeight > 0)
              ? Size(constraints.maxWidth, constraints.maxHeight)
              : mediaSize;

          // Keep the focused message at its exact original vertical position
          // so it does not jump during blur and text selection stays aligned with the cursor.
          final double targetMessageTop = widget.messageOffset.dy;
          final double effectiveMessageHeight =
              _liveFocusedHeight ?? widget.messageSize.height;
          final double messageBottom = targetMessageTop + effectiveMessageHeight;

          const double kMenuGap = 8.0;
          const double kScreenEdgeMargin = 12.0;
          const double kMinPanelHeight = 120.0;
          const double kMinSidePlacementChatWidth = 440.0;
          const double kSideMenuTotalWidth = 277.0; // 44 (emoji) + 8 (gap) + 225 (actions)

          int actionItemCount = 4; // reply, copy, pin, delete
          if (widget.onQuote != null) actionItemCount++;
          if (widget.onViewPollResults != null) actionItemCount++;
          if (widget.onRetractVote != null) actionItemCount++;
          if (widget.onStopPoll != null) actionItemCount++;
          if (widget.isMe && widget.onEdit != null) actionItemCount++;
          if (widget.onSelect != null) actionItemCount++;
          if (widget.message != null &&
              (widget.message!.messageType == 'gif' ||
                  (widget.message!.messageType == 'sticker' &&
                      widget.message!.mediaPayload?['pack_id'] != null &&
                      widget.message!.mediaPayload!['pack_id']
                          .toString()
                          .isNotEmpty) ||
                  _customEmojiIds.isNotEmpty)) {
            actionItemCount++;
          }

          double readReceiptHeight = 0.0;
          if (_shouldShowReadStatus) {
            readReceiptHeight = _isPlayableNote ? 76.0 : 60.0;
          }

          final double actionsNaturalHeight = _showingReadersList
              ? (44.0 + 1.0 + 8.0 + _readers.length * 58.0)
              : (readReceiptHeight + actionItemCount * 46.0 + 6.0);
          const double kEmojiPanelNaturalHeight = 336.0;
          final double naturalMenuHeight =
              math.max(kEmojiPanelNaturalHeight, actionsNaturalHeight);

          final double safeTop = mediaPadding.top + kScreenEdgeMargin;
          final double safeBottom =
              math.max(mediaPadding.bottom, viewInsets.bottom) +
                  kScreenEdgeMargin;
          final double visibleHeight =
              math.max(kMinPanelHeight, size.height - safeTop - safeBottom);

          final double availableBelow =
              (size.height - safeBottom) - (messageBottom + kMenuGap);
          final double availableAbove =
              (targetMessageTop - kMenuGap) - safeTop;

          final bool placeBesideMessage =
              size.width >= kMinSidePlacementChatWidth &&
                  availableBelow < naturalMenuHeight &&
                  availableAbove < naturalMenuHeight &&
                  visibleHeight > math.max(availableBelow, availableAbove);

          bool showAbove = false;
          double? menuTop;
          double? menuBottom;
          double maxAvailableHeight;
          double menuLeft;

          if (placeBesideMessage) {
            showAbove = false;
            final double effectiveSideMenuHeight =
                math.min(naturalMenuHeight, visibleHeight);
            menuTop = targetMessageTop.clamp(
              safeTop,
              math.max(safeTop, size.height - safeBottom - effectiveSideMenuHeight),
            );
            menuBottom = null;
            maxAvailableHeight = math.max(
              kMinPanelHeight,
              (size.height - safeBottom) - menuTop,
            );

            final Rect visualBubbleRect = _resolveVisualBubbleRect(context);
            final double maxLeft =
                math.max(16.0, size.width - kSideMenuTotalWidth - 16.0);
            if (widget.isMe) {
              // Outgoing message -> place menu to the left of the message bubble
              final double idealLeft =
                  visualBubbleRect.left - kSideMenuTotalWidth - kMenuGap;
              menuLeft = idealLeft.clamp(16.0, maxLeft);
            } else {
              // Incoming message -> place menu to the right of the message bubble
              final double idealLeft = visualBubbleRect.right + kMenuGap;
              menuLeft = idealLeft.clamp(16.0, maxLeft);
            }
          } else {
            if (availableBelow >= naturalMenuHeight ||
                (availableBelow >= availableAbove &&
                    availableBelow >= kMinPanelHeight)) {
              showAbove = false;
              menuTop = messageBottom + kMenuGap;
              maxAvailableHeight = math.max(kMinPanelHeight, availableBelow);
            } else if (availableAbove >= kMinPanelHeight) {
              showAbove = true;
              menuBottom = size.height - (targetMessageTop - kMenuGap);
              maxAvailableHeight = math.max(kMinPanelHeight, availableAbove);
            } else {
              showAbove = false;
              final double effectiveFallbackHeight =
                  math.min(naturalMenuHeight, visibleHeight);
              menuTop = (size.height - safeBottom - effectiveFallbackHeight)
                  .clamp(
                safeTop,
                math.max(safeTop, size.height - safeBottom - kMinPanelHeight),
              );
              maxAvailableHeight = math.max(
                kMinPanelHeight,
                (size.height - safeBottom) - menuTop,
              );
            }

            final double menuWidth = (size.width - 32.0).clamp(220.0, 285.0);
            menuLeft = widget.isMe
                ? (size.width - menuWidth - 16.0)
                    .clamp(8.0, math.max(8.0, size.width - menuWidth - 8.0))
                : ((size.width - 285.0) < 8.0 ? 8.0 : 16.0);
          }

          final stackBox =
              _stackKey.currentContext?.findRenderObject() as RenderBox?;
          final selectionRects = _hasActiveSelection
              ? _getSelectionRectsInStack(stackBox)
              : const <Rect>[];

          TextSelectionToolbarAnchors? selectionAnchors;
          if (selectionRects.isNotEmpty) {
            final first = selectionRects.first;
            final last = selectionRects.last;
            final unionLeft = selectionRects.map((r) => r.left).reduce(math.min);
            final unionRight =
                selectionRects.map((r) => r.right).reduce(math.max);
            final double centerX = ((unionLeft + unionRight) * 0.5)
                .clamp(24.0, math.max(24.0, size.width - 24.0));
            selectionAnchors = TextSelectionToolbarAnchors(
              primaryAnchor: Offset(centerX, math.max(16.0, first.top - 8.0)),
              secondaryAnchor: Offset(
                centerX,
                math.min(size.height - 16.0, last.bottom + 28.0),
              ),
            );
          }

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerMove: (event) {
              if (_isExternalDragging) {
                if (event.kind == PointerDeviceKind.mouse &&
                    (event.buttons & kPrimaryMouseButton) == 0) {
                  MessageContextMenuService().endExternalDragSelection();
                } else {
                  MessageContextMenuService()
                      .updateExternalDragSelection(event.position);
                }
              }
            },
            onPointerUp: (_) {
              if (_isExternalDragging) {
                MessageContextMenuService().endExternalDragSelection();
              }
            },
            onPointerCancel: (_) {
              if (_isExternalDragging) {
                MessageContextMenuService().endExternalDragSelection();
              }
            },
            child: Stack(
              key: _stackKey,
              children: [
                // 1. Theaver iOS Blur Backdrop + Dark Tint (or lightweight transparent barrier when enableBlur is false)
                Positioned.fill(
                  child: widget.enableBlur
                      ? RepaintBoundary(
                          child: ClipRect(
                            child: AnimatedBuilder(
                              animation: _animation,
                              builder: (context, _) {
                                final t = _animation.value;
                                final sigma = 14.0 * t;
                                final barrier = GestureDetector(
                                  onTap: () {
                                    if (_hasActiveSelection) {
                                      _clearSelection();
                                    } else {
                                      _handleDismiss();
                                    }
                                  },
                                  onSecondaryTap: _handleDismiss,
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    color: Colors.black
                                        .withValues(alpha: 0.28 * t),
                                  ),
                                );
                                if (sigma <= 0.01) {
                                  return barrier;
                                }
                                return BackdropFilter(
                                  filter: MessageContextMenu
                                      .buildOpaqueBackdropBlurFilter(sigma),
                                  child: barrier,
                                );
                              },
                            ),
                          ),
                        )
                      : GestureDetector(
                          onTap: _handleDismiss,
                          onSecondaryTap: _handleDismiss,
                          behavior: HitTestBehavior.opaque,
                          child: const ColoredBox(color: Colors.transparent),
                        ),
                ),

                // 2. Sharp Focused Message rendered ON TOP of the blur layer, with interactive text selection
                if (widget.enableBlur &&
                    widget.focusedMessageBuilder != null &&
                    !_hideFocusedCloneForReaction)
                  Positioned(
                    left: widget.messageOffset.dx,
                    top: targetMessageTop,
                    width: widget.messageSize.width,
                    child: HeroMode(
                      enabled: false,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: _handleMessageTapUp,
                        onSecondaryTapUp: _handleMessageSecondaryTapUp,
                        onPanStart: _handlePanStart,
                        onPanUpdate: _handlePanUpdate,
                        onPanEnd: _handlePanEnd,
                        child: _FocusedBubbleSizeReporter(
                          onSizeChanged: (newSize) {
                            if (!mounted) return;
                            if (newSize.height > 0 &&
                                (_liveFocusedHeight == null ||
                                    (newSize.height - _liveFocusedHeight!)
                                            .abs() >
                                        0.5)) {
                              setState(() {
                                _liveFocusedHeight = newSize.height;
                              });
                            }
                          },
                          child: IgnorePointer(
                            child: _originGradientBounds != null
                                ? ViewportGradientBoundsScope(
                                    globalBounds: _originGradientBounds!,
                                    child: widget
                                        .focusedMessageBuilder!(_focusedBubbleKey),
                                  )
                                : widget.focusedMessageBuilder!(_focusedBubbleKey),
                          ),
                        ),
                      ),
                    ),
                  )
                else if (widget.enableBlur)
                  // Fallback interactive hit region at messageOffset when no focusedMessageBuilder is provided
                  Positioned(
                    left: widget.messageOffset.dx,
                    top: targetMessageTop,
                    width: widget.messageSize.width,
                    height: widget.messageSize.height,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.text,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: _handleMessageTapUp,
                        onSecondaryTapUp: _handleMessageSecondaryTapUp,
                        onPanStart: _handlePanStart,
                        onPanUpdate: _handlePanUpdate,
                        onPanEnd: _handlePanEnd,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),

                // 3. Text Selection Highlight + Theaver Teardrop Handles over the focused message
                if (selectionRects.isNotEmpty) ...[
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _MessageSelectionHighlightPainter(
                          rects: selectionRects,
                          color: _kMintAccent.withValues(alpha: 0.30),
                        ),
                      ),
                    ),
                  ),
                  if (!isDesktop) ...[
                    // Left selection handle (mobile only)
                    Positioned(
                      left: selectionRects.first.left - _kHandleSize,
                      top: selectionRects.first.bottom,
                      width: _kHandleSize,
                      height: _kHandleSize,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (_) {
                          _dragMode = _MessageHandleDragMode.leftHandle;
                        },
                        onPanUpdate: _handlePanUpdate,
                        onPanEnd: _handlePanEnd,
                        child: Transform.rotate(
                          angle: math.pi / 2.0,
                          child: const CustomPaint(
                            painter: _MessageTeardropHandlePainter(
                              color: _kMintAccent,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Right selection handle (mobile only)
                    Positioned(
                      left: selectionRects.last.right,
                      top: selectionRects.last.bottom,
                      width: _kHandleSize,
                      height: _kHandleSize,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (_) {
                          _dragMode = _MessageHandleDragMode.rightHandle;
                        },
                        onPanUpdate: _handlePanUpdate,
                        onPanEnd: _handlePanEnd,
                        child: const CustomPaint(
                          painter: _MessageTeardropHandlePainter(
                            color: _kMintAccent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],

                // 4. Main Message Context Menu (Reactions + Actions)
                if (!_hasActiveSelection && !_isExternalDragging)
                  Positioned(
                    top: menuTop,
                    bottom: menuBottom,
                    left: menuLeft,
                    child: RepaintBoundary(
                      child: ScaleTransition(
                        scale: _animation,
                        alignment: placeBesideMessage
                            ? (widget.isMe
                                ? Alignment.centerRight
                                : Alignment.centerLeft)
                            : (showAbove
                                ? (widget.isMe
                                    ? Alignment.bottomRight
                                    : Alignment.bottomLeft)
                                : (widget.isMe
                                    ? Alignment.topRight
                                    : Alignment.topLeft)),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: maxAvailableHeight,
                            maxWidth: (size.width - 16.0).clamp(220.0, 300.0),
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: _showingExpandedReactions
                                ? _buildExpandedReactionsView(
                                    theme,
                                    maxAvailableHeight,
                                  )
                                : Row(
                                    key: const ValueKey('compact_context_menu_row'),
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: showAbove
                                        ? CrossAxisAlignment.end
                                        : CrossAxisAlignment.start,
                                    children: [
                                      if (!_showingReadersList &&
                                          _canShowReactions) ...[
                                        _buildEmojiPanel(theme, maxAvailableHeight),
                                        const SizedBox(width: 8),
                                      ],
                                      Flexible(
                                        child: _buildActionPanel(
                                          theme,
                                          maxAvailableHeight,
                                          showAbove: showAbove,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // 5. Floating MessageTextSelectionToolbar when text is selected inside the message
                if (_hasActiveSelection &&
                    !_isExternalDragging &&
                    selectionAnchors != null)
                  Positioned.fill(
                    child: MessageTextSelectionToolbar(
                      anchors: selectionAnchors,
                      onCopy: () {
                        if (widget.hasProtectedContent) {
                          GlassToastService().show(
                            context,
                            'Копирование и пересылка запрещены в этом чате',
                          );
                          _handleDismiss();
                          return;
                        }
                        final text = _getSelectedPlainText();
                        if (text.isNotEmpty) {
                          Clipboard.setData(ClipboardData(text: text));
                          GlassToastService().show(
                            context,
                            context.l10n.translate('copied_to_clipboard'),
                            icon: Icons.check,
                          );
                        }
                        _handleDismiss();
                      },
                      onQuote: () {
                        final (selectedText, offset, length) =
                            _getSelectedQuoteRange();
                        _handleDismiss(() {
                          if (widget.onQuotePartial != null &&
                              selectedText.isNotEmpty) {
                            widget.onQuotePartial!(
                              selectedText,
                              offset,
                              length,
                            );
                          } else {
                            widget.onQuote?.call();
                          }
                        });
                      },
                      onTranslate: widget.onTranslate != null
                          ? () => _handleDismiss(widget.onTranslate)
                          : null,
                      onSearchMessages: widget.onSearchSelectedText != null
                          ? () {
                              final query = _getSelectedPlainText().trim();
                              if (query.isEmpty) return;
                              _handleDismiss(
                                () => widget.onSearchSelectedText!(query),
                              );
                            }
                          : null,
                      onSelectAll: _selectAllMessageText,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _wrapDualModePanel({
    required TheavSurfaceStyle style,
    required double borderRadius,
    required Widget panel,
  }) {
    final blurFilter = style.getBlurFilter(sigma: 20.0);
    Widget inner = panel;
    if (blurFilter != null) {
      inner = ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: blurFilter,
          child: panel,
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: style.floatingShadow,
      ),
      child: inner,
    );
  }

  void _selectReactionFromMenu(
    BuildContext itemContext,
    String emoji,
    bool isAlreadySelected,
  ) {
    if (_isDismissing) return;
    if (!isAlreadySelected) {
      HapticUtils.tap();
      ReactionRecentsService.instance.recordReaction(emoji);
      final msgId = widget.message?.id ?? '';
      if (msgId.isNotEmpty) {
        final ro = itemContext.findRenderObject();
        if (ro is RenderBox && ro.attached && ro.hasSize) {
          final center = ro.localToGlobal(ro.size.center(Offset.zero));
          ReactionAnimationBus.recordOrigin(
            messageId: msgId,
            emoji: emoji,
            globalOrigin: center,
          );
        }
      }
    } else {
      HapticUtils.selection();
    }
    // Hand visibility back to the real in-list message immediately and apply
    // the reaction in parallel with menu dismissal so bubble growth and emoji
    // flight begin with zero pause.
    setState(() => _hideFocusedCloneForReaction = true);
    MessageContextMenuService().clearActiveBlurMessage();
    widget.onReaction(emoji);
    _handleDismiss();
  }

  Widget _buildEmojiPanel(ThemeData theme, double maxHeight) {
    final emojis = ReactionRecentsService.instance.getQuickEmojis(
      settings: widget.reactionSettings,
      selectedEmojis: widget.selectedEmojis,
    );
    if (emojis.isEmpty) return const SizedBox.shrink();
    final bool canExpandAll = widget.reactionSettings?.isSelected != true;
    final surfaceStyle = TheavSurfaceStyle.of(context);
    return _wrapDualModePanel(
      style: surfaceStyle,
      borderRadius: 25,
      panel: Container(
        width: 50,
        constraints: BoxConstraints(maxHeight: maxHeight),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: surfaceStyle.overlayFill,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(
            color: surfaceStyle.hudBorder,
            width: surfaceStyle.isGlass ? 0.6 : 0.5,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (canExpandAll &&
                        notification is ScrollUpdateNotification &&
                        notification.metrics.pixels -
                                notification.metrics.maxScrollExtent >=
                            36.0 &&
                        !_showingExpandedReactions) {
                      HapticUtils.selection();
                      StickerService.instance.ensureInitialized();
                      setState(() => _showingExpandedReactions = true);
                    }
                    return false;
                  },
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      overscroll: false,
                      scrollbars: false,
                    ),
                    child: SingleChildScrollView(
                      padding: EdgeInsets.only(
                        top: 7,
                        bottom: canExpandAll ? 2 : 7,
                      ),
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: emojis.map((emoji) {
                          final isSelected = widget.selectedEmojis.contains(emoji);
                          final isCustom = emoji.startsWith('custom:');
                          final customMeta = widget.reactionCustomMeta[emoji];
                          return Builder(
                            builder: (itemCtx) => InkWell(
                              onTap: () => _selectReactionFromMenu(
                                itemCtx,
                                emoji,
                                isSelected,
                              ),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                width: 40,
                                height: 40,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 2,
                                ),
                                decoration: isSelected
                                    ? BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withValues(alpha: 0.18),
                                        shape: BoxShape.circle,
                                      )
                                    : null,
                                child: Center(
                                  child: isCustom
                                      ? InlineCustomEmojiWidget(
                                          customEmojiId: emoji.substring(7),
                                          directUrl: customMeta?.url,
                                          directFormat: customMeta?.format,
                                          size: 24,
                                        )
                                      : EmojiUtils.appleEmoji(emoji, size: 24),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
              if (canExpandAll)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 5),
                  child: InkWell(
                    onTap: () {
                      HapticUtils.selection();
                      StickerService.instance.ensureInitialized();
                      setState(() => _showingExpandedReactions = true);
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: iconoir.NavArrowDown(
                          width: 18,
                          height: 18,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedReactionsView(ThemeData theme, double maxHeight) {
    return ListenableBuilder(
      listenable: StickerService.instance,
      builder: (context, _) {
        final query = _reactionSearchQuery.trim();
        final installedEmojiPacks = StickerService.instance.installedEmojiPacks;
        final surfaceStyle = TheavSurfaceStyle.of(context);
        final settings = widget.reactionSettings;

        final List<String> allStandardEmojis = [];
        final seenStd = <String>{};
        void addStandardIfMatches(String emoji, String name) {
          if (settings != null && !settings.isReactionAllowed(emoji)) return;
          if (query.isEmpty || EmojiUtils.matchesEmojiSearch(emoji, name, query)) {
            if (seenStd.add(emoji)) allStandardEmojis.add(emoji);
          }
        }

        for (final e in ReactionRecentsService.instance.getQuickEmojis(
          settings: settings,
          selectedEmojis: widget.selectedEmojis,
        )) {
          if (!e.startsWith('custom:')) {
            addStandardIfMatches(e, '');
          }
        }
        for (final cat in defaultEmojiSet) {
          for (final e in cat.emoji) {
            addStandardIfMatches(e.emoji, e.name);
          }
        }

        return _wrapDualModePanel(
          style: surfaceStyle,
          borderRadius: 20,
          panel: Container(
            key: const ValueKey('expanded_reactions_view'),
            width: 284,
            constraints: BoxConstraints(
              maxHeight: math.min(maxHeight, 340.0),
            ),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: surfaceStyle.overlayFill,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: surfaceStyle.hudBorder,
                width: surfaceStyle.isGlass ? 0.6 : 0.5,
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        InkWell(
                          onTap: () {
                            HapticUtils.selection();
                            setState(() => _showingExpandedReactions = false);
                          },
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: iconoir.NavArrowLeft(
                              width: 18,
                              height: 18,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                iconoir.Search(
                                  width: 15,
                                  height: 15,
                                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: TextField(
                                    controller: _reactionSearchController,
                                    onChanged: (v) =>
                                        setState(() => _reactionSearchQuery = v),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: theme.colorScheme.onSurface,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: 'Поиск реакций',
                                      hintStyle: TextStyle(
                                        fontSize: 13,
                                        color: theme.colorScheme.onSurface
                                            .withValues(alpha: 0.45),
                                      ),
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
                                      fillColor: Colors.transparent,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: CustomScrollView(
                      shrinkWrap: true,
                      physics: const ClampingScrollPhysics(),
                      slivers: [
                        // All installed custom emoji packs 100% expanded
                        for (final pack in installedEmojiPacks) ...[
                          Builder(
                            builder: (context) {
                              final qLower = query.toLowerCase();
                              final filtered = pack.items.where((i) {
                                final keyStr = 'custom:${i.id}';
                                if (settings != null &&
                                    !settings.isReactionAllowed(keyStr)) {
                                  return false;
                                }
                                return qLower.isEmpty ||
                                    i.matchesLocalQuery(qLower);
                              }).toList();
                              if (filtered.isEmpty) {
                                return const SliverToBoxAdapter(
                                  child: SizedBox.shrink(),
                                );
                              }
                              return SliverMainAxisGroup(
                                slivers: [
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                                      child: Text(
                                        pack.title.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.4,
                                          color: theme.colorScheme.onSurface
                                              .withValues(alpha: 0.55),
                                        ),
                                      ),
                                    ),
                                  ),
                                  SliverPadding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 6,
                                        mainAxisSpacing: 6,
                                        crossAxisSpacing: 6,
                                      ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, idx) {
                                          final item = filtered[idx];
                                          final keyStr = 'custom:${item.id}';
                                          final isSelected =
                                              widget.selectedEmojis.contains(keyStr);
                                          return Builder(
                                            builder: (itemCtx) => InkWell(
                                              onTap: () => _selectReactionFromMenu(
                                                itemCtx,
                                                keyStr,
                                                isSelected,
                                              ),
                                              borderRadius: BorderRadius.circular(10),
                                              child: Container(
                                                decoration: isSelected
                                                    ? BoxDecoration(
                                                        color: theme.colorScheme.primary
                                                            .withValues(alpha: 0.18),
                                                        borderRadius:
                                                            BorderRadius.circular(10),
                                                      )
                                                    : null,
                                                child: Center(
                                                  child: StickerMediaView(
                                                    fileUrl: item.fileUrl,
                                                    thumbnailUrl: item.thumbnailUrl,
                                                    stickerId: item.id,
                                                    format: item.format,
                                                    width: 26,
                                                    height: 26,
                                                    animate: true,
                                                    isAdaptiveOverride:
                                                        item.isAdaptiveTextColor,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                        childCount: filtered.length,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                        if (allStandardEmojis.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                              child: Text(
                                'СТАНДАРТНЫЕ РЕАКЦИИ',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                  color: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.55),
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            sliver: SliverGrid(
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 6,
                                mainAxisSpacing: 6,
                                crossAxisSpacing: 6,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                (context, idx) {
                                  final emoji = allStandardEmojis[idx];
                                  final isSelected =
                                      widget.selectedEmojis.contains(emoji);
                                  return Builder(
                                    builder: (itemCtx) => InkWell(
                                      onTap: () => _selectReactionFromMenu(
                                        itemCtx,
                                        emoji,
                                        isSelected,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                      child: Container(
                                        decoration: isSelected
                                            ? BoxDecoration(
                                                color: theme.colorScheme.primary
                                                    .withValues(alpha: 0.18),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              )
                                            : null,
                                        child: Center(
                                          child: EmojiUtils.appleEmoji(emoji, size: 24),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                childCount: allStandardEmojis.length,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildReactorsMenuItem(ThemeData theme, BuildContext navContext) {
    final total = widget.messageReactions.values
        .fold<int>(0, (acc, v) => acc + (v > 0 ? v : 0));
    final seenUserIds = <String>{};
    final uniqueUsers = <Map<String, dynamic>>[];
    for (final list in widget.reactionUsers.values) {
      for (final u in list) {
        final key = u.userId.isNotEmpty ? u.userId : u.displayName;
        if (seenUserIds.add(key)) {
          uniqueUsers.add(u.toJson());
        }
      }
    }
    return InkWell(
      onTap: () {
        HapticUtils.selection();
        _handleDismiss(() {
          if (!navContext.mounted) return;
          MessageReactionsRow.showReactorsSheet(
            navContext,
            reactions: widget.messageReactions,
            reactionUsers: widget.reactionUsers,
            customMeta: widget.reactionCustomMeta,
            chatId: widget.message?.chatId,
            messageId: widget.message?.id,
            onUserTap: widget.onOpenReactionUser,
          );
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            iconoir.Heart(
              width: 18,
              height: 18,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.78),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Реакции · $total',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            if (uniqueUsers.isNotEmpty) ...[
              const SizedBox(width: 6),
              TheavAvatarStack(
                users: uniqueUsers,
                maxCount: 3,
                size: 20.0,
                gap: 1.5,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActionPanel(
    ThemeData theme,
    double maxHeight, {
    bool showAbove = false,
  }) {
    final bool isSending = widget.sendStatus == 0 || widget.sendStatus == 2;
    final BuildContext navContext = widget.messageKey?.currentContext ??
        Navigator.maybeOf(context)?.context ??
        context;
    final surfaceStyle = TheavSurfaceStyle.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: showAbove ? Alignment.bottomRight : Alignment.topRight,
      child: _wrapDualModePanel(
        style: surfaceStyle,
        borderRadius: 20,
        panel: Container(
          width: _showingReadersList ? 275 : 225,
          constraints: BoxConstraints(maxHeight: maxHeight),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: surfaceStyle.overlayFill,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: surfaceStyle.hudBorder,
              width: surfaceStyle.isGlass ? 0.6 : 0.5,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _showingReadersList
                ? _buildReadersListView(theme, maxHeight)
                : ScrollConfiguration(
                    key: const ValueKey('context_menu_actions'),
                    behavior: ScrollConfiguration.of(context).copyWith(
                      overscroll: false,
                      scrollbars: false,
                    ),
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.chatType == 'channel' &&
                              widget.message != null &&
                              widget.message!.id.isNotEmpty &&
                              !widget.message!.id.startsWith('local_')) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                              child: MessageSeenView(
                                message: widget.message!,
                                chatType: widget.chatType,
                                isMe: widget.isMe,
                              ),
                            ),
                            const Divider(height: 1),
                          ] else if (_shouldShowReadStatus) ...[
                            _buildReadReceiptItem(theme),
                            const Divider(height: 1),
                          ],
                          if (_shouldShowReactorsRow) ...[
                            _buildReactorsMenuItem(theme, navContext),
                            const Divider(height: 1),
                          ],
                          if (widget.onReply != null)
                            _buildActionItem(
                              (c) => iconoir.Reply(color: c, width: 20, height: 20),
                              context.l10n.translate('chat_action_reply'),
                              widget.onReply!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onQuote != null)
                            _buildActionItem(
                              (c) => iconoir.Quote(color: c, width: 20, height: 20),
                              context.l10n.translate('format_quote'),
                              widget.onQuote!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onViewPollResults != null)
                            _buildActionItem(
                              (c) => iconoir.StatsReport(color: c, width: 20, height: 20),
                              context.l10n.translate('poll_view_results'),
                              widget.onViewPollResults!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onRetractVote != null)
                            _buildActionItem(
                              (c) => iconoir.Undo(color: c, width: 20, height: 20),
                              context.l10n.translate('poll_retract_vote'),
                              widget.onRetractVote!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onStopPoll != null)
                            _buildActionItem(
                              (c) => iconoir.XmarkCircle(color: c, width: 20, height: 20),
                              context.l10n.translate('poll_stop'),
                              widget.onStopPoll!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (!widget.hasProtectedContent &&
                              widget.messageContent.trim().isNotEmpty)
                            _buildActionItem(
                              (c) => iconoir.Copy(color: c, width: 20, height: 20),
                              context.l10n.translate('chat_action_copy'),
                              widget.onCopy,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onCopyLink != null)
                            _buildActionItem(
                              (c) => iconoir.Link(color: c, width: 20, height: 20),
                              'Копировать ссылку',
                              widget.onCopyLink!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onPin != null)
                            _buildActionItem(
                              (c) => iconoir.Pin(color: c, width: 20, height: 20),
                              widget.isPinned
                                  ? 'Открепить'
                                  : context.l10n.translate('chat_action_pin'),
                              widget.onPin!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (!widget.hasProtectedContent &&
                              widget.onForward != null)
                            _buildActionItem(
                              (c) => iconoir.ForwardMessage(color: c, width: 20, height: 20),
                              'Переслать',
                              widget.onForward!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.isMe && widget.onEdit != null)
                            _buildActionItem(
                              (c) => iconoir.EditPencil(color: c, width: 20, height: 20),
                              context.l10n.translate('chat_edit_message'),
                              widget.onEdit!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onSelect != null)
                            _buildActionItem(
                              (c) => iconoir.CheckCircle(color: c, width: 20, height: 20),
                              context.l10n.translate('chat_action_select'),
                              widget.onSelect!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (!widget.hasProtectedContent &&
                              widget.message != null &&
                              (widget.message!.messageType == 'gif' ||
                                  widget.message!.messageType == 'animation') &&
                              widget.message!.fileUrl != null)
                            Builder(
                              builder: (context) {
                                final msg = widget.message!;
                                final url = msg.fileUrl!;
                                final meta =
                                    msg.mediaPayload ?? const <String, dynamic>{};
                                final rawGifId =
                                    meta['gif_id']?.toString().trim() ?? '';
                                final gifId =
                                    rawGifId.isNotEmpty ? rawGifId : url;
                                final previewUrl =
                                    meta['preview_url']?.toString().trim() ?? '';
                                final isSaved = StickerService.instance
                                    .isGifSaved(gifId, url);
                                return _buildActionItem(
                                  (c) => isSaved
                                      ? iconoir.BookmarkSolid(
                                          color: c,
                                          width: 20,
                                          height: 20,
                                        )
                                      : iconoir.Bookmark(
                                          color: c,
                                          width: 20,
                                          height: 20,
                                        ),
                                  isSaved
                                      ? 'Удалить из сохранённых GIF'
                                      : 'Сохранить GIF',
                                  () {
                                    if (StickerService.instance.isGifSaved(
                                      gifId,
                                      url,
                                    )) {
                                      StickerService.instance.removeSavedGif(
                                        gifId,
                                        url,
                                      );
                                    } else {
                                      StickerService.instance.saveGif(
                                        GifItemModel(
                                          id: gifId,
                                          url: url,
                                          previewUrl: previewUrl.isNotEmpty
                                              ? previewUrl
                                              : url,
                                          width: msg.mediaWidth ?? 320,
                                          height: msg.mediaHeight ?? 240,
                                        ),
                                      );
                                    }
                                  },
                                  theme,
                                  enabled: !isSending,
                                );
                              },
                            ),
                          if (widget.message != null &&
                              widget.message!.messageType == 'sticker') ...[
                            if (widget.message!.mediaPayload?['pack_id'] !=
                                    null &&
                                widget.message!.mediaPayload!['pack_id']
                                    .toString()
                                    .isNotEmpty)
                              _buildActionItem(
                                (c) => iconoir.Folder(
                                  color: c,
                                  width: 20,
                                  height: 20,
                                ),
                                'Открыть набор',
                                () {
                                  final packId = widget
                                      .message!.mediaPayload!['pack_id']
                                      .toString();
                                  if (navContext.mounted) {
                                    StickerPackDetailSheet.show(
                                      navContext,
                                      packIdOrSlug: packId,
                                    );
                                  }
                                },
                                theme,
                                enabled: !isSending,
                              ),
                          ],
                          if (_customEmojiIds.isNotEmpty)
                            _buildActionItem(
                              (c) => iconoir.Folder(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              'Открыть набор',
                              () async {
                                final ids = _customEmojiIds;
                                if (ids.isEmpty) return;
                                int? packId;
                                for (final id in ids) {
                                  final cached = StickerService.instance
                                      .getStickerByIdSync(id);
                                  if (cached != null && cached.packId > 0) {
                                    packId = cached.packId;
                                    break;
                                  }
                                }
                                if (packId == null) {
                                  for (final id in ids) {
                                    final fetched = await StickerService
                                        .instance
                                        .getStickerById(id);
                                    if (fetched != null && fetched.packId > 0) {
                                      packId = fetched.packId;
                                      break;
                                    }
                                  }
                                }
                                if (packId != null &&
                                    packId > 0 &&
                                    navContext.mounted) {
                                  StickerPackDetailSheet.show(
                                    navContext,
                                    packIdOrSlug: packId,
                                  );
                                }
                              },
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onReplyInAnotherChat != null)
                            _buildActionItem(
                              (c) => iconoir.ChatBubble(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              'Ответить в другом чате',
                              widget.onReplyInAnotherChat!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onTranslate != null)
                            _buildActionItem(
                              (c) => iconoir.Translate(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              widget.isTranslated
                                  ? 'Скрыть перевод'
                                  : 'Перевести',
                              widget.onTranslate!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onTagMessage != null)
                            _buildActionItem(
                              (c) => iconoir.Label(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              'Добавить/снять тег',
                              widget.onTagMessage!,
                              theme,
                              enabled: !isSending,
                            ),
                          if (widget.onViewStats != null)
                            _buildActionItem(
                              (c) => iconoir.StatsUpSquare(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              'Статистика',
                              widget.onViewStats!,
                              theme,
                              enabled: !isSending,
                            ),
                          if ((widget.onReport != null && !widget.isMe) ||
                              widget.onDelete != null)
                            const Divider(height: 1),
                          if (widget.onReport != null && !widget.isMe)
                            _buildActionItem(
                              (c) => iconoir.WarningTriangle(
                                color: c,
                                width: 20,
                                height: 20,
                              ),
                              'Пожаловаться',
                              widget.onReport!,
                              theme,
                              isDestructive: true,
                              enabled: !isSending,
                            ),
                          if (widget.onDelete != null)
                            _buildActionItem(
                              (c) => iconoir.Trash(color: c, width: 20, height: 20),
                              context.l10n.translate('chat_action_delete'),
                              widget.onDelete!,
                              theme,
                              isDestructive: true,
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildReadReceiptItem(ThemeData theme) {
    final msg = widget.message!;
    final bool isGroup = widget.chatType == 'group';
    final bool isPlayable = _isPlayableNote;
    final bool isVideoNote = _isVideoNote;
    final Color primaryColor = theme.colorScheme.primary;
    final Color subColor = theme.colorScheme.onSurface.withValues(alpha: 0.72);

    if (isGroup) {
      final bool hasReaders = _readers.isNotEmpty || _readCount > 0;
      final String mainText;
      String? secondaryText;

      if (_loadingReaders && !hasReaders) {
        mainText = context.l10n.translate('msg_receipt_nobody_read');
      } else if (!hasReaders && _listenedCount == 0) {
        mainText = context.l10n.translate('msg_receipt_nobody_read');
      } else if (isPlayable) {
        mainText = context.l10n.translate(
          'msg_receipt_read_count',
          {'count': _readCount.toString()},
        );
        secondaryText = context.l10n.translate(
          isVideoNote
              ? 'msg_receipt_watched_count'
              : 'msg_receipt_listened_count',
          {'count': _listenedCount.toString()},
        );
      } else {
        mainText = context.l10n.translate(
          'msg_receipt_read_count',
          {'count': _readCount.toString()},
        );
      }

      return InkWell(
        onTap: _readers.isNotEmpty
            ? () {
                HapticUtils.selection();
                setState(() => _showingReadersList = true);
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(
                hasReaders ? Icons.done_all_rounded : Icons.done_rounded,
                size: 18,
                color: hasReaders ? primaryColor : subColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      mainText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (secondaryText != null) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            isVideoNote
                                ? Icons.visibility_outlined
                                : Icons.headset_rounded,
                            size: 13,
                            color: _listenedCount > 0 ? primaryColor : subColor,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              secondaryText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: subColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (_readers.isNotEmpty) ...[
                const SizedBox(width: 8),
                TheavAvatarStack(
                  users: _readers,
                  maxCount: 3,
                  size: 22.0,
                  step: 14.0,
                  gap: 2.0,
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Private chat receipt
    final String? effectiveReadAt =
        (_fetchedReadAt != null && _fetchedReadAt!.isNotEmpty)
            ? _fetchedReadAt
            : msg.readAt;
    final String? effectiveListenedAt =
        (_fetchedListenedAt != null && _fetchedListenedAt!.isNotEmpty)
            ? _fetchedListenedAt
            : msg.listenedAt;
    final bool isRead = msg.isRead ||
        (effectiveReadAt != null && effectiveReadAt.isNotEmpty) ||
        (effectiveListenedAt != null && effectiveListenedAt.isNotEmpty);
    final bool isListened =
        effectiveListenedAt != null && effectiveListenedAt.isNotEmpty;

    final String readFormatted =
        effectiveReadAt != null && effectiveReadAt.isNotEmpty
            ? DateTimeUtils.formatReceiptTimestamp(effectiveReadAt, context)
            : '';
    final String readLine = readFormatted.isNotEmpty
        ? context.l10n.translate('msg_receipt_read_at', {'time': readFormatted})
        : (isRead
            ? context.l10n.translate('msg_receipt_read')
            : context.l10n.translate('msg_receipt_unread'));

    if (!isPlayable) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              isRead ? Icons.done_all_rounded : Icons.done_rounded,
              size: 18,
              color: isRead ? primaryColor : subColor,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                readLine,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: subColor,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Voice or Round Video Note in private chat -> show BOTH Read and Listened/Watched lines
    final String listenedFormatted = isListened
        ? DateTimeUtils.formatReceiptTimestamp(effectiveListenedAt, context)
        : '';
    final String listenedLine = listenedFormatted.isNotEmpty
        ? context.l10n.translate(
            isVideoNote ? 'msg_receipt_watched_at' : 'msg_receipt_listened_at',
            {'time': listenedFormatted},
          )
        : context.l10n.translate(
            isVideoNote
                ? 'msg_receipt_not_watched'
                : 'msg_receipt_not_listened',
          );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                isRead ? Icons.done_all_rounded : Icons.done_rounded,
                size: 16,
                color: isRead ? primaryColor : subColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  readLine,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: subColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                isVideoNote
                    ? Icons.visibility_outlined
                    : Icons.headset_rounded,
                size: 16,
                color: isListened ? primaryColor : subColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  listenedLine,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: subColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReadersListView(ThemeData theme, double maxHeight) {
    final bool isPlayable = _isPlayableNote;
    final bool isVideoNote = _isVideoNote;
    final Color primaryColor = theme.colorScheme.primary;
    final Color subColor = theme.colorScheme.onSurface.withValues(alpha: 0.68);

    return Column(
      key: const ValueKey('context_menu_readers_list'),
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () {
            HapticUtils.selection();
            setState(() => _showingReadersList = false);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 16,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.translate('msg_receipt_back'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Flexible(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              overscroll: false,
              scrollbars: false,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              physics: const ClampingScrollPhysics(),
              itemCount: _readers.length,
              itemBuilder: (context, index) {
                final reader = _readers[index];
                final readerId =
                    (reader['user_id'] ?? reader['id'] ?? '').toString().trim();
                final isBot = reader['is_bot'] == true || reader['is_bot'] == 1;
                final rawName =
                    (reader['display_name'] ?? reader['username'] ?? '?')
                        .toString()
                        .trim();
                final name = ContactsService.resolvePeerName(
                  readerId,
                  rawName,
                  isBot: isBot,
                ).trim();
                final rawAvatar = reader['avatar_url']?.toString();
                final resolvedAvatar = ContactsService.resolvePeerAvatarUrl(
                  readerId,
                  rawAvatar,
                  isBot: isBot,
                );
                final validAvatar = getValidAvatarUrl(resolvedAvatar);
                final imgProvider = validAvatar != null
                    ? avatarImageProvider(validAvatar)
                    : null;
                final initial = name.isNotEmpty
                    ? name.characters.first.toUpperCase()
                    : '?';
                final readAtStr = reader['read_at']?.toString();
                final listenedAtStr = reader['listened_at']?.toString();
                final readFormatted =
                    readAtStr != null && readAtStr.isNotEmpty
                        ? DateTimeUtils.formatReceiptTimestamp(readAtStr, context)
                        : '';
                final listenedFormatted =
                    listenedAtStr != null && listenedAtStr.isNotEmpty
                        ? DateTimeUtils.formatReceiptTimestamp(
                            listenedAtStr,
                            context,
                          )
                        : '';

                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: primaryColor.withValues(alpha: 0.2),
                        backgroundImage: imgProvider,
                        onBackgroundImageError:
                            imgProvider != null ? (_, __) {} : null,
                        child: imgProvider == null
                            ? Text(
                                initial,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: primaryColor,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            if (readFormatted.isNotEmpty) ...[
                              const SizedBox(height: 1),
                              Row(
                                children: [
                                  Icon(
                                    Icons.done_all_rounded,
                                    size: 13,
                                    color: primaryColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      readFormatted,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: subColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (isPlayable && listenedFormatted.isNotEmpty) ...[
                              const SizedBox(height: 1),
                              Row(
                                children: [
                                  Icon(
                                    isVideoNote
                                        ? Icons.visibility_outlined
                                        : Icons.headset_rounded,
                                    size: 12.5,
                                    color: primaryColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      listenedFormatted,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: subColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionItem(
    Widget Function(Color color) iconBuilder,
    String label,
    VoidCallback onTap,
    ThemeData theme, {
    bool isDestructive = false,
    bool enabled = true,
  }) {
    final color = isDestructive
        ? Colors.red
        : (enabled ? theme.colorScheme.onSurface : theme.disabledColor);
    return InkWell(
      onTap: enabled
          ? () {
              HapticUtils.tap();
              _handleDismiss(onTap);
            }
          : null,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: Center(child: iconBuilder(color)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageSelectionHighlightPainter extends CustomPainter {
  final List<Rect> rects;
  final Color color;

  _MessageSelectionHighlightPainter({
    required this.rects,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (final rect in rects) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4.0)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MessageSelectionHighlightPainter oldDelegate) {
    return oldDelegate.rects != rects || oldDelegate.color != color;
  }
}

class _MessageTeardropHandlePainter extends CustomPainter {
  final Color color;
  const _MessageTeardropHandlePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final double radius = size.width / 2.0;
    final circle = Rect.fromCircle(center: Offset(radius, radius), radius: radius);
    final point = Rect.fromLTWH(0.0, 0.0, radius, radius);
    final path = Path()
      ..addOval(circle)
      ..addRect(point);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _MessageTeardropHandlePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// Floating context menu for selected text inside a message, modeled after
/// [TheavTextSelectionToolbar] with:
/// - Compact horizontal pill: "Копировать", "Цитировать", "Перевести" (TODO), and "⋮"
/// - Expanded vertical menu: "Найти сообщения" (TODO), "Выбрать всё", and "Назад".
class MessageTextSelectionToolbar extends StatefulWidget {
  final TextSelectionToolbarAnchors anchors;
  final VoidCallback onCopy;
  final VoidCallback onQuote;
  final VoidCallback? onTranslate;
  final VoidCallback? onSearchMessages;
  final VoidCallback onSelectAll;

  const MessageTextSelectionToolbar({
    Key? key,
    required this.anchors,
    required this.onCopy,
    required this.onQuote,
    this.onTranslate,
    this.onSearchMessages,
    required this.onSelectAll,
  }) : super(key: key);

  @override
  State<MessageTextSelectionToolbar> createState() =>
      _MessageTextSelectionToolbarState();
}

class _MessageTextSelectionToolbarState
    extends State<MessageTextSelectionToolbar> {
  bool _isExpanded = false;

  static const Color _kDarkBg = Color(0xFF1E2225);
  static const Color _kMintAccent = Color(0xFF7BE5DA);

  void _expand() {
    HapticUtils.tap();
    setState(() => _isExpanded = true);
  }

  void _collapse() {
    HapticUtils.tap();
    setState(() => _isExpanded = false);
  }

  @override
  Widget build(BuildContext context) {
    return CustomSingleChildLayout(
      delegate: TextSelectionToolbarLayoutDelegate(
        anchorAbove: widget.anchors.primaryAnchor,
        anchorBelow:
            widget.anchors.secondaryAnchor ?? widget.anchors.primaryAnchor,
        fitsAbove: widget.anchors.primaryAnchor.dy >= 180 ? true : null,
      ),
      child: Material(
        elevation: 8.0,
        borderRadius: BorderRadius.circular(16.0),
        color: _kDarkBg,
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            color: _kDarkBg,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: Colors.white12, width: 0.8),
          ),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeOutCubic,
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: child,
                );
              },
              child: _isExpanded
                  ? KeyedSubtree(
                      key: const ValueKey('msg_sel_expanded'),
                      child: _buildExpandedVerticalMenu(),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('msg_sel_compact'),
                      child: _buildCompactPill(),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactPill() {
    return Container(
      height: 44.0,
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildPillButton('Копировать', widget.onCopy),
          _buildPillButton('Цитировать', widget.onQuote),
          if (widget.onTranslate != null)
            _buildPillButton('Перевести', widget.onTranslate!),
          InkWell(
            borderRadius: BorderRadius.circular(12.0),
            onTap: _expand,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
              child: iconoir.MoreVert(
                color: _kMintAccent,
                width: 22,
                height: 22,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPillButton(String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(12.0),
      onTap: () {
        HapticUtils.tap();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
        child: Text(
          label,
          style: const TextStyle(
            color: _kMintAccent,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedVerticalMenu() {
    return Container(
      width: 235.0,
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.onSearchMessages != null)
            _buildMenuItem(
              icon: const iconoir.Search(
                color: _kMintAccent,
                width: 20,
                height: 20,
              ),
              label: 'Найти сообщения',
              onTap: () {
                HapticUtils.tap();
                widget.onSearchMessages!();
              },
            ),
          _buildMenuItem(
            icon: const Icon(
              Icons.select_all_rounded,
              color: _kMintAccent,
              size: 20,
            ),
            label: 'Выбрать всё',
            onTap: () {
              widget.onSelectAll();
              _collapse();
            },
          ),
          const Divider(height: 1, thickness: 0.5, color: Colors.white12),
          InkWell(
            onTap: _collapse,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 11.0),
              child: Row(
                children: [
                  iconoir.NavArrowLeft(
                    color: _kMintAccent,
                    width: 18,
                    height: 18,
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Назад',
                    style: TextStyle(
                      color: _kMintAccent,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMenuItem({
    required Widget icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
        child: Row(
          children: [
            SizedBox(
              width: 20.0,
              height: 20.0,
              child: Center(child: icon),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: _kMintAccent,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FocusedBubbleSizeReporter extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSizeChanged;

  const _FocusedBubbleSizeReporter({
    required this.onSizeChanged,
    required Widget child,
  }) : super(child: child);

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderFocusedBubbleSizeReporter(onSizeChanged);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderFocusedBubbleSizeReporter renderObject,
  ) {
    renderObject.onSizeChanged = onSizeChanged;
  }
}

class _RenderFocusedBubbleSizeReporter extends RenderProxyBox {
  ValueChanged<Size> onSizeChanged;
  Size? _lastSize;

  _RenderFocusedBubbleSizeReporter(this.onSizeChanged);

  @override
  void performLayout() {
    super.performLayout();
    final newSize = size;
    if (_lastSize == null ||
        (newSize.height - _lastSize!.height).abs() > 0.5 ||
        (newSize.width - _lastSize!.width).abs() > 0.5) {
      _lastSize = newSize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onSizeChanged(newSize);
      });
    }
  }
}

