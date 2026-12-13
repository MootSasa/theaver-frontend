import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';
import '../../config/app_config.dart';
import '../../models/theav_media_item.dart';
import '../../models/theav_theme.dart';
import '../../models/name_color_preset.dart';
import '../../models/profile_customization.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/websocket_service.dart';
import '../../utils/emoji_utils.dart';
import '../chat/bubble_shimmer_widgets.dart';
import '../chat/message_reply_info.dart';
import '../chat/reactions_panel.dart';
import '../design_system/theav_design_system.dart';
import '../media_viewer/theav_media_viewer.dart';
import 'message_status_widget.dart';
import '../../utils/entity_parser.dart';
import 'text_message_widget.dart';
import 'document_message_widget.dart';
import 'dart:io';
import 'video_message_widget.dart';
import 'voice_message_widget.dart';
import 'audio_message_widget.dart';
import 'link_preview_card.dart';
import 'theme_link_preview_card.dart';
import '../../services/theav_theme_service.dart';
import 'blurred_media_placeholder.dart';
import 'media_download_button.dart';
import 'media_spoiler_overlay.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_send_coordinator.dart';
import '../../l10n/app_localizations.dart';
import '../theme/viewport_gradient_box.dart';
import 'poll_message_widget.dart';
import 'call_message_widget.dart';
import 'theav_upload_progress.dart';
import 'unsupported_message_widget.dart';
import 'contact_message_widget.dart';
import 'location_message_widget.dart';
import 'view_once_media_widget.dart';
import '../../services/dm_parity_service.dart' show TranslationResult;
import 'dice_message_widget.dart';
import 'sticker_message_widget.dart';
import '../chat/sticker_item_widget.dart';
import 'message_interactive_state.dart';
import 'inline_keyboard_widget.dart';
import '../tiling/tile_viewport_scope.dart';
import '../../utils/date_time_utils.dart';
import 'bubble_tail_painter.dart';
import 'group_message_avatar_row.dart' show GroupMessageAvatarRow;

/// Радиус скругления "облачка" сообщения.
const double kMessageBorderRadius = 16.0;

/// Максимальная ширина "облачка" сообщения в пикселях (для широких экранов и планшетов).
const double kMaxMessageBubbleWidth = 460.0;

/// Role of a child inside [BubbleLayoutWidget].
enum BubbleChildRole {
  senderName,
  reply,
  content,
  metadata,
}

/// Parent data for children of [RenderBubbleLayout].
class BubbleParentData extends ContainerBoxParentData<RenderBox> {
  BubbleChildRole? role;
}

/// Wrapper widget to attach [BubbleChildRole] to children of [BubbleLayoutWidget].
class BubbleChild extends ParentDataWidget<BubbleParentData> {
  final BubbleChildRole role;

  const BubbleChild({
    Key? key,
    required this.role,
    required Widget child,
  }) : super(key: key, child: child);

  @override
  void applyParentData(RenderObject renderObject) {
    final parentData = renderObject.parentData as BubbleParentData;
    if (parentData.role != role) {
      parentData.role = role;
      final targetParent = renderObject.parent;
      if (targetParent is RenderObject) {
        targetParent.markNeedsLayout();
      }
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => BubbleLayoutWidget;
}

/// Metrics extracted from inspecting the rendered content tree.
class _BubbleContentMetrics {
  final bool hasText;
  final bool isSingleLine;
  final double lastCharRight;
  final double lastCharBottom;
  final double lastLineHeight;

  const _BubbleContentMetrics({
    required this.hasText,
    required this.isSingleLine,
    required this.lastCharRight,
    required this.lastCharBottom,
    required this.lastLineHeight,
  });
}

/// Multi-child render object widget that performs dynamic layout for message bubbles.
class BubbleLayoutWidget extends MultiChildRenderObjectWidget {
  final double replyWidth;
  final double senderNameWidth;
  final double? metadataWidth;
  final bool hasBlockElement;

  BubbleLayoutWidget({
    Key? key,
    Widget? senderNameWidget,
    Widget? replyWidget,
    required Widget content,
    required Widget metadata,
    this.replyWidth = 0.0,
    this.senderNameWidth = 0.0,
    this.metadataWidth,
    this.hasBlockElement = false,
  }) : super(
          key: key,
          children: [
            if (senderNameWidget != null)
              BubbleChild(role: BubbleChildRole.senderName, child: senderNameWidget),
            if (replyWidget != null)
              BubbleChild(role: BubbleChildRole.reply, child: replyWidget),
            BubbleChild(role: BubbleChildRole.content, child: content),
            BubbleChild(role: BubbleChildRole.metadata, child: metadata),
          ],
        );

  @override
  RenderBubbleLayout createRenderObject(BuildContext context) {
    return RenderBubbleLayout(
      replyWidth: replyWidth,
      senderNameWidth: senderNameWidth,
      metadataWidth: metadataWidth,
      hasBlockElement: hasBlockElement,
    );
  }

  @override
  void updateRenderObject(BuildContext context, RenderBubbleLayout renderObject) {
    renderObject
      ..replyWidth = replyWidth
      ..senderNameWidth = senderNameWidth
      ..metadataWidth = metadataWidth
      ..hasBlockElement = hasBlockElement;
  }
}

/// Custom RenderBox for pixel-perfect message bubble layout.
///
/// Gives [content] loose constraints so text wraps naturally across the full available
/// width without premature wrapping. Then inspects the actual rendered paragraph
/// boxes to position metadata inline on the last line whenever physical space permits,
/// or on a separate row below if the last line is full, without bloating bubble width.
class RenderBubbleLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, BubbleParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, BubbleParentData> {
  double _replyWidth;
  double _senderNameWidth;
  double? _metadataWidth;
  bool _hasBlockElement;

  RenderBubbleLayout({
    double replyWidth = 0.0,
    double senderNameWidth = 0.0,
    double? metadataWidth,
    bool hasBlockElement = false,
    List<RenderBox>? children,
  })  : _replyWidth = replyWidth,
        _senderNameWidth = senderNameWidth,
        _metadataWidth = metadataWidth,
        _hasBlockElement = hasBlockElement {
    addAll(children);
  }

  double get replyWidth => _replyWidth;
  set replyWidth(double value) {
    if (_replyWidth != value) {
      _replyWidth = value;
      markNeedsLayout();
    }
  }

  double get senderNameWidth => _senderNameWidth;
  set senderNameWidth(double value) {
    if (_senderNameWidth != value) {
      _senderNameWidth = value;
      markNeedsLayout();
    }
  }

  double? get metadataWidth => _metadataWidth;
  set metadataWidth(double? value) {
    if (_metadataWidth != value) {
      _metadataWidth = value;
      markNeedsLayout();
    }
  }

  bool get hasBlockElement => _hasBlockElement;
  set hasBlockElement(bool value) {
    if (_hasBlockElement != value) {
      _hasBlockElement = value;
      markNeedsLayout();
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BubbleParentData) {
      child.parentData = BubbleParentData();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    RenderBox? child = firstChild;
    double width = 0.0;
    while (child != null) {
      final childParentData = child.parentData as BubbleParentData;
      width = math.max(width, child.getMinIntrinsicWidth(height));
      child = childParentData.nextSibling;
    }
    return width;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    RenderBox? child = firstChild;
    double width = 0.0;
    while (child != null) {
      final childParentData = child.parentData as BubbleParentData;
      width = math.max(width, child.getMaxIntrinsicWidth(height));
      child = childParentData.nextSibling;
    }
    return width;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    RenderBox? child = firstChild;
    double height = 0.0;
    while (child != null) {
      final childParentData = child.parentData as BubbleParentData;
      height += child.getMinIntrinsicHeight(width);
      child = childParentData.nextSibling;
    }
    return height;
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    RenderBox? child = firstChild;
    double height = 0.0;
    while (child != null) {
      final childParentData = child.parentData as BubbleParentData;
      height += child.getMaxIntrinsicHeight(width);
      child = childParentData.nextSibling;
    }
    return height;
  }

  _BubbleContentMetrics _inspectContent(RenderBox root) {
    if (_hasBlockElement) {
      return const _BubbleContentMetrics(
        hasText: false,
        isSingleLine: false,
        lastCharRight: 0.0,
        lastCharBottom: 0.0,
        lastLineHeight: 0.0,
      );
    }

    RenderParagraph? firstParagraph;
    RenderParagraph? lastParagraph;
    int paragraphCount = 0;
    bool lastParagraphIsBlock = false;

    bool isInsideBlock(RenderObject obj) {
      RenderObject? curr = obj;
      while (curr != null && curr != root) {
        if (curr is RenderMetaData && curr.metaData == 'block_element') {
          return true;
        }
        curr = curr.parent;
      }
      return false;
    }

    bool containsBlockElement(RenderObject obj) {
      bool found = false;
      void check(RenderObject node) {
        if (found) return;
        if (node is RenderMetaData && node.metaData == 'block_element') {
          found = true;
          return;
        }
        node.visitChildren(check);
      }
      obj.visitChildren(check);
      return found;
    }

    void visitor(RenderObject child) {
      if (child is RenderMetaData && child.metaData == 'block_element') {
        lastParagraphIsBlock = true;
        lastParagraph = null;
        return;
      }
      if (child is RenderParagraph) {
        final text = child.text.toPlainText();
        if (text.trim().isNotEmpty) {
          if (isInsideBlock(child) || containsBlockElement(child)) {
            lastParagraphIsBlock = true;
            lastParagraph = null;
          } else {
            lastParagraphIsBlock = false;
            firstParagraph ??= child;
            lastParagraph = child;
            paragraphCount++;
          }
        }
        // Do not descend into WidgetSpan children (e.g. Math.tex, Spoiler, Emoji),
        // because they are represented as \uFFFC placeholders in this RenderParagraph.
        return;
      }
      child.visitChildren(visitor);
    }

    visitor(root);

    final targetParagraph = lastParagraph;
    if (lastParagraphIsBlock || targetParagraph == null) {
      return const _BubbleContentMetrics(
        hasText: false,
        isSingleLine: false,
        lastCharRight: 0.0,
        lastCharBottom: 0.0,
        lastLineHeight: 0.0,
      );
    }

    // Calculate offset of targetParagraph within root via BoxParentData
    Offset offsetInRoot = Offset.zero;
    RenderObject current = targetParagraph;
    while (current != root && current.parent != null) {
      if (current.parentData is BoxParentData) {
        offsetInRoot += (current.parentData as BoxParentData).offset;
      }
      current = current.parent!;
    }

    final plainText = targetParagraph.text.toPlainText();
    final trimmed = plainText.trimRight();
    final int targetIndex = trimmed.isNotEmpty ? trimmed.length - 1 : plainText.length - 1;

    final boxes = targetParagraph.getBoxesForSelection(
      TextSelection(baseOffset: targetIndex, extentOffset: targetIndex + 1),
    );

    if (boxes.isEmpty) {
      return const _BubbleContentMetrics(
        hasText: false,
        isSingleLine: false,
        lastCharRight: 0.0,
        lastCharBottom: 0.0,
        lastLineHeight: 0.0,
      );
    }

    final lastBox = boxes.last;
    final double lastCharRight = offsetInRoot.dx + lastBox.right;
    final double lastCharBottom = offsetInRoot.dy + lastBox.bottom;
    final double lastLineHeight = lastBox.bottom - lastBox.top;

    bool isSingleLine = false;
    if (paragraphCount == 1 && offsetInRoot.dy < 2.0) {
      final firstBoxes = targetParagraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      if (firstBoxes.isNotEmpty) {
        final firstBox = firstBoxes.first;
        if (lastBox.top < firstBox.bottom - 2.0) {
          isSingleLine = true;
        }
      } else {
        isSingleLine = true;
      }
    }

    return _BubbleContentMetrics(
      hasText: true,
      isSingleLine: isSingleLine,
      lastCharRight: lastCharRight,
      lastCharBottom: lastCharBottom,
      lastLineHeight: lastLineHeight,
    );
  }

  @override
  void performLayout() {
    RenderBox? senderName;
    RenderBox? reply;
    RenderBox? content;
    RenderBox? metadata;

    RenderBox? child = firstChild;
    while (child != null) {
      final childParentData = child.parentData as BubbleParentData;
      switch (childParentData.role) {
        case BubbleChildRole.senderName:
          senderName = child;
          break;
        case BubbleChildRole.reply:
          reply = child;
          break;
        case BubbleChildRole.content:
          content = child;
          break;
        case BubbleChildRole.metadata:
          metadata = child;
          break;
        case null:
          break;
      }
      child = childParentData.nextSibling;
    }

    if (content == null || metadata == null) {
      size = constraints.constrain(Size.zero);
      return;
    }

    const double gap = 6.0;
    const double senderSpacing = 2.0;
    const double replySpacing = 4.0;
    const double rowGap = 2.0;

    // 1. Measure senderName if present
    double senderNameHeight = 0.0;
    double measuredSenderWidth = 0.0;
    if (senderName != null) {
      senderName.layout(BoxConstraints(maxWidth: constraints.maxWidth), parentUsesSize: true);
      senderNameHeight = senderName.size.height + senderSpacing;
      final double intrinsicSenderWidth =
          senderName.getMaxIntrinsicWidth(double.infinity);
      measuredSenderWidth = math.min(
        constraints.maxWidth,
        intrinsicSenderWidth.isFinite ? intrinsicSenderWidth : senderName.size.width,
      );
    }

    // 1b. Measure reply natural width with loose constraints if present
    double measuredReplyWidth = 0.0;
    if (reply != null) {
      reply.layout(BoxConstraints(maxWidth: constraints.maxWidth), parentUsesSize: true);
      measuredReplyWidth = reply.size.width;
    }

    // 2. Measure content with loose constraints (unconstricted natural width up to maxWidth)
    content.layout(constraints.loosen(), parentUsesSize: true);
    final double contentWidth = content.size.width;
    final double contentHeight = content.size.height;

    // 3. Measure metadata unconstrained
    metadata.layout(const BoxConstraints(), parentUsesSize: true);
    final double metaWidth = math.max(metadata.size.width, _metadataWidth ?? 0.0);
    final double metaHeight = metadata.size.height;

    // 4. Header width baseline
    final double effectiveReplyWidth = math.max(measuredReplyWidth, replyWidth);
    final double effectiveHeaderWidth = math.max(
      effectiveReplyWidth,
      senderName != null ? math.max(senderNameWidth, measuredSenderWidth) : 0.0,
    );

    // 5. Inspect content geometry
    final metrics = _inspectContent(content);

    double bubbleWidth;
    double bubbleHeight;
    double contentX = 0.0;
    double contentY = 0.0;
    double metaX = 0.0;
    double metaY = 0.0;

    if (metrics.hasText && metrics.isSingleLine) {
      // Case 1: Single line text
      final double neededWidth = metrics.lastCharRight + gap + metaWidth;
      if (neededWidth <= constraints.maxWidth) {
        // Fits inline with metadata
        bubbleWidth = math.min(
          constraints.maxWidth,
          math.max(effectiveHeaderWidth, math.max(contentWidth, neededWidth)),
        );
        final double lineContentHeight = math.max(contentHeight, metaHeight);
        contentX = 0.0;
        metaX = bubbleWidth - metaWidth;
        contentY = lineContentHeight - contentHeight;
        metaY = lineContentHeight - metaHeight;
        bubbleHeight = lineContentHeight;
      } else {
        // Single line too long to fit metadata inline -> row below
        bubbleWidth = math.min(
          constraints.maxWidth,
          math.max(effectiveHeaderWidth, math.max(contentWidth, metaWidth)),
        );
        contentX = 0.0;
        contentY = 0.0;
        metaX = bubbleWidth - metaWidth;
        metaY = contentHeight + rowGap;
        bubbleHeight = contentHeight + rowGap + metaHeight;
      }
    } else if (metrics.hasText) {
      // Case 2: Multi-line text
      final double lineHeight = metrics.lastLineHeight > 0 ? metrics.lastLineHeight : 20.0;
      final bool isAtBottom = (contentHeight - metrics.lastCharBottom) <= (lineHeight * 1.5 + 4.0);
      final bool canFitOnLastLine = isAtBottom && (metrics.lastCharRight + gap + metaWidth <= constraints.maxWidth);

      if (canFitOnLastLine) {
        final double neededWidth = metrics.lastCharRight + gap + metaWidth;
        bubbleWidth = math.min(
          constraints.maxWidth,
          math.max(effectiveHeaderWidth, math.max(contentWidth, neededWidth)),
        );
        contentX = 0.0;
        contentY = 0.0;
        metaX = bubbleWidth - metaWidth;
        metaY = math.min(contentHeight - metaHeight, math.max(0.0, metrics.lastCharBottom - metaHeight));
        bubbleHeight = contentHeight;
      } else {
        // Case 3: Does not fit on last line -> separate row below
        bubbleWidth = math.min(
          constraints.maxWidth,
          math.max(effectiveHeaderWidth, math.max(contentWidth, metaWidth)),
        );
        contentX = 0.0;
        contentY = 0.0;
        metaX = bubbleWidth - metaWidth;
        metaY = contentHeight + rowGap;
        bubbleHeight = contentHeight + rowGap + metaHeight;
      }
    } else {
      // Fallback: Non-text, block element, TeX, etc. -> separate row below
      bubbleWidth = math.min(
        constraints.maxWidth,
        math.max(effectiveHeaderWidth, math.max(contentWidth, metaWidth)),
      );
      contentX = 0.0;
      contentY = 0.0;
      metaX = bubbleWidth - metaWidth;
      metaY = contentHeight + rowGap;
      bubbleHeight = contentHeight + rowGap + metaHeight;
    }

    // 6. Stretch senderName and reply to exact bubble width if present
    if (senderName != null) {
      senderName.layout(BoxConstraints.tightFor(width: bubbleWidth), parentUsesSize: true);
      senderNameHeight = senderName.size.height + senderSpacing;
    }
    double replyHeight = 0.0;
    if (reply != null) {
      reply.layout(BoxConstraints.tightFor(width: bubbleWidth), parentUsesSize: true);
      replyHeight = reply.size.height + replySpacing;
    }

    final double headerHeight = senderNameHeight + replyHeight;
    bubbleHeight += headerHeight;
    contentY += headerHeight;
    metaY += headerHeight;

    size = constraints.constrain(Size(bubbleWidth, bubbleHeight));

    // 7. Assign child offsets
    if (senderName != null) {
      (senderName.parentData as BubbleParentData).offset = Offset.zero;
    }
    if (reply != null) {
      (reply.parentData as BubbleParentData).offset = Offset(0.0, senderNameHeight);
    }
    (content.parentData as BubbleParentData).offset = Offset(contentX, contentY);
    (metadata.parentData as BubbleParentData).offset = Offset(metaX, metaY);
  }
}

/// Custom layout widget for message bubble layout.
class MessageBubbleLayout extends StatelessWidget {
  final Widget content;
  final Widget metadata;
  final String? text;
  final TextStyle textStyle;
  final bool hasBlockElement;
  final bool isBigEmoji;
  final bool isMe;
  final Widget? replyWidget;
  final double replyWidth;
  final Widget? senderNameWidget;
  final double senderNameWidth;
  final double? metadataWidth;

  const MessageBubbleLayout({
    Key? key,
    required this.content,
    required this.metadata,
    this.text,
    required this.textStyle,
    this.hasBlockElement = false,
    this.isBigEmoji = false,
    this.isMe = true,
    this.replyWidget,
    this.replyWidth = 0.0,
    this.senderNameWidget,
    this.senderNameWidth = 0.0,
    this.metadataWidth,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (isBigEmoji) {
      final Widget emojiStack = Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          Positioned(
            bottom: 0,
            right: 0,
            child: metadata,
          ),
        ],
      );

      if (senderNameWidget == null && replyWidget == null) {
        return emojiStack;
      }

      final themeExt = Theme.of(context).extension<TheavThemeExtension>();
      final Color pillBg = isMe
          ? (themeExt?.palette.chatBubbleOutgoing ??
                  Theme.of(context).colorScheme.primary)
              .withValues(alpha: 0.92)
          : (themeExt?.palette.chatBubbleIncoming ??
                  Theme.of(context).colorScheme.secondaryContainer)
              .withValues(alpha: 0.92);

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 230.0),
            margin: const EdgeInsets.only(bottom: 4.0),
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 5.0),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(14.0),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (senderNameWidget != null) senderNameWidget!,
                if (replyWidget != null) replyWidget!,
              ],
            ),
          ),
          emojiStack,
        ],
      );
    }

    return BubbleLayoutWidget(
      senderNameWidget: senderNameWidget,
      replyWidget: replyWidget,
      content: content,
      metadata: metadata,
      replyWidth: replyWidth,
      senderNameWidth: senderNameWidth,
      metadataWidth: metadataWidth,
      hasBlockElement: hasBlockElement,
    );
  }
}

/// Unified Message Bubble Widget.
class MessageBubble extends StatelessWidget {
  final Message message;
  final bool isMe;
  final String currentUserId;
  final String? senderName;
  final Widget? senderHeaderWidget;
  final bool hasAvatarGutter;
  final String? chatType;
  final String? chatTitle;
  final bool isHighlighted;
  final bool isSelected;
  final bool isSelectionMode;
  final Map<String, int>? reactions;
  final String? myReaction;
  final Set<String>? myReactions;
  final Map<String, List<ReactionUser>>? reactionUsers;
  final Map<String, ReactionCustomMeta>? reactionCustomMeta;
  final Function(String emoji)? onReactionTap;
  final Function(Message message)? onRetry;
  final Function(String replyToId, String? chatId)? onReplyTap;
  final Function(String url, String name, String type)? onFileTap;
  final void Function(Message message, {String? localFilePath})? onMediaTap;
  final String Function(String timestamp) formatTime;
  final bool isFirstInCluster;
  final bool isLastInCluster;
  final VoidCallback? onThreadRootTap;
  final bool hasProtectedContent;
  final TranslationResult? translation;
  final bool isAutoTranslation;
  final bool isAutoTranslating;
  final bool isTranslating;
  final VoidCallback? onHideTranslation;
  final Future<Map<String, dynamic>> Function()? onConsumeViewOnce;
  final VoidCallback? onStopLiveLocation;
  final void Function(String userId)? onOpenContactUser;
  final void Function(String tag)? onSavedTagTap;
  final VoidCallback? onEffectTap;
  final ValueChanged<String>? onInsertInlineQuery;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onCommandTap;
  final ValueChanged<String>? onHashtagTap;
  final String? searchHighlightQuery;
  final String? transcriptText;
  final String? transcriptLanguage;
  final bool isTranscribing;
  final VoidCallback? onTranscribeTap;
  final Future<void> Function(String langCode)? onRetranscribeLanguage;

  const MessageBubble({
    Key? key,
    required this.message,
    required this.isMe,
    required this.currentUserId,
    this.senderName,
    this.senderHeaderWidget,
    this.hasAvatarGutter = false,
    this.chatType,
    this.chatTitle,
    this.isHighlighted = false,
    this.isSelected = false,
    this.isSelectionMode = false,
    this.reactions,
    this.myReaction,
    this.myReactions,
    this.reactionUsers,
    this.reactionCustomMeta,
    this.onReactionTap,
    this.onRetry,
    this.onReplyTap,
    this.onFileTap,
    this.onMediaTap,
    required this.formatTime,
    this.isFirstInCluster = true,
    this.isLastInCluster = true,
    this.onThreadRootTap,
    this.hasProtectedContent = false,
    this.translation,
    this.isAutoTranslation = false,
    this.isAutoTranslating = false,
    this.isTranslating = false,
    this.onHideTranslation,
    this.onConsumeViewOnce,
    this.onStopLiveLocation,
    this.onOpenContactUser,
    this.onSavedTagTap,
    this.onEffectTap,
    this.onInsertInlineQuery,
    this.onMentionTap,
    this.onCommandTap,
    this.onHashtagTap,
    this.searchHighlightQuery,
    this.transcriptText,
    this.transcriptLanguage,
    this.isTranscribing = false,
    this.onTranscribeTap,
    this.onRetranscribeLanguage,
  }) : super(key: key);

  MessageBubble copyWithKey(Key? newKey) {
    return MessageBubble(
      key: newKey,
      message: message,
      isMe: isMe,
      currentUserId: currentUserId,
      senderName: senderName,
      senderHeaderWidget: senderHeaderWidget,
      hasAvatarGutter: hasAvatarGutter,
      chatType: chatType,
      chatTitle: chatTitle,
      isHighlighted: false,
      isSelected: false,
      isSelectionMode: false,
      reactions: reactions,
      myReaction: myReaction,
      myReactions: myReactions,
      reactionUsers: reactionUsers,
      reactionCustomMeta: reactionCustomMeta,
      onReactionTap: onReactionTap,
      onRetry: onRetry,
      onReplyTap: onReplyTap,
      onFileTap: onFileTap,
      onMediaTap: onMediaTap,
      formatTime: formatTime,
      isFirstInCluster: isFirstInCluster,
      isLastInCluster: isLastInCluster,
      onThreadRootTap: onThreadRootTap,
      hasProtectedContent: hasProtectedContent,
      translation: translation,
      isAutoTranslation: isAutoTranslation,
      isAutoTranslating: isAutoTranslating,
      isTranslating: isTranslating,
      onHideTranslation: onHideTranslation,
      onConsumeViewOnce: onConsumeViewOnce,
      onStopLiveLocation: onStopLiveLocation,
      onOpenContactUser: onOpenContactUser,
      onSavedTagTap: onSavedTagTap,
      onEffectTap: onEffectTap,
      onInsertInlineQuery: onInsertInlineQuery,
      onMentionTap: onMentionTap,
      onCommandTap: onCommandTap,
      onHashtagTap: onHashtagTap,
      searchHighlightQuery: searchHighlightQuery,
      transcriptText: transcriptText,
      transcriptLanguage: transcriptLanguage,
      isTranscribing: isTranscribing,
      onTranscribeTap: onTranscribeTap,
      onRetranscribeLanguage: onRetranscribeLanguage,
    );
  }

  /// Checks whether [globalPosition] falls inside the visual message bubble/album box
  /// (as opposed to the empty horizontal space beside the bubble in the row).
  /// MetaData tag marking interactive message widgets (stickers, GIFs,
  /// big/animated/custom emoji-only blocks, dice/slots) where double-tap quick
  /// reactions must be suppressed so single/repeated taps fire immediately
  /// without a 300ms double-tap delay.
  static const String noDoubleTapReactionMeta = kNoDoubleTapReactionMeta;

  /// Checks whether [globalPosition] falls inside a widget tagged with
  /// [noDoubleTapReactionMeta].
  static bool isGlobalPointInsideNoDoubleTapTarget(
    BuildContext? rootContext,
    Offset globalPosition,
  ) {
    return _hitTestMetaData(
      rootContext,
      globalPosition,
      noDoubleTapReactionMeta,
    );
  }

  static bool isGlobalPointInsideBubble(
    BuildContext? rootContext,
    Offset globalPosition,
  ) {
    return _hitTestMetaData(rootContext, globalPosition, 'message_bubble_box');
  }

  /// Checks whether [globalPosition] falls inside selectable text content
  /// (`MetaData(metaData: 'message_selectable_content')`) of the message,
  /// including a small margin for the bubble's inner padding so LMB drag
  /// starting at the edge of the first/last character selects text reliably.
  static bool isGlobalPointInsideSelectableText(
    BuildContext? rootContext,
    Offset globalPosition,
  ) {
    return _hitTestMetaData(
      rootContext,
      globalPosition,
      'message_selectable_content',
      inflatePadding: 14.0,
    );
  }

  static bool _hitTestMetaData(
    BuildContext? rootContext,
    Offset globalPosition,
    String targetMetaData, {
    double inflatePadding = 0.0,
  }) {
    final rootRender = rootContext?.findRenderObject();
    if (rootRender == null || !rootRender.attached) return false;
    bool foundMatch = false;

    void visit(RenderObject node) {
      if (foundMatch) return;
      if (node is RenderMetaData && node.metaData == targetMetaData) {
        if (node.hasSize && node.attached) {
          try {
            final local = node.globalToLocal(globalPosition);
            if (local.dx >= -inflatePadding &&
                local.dy >= -inflatePadding &&
                local.dx <= node.size.width + inflatePadding &&
                local.dy <= node.size.height + inflatePadding) {
              foundMatch = true;
              return;
            }
          } catch (_) {}
        }
      }
      node.visitChildren(visit);
    }

    visit(rootRender);
    return foundMatch;
  }

  bool get _hasMedia {
    final url = message.fileUrl?.trim();
    return url != null && url.isNotEmpty;
  }

  bool _isImageUrl(String url) {
    final clean = url.split('?').first.toLowerCase();
    return clean.endsWith('.jpg') ||
        clean.endsWith('.jpeg') ||
        clean.endsWith('.png') ||
        clean.endsWith('.gif') ||
        clean.endsWith('.webp') ||
        clean.endsWith('.bmp') ||
        clean.endsWith('.heic') ||
        url.startsWith('data:image/');
  }

  bool _isVideoUrl(String url) {
    final clean = url.split('?').first.toLowerCase();
    return clean.endsWith('.mp4') ||
        clean.endsWith('.mov') ||
        clean.endsWith('.avi') ||
        clean.endsWith('.mkv') ||
        clean.endsWith('.webm');
  }

  bool _isAudioUrl(String url) {
    final clean = url.split('?').first.toLowerCase();
    return clean.endsWith('.mp3') ||
        clean.endsWith('.wav') ||
        clean.endsWith('.ogg') ||
        clean.endsWith('.m4a') ||
        clean.endsWith('.aac');
  }

  bool _isGifUrl(String url) {
    final clean = url.split('?').first.split('#').first.toLowerCase();
    return clean.endsWith('.gif');
  }

  bool get _isExplicitDocument =>
      _hasMedia &&
      (message.messageType == 'file' || message.messageType == 'document');

  bool get _isSticker =>
      _hasMedia && message.messageType == 'sticker';

  bool get _isGif =>
      _hasMedia &&
      !_isExplicitDocument &&
      !_isSticker &&
      !_isRoundVideo &&
      (message.messageType == 'gif' ||
          message.messageType == 'animation' ||
          _isGifUrl(message.fileUrl!));

  bool get _isImage =>
      _hasMedia &&
      !_isExplicitDocument &&
      !_isSticker &&
      !_isGif &&
      (message.messageType == 'image' ||
          message.messageType == 'photo' ||
          _isImageUrl(message.fileUrl!));

  bool get _isVideo =>
      _hasMedia &&
      !_isExplicitDocument &&
      !_isSticker &&
      !_isGif &&
      !_isRoundVideo &&
      (message.messageType == 'video' || _isVideoUrl(message.fileUrl!));

  bool get _isVoice =>
      _hasMedia && message.messageType == 'voice';

  bool get _isAudio =>
      _hasMedia &&
      !_isExplicitDocument &&
      !_isVoice &&
      (message.messageType == 'audio' ||
          message.messageType == 'music' ||
          _isAudioUrl(message.fileUrl!));

  bool get _isRoundVideo =>
      _hasMedia && (message.isRound || message.messageType == 'round');

  bool get _hasCaption {
    if (!_hasMedia || _isRoundVideo || _isVoice || _isSticker || _isGif) {
      return false;
    }
    final trimmed = message.content.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed == message.fileName) return false;
    if (trimmed == message.fileUrl) return false;
    return true;
  }

  bool get _isDice {
    if (_hasMedia || message.isUnsupported) return false;
    if (message.messageType == 'dice') return true;
    return message.messageType == 'text' &&
        EmojiUtils.isDiceEmoji(message.content);
  }

  int get _emojiOnlyCount {
    if (_hasMedia || message.messageType != 'text') {
      return 0;
    }
    return EmojiUtils.countTotalEmojiOnly(message.content, message.entities);
  }

  @override
  Widget build(BuildContext context) {
    if (message.messageType == 'system') {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.black.withValues(alpha: 0.42)
                : Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            message.content,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Colors.white,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      );
    }

    final bool isUnsupported = message.isUnsupported;
    final String? resolvedFileUrl = AppConfig.resolveMediaUrl(message.fileUrl);
    final bool isViewOnceOrTtlMedia =
        (message.isViewOnce || message.ttlSeconds > 0) && !isUnsupported;
    // Route all view-once and TTL media through one URL-independent branch
    // (`MessageBubbleLayout`) so clearing `fileUrl` on burn never flips
    // `hasMedia` or unmounts `ViewOnceMediaWidget`.
    final bool hasMedia = !isUnsupported &&
        !isViewOnceOrTtlMedia &&
        _hasMedia &&
        resolvedFileUrl != null &&
        resolvedFileUrl.isNotEmpty;
    final bool hasCaption = !isUnsupported && !isViewOnceOrTtlMedia && _hasCaption;
    final bool isDice = !isViewOnceOrTtlMedia && !message.hasWebAppData && _isDice;
    final int emojiCount = (!isUnsupported &&
            !isViewOnceOrTtlMedia &&
            !hasMedia &&
            !isDice &&
            !message.hasWebAppData)
        ? _emojiOnlyCount
        : 0;
    final bool isBigEmoji = (emojiCount > 0) || isDice;
    final Alignment alignment = isMe ? Alignment.centerRight : Alignment.centerLeft;

    final themeExt = Theme.of(context).extension<TheavThemeExtension>();
    final double effectiveBubbleRadius = themeExt?.bubbleRadius ?? kMessageBorderRadius;
    final bool useSelectedBubbleStyle = isSelected || isHighlighted;

    final Color bubbleColor = useSelectedBubbleStyle
        ? (isMe
            ? (themeExt?.palette.chatBubbleOutgoingSelected ??
                Color.alphaBlend(
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.28),
                  Theme.of(context).colorScheme.primary,
                ))
            : (themeExt?.palette.chatBubbleIncomingSelected ??
                Color.alphaBlend(
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.22),
                  Theme.of(context).colorScheme.secondaryContainer,
                )))
        : (isMe
            ? (themeExt?.palette.chatBubbleOutgoing ?? Theme.of(context).colorScheme.primary)
            : (themeExt?.palette.chatBubbleIncoming ?? Theme.of(context).colorScheme.secondaryContainer));

    final Color bubbleTextColor = isMe
        ? (themeExt?.palette.chatBubbleOutgoingText ?? Theme.of(context).colorScheme.onPrimary)
        : (themeExt?.palette.chatBubbleIncomingText ?? Theme.of(context).colorScheme.onSecondaryContainer);

    final Color bubbleSubtextColor = isMe
        ? (themeExt?.palette.chatBubbleOutgoingSubtext ?? bubbleTextColor.withValues(alpha: 0.7))
        : (themeExt?.palette.chatBubbleIncomingSubtext ?? bubbleTextColor.withValues(alpha: 0.7));

    final TextStyle textStyle = TextStyle(
      fontSize: themeExt?.messageFontSize ?? 16.0,
      height: 1.12,
      leadingDistribution: TextLeadingDistribution.even,
      color: isBigEmoji
          ? (Theme.of(context).brightness == Brightness.dark ? Colors.white : Colors.black)
          : bubbleTextColor,
    );

    final String trimmedContent = message.content.trim();
    final int lastNewlineIdx = trimmedContent.lastIndexOf('\n');
    final String lastLine = (lastNewlineIdx == -1
            ? trimmedContent
            : trimmedContent.substring(lastNewlineIdx + 1))
        .trimLeft();
    final bool contentEndsWithQuote =
        lastLine.startsWith('>') || lastLine.startsWith('**>');
    final bool entityEndsWithQuote = message.entities.any((e) =>
        (e.type == 'blockquote' ||
            e.type == 'quote' ||
            e.type == 'collapse' ||
            e.type == 'expandable_blockquote') &&
        (e.offset + e.length >= trimmedContent.length - 2));
    final bool entityEndsWithPre = message.entities.any((e) =>
        e.type == 'pre' &&
        (e.offset + e.length >= trimmedContent.length - 2));

    final NameColorPreset effectivePreset;
    final ReplyStripStyle effectiveStripStyle;
    if (isMe) {
      final profileTheme = context.select<ProfileThemeProvider?, (NameColorPreset, ReplyStripStyle)>((p) => (
        p?.currentNameColorPreset ?? NameColorPresets.defaults.first,
        p?.currentStripStyle ?? ReplyStripStyle.solid,
      ));
      effectivePreset = profileTheme.$1;
      effectiveStripStyle = profileTheme.$2;
    } else if (message.senderNameColorId != null && message.senderNameColorId!.isNotEmpty) {
      effectivePreset = NameColorPresets.getById(message.senderNameColorId!);
      effectiveStripStyle = ReplyStripStyle.values.firstWhere(
        (s) => s.name == message.senderReplyStripStyle,
        orElse: () => ReplyStripStyle.solid,
      );
    } else {
      final presetIndex = message.senderId.hashCode.abs() % NameColorPresets.defaults.length;
      effectivePreset = NameColorPresets.defaults[presetIndex];
      effectiveStripStyle = ReplyStripStyle.solid;
    }

    final ReplyEmojiData? quoteReplyEmoji;
    if (message.hasReply &&
        message.replyInfo != null &&
        message.replyInfo!.senderId.isNotEmpty) {
      final replyAuthorId = message.replyInfo!.senderId;
      if (replyAuthorId == currentUserId ||
          (isMe && replyAuthorId == message.senderId)) {
        quoteReplyEmoji =
            context.select<ProfileThemeProvider?, ReplyEmojiData?>(
          (p) => p?.currentReplyEmoji,
        );
      } else {
        final cached = PeerCustomizationCache.instance.getSync(replyAuthorId);
        quoteReplyEmoji = cached?.replyEmoji ?? message.replyInfo!.replyEmoji;
      }
    } else {
      if (isMe) {
        quoteReplyEmoji =
            context.select<ProfileThemeProvider?, ReplyEmojiData?>(
          (p) => p?.currentReplyEmoji,
        );
      } else {
        final cached = message.senderId.isNotEmpty
            ? PeerCustomizationCache.instance.getSync(message.senderId)
            : null;
        quoteReplyEmoji =
            cached?.replyEmoji ?? message.senderCustomization?.replyEmoji;
      }
    }

    final previewOpts = message.linkPreviewOptions;
    final bool previewDisabled = previewOpts?.isDisabled ?? false;
    String? previewUrl = previewOpts?.url;
    if (previewUrl != null && EntityParser.isInternalStorageUrl(previewUrl)) {
      previewUrl = null;
    }
    if ((previewUrl == null || previewUrl.isEmpty) && !previewDisabled) {
      if (message.content.contains('http://') ||
          message.content.contains('https://') ||
          message.content.contains('www.')) {
        final urls = EntityParser.extractUrls(message.content);
        for (final u in urls) {
          if (!EntityParser.isInternalStorageUrl(u)) {
            previewUrl = u;
            break;
          }
        }
      }
      if ((previewUrl == null || previewUrl.isEmpty) && message.entities.isNotEmpty) {
        for (final e in message.entities) {
          if ((e.type == 'text_link' || e.type == 'link' || e.type == 'url') &&
              e.url != null &&
              e.url!.isNotEmpty &&
              !EntityParser.isInternalStorageUrl(e.url!)) {
            previewUrl = e.url;
            break;
          }
        }
      }
    }
    final bool hasEffectivePreview =
        !isViewOnceOrTtlMedia &&
        previewUrl != null &&
        previewUrl.isNotEmpty &&
        !previewDisabled &&
        !EntityParser.isInternalStorageUrl(previewUrl);
    final bool showAbove = previewOpts?.showAboveText ?? false;
    final bool previewAtBottom = hasEffectivePreview && !showAbove && !hasMedia;

    final bool replaceContentWithTranslation =
        isAutoTranslation &&
        !isTranslating &&
        translation != null &&
        translation!.translatedText.trim().isNotEmpty;
    final String effectiveDisplayText =
        replaceContentWithTranslation ? translation!.translatedText : message.content;
    final List<MessageEntity> effectiveDisplayEntities =
        replaceContentWithTranslation ? const <MessageEntity>[] : message.entities;

    final bool endsWithBlock =
        message.messageType == 'poll' ||
        message.messageType == 'call' ||
        message.messageType == 'location' ||
        message.messageType == 'live_location' ||
        message.messageType == 'venue' ||
        message.messageType == 'contact' ||
        message.hasWebAppData ||
        isViewOnceOrTtlMedia ||
        isTranslating ||
        (translation != null && !replaceContentWithTranslation) ||
        trimmedContent.endsWith('```') ||
        trimmedContent.endsWith(r'$$') ||
        trimmedContent.endsWith(r'\]') ||
        contentEndsWithQuote ||
        entityEndsWithQuote ||
        entityEndsWithPre ||
        previewAtBottom ||
        hasMedia;

    final String? effectId = message.effectId?.trim();
    final bool hasEffect = effectId != null && effectId.isNotEmpty;
    final bool isReminder = _isScheduledReminder;

    // Build Metadata Widget
    final Widget metadataWidget = isBigEmoji
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasEffect) ...[
                  _buildEffectBadge(effectId, Colors.white),
                  const SizedBox(width: 4),
                ],
                if (isReminder) ...[
                  const iconoir.Bell(
                    width: 11,
                    height: 11,
                    color: Colors.white70,
                  ),
                  const SizedBox(width: 4),
                ],
                if (message.isEdited) ...[
                  Text(
                    context.l10n.translate('chat_edited'),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  formatTime(message.createdAt),
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  if (message.sendStatus == 0)
                    const TheavPendingClockIcon(color: Colors.white)
                  else if (message.sendStatus == 2)
                    GestureDetector(
                      onTap: () => onRetry?.call(message),
                      child: const iconoir.WarningCircle(width: 14, height: 14, color: Colors.redAccent),
                    )
                  else
                    MessageStatusWidget(
                      isRead: message.isRead,
                      isOutgoing: isMe,
                      colorOverride: Colors.white.withValues(alpha: 0.9),
                    ),
                ],
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.only(top: 1.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (hasEffect) ...[
                  _buildEffectBadge(effectId, bubbleSubtextColor),
                  const SizedBox(width: 4),
                ],
                if (isReminder) ...[
                  iconoir.Bell(
                    width: 11,
                    height: 11,
                    color: bubbleSubtextColor,
                  ),
                  const SizedBox(width: 4),
                ],
                if (replaceContentWithTranslation) ...[
                  iconoir.Translate(
                    width: 11,
                    height: 11,
                    color: bubbleSubtextColor.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 4),
                ],
                if (message.isEdited) ...[
                  Text(
                    context.l10n.translate('chat_edited'),
                    style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: bubbleSubtextColor.withValues(alpha: 0.8),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  formatTime(message.createdAt),
                  style: TextStyle(
                    fontSize: 11,
                    color: bubbleSubtextColor,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                if (isMe) ...[
                  const SizedBox(width: 4),
                  if (message.sendStatus == 0)
                    TheavPendingClockIcon(color: bubbleSubtextColor)
                  else if (message.sendStatus == 2)
                    GestureDetector(
                      onTap: () => onRetry?.call(message),
                      child: const iconoir.WarningCircle(width: 14, height: 14, color: Colors.red),
                    )
                  else
                    MessageStatusWidget(
                      isRead: message.isRead,
                      isOutgoing: isMe,
                      colorOverride: bubbleSubtextColor,
                    ),
                ],
              ],
            ),
          );

    Widget? translationWidget;
    if (isTranslating || (translation != null && !replaceContentWithTranslation)) {
      final crossfadeDuration = TheavBubbleMotion.crossfadeDuration(context);
      final Widget translationInner = isTranslating
          ? Padding(
              key: const ValueKey<String>('translation_skeleton'),
              padding: const EdgeInsets.symmetric(vertical: 2.0),
              child: TheavBubbleTextSkeleton(
                tintColor: isMe ? Colors.white : bubbleSubtextColor,
                lineCount: 2,
                semanticLabel: 'Перевод...',
              ),
            )
          : Column(
              key: ValueKey<String>(
                'translation_done_${translation!.targetLang}_${translation!.translatedText.hashCode}',
              ),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  translation!.translatedText,
                  style: textStyle,
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconoir.Translate(
                      width: 12,
                      height: 12,
                      color: bubbleSubtextColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      translation!.targetLang.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: bubbleSubtextColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (onHideTranslation != null) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: onHideTranslation,
                        child: Text(
                          'Скрыть перевод',
                          style: TextStyle(
                            fontSize: 11,
                            color: isMe
                                ? bubbleSubtextColor
                                : effectivePreset.primaryColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            );
      translationWidget = Container(
        margin: const EdgeInsets.only(top: 6.0),
        padding: const EdgeInsets.only(top: 6.0),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: bubbleSubtextColor.withValues(alpha: 0.24),
              width: 0.75,
            ),
          ),
        ),
        child: crossfadeDuration == Duration.zero
            ? translationInner
            : AnimatedSwitcher(
                duration: crossfadeDuration,
                switchInCurve: TheavBubbleMotion.crossfadeCurve,
                switchOutCurve: TheavBubbleMotion.crossfadeCurve,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                ),
                child: translationInner,
              ),
      );
    }

    final double effectiveViewportWidth =
        TileViewportScope.widthOf(context) -
            (hasAvatarGutter ? GroupMessageAvatarRow.gutterWidth : 0.0);
    final double maxOuterBubbleWidth = math.min(
      math.max(180.0, effectiveViewportWidth * 0.76),
      kMaxMessageBubbleWidth,
    );
    final double maxBubbleWidth = maxOuterBubbleWidth - 24.0; // 24 = horizontal padding
    final double metadataWidthEstimate = _calculateMetadataWidth(context);

    // Prepare Reply Widget if present (natural width is measured accurately by RenderBubbleLayout)
    Widget? replyWidget;
    const double replyWidthEstimate = 0.0;

    if (message.hasReply) {
      final Widget baseReply = MessageReplyInfo(
        replyInfo: message.replyInfo,
        isQuote: message.isQuote,
        quoteText: message.quoteText,
        quoteOffset: message.quoteOffset,
        quoteLength: message.quoteLength,
        isMe: isMe,
        currentUserId: currentUserId,
        replySenderChatId: message.replyInfo?.senderChatId ??
            (message.replyToChatType == 'channel'
                ? message.replyToChatId
                : null),
        replyIsFromAnonymousAdmin:
            message.replyInfo?.isFromAnonymousAdmin ?? false,
        onTap: () => onReplyTap?.call(
          message.replyToMessageId!,
          message.replyInfo?.chatId,
        ),
      );
      final String? originChatName = message.replyToChatName?.trim();
      if (originChatName != null && originChatName.isNotEmpty) {
        replyWidget = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 2.0),
              child: Text(
                'из «$originChatName»',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: bubbleSubtextColor,
                ),
              ),
            ),
            baseReply,
          ],
        );
      } else {
        replyWidget = baseReply;
      }
    } else {
      final bool hasForwardName =
          message.forwardFromName != null &&
          message.forwardFromName!.trim().isNotEmpty;
      final bool isSavedForeignAuthor = chatType == 'saved' &&
          message.senderName.trim().isNotEmpty &&
          currentUserId.isNotEmpty &&
          message.senderId.isNotEmpty &&
          message.senderId != '0' &&
          message.senderId != currentUserId;
      if (hasForwardName || isSavedForeignAuthor) {
        replyWidget = MessageReplyInfo.forwarded(
          authorName: hasForwardName
              ? message.forwardFromName!
              : message.senderName,
          authorAvatarUrl: hasForwardName
              ? message.forwardFromAvatarUrl
              : message.senderAvatarUrl,
          authorUserId: hasForwardName
              ? message.forwardedFromUserId
              : (!message.isChannelOrPersonaAuthored &&
                      !message.isMirroredChannelPost
                  ? message.senderId
                  : null),
          isMe: isMe,
        );
      }
    }

    if (message.isViaBot &&
        message.viaBotUsername != null &&
        message.viaBotUsername!.isNotEmpty) {
      final Color viaColor = isMe
          ? bubbleSubtextColor
          : effectivePreset.primaryColor;
      final Widget viaTag = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onInsertInlineQuery != null
            ? () => onInsertInlineQuery!('@${message.viaBotUsername} ')
            : null,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 3.0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'через @${message.viaBotUsername}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: viaColor,
                ),
              ),
            ],
          ),
        ),
      );
      replyWidget = replyWidget == null
          ? viaTag
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                viaTag,
                replyWidget,
              ],
            );
    }

    Widget? senderNameWidget;
    const double senderNameWidthEstimate = 0.0;
    final bool hasSenderInBubble = (senderHeaderWidget != null) ||
        (!isMe && senderName != null && senderName!.isNotEmpty);
    if (senderHeaderWidget != null) {
      senderNameWidget = Padding(
        padding: const EdgeInsets.only(bottom: 4.0),
        child: senderHeaderWidget!,
      );
    } else if (!isMe && senderName != null && senderName!.isNotEmpty) {
      final Color readableSenderColor =
          NameColorPreset.resolveReadableAccentColor(
        bubbleColor,
        effectivePreset.primaryColor,
      );
      final style = TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: readableSenderColor,
      );
      final bool canResolveSender = !message.isChannelOrPersonaAuthored &&
          !message.isMirroredChannelPost &&
          ContactsService.shouldResolveUserIdentity(
            message.senderId,
            senderChatId: message.senderChatId,
            isAnonymousAdmin: message.isFromAnonymousAdmin,
            isMirroredChannelPost: message.isMirroredChannelPost,
          );

      senderNameWidget = Padding(
        padding: const EdgeInsets.only(bottom: 4.0),
        child: canResolveSender
            ? ValueListenableBuilder<int>(
                valueListenable: ContactsService.revisionNotifier,
                builder: (_, __, ___) => Text(
                  ContactsService.resolvePeerName(
                    message.senderId,
                    senderName!,
                    senderChatId: message.senderChatId,
                    isAnonymousAdmin: message.isFromAnonymousAdmin,
                    isMirroredChannelPost: message.isMirroredChannelPost,
                  ),
                  style: style,
                ),
              )
            : Text(
                senderName!,
                style: style,
              ),
      );
    }

    final bool isPureMedia = hasMedia &&
        !isViewOnceOrTtlMedia &&
        !hasCaption &&
        (_isSticker ||
            _isGif ||
            ((_isImage || _isVideo) &&
                !hasSenderInBubble &&
                replyWidget == null));
    final Color backgroundColor =
        (isBigEmoji || (_isRoundVideo && !isViewOnceOrTtlMedia) || isPureMedia)
            ? Colors.transparent
            : bubbleColor;

    final bool hasBubbleBackground = backgroundColor != Colors.transparent;
    final bool showTail = isLastInCluster && hasBubbleBackground;
    final BorderRadius clusterBorderRadius = computeClusterBubbleBorderRadius(
      isMe: isMe,
      isFirstInCluster: isFirstInCluster,
      isLastInCluster: isLastInCluster,
      outerRadius: effectiveBubbleRadius,
      innerRadius: 5.0,
      tailCornerRadius: 4.0,
      hasTail: showTail,
    );

    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    Widget textBodyWidget;
    if (message.messageType == 'call') {
      textBodyWidget = CallMessageWidget(
        message: message,
        isMine: isMe,
      );
    } else if (message.messageType == 'location' ||
        message.messageType == 'live_location' ||
        message.messageType == 'venue') {
      textBodyWidget = LocationMessageWidget(
        message: message,
        isMe: isMe,
        textColor: bubbleTextColor,
        subtextColor: bubbleSubtextColor,
        accentColor: effectivePreset.primaryColor,
        onStopLiveLocation: onStopLiveLocation,
      );
    } else if (message.messageType == 'contact') {
      textBodyWidget = ContactMessageWidget(
        message: message,
        isMe: isMe,
        textColor: bubbleTextColor,
        subtextColor: bubbleSubtextColor,
        accentColor: effectivePreset.primaryColor,
        onOpenUserProfile: onOpenContactUser,
      );
    } else if (isViewOnceOrTtlMedia) {
      final bool isViewOnceBurned = message.isBurned ||
          (message.isViewOnce &&
              message.viewedAt != null &&
              message.viewedAt!.isNotEmpty) ||
          (message.expiresAt != null &&
              message.expiresAt!.isNotEmpty &&
              !(DateTime.tryParse(message.expiresAt!)
                      ?.isAfter(DateTime.now().toUtc()) ??
                  true));
      final bool hasViewOnceCaption = !isViewOnceBurned &&
          trimmedContent.isNotEmpty &&
          trimmedContent != message.fileName &&
          trimmedContent != message.fileUrl;
      textBodyWidget = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ViewOnceMediaWidget(
            key: ValueKey('view_once_${message.id}'),
            message: message,
            isMe: isMe,
            isSavedChat: chatType == 'saved',
            textColor: bubbleTextColor,
            subtextColor: bubbleSubtextColor,
            accentColor: effectivePreset.primaryColor,
            onConsumeViewOnce: onConsumeViewOnce,
          ),
          if (hasViewOnceCaption) ...[
            const SizedBox(height: 6.0),
            MetaData(
              metaData: 'message_selectable_content',
              child: TextMessageWidget(
                text: effectiveDisplayText,
                style: textStyle,
                isMe: isMe,
                entities: effectiveDisplayEntities,
                nameColorPreset: effectivePreset,
                replyStripStyle: effectiveStripStyle,
                replyEmoji: quoteReplyEmoji,
                onMentionTap: onMentionTap,
                onCommandTap: onCommandTap,
                onHashtagTap: onHashtagTap,
                searchHighlightQuery: searchHighlightQuery,
              ),
            ),
            if (translationWidget != null) translationWidget,
          ],
        ],
      );
    } else if (message.messageType == 'poll') {
      textBodyWidget = PollMessageWidget(
        chatId: message.chatId,
        messageId: message.id,
        currentUserId: currentUserId,
        questionFallback: message.content,
        pollData: message.mediaPayload,
        isMe: isMe,
        isDark: isDark,
        textColor: bubbleTextColor,
        subtextColor: bubbleSubtextColor,
        accentColor: effectivePreset.primaryColor,
      );
    } else if (isDice) {
      int? diceValue;
      if (message.mediaPayload != null) {
        final val = message.mediaPayload?['value'];
        if (val is num) {
          diceValue = val.toInt();
        }
      }
      final String stableKey = message.localId ?? message.id;
      final bool shouldAutoPlay = message.sendStatus == 0 ||
          (DateTimeUtils.parseUtcDateTime(message.createdAt)
                  ?.isAfter(DateTime.now().subtract(const Duration(seconds: 3))) ??
              false);
      textBodyWidget = MetaData(
        metaData: noDoubleTapReactionMeta,
        child: Padding(
          padding: const EdgeInsets.only(top: 4.0, bottom: 16.0, left: 4.0, right: 4.0),
          child: DiceMessageWidget(
            key: ValueKey('dice_$stableKey'),
            emoji: message.content,
            value: diceValue,
            isMe: isMe,
            size: 130.0,
            autoPlay: shouldAutoPlay,
          ),
        ),
      );
    } else if (isBigEmoji) {
      final customEntities =
          message.entities.where((e) => e.type == 'custom_emoji').toList();
      if (emojiCount == 1 && customEntities.isNotEmpty) {
        final ent = customEntities.first;
        final double singleSize = EmojiUtils.emojiTierSize(1);
        textBodyWidget = MetaData(
          metaData: noDoubleTapReactionMeta,
          child: Padding(
            padding: const EdgeInsets.only(
              top: 4.0,
              bottom: 18.0,
              left: 4.0,
              right: 4.0,
            ),
            child: InlineCustomEmojiWidget(
              customEmojiId: ent.customEmojiId ?? '',
              directUrl: ent.documentUrl,
              directFormat: ent.format,
              fallbackEmoji: message.content,
              size: singleSize,
              isMe: isMe,
              enableTapEffect: true,
            ),
          ),
        );
      } else if (emojiCount == 1) {
        const double emojiFontSize = 64.0;
        final String stableKey = message.localId ?? message.id;
        final bool shouldAutoPlay = message.sendStatus == 0 ||
            (DateTimeUtils.parseUtcDateTime(message.createdAt)
                    ?.isAfter(DateTime.now().subtract(const Duration(seconds: 3))) ??
                false);
        textBodyWidget = MetaData(
          metaData: noDoubleTapReactionMeta,
          child: Padding(
            padding: const EdgeInsets.only(top: 4.0, bottom: 16.0, left: 4.0, right: 4.0),
            child: LottieEmoji(
              key: ValueKey('lottie_$stableKey'),
              emoji: message.content,
              width: emojiFontSize * 1.8,
              height: emojiFontSize * 1.8,
              style: textStyle,
              isMe: isMe,
              autoPlay: shouldAutoPlay,
              autoPlayId: stableKey,
              messageId: message.id,
              onTap: () {
                WebSocketService().sendEmojiInteraction(
                  message.chatId,
                  messageId: message.id,
                  emoji: message.content,
                );
              },
            ),
          ),
        );
      } else {
        final double multiEmojiFontSize = EmojiUtils.emojiTierSize(emojiCount);
        textBodyWidget = MetaData(
          metaData: noDoubleTapReactionMeta,
          child: Padding(
            padding: const EdgeInsets.only(top: 4.0, bottom: 22.0, left: 4.0, right: 4.0),
            child: EmojiUtils.buildEmojiOnlyMessageWidget(
              message.content,
              fontSize: multiEmojiFontSize,
              entities: message.entities,
              isMe: isMe,
              fallbackStyle: textStyle,
              textAlign: isMe ? TextAlign.end : TextAlign.start,
            ),
          ),
        );
      }
    } else if (message.hasWebAppData) {
      final waData = message.webAppData!;
      final buttonText = (waData['button_text'] ?? '').toString().trim();
      final rawData = (waData['data'] ?? message.content).toString().trim();
      final summary =
          rawData.length > 120 ? '${rawData.substring(0, 120)}…' : rawData;
      final badgeTitle = buttonText.isNotEmpty
          ? 'Данные Mini App: $buttonText'
          : 'Данные Mini App';
      textBodyWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: bubbleTextColor.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: bubbleTextColor.withValues(alpha: 0.18),
            width: 0.7,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconoir.AppWindow(
                  width: 14,
                  height: 14,
                  color: bubbleTextColor,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    badgeTitle,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: bubbleTextColor,
                    ),
                  ),
                ),
              ],
            ),
            if (summary.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: bubbleSubtextColor,
                ),
              ),
            ],
          ],
        ),
      );
    } else {
      final crossfadeDuration = TheavBubbleMotion.crossfadeDuration(context);
      final Widget rawTextWidget = TextMessageWidget(
        key: ValueKey<String>(
          replaceContentWithTranslation
              ? 'auto_tr_${translation!.targetLang}'
              : 'orig_text',
        ),
        text: effectiveDisplayText,
        style: textStyle,
        isMe: isMe,
        entities: effectiveDisplayEntities,
        nameColorPreset: effectivePreset,
        replyStripStyle: effectiveStripStyle,
        replyEmoji: quoteReplyEmoji,
        onMentionTap: onMentionTap,
        onCommandTap: onCommandTap,
        onHashtagTap: onHashtagTap,
        searchHighlightQuery: searchHighlightQuery,
      );
      textBodyWidget = MetaData(
        metaData: 'message_selectable_content',
        child: TheavTextShimmerOverlay(
          active: isAutoTranslating && !replaceContentWithTranslation,
          shimmerColor: isMe ? Colors.white : (textStyle.color ?? Colors.white),
          child: crossfadeDuration == Duration.zero
              ? rawTextWidget
              : AnimatedSwitcher(
                  duration: crossfadeDuration,
                  switchInCurve: TheavBubbleMotion.crossfadeCurve,
                  switchOutCurve: TheavBubbleMotion.crossfadeCurve,
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.topLeft,
                    children: [
                      ...previousChildren,
                      if (currentChild != null) currentChild,
                    ],
                  ),
                  child: rawTextWidget,
                ),
        ),
      );

      if (!hasMedia && hasEffectivePreview) {
        {
          final bool preferLarge = previewOpts?.preferLargeMedia ?? false;
          final String? themeCode = TheavThemeService.extractThemeCode(previewUrl);
          final Widget previewCard = themeCode != null
              ? ThemeLinkPreviewCard(
                  code: themeCode,
                  isDark: isDark,
                  isMe: isMe,
                  preset: effectivePreset,
                  stripStyle: effectiveStripStyle,
                )
              : LinkPreviewCard(
                  url: EntityParser.normalizeUrl(previewUrl),
                  preferLargeMedia: preferLarge,
                  isDark: isDark,
                );

          textBodyWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: showAbove
                ? [
                    previewCard,
                    const SizedBox(height: 6.0),
                    textBodyWidget,
                  ]
                : [
                    textBodyWidget,
                    const SizedBox(height: 6.0),
                    previewCard,
                  ],
          );
        }
      }
    }

    if (!hasMedia && !isViewOnceOrTtlMedia && translationWidget != null) {
      textBodyWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          textBodyWidget,
          translationWidget,
        ],
      );
    }

    // Framed single photo/video (with caption, sender header, or reply) uses
    // Telegram's crisp 2dp outer frame around the image/video instead of bulky 12x8dp padding.
    final bool isFramedVisualMedia = hasMedia &&
        (_isImage || _isVideo) &&
        !isViewOnceOrTtlMedia &&
        !isPureMedia;

    Widget? mediaContentWidget;
    if (hasMedia) {
      final double maxMediaWidth = math.min(maxBubbleWidth, 340.0);
      final double visualFrameInset = isFramedVisualMedia ? 2.0 : 0.0;
      final Size singleMediaSize = (_isImage || _isVideo)
          ? _computeSingleMediaSize(
              math.max(120.0, maxMediaWidth - visualFrameInset * 2),
            )
          : Size(maxMediaWidth, 220.0);
      final double mediaWidth = (_isImage || _isVideo)
          ? singleMediaSize.width
          : maxMediaWidth;

      Radius shrinkForFrame(Radius r) => visualFrameInset <= 0.0
          ? r
          : Radius.circular(math.max(0.0, r.x - visualFrameInset));

      final bool mediaTopExposed =
          isPureMedia || (!hasSenderInBubble && replyWidget == null && !(hasCaption && message.invertMedia));
      final bool mediaBottomExposed =
          isPureMedia || (!hasCaption || message.invertMedia);
      final Radius tailVisualCorner = Radius.circular(
        math.min(10.0, math.max(4.0, effectiveBubbleRadius - 6.0)),
      );
      final BorderRadius resolvedMediaRadius = BorderRadius.only(
        topLeft: mediaTopExposed
            ? shrinkForFrame(clusterBorderRadius.topLeft)
            : Radius.zero,
        topRight: mediaTopExposed
            ? shrinkForFrame(clusterBorderRadius.topRight)
            : Radius.zero,
        bottomLeft: mediaBottomExposed
            ? ((!isMe && showTail && isFramedVisualMedia)
                ? tailVisualCorner
                : shrinkForFrame(clusterBorderRadius.bottomLeft))
            : Radius.zero,
        bottomRight: mediaBottomExposed
            ? ((isMe && showTail && isFramedVisualMedia)
                ? tailVisualCorner
                : shrinkForFrame(clusterBorderRadius.bottomRight))
            : Radius.zero,
      );

      final Widget mediaWidget = _buildMediaWidget(
        context,
        mediaWidth,
        resolvedFileUrl,
        mediaHeight: singleMediaSize.height,
        mediaBorderRadius: (_isImage || _isVideo) ? resolvedMediaRadius : null,
        textColor: bubbleTextColor,
        subtextColor: bubbleSubtextColor,
        accentColor: effectivePreset.primaryColor,
      );

      Widget innerContent;
      if (!isViewOnceOrTtlMedia &&
          (_isSticker || _isGif || _isRoundVideo || _isVoice || (_isAudio && !hasCaption))) {
        innerContent = mediaWidget;
      } else if (hasCaption) {
        final captionCrossfade = TheavBubbleMotion.crossfadeDuration(context);
        final Widget rawCaptionText = TextMessageWidget(
          key: ValueKey<String>(
            replaceContentWithTranslation
                ? 'cap_auto_tr_${translation!.targetLang}'
                : 'cap_orig_text',
          ),
          text: effectiveDisplayText,
          style: textStyle,
          isMe: isMe,
          entities: effectiveDisplayEntities,
          nameColorPreset: effectivePreset,
          replyStripStyle: effectiveStripStyle,
          replyEmoji: quoteReplyEmoji,
          onMentionTap: onMentionTap,
          onCommandTap: onCommandTap,
          onHashtagTap: onHashtagTap,
          searchHighlightQuery: searchHighlightQuery,
        );
        Widget captionWidget = MetaData(
          metaData: 'message_selectable_content',
          child: TheavTextShimmerOverlay(
            active: isAutoTranslating && !replaceContentWithTranslation,
            shimmerColor:
                isMe ? Colors.white : (textStyle.color ?? Colors.white),
            child: captionCrossfade == Duration.zero
                ? rawCaptionText
                : AnimatedSwitcher(
                    duration: captionCrossfade,
                    switchInCurve: TheavBubbleMotion.crossfadeCurve,
                    switchOutCurve: TheavBubbleMotion.crossfadeCurve,
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      alignment: Alignment.topLeft,
                      children: [
                        ...previousChildren,
                        if (currentChild != null) currentChild,
                      ],
                    ),
                    child: rawCaptionText,
                  ),
          ),
        );
        if (_isImage || _isVideo) {
          captionWidget = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: mediaWidth),
            child: captionWidget,
          );
        }

        final bool invertMedia = message.invertMedia;
        if (isFramedVisualMedia) {
          final Widget framedMedia = Padding(
            padding: EdgeInsets.fromLTRB(
              visualFrameInset,
              (invertMedia || hasSenderInBubble || replyWidget != null)
                  ? 0.0
                  : visualFrameInset,
              visualFrameInset,
              invertMedia ? visualFrameInset : 0.0,
            ),
            child: mediaWidget,
          );
          final Widget captionBlock = Padding(
            padding: EdgeInsets.fromLTRB(
              10.0,
              invertMedia ? (hasSenderInBubble || replyWidget != null ? 2.0 : 6.0) : 6.0,
              10.0,
              invertMedia ? 4.0 : 7.0,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                captionWidget,
                if (translationWidget != null) translationWidget,
                if (!invertMedia) ...[
                  const SizedBox(height: 3.0),
                  Align(
                    alignment: Alignment.centerRight,
                    child: metadataWidget,
                  ),
                ],
              ],
            ),
          );
          innerContent = SizedBox(
            width: mediaWidth + visualFrameInset * 2,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: invertMedia
                  ? [
                      captionBlock,
                      framedMedia,
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10.0, 3.0, 10.0, 6.0),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: metadataWidget,
                        ),
                      ),
                    ]
                  : [
                      framedMedia,
                      captionBlock,
                    ],
            ),
          );
        } else {
          innerContent = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: invertMedia
                ? [
                    captionWidget,
                    if (translationWidget != null) translationWidget,
                    const SizedBox(height: 6.0),
                    mediaWidget,
                    const SizedBox(height: 3.0),
                    Align(
                      alignment: Alignment.centerRight,
                      child: metadataWidget,
                    ),
                  ]
                : [
                    mediaWidget,
                    const SizedBox(height: 6.0),
                    captionWidget,
                    if (translationWidget != null) translationWidget,
                    const SizedBox(height: 3.0),
                    Align(
                      alignment: Alignment.centerRight,
                      child: metadataWidget,
                    ),
                  ],
          );
        }
      } else if ((_isImage || _isVideo) && !isViewOnceOrTtlMedia) {
        final Widget mediaWithFloatingTime = Stack(
          alignment: Alignment.bottomRight,
          children: [
            mediaWidget,
            Positioned(
              bottom: 6,
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _buildFloatingMetadata(context),
              ),
            ),
          ],
        );
        innerContent = isFramedVisualMedia
            ? Padding(
                padding: EdgeInsets.fromLTRB(
                  visualFrameInset,
                  (hasSenderInBubble || replyWidget != null)
                      ? 0.0
                      : visualFrameInset,
                  visualFrameInset,
                  visualFrameInset,
                ),
                child: mediaWithFloatingTime,
              )
            : mediaWithFloatingTime;
      } else {
        innerContent = IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              mediaWidget,
              const SizedBox(height: 3.0),
              Align(
                alignment: Alignment.centerRight,
                child: metadataWidget,
              ),
            ],
          ),
        );
      }

      if (replyWidget != null || hasSenderInBubble) {
        final Color floatingPillColor = bubbleColor.withValues(alpha: 0.92);
        final double headerBoxWidth = _isVoice
            ? 240.0
            : (isFramedVisualMedia
                ? mediaWidth + visualFrameInset * 2
                : mediaWidth);
        mediaContentWidget = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: (_isRoundVideo || _isSticker || _isGif)
              ? (isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start)
              : CrossAxisAlignment.start,
          children: [
            if (hasSenderInBubble)
              if (_isRoundVideo || _isSticker || _isGif)
                Container(
                  constraints: BoxConstraints(maxWidth: math.min(mediaWidth, 230.0)),
                  margin: const EdgeInsets.only(bottom: 4.0),
                  padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 5.0),
                  decoration: BoxDecoration(
                    color: floatingPillColor,
                    borderRadius: BorderRadius.circular(14.0),
                  ),
                  child: senderNameWidget,
                )
              else
                Padding(
                  padding: isFramedVisualMedia
                      ? EdgeInsets.fromLTRB(
                          10.0,
                          6.0,
                          10.0,
                          replyWidget != null ? 2.0 : 4.0,
                        )
                      : EdgeInsets.zero,
                  child: SizedBox(
                    width: isFramedVisualMedia
                        ? math.max(100.0, headerBoxWidth - 20.0)
                        : headerBoxWidth,
                    child: senderNameWidget,
                  ),
                ),
            if (replyWidget != null) ...[
              if (_isRoundVideo || _isSticker || _isGif)
                Container(
                  width: math.min(mediaWidth, 230.0),
                  margin: const EdgeInsets.only(bottom: 6.0),
                  padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0),
                  decoration: BoxDecoration(
                    color: floatingPillColor,
                    borderRadius: BorderRadius.circular(14.0),
                  ),
                  child: replyWidget,
                )
              else ...[
                Padding(
                  padding: isFramedVisualMedia
                      ? EdgeInsets.fromLTRB(
                          8.0,
                          hasSenderInBubble ? 2.0 : 6.0,
                          8.0,
                          6.0,
                        )
                      : EdgeInsets.zero,
                  child: SizedBox(
                    width: isFramedVisualMedia
                        ? math.max(100.0, headerBoxWidth - 16.0)
                        : headerBoxWidth,
                    child: replyWidget,
                  ),
                ),
                if (!isFramedVisualMedia) const SizedBox(height: 4.0),
              ],
            ],
            innerContent,
          ],
        );
      } else {
        mediaContentWidget = innerContent;
      }
    }

    final EdgeInsets bubblePadding = isViewOnceOrTtlMedia
        ? const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0)
        : (isBigEmoji || _isRoundVideo || _isSticker || isPureMedia || isFramedVisualMedia)
            ? EdgeInsets.zero
            : _isVoice
                ? const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0)
                : (_isAudio || _isExplicitDocument)
                    ? const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0)
                    : const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0);

    final BubbleSurfaceStyle surfaceStyle = BubbleSurfaceStyle.resolve(
      theme: Theme.of(context),
      themeExt: themeExt,
      isMe: isMe,
      isHighlighted: useSelectedBubbleStyle,
    );
    final bool useBubbleGradient = surfaceStyle.hasGradient && hasBubbleBackground;

    final Widget bubbleContent = hasMedia
        ? mediaContentWidget!
        : (isUnsupported
            ? UnsupportedMessageWidget(
                message: message,
                isMe: isMe,
                isDark: isDark,
                textColor: bubbleTextColor,
                subtextColor: bubbleSubtextColor,
                accentColor: effectivePreset.primaryColor,
                metadata: metadataWidget,
                replyWidget: replyWidget,
                senderNameWidget: senderNameWidget,
              )
            : MessageBubbleLayout(
                content: textBodyWidget,
                metadata: metadataWidget,
                text: message.content,
                textStyle: textStyle,
                hasBlockElement: endsWithBlock,
                isBigEmoji: isBigEmoji,
                isMe: isMe,
                replyWidget: replyWidget,
                replyWidth: replyWidthEstimate,
                senderNameWidget: senderNameWidget,
                senderNameWidth: senderNameWidthEstimate,
                metadataWidth: metadataWidthEstimate,
              ));

    // Reactions state + placement (Telegram-style: inside regular bubbles,
    // frosted translucent pills outside pure media / stickers / round videos).
    final Map<String, int> effectiveReactionsMap =
        reactions ?? message.reactions;
    final Set<String> effectiveMyReactions = myReactions ??
        (myReaction != null && myReaction!.isNotEmpty
            ? {myReaction!}
            : message.myReactions);
    final Map<String, List<ReactionUser>> effectiveReactionUsers =
        reactionUsers ?? message.reactionUsers;
    final Map<String, ReactionCustomMeta> effectiveReactionMeta =
        reactionCustomMeta ?? message.reactionCustomMeta;
    final bool showReactionAvatars =
        chatType != 'channel' && !message.isMirroredChannelPost;
    final bool reactionsInsideBubble = hasBubbleBackground;

    final Widget reactionsRowWidget = MessageReactionsRow(
      messageId: message.id,
      chatId: message.chatId,
      reactions: effectiveReactionsMap,
      myReactions: effectiveMyReactions,
      myReaction: myReaction,
      reactionUsers: effectiveReactionUsers,
      customMeta: effectiveReactionMeta,
      surfaceContext: reactionsInsideBubble
          ? (isMe
              ? ReactionSurfaceContext.insideOutgoing
              : ReactionSurfaceContext.insideIncoming)
          : ReactionSurfaceContext.outsideMedia,
      bubbleBaseColor: surfaceStyle.backgroundColor,
      onBubbleColor: bubbleTextColor,
      wrapEnd: !reactionsInsideBubble && isMe,
      showAvatars: showReactionAvatars,
      padding: reactionsInsideBubble
          ? (isFramedVisualMedia
              ? EdgeInsets.fromLTRB(8.0, hasCaption ? 2.0 : 5.0, 8.0, 7.0)
              : const EdgeInsets.only(top: 6.0))
          : EdgeInsets.only(
              top: 4.0,
              left: hasAvatarGutter ? 0.0 : 10.0,
              right: 10.0,
            ),
      onTap: onReactionTap,
      onUserTap: onOpenContactUser,
    );

    // Voice and round-video bubbles own their own TheavBubbleAnimatedSize for
    // transcript expansion; MessageReactionsRow owns its own AnimatedSize with
    // Clip.none. Keeping each AnimatedSize non-nested prevents double-damped
    // lag and preserves reaction bounce geometry without ClipRect slicing.
    final Widget animatedBubbleContent = (_isVoice || _isRoundVideo)
        ? bubbleContent
        : TheavBubbleAnimatedSize(
            alignment: isMe ? Alignment.topRight : Alignment.topLeft,
            child: bubbleContent,
          );

    final Widget paddedContent = Padding(
      padding: bubblePadding,
      child: reactionsInsideBubble
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                animatedBubbleContent,
                reactionsRowWidget,
              ],
            )
          : animatedBubbleContent,
    );

    final Widget decoratedBubble = MetaData(
      metaData: 'message_bubble_box',
      child: !hasBubbleBackground
          ? paddedContent
          : ViewportGradientBox(
              borderRadius: clusterBorderRadius,
              gradientColors: useBubbleGradient ? surfaceStyle.gradientColors : null,
              solidColor: backgroundColor,
              overlayTintColor: useBubbleGradient
                  ? surfaceStyle.selectionOverlayTint
                  : null,
              hasTail: showTail,
              isMe: isMe,
              child: paddedContent,
            ),
    );

    Widget bubbleCore = Container(
      margin: EdgeInsets.only(
        top: isFirstInCluster ? 4.0 : 2.0,
        bottom: isLastInCluster ? 4.0 : 2.0,
        left: hasAvatarGutter ? 0.0 : 10.0,
        right: 10.0,
      ),
      constraints: BoxConstraints(
        maxWidth: maxOuterBubbleWidth,
      ),
      child: decoratedBubble,
    );

    Widget alignedBubble = Align(
      alignment: alignment,
      child: bubbleCore,
    );

    // Deduplicate Saved Messages tags already represented in reactions
    final List<String> displaySavedTags = chatType == 'saved'
        ? message.savedTags
            .where((t) => !effectiveReactionsMap.containsKey(t))
            .toList(growable: false)
        : message.savedTags;
    final bool hasSavedTags = displaySavedTags.isNotEmpty;
    final bool hasInlineKeyboard =
        message.inlineKeyboard.isNotEmpty && message.id.isNotEmpty;
    final bool hasOutsideReactionsSlot = !reactionsInsideBubble;

    if (hasOutsideReactionsSlot || hasSavedTags || hasInlineKeyboard) {
      alignedBubble = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          alignedBubble,
          if (hasSavedTags)
            Padding(
              padding: EdgeInsets.only(
                top: 4.0,
                left: hasAvatarGutter ? 0.0 : 10.0,
                right: 10.0,
              ),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final tag in displaySavedTags)
                    GestureDetector(
                      onTap: onSavedTagTap != null
                          ? () => onSavedTagTap!(tag)
                          : null,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: effectivePreset.primaryColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: effectivePreset.primaryColor.withValues(alpha: 0.35),
                            width: 0.7,
                          ),
                        ),
                        child: Text(
                          tag,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: effectivePreset.primaryColor,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (hasOutsideReactionsSlot)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxOuterBubbleWidth + 20.0),
              child: reactionsRowWidget,
            ),
          if (hasInlineKeyboard)
            Padding(
              padding: EdgeInsets.only(
                top: 2.0,
                left: hasAvatarGutter ? 0.0 : 10.0,
                right: 10.0,
              ),
              child: InlineKeyboardWidget(
                chatId: message.chatId,
                messageId: message.id,
                rows: message.inlineKeyboard,
                maxWidth: maxOuterBubbleWidth,
                botId: message.viaBotId ??
                    message.mediaPayload?['bot_id']?.toString() ??
                    message.senderId,
                botUsername: message.viaBotUsername ??
                    message.mediaPayload?['bot_username']?.toString(),
                viaBotId: message.viaBotId,
                viaBotUsername: message.viaBotUsername,
                onInsertText: onInsertInlineQuery,
                onSwitchInlineQuery: onInsertInlineQuery,
              ),
            ),
        ],
      );
    }

    final Color rowHighlightColor = themeExt?.palette.messageSelectionOverlay ??
        Theme.of(context).colorScheme.primary.withValues(alpha: 0.18);

    Widget rowContent = alignedBubble;
    if (isSelectionMode && !hasAvatarGutter) {
      rowContent = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 10.0, right: 2.0),
            child: MessageSelectionCheckbox(isSelected: isSelected),
          ),
          Expanded(
            child: IgnorePointer(
              child: alignedBubble,
            ),
          ),
        ],
      );
    } else if (isSelectionMode) {
      rowContent = IgnorePointer(
        child: alignedBubble,
      );
    }

    final String interactiveMessageKey =
        (message.localId != null && message.localId!.isNotEmpty)
            ? message.localId!
            : (message.id.isNotEmpty
                ? message.id
                : 'msg_${message.content.hashCode}');

    return MessageInteractiveScope(
      messageKey: interactiveMessageKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: double.infinity,
        color: (!hasAvatarGutter && useSelectedBubbleStyle)
            ? rowHighlightColor
            : Colors.transparent,
        child: rowContent,
      ),
    );
  }

  bool get _isScheduledReminder {
    final raw = message.mediaPayload?['is_scheduled_reminder'];
    if (raw == true || raw == 1) return true;
    final s = raw?.toString().trim().toLowerCase();
    return s == 'true' || s == '1';
  }

  double? _resolveMediaDimension(int? directValue, dynamic payloadValue) {
    if (directValue != null && directValue > 0) {
      return directValue.toDouble();
    }
    if (payloadValue is num && payloadValue > 0) {
      return payloadValue.toDouble();
    }
    if (payloadValue != null) {
      final parsed = double.tryParse(payloadValue.toString().trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  Size _computeSingleMediaSize(double maxAllowedWidth) {
    final w = _resolveMediaDimension(
      message.mediaWidth,
      message.mediaPayload?['width'],
    );
    final h = _resolveMediaDimension(
      message.mediaHeight,
      message.mediaPayload?['height'],
    );
    if (w != null && h != null && w > 0 && h > 0) {
      final double aspect = (w / h).clamp(0.45, 2.2).toDouble();
      if (aspect >= 1.0) {
        final double width = maxAllowedWidth;
        final double height = (width / aspect).clamp(110.0, 340.0).toDouble();
        return Size(width, height);
      } else {
        final double height = math.min(360.0, maxAllowedWidth / aspect);
        final double width = (height * aspect)
            .clamp(math.min(200.0, maxAllowedWidth), maxAllowedWidth)
            .toDouble();
        return Size(width, height);
      }
    }
    return Size(maxAllowedWidth, 220.0);
  }

  Widget _buildEffectBadge(String effectId, Color color) {
    final emoji = switch (effectId) {
      'heart' => '❤️',
      'fire' => '🔥',
      'confetti' => '🎉',
      'thumbs_up' => '👍',
      'thumbs_down' => '👎',
      'lightning' => '⚡',
      'party' => '🥳',
      'poop' => '💩',
      _ => '✨',
    };
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onEffectTap,
      child: TweenAnimationBuilder<double>(
        key: ValueKey('eff_${message.id}_$effectId'),
        tween: Tween<double>(begin: 1.25, end: 1.0),
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) => Transform.scale(
          scale: scale,
          child: child,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Text(
            emoji,
            style: TextStyle(fontSize: 11, color: color),
          ),
        ),
      ),
    );
  }

  Widget _buildMediaWidget(
    BuildContext context,
    double maxWidth,
    String resolvedUrl, {
    double mediaHeight = 220.0,
    BorderRadius? mediaBorderRadius,
    Color? textColor,
    Color? subtextColor,
    Color? accentColor,
  }) {
    if ((message.isViewOnce || message.ttlSeconds > 0) &&
        !message.isUnsupported) {
      final theme = Theme.of(context);
      return ViewOnceMediaWidget(
        key: ValueKey('view_once_${message.id}'),
        message: message,
        isMe: isMe,
        isSavedChat: chatType == 'saved',
        textColor: textColor ?? theme.colorScheme.onSurface,
        subtextColor:
            subtextColor ?? theme.colorScheme.onSurface.withValues(alpha: 0.7),
        accentColor: accentColor ?? theme.colorScheme.primary,
        onConsumeViewOnce: onConsumeViewOnce,
      );
    }

    if (_isSticker) {
      final meta = message.mediaPayload ?? const <String, dynamic>{};
      final stickerId = meta['sticker_id']?.toString();
      final packId = meta['pack_id']?.toString();
      final format = meta['format']?.toString() ?? 'webp';
      final thumbUrl = meta['thumbnail_url']?.toString();
      final effectUrl = meta['effect_animation_url']?.toString();
      final String stableKey = message.localId ?? message.id;
      final bool shouldAutoPlay = message.sendStatus == 0 ||
          (DateTimeUtils.parseUtcDateTime(message.createdAt)
                  ?.isAfter(DateTime.now().subtract(const Duration(seconds: 3))) ??
              false);

      return MetaData(
        metaData: noDoubleTapReactionMeta,
        child: StickerMessageWidget(
          key: ValueKey('sticker_$stableKey'),
          imageUrl: resolvedUrl,
          thumbnailUrl: thumbUrl,
          format: format,
          stickerId: stickerId,
          packId: packId,
          effectAnimationUrl: effectUrl,
          fallbackEmoji: message.content.trim().isNotEmpty ? message.content.trim() : null,
          isSentByMe: isMe,
          autoPlayEffect: shouldAutoPlay,
          messageKeyId: stableKey,
          floatingTimestampBadge: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: _buildFloatingMetadata(context),
          ),
        ),
      );
    }

    if (_isGif) {
      final meta = message.mediaPayload ?? const <String, dynamic>{};
      final previewUrl = meta['preview_url']?.toString();
      final String itemLocalId = message.localId ?? message.id;
      final Widget gifWidget = MetaData(
        metaData: noDoubleTapReactionMeta,
        child: GifMessageWidget(
        key: ValueKey('gif_$itemLocalId'),
        gifUrl: resolvedUrl,
        previewUrl: previewUrl,
        width: message.mediaWidth,
        height: message.mediaHeight,
        heroTag: TheavMediaItem.heroTagForMessage(
          messageId: message.id,
          rawOrResolvedUrl: resolvedUrl,
        ),
        onTap: isSelectionMode || message.sendStatus != 1
            ? null
            : () {
                if (onMediaTap != null) {
                  onMediaTap!(message);
                } else {
                  TheavMediaViewer.open<void>(
                    context,
                    items: <TheavMediaItem>[
                      TheavMediaItem.fromMessage(
                        message,
                        hasProtectedContent: hasProtectedContent,
                      ),
                    ],
                  );
                }
              },
        floatingTimestampBadge: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.52),
            borderRadius: BorderRadius.circular(10),
          ),
          child: _buildFloatingMetadata(context),
        ),
      ),
      );
      if (message.sendStatus != 1) {
        return Stack(
          alignment: Alignment.center,
          children: [
            gifWidget,
            Positioned.fill(
              child: TheavMediaUploadOverlay(
                localId: itemLocalId,
                chatId: message.chatId,
                fileSize: message.mediaFileSize,
                sendStatus: message.sendStatus,
                onCancel: () =>
                    MediaSendCoordinator.instance.cancelUpload(itemLocalId),
                onRetry: onRetry != null ? () => onRetry!(message) : null,
              ),
            ),
          ],
        );
      }
      return gifWidget;
    }

    String? resolvePlaybackSenderName() {
      if (isMe) return null;
      final raw = (senderName != null && senderName!.isNotEmpty)
          ? senderName!
          : message.senderName.trim();
      if (raw.isEmpty) return null;
      if (message.isChannelOrPersonaAuthored || message.isMirroredChannelPost) {
        return message.resolveEffectiveAuthorTitle(
          chatName: chatTitle,
          chatType: chatType,
        );
      }
      return ContactsService.resolvePeerName(
        message.senderId,
        raw,
        senderChatId: message.senderChatId,
        isAnonymousAdmin: message.isFromAnonymousAdmin,
        isMirroredChannelPost: message.isMirroredChannelPost,
      );
    }

    final bool canResolvePlaybackSender = !isMe &&
        !message.isChannelOrPersonaAuthored &&
        !message.isMirroredChannelPost &&
        ContactsService.shouldResolveUserIdentity(
          message.senderId,
          senderChatId: message.senderChatId,
          isAnonymousAdmin: message.isFromAnonymousAdmin,
          isMirroredChannelPost: message.isMirroredChannelPost,
        );

    if (_isRoundVideo) {
      final double circleSize = math.min(240.0, TileViewportScope.widthOf(context) * 0.68);
      final String itemLocalId = message.localId ?? message.id;
      final bool allowTranscribe = !message.isViewOnce &&
          message.ttlSeconds == 0 &&
          message.sendStatus == 1;
      Widget buildRoundWidget(String? effectiveSender) => VideoMessageWidget(
        key: ValueKey('vmsg_$itemLocalId'),
        messageId: message.id,
        localId: itemLocalId,
        videoUrl: resolvedUrl,
        size: circleSize,
        duration: message.duration != null && message.duration! > 0
            ? Duration(seconds: message.duration!)
            : null,
        thumbUrl: message.thumbUrl,
        thumbBase64: message.thumbBase64,
        fileSize: message.mediaFileSize,
        isMe: isMe,
        isHighlighted: isSelected || isHighlighted,
        isRead: message.isRead,
        sendStatus: message.sendStatus,
        timeText: formatTime(message.createdAt),
        senderName: isMe ? null : effectiveSender,
        onRetry: onRetry != null ? () => onRetry!(message) : null,
        onCancelUpload: () =>
            MediaSendCoordinator.instance.cancelUpload(itemLocalId),
        chatId: message.chatId,
        chatType: chatType,
        chatTitle: chatTitle ?? (isMe ? null : effectiveSender),
        transcriptText: allowTranscribe ? transcriptText : null,
        transcriptLanguage: allowTranscribe ? transcriptLanguage : null,
        isTranscribing: allowTranscribe && isTranscribing,
        onTranscribeTap: allowTranscribe ? onTranscribeTap : null,
        onRetranscribeLanguage: allowTranscribe ? onRetranscribeLanguage : null,
      );
      if (canResolvePlaybackSender) {
        return ValueListenableBuilder<int>(
          valueListenable: ContactsService.revisionNotifier,
          builder: (_, __, ___) => buildRoundWidget(resolvePlaybackSenderName()),
        );
      }
      return buildRoundWidget(resolvePlaybackSenderName());
    }

    if (_isVoice) {
      final String itemLocalId = message.localId ?? message.id;
      final bool allowTranscribe = !message.isViewOnce &&
          message.ttlSeconds == 0 &&
          message.sendStatus == 1;
      Widget buildVoiceWidget(String? effectiveSender) => VoiceMessageWidget(
        key: ValueKey('voice_$itemLocalId'),
        messageId: message.id,
        localId: itemLocalId,
        audioUrl: resolvedUrl,
        duration: message.duration != null && message.duration! > 0
            ? Duration(seconds: message.duration!)
            : null,
        waveform: message.waveform,
        fileSize: message.mediaFileSize,
        isMe: isMe,
        isRead: message.isRead,
        isListened: message.isListened,
        sendStatus: message.sendStatus,
        timeText: formatTime(message.createdAt),
        senderName: isMe ? null : effectiveSender,
        onRetry: onRetry != null ? () => onRetry!(message) : null,
        onCancelUpload: () =>
            MediaSendCoordinator.instance.cancelUpload(itemLocalId),
        chatId: message.chatId,
        chatType: chatType,
        chatTitle: chatTitle ?? (isMe ? null : effectiveSender),
        transcriptText: allowTranscribe ? transcriptText : null,
        transcriptLanguage: allowTranscribe ? transcriptLanguage : null,
        isTranscribing: allowTranscribe && isTranscribing,
        onTranscribeTap: allowTranscribe ? onTranscribeTap : null,
        onRetranscribeLanguage: allowTranscribe ? onRetranscribeLanguage : null,
      );
      if (canResolvePlaybackSender) {
        return ValueListenableBuilder<int>(
          valueListenable: ContactsService.revisionNotifier,
          builder: (_, __, ___) => buildVoiceWidget(resolvePlaybackSenderName()),
        );
      }
      return buildVoiceWidget(resolvePlaybackSenderName());
    }

    if (_isImage) {
      final String itemLocalId = message.localId ?? message.id;
      final heroTag = TheavMediaItem.heroTagForMessage(
        messageId: message.id,
        rawOrResolvedUrl: resolvedUrl,
      );
      final thumbBase64 = message.thumbBase64;
      final autoDownload = MediaCacheManager.instance.shouldAutoDownload(
        messageType: 'image',
        fileSize: message.mediaFileSize,
        chatType: chatType,
      );
      final double effectiveRadius = math.max(
        4.0,
        (Theme.of(context).extension<TheavThemeExtension>()?.bubbleRadius ?? 16.0) - 2.0,
      );

      return MediaSpoilerOverlay(
        messageId: itemLocalId,
        hasSpoiler: message.hasMediaSpoiler,
        borderRadius: effectiveRadius,
        child: _SingleMediaBubbleWidget(
          key: ValueKey('single_img_$itemLocalId'),
          localId: itemLocalId,
          chatId: message.chatId,
          chatType: chatType,
          saveToGallery: !isMe && !hasProtectedContent,
          sendStatus: message.sendStatus,
          url: resolvedUrl,
          thumbBase64: thumbBase64,
          fileSize: message.mediaFileSize,
          isVideo: false,
          maxWidth: maxWidth,
          height: mediaHeight,
          borderRadiusOverride: mediaBorderRadius,
          autoDownload: autoDownload,
          heroTag: heroTag,
          onCancelUpload: () =>
              MediaSendCoordinator.instance.cancelUpload(itemLocalId),
          onRetry: onRetry != null ? () => onRetry!(message) : null,
          onTap: ([localPath]) {
            if (onMediaTap != null) {
              onMediaTap!(message, localFilePath: localPath);
            } else {
              TheavMediaViewer.open<void>(
                context,
                items: <TheavMediaItem>[
                  TheavMediaItem.fromMessage(
                    message,
                    localFilePathOverride: localPath,
                    hasProtectedContent: hasProtectedContent,
                  ),
                ],
              );
            }
          },
        ),
      );
    }

    if (_isVideo) {
      final String itemLocalId = message.localId ?? message.id;
      final heroTag = TheavMediaItem.heroTagForMessage(
        messageId: message.id,
        rawOrResolvedUrl: resolvedUrl,
      );
      final autoDownload = MediaCacheManager.instance.shouldAutoDownload(
        messageType: 'video',
        fileSize: message.mediaFileSize,
        chatType: chatType,
      );
      final double effectiveRadius = math.max(
        4.0,
        (Theme.of(context).extension<TheavThemeExtension>()?.bubbleRadius ?? 16.0) - 2.0,
      );

      return MediaSpoilerOverlay(
        messageId: itemLocalId,
        hasSpoiler: message.hasMediaSpoiler,
        borderRadius: effectiveRadius,
        child: _SingleMediaBubbleWidget(
          key: ValueKey('single_vid_$itemLocalId'),
          localId: itemLocalId,
          chatId: message.chatId,
          chatType: chatType,
          saveToGallery: !isMe && !hasProtectedContent,
          sendStatus: message.sendStatus,
          url: resolvedUrl,
          thumbBase64: message.thumbBase64,
          thumbUrl: message.thumbUrl,
          fileSize: message.mediaFileSize,
          duration: message.mediaDuration ?? message.duration,
          isVideo: true,
          maxWidth: maxWidth,
          height: mediaHeight,
          borderRadiusOverride: mediaBorderRadius,
          autoDownload: autoDownload,
          heroTag: heroTag,
          onCancelUpload: () =>
              MediaSendCoordinator.instance.cancelUpload(itemLocalId),
          onRetry: onRetry != null ? () => onRetry!(message) : null,
          onTap: ([localPath]) {
            if (onMediaTap != null) {
              onMediaTap!(message, localFilePath: localPath);
            } else {
              TheavMediaViewer.open<void>(
                context,
                items: <TheavMediaItem>[
                  TheavMediaItem.fromMessage(
                    message,
                    localFilePathOverride: localPath,
                    hasProtectedContent: hasProtectedContent,
                  ),
                ],
              );
            }
          },
        ),
      );
    }

    if (_isAudio) {
      final effectiveDurSec = message.duration ?? message.mediaDuration;
      final String itemLocalId = message.localId ?? message.id;
      Widget buildAudioWidget(String? effectiveSender) => AudioMessageWidget(
        key: ValueKey('audio_$itemLocalId'),
        messageId: message.id,
        localId: itemLocalId,
        audioUrl: resolvedUrl,
        fileName: message.fileName,
        title: message.mediaTitle,
        artist: message.mediaArtist,
        albumName: message.mediaAlbum,
        thumbUrl: message.thumbUrl,
        thumbBase64: message.thumbBase64,
        codec: message.mediaCodec,
        bitrate: message.mediaBitrate,
        duration: effectiveDurSec != null && effectiveDurSec > 0
            ? Duration(seconds: effectiveDurSec)
            : null,
        fileSize: message.mediaFileSize,
        isMe: isMe,
        isRead: message.isRead,
        sendStatus: message.sendStatus,
        timeText: _hasCaption ? null : formatTime(message.createdAt),
        senderId: message.senderId,
        senderName: isMe ? null : effectiveSender,
        onRetry: onRetry != null ? () => onRetry!(message) : null,
        onCancelUpload: () =>
            MediaSendCoordinator.instance.cancelUpload(itemLocalId),
        chatId: message.chatId,
        chatType: chatType,
        chatTitle: chatTitle ?? (isMe ? null : effectiveSender),
      );
      if (canResolvePlaybackSender) {
        return ValueListenableBuilder<int>(
          valueListenable: ContactsService.revisionNotifier,
          builder: (_, __, ___) => buildAudioWidget(resolvePlaybackSenderName()),
        );
      }
      return buildAudioWidget(resolvePlaybackSenderName());
    }

    // Default: Document / File
    final String docLocalId = message.localId ?? message.id;
    return DocumentMessageWidget(
      key: ValueKey('doc_$docLocalId'),
      fileUrl: resolvedUrl,
      fileName: message.fileName ??
          (message.content.trim().isNotEmpty ? message.content.trim() : 'file'),
      fileSize: (message.mediaFileSize ?? 0).toDouble(),
      localId: docLocalId,
      chatType: chatType,
      sendStatus: message.sendStatus,
      textColor: textColor,
      isMe: isMe,
      thumbBase64: message.thumbBase64,
      hasProtectedContent: hasProtectedContent,
      onCancelUpload: () =>
          MediaSendCoordinator.instance.cancelUpload(docLocalId),
      onRetry: onRetry != null ? () => onRetry!(message) : null,
    );
  }

  Widget _buildFloatingMetadata(BuildContext context) {
    final effectId = message.effectId?.trim();
    final isReminder = _isScheduledReminder;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (effectId != null && effectId.isNotEmpty) ...[
          _buildEffectBadge(effectId, Colors.white),
          const SizedBox(width: 4),
        ],
        if (isReminder) ...[
          const iconoir.Bell(
            width: 11,
            height: 11,
            color: Colors.white70,
          ),
          const SizedBox(width: 4),
        ],
        if (message.isEdited) ...[
          Text(
            context.l10n.translate('chat_edited'),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Text(
          formatTime(message.createdAt),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (isMe) ...[
          const SizedBox(width: 4),
          if (message.sendStatus == 0)
            const TheavPendingClockIcon(color: Colors.white)
          else if (message.sendStatus == 2)
            GestureDetector(
              onTap: () => onRetry?.call(message),
              child: const iconoir.WarningCircle(
                color: Colors.redAccent,
                width: 14,
                height: 14,
              ),
            )
          else
            MessageStatusWidget(
              isRead: message.isRead,
              isOutgoing: isMe,
              colorOverride: Colors.white.withValues(alpha: 0.9),
            ),
        ],
      ],
    );
  }

  double _calculateMetadataWidth(BuildContext context) {
    // Fast estimation avoiding synchronous TextPainter.layout() during build.
    // RenderBubbleLayout.performLayout also measures the actual metadata widget during layout.
    double width = 0.0;
    final eff = message.effectId?.trim();
    if (eff != null && eff.isNotEmpty) {
      width += 16.0;
    }
    if (_isScheduledReminder) {
      width += 15.0;
    }
    if (message.isEdited) {
      width += 28.0; // "изм." / "edited" label + padding
    }

    final timeStr = formatTime(message.createdAt);
    // 11pt font width estimation (~6.5-7px per character)
    width += timeStr.length * 7.0;

    if (isMe) {
      width += 4.0;
      if (message.sendStatus == 0) {
        width += 10.0;
      } else if (message.sendStatus == 2) {
        width += 14.0;
      } else {
        width += 15.0; // iconoir Check or DoubleCheck width
      }
    }

    return width.ceilToDouble();
  }
}

class _SingleMediaBubbleWidget extends StatefulWidget {
  final String url;
  final String? localId;
  final String? chatId;
  final String? chatType;
  final bool saveToGallery;
  final int sendStatus;
  final String? thumbBase64;
  final String? thumbUrl;
  final int? fileSize;
  final int? duration;
  final bool isVideo;
  final double maxWidth;
  final double height;
  final BorderRadius? borderRadiusOverride;
  final bool autoDownload;
  final String heroTag;
  final VoidCallback? onCancelUpload;
  final VoidCallback? onRetry;
  final void Function([String? localPath]) onTap;

  const _SingleMediaBubbleWidget({
    Key? key,
    required this.url,
    this.localId,
    this.chatId,
    this.chatType,
    this.saveToGallery = false,
    this.sendStatus = 1,
    this.thumbBase64,
    this.thumbUrl,
    this.fileSize,
    this.duration,
    required this.isVideo,
    required this.maxWidth,
    this.height = 220.0,
    this.borderRadiusOverride,
    required this.autoDownload,
    required this.heroTag,
    this.onCancelUpload,
    this.onRetry,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_SingleMediaBubbleWidget> createState() =>
      _SingleMediaBubbleWidgetState();
}

class _SingleMediaBubbleWidgetState extends State<_SingleMediaBubbleWidget> {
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
  void didUpdateWidget(covariant _SingleMediaBubbleWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      final bool wasUploading =
          oldWidget.sendStatus != 1 && widget.sendStatus == 1;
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
    if (widget.url.isEmpty) return;
    final syncFile = MediaCacheManager.instance.getCachedFileSync(widget.url);
    if (syncFile != null) {
      _cachedFile = syncFile;
      if (widget.isVideo) {
        _cachedFirstFrame = MediaCacheManager.instance
            .getCachedVideoThumbnailSync(syncFile.path);
      }
    }
  }

  Future<void> _checkCache() async {
    if (widget.url.isNotEmpty) {
      final f = await MediaCacheManager.instance.getCachedFile(widget.url);
      if (mounted && f != null) {
        if (_cachedFile?.path != f.path) {
          setState(() => _cachedFile = f);
        }
        if (widget.isVideo && _cachedFirstFrame == null) {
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
    final isCached = _cachedFile != null;
    final resolvedThumbUrl = widget.thumbUrl != null && widget.thumbUrl!.isNotEmpty
        ? (AppConfig.resolveMediaUrl(widget.thumbUrl!) ?? widget.thumbUrl!)
        : null;

    final themeExt = Theme.of(context).extension<TheavThemeExtension>();
    final double effectiveRadius = math.max(4.0, (themeExt?.bubbleRadius ?? 16.0) - 2.0);

    final bool isUploadingOrFailed = widget.sendStatus != 1;
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final int targetCacheWidth = (widget.maxWidth * dpr).round().clamp(240, 1080);

    return GestureDetector(
      onTap: () {
        if (!isUploadingOrFailed && !isCached && !widget.isVideo) {
          // While not downloaded, tapping anywhere on the photo bubble starts/cancels download
          _downloadButtonKey.currentState?.handleTap();
          return;
        }
        widget.onTap(_cachedFile?.path);
      },
      child: ClipRRect(
        borderRadius:
            widget.borderRadiusOverride ?? BorderRadius.circular(effectiveRadius),
        child: Container(
          width: widget.maxWidth,
          height: widget.height,
          color: const Color(0xFF181818),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Blurred preview placeholder stays mounted underneath so sharp media
              // crossfades in seamlessly with zero black flash during async decode.
              BlurredMediaPlaceholder(
                thumbBase64: widget.thumbBase64,
                fit: BoxFit.cover,
              ),

              // 2. Real video thumbnail rendered immediately (cached frame or authenticated remote thumbnail)
              if (widget.isVideo)
                Hero(
                  tag: widget.heroTag,
                  child: _cachedFirstFrame != null
                      ? Image.memory(
                          _cachedFirstFrame!,
                          width: widget.maxWidth,
                          height: widget.height,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                          frameBuilder: theavMediaFadeInFrameBuilder,
                        )
                      : RemoteVideoThumbnailImage(
                          thumbUrl: resolvedThumbUrl,
                          width: widget.maxWidth,
                          height: widget.height,
                          cacheWidth: targetCacheWidth,
                        ),
                ),

              // 3. Full image when cached or local file exists
              if (!widget.isVideo && _cachedFile != null)
                Hero(
                  tag: widget.heroTag,
                  child: Image.file(
                    _cachedFile!,
                    width: widget.maxWidth,
                    height: widget.height,
                    cacheWidth: targetCacheWidth,
                    filterQuality: FilterQuality.low,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    frameBuilder: theavMediaFadeInFrameBuilder,
                  ),
                ),

              // 4a. Inline Theaver upload progress overlay when sending or failed
              if (isUploadingOrFailed &&
                  widget.localId != null &&
                  widget.localId!.isNotEmpty)
                TheavMediaUploadOverlay(
                  localId: widget.localId!,
                  chatId: widget.chatId,
                  fileSize: widget.fileSize,
                  sendStatus: widget.sendStatus,
                  onCancel: widget.onCancelUpload,
                  onRetry: widget.onRetry,
                )
              // 4b. Download button / progress / size pill overlay for settled messages
              else if (!isUploadingOrFailed &&
                  widget.url.isNotEmpty &&
                  (!isCached || widget.isVideo))
                MediaDownloadButton(
                  key: _downloadButtonKey,
                  url: widget.url,
                  fileSize: widget.fileSize,
                  isVideo: widget.isVideo,
                  autoDownload: widget.autoDownload,
                  chatType: widget.chatType,
                  saveToGallery: widget.saveToGallery,
                  onDownloaded: _checkCache,
                  onPlayVideo: () => widget.onTap(_cachedFile?.path),
                ),

              // 5. Video duration badge
              if (!isUploadingOrFailed &&
                  widget.isVideo &&
                  widget.duration != null &&
                  widget.duration! > 0)
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const iconoir.Play(
                          color: Colors.white,
                          width: 10,
                          height: 10,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _formatDuration(widget.duration!),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Theaver circular checkbox for message multi-selection.
/// Delegates to the animated stroke-draw [TheavCheckCircle].
class MessageSelectionCheckbox extends StatelessWidget {
  final bool isSelected;

  const MessageSelectionCheckbox({
    Key? key,
    required this.isSelected,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final themeExt = Theme.of(context).extension<TheavThemeExtension>();
    final Color primaryColor =
        themeExt?.palette.primary ?? Theme.of(context).colorScheme.primary;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isSelected
            ? Colors.transparent
            : (isDark
                ? Colors.black.withValues(alpha: 0.25)
                : Colors.white.withValues(alpha: 0.45)),
      ),
      child: TheavCheckCircle(
        selected: isSelected,
        size: 22.0,
        activeColor: primaryColor,
        inactiveBorderColor: isDark ? Colors.white60 : Colors.black45,
      ),
    );
  }
}

class _ScopedDoubleTapGestureRecognizer extends DoubleTapGestureRecognizer {
  bool Function(PointerDownEvent event)? shouldBlockPointer;

  _ScopedDoubleTapGestureRecognizer({
    this.shouldBlockPointer,
    super.debugOwner,
  });

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (shouldBlockPointer != null && shouldBlockPointer!(event)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }
}

/// Scoped double-tap reaction recognizer that ignores pointer-downs landing on
/// interactive widgets tagged with [MessageBubble.noDoubleTapReactionMeta]
/// (stickers, GIFs, big/animated/custom emoji-only blocks, dice/slots).
///
/// Because pointers are rejected in [isPointerAllowed] before entering the
/// gesture arena, single and repeated taps on those widgets fire immediately
/// with zero 300ms double-tap delay, while double-tapping empty space beside
/// them (or regular message bubbles) continues to trigger quick reactions.
class ScopedDoubleTapReactionDetector extends StatelessWidget {
  final GlobalKey? targetKey;
  final bool enabled;
  final GestureTapDownCallback? onDoubleTapDown;
  final VoidCallback? onDoubleTap;
  final Widget child;

  const ScopedDoubleTapReactionDetector({
    super.key,
    this.targetKey,
    this.enabled = true,
    this.onDoubleTapDown,
    this.onDoubleTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled || onDoubleTap == null) return child;
    return Builder(
      builder: (scopedContext) {
        bool isBlocked(PointerDownEvent event) {
          final ctx = targetKey?.currentContext ?? scopedContext;
          return MessageBubble.isGlobalPointInsideNoDoubleTapTarget(
            ctx,
            event.position,
          );
        }

        return RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          gestures: <Type, GestureRecognizerFactory>{
            _ScopedDoubleTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                    _ScopedDoubleTapGestureRecognizer>(
              () => _ScopedDoubleTapGestureRecognizer(
                debugOwner: this,
                shouldBlockPointer: isBlocked,
              ),
              (_ScopedDoubleTapGestureRecognizer instance) {
                instance
                  ..shouldBlockPointer = isBlocked
                  ..onDoubleTapDown = onDoubleTapDown
                  ..onDoubleTap = onDoubleTap;
              },
            ),
          },
          child: child,
        );
      },
    );
  }
}

