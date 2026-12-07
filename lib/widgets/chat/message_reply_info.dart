import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../models/name_color_preset.dart';
import '../../models/profile_customization.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/profile_theme_provider.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/entity_parser.dart';
import '../../utils/image_utils.dart';
import '../profile/reply_background_emoji_layer.dart';
import '../profile/reply_strip_painter.dart';

/// Displays a compact reply/quote preview above a message bubble.
/// Shows the original sender's name and a truncated preview of the content.
/// Tapping scrolls to the original message.
///
/// Handles gracefully the case when the original message was deleted
/// (shows "Сообщение удалено").
class MessageReplyInfo extends StatelessWidget {
  /// The reply info (cached preview data)
  final ReplyInfo? replyInfo;

  /// Whether this is a quote (partial text) rather than a full reply
  final bool isQuote;

  /// The quoted text fragment (for quotes)
  final String? quoteText;

  /// Offset of the quoted fragment in the original message
  final int quoteOffset;

  /// Length of the quoted fragment in the original message
  final int quoteLength;

  /// Callback when user taps to scroll to the original message
  final VoidCallback? onTap;

  /// Whether this is the current user's message (affects color)
  final bool isMe;

  /// Current authenticated user ID (to detect self-replies)
  final String? currentUserId;

  /// Optional override for the title (instead of senderName from replyInfo)
  final String? titleOverride;

  /// Optional override for the content (instead of content from replyInfo)
  final String? contentOverride;

  /// Optional explicit entities override for the original message
  final List<MessageEntity> entitiesOverride;

  /// Optional override for the forward author avatar URL
  final String? authorAvatarUrl;

  /// Optional human user ID for forwarded messages (NEVER `'chat:...'`)
  final String? authorUserId;

  /// Optional sender chat ID for replies to send-as-channel messages
  final String? replySenderChatId;

  /// Whether the replied-to message was sent by an anonymous admin
  final bool replyIsFromAnonymousAdmin;

  /// Whether the replied-to sender is a bot
  final bool replyIsBot;

  /// Whether this header represents a forwarded message rather than a reply
  final bool isForwarded;

  const MessageReplyInfo({
    Key? key,
    this.replyInfo,
    this.isQuote = false,
    this.quoteText,
    this.quoteOffset = 0,
    this.quoteLength = 0,
    this.onTap,
    this.isMe = false,
    this.currentUserId,
    this.titleOverride,
    this.contentOverride,
    this.entitiesOverride = const [],
    this.authorAvatarUrl,
    this.authorUserId,
    this.replySenderChatId,
    this.replyIsFromAnonymousAdmin = false,
    this.replyIsBot = false,
    this.isForwarded = false,
  }) : super(key: key);

  /// Helper to create a forwarded message header
  factory MessageReplyInfo.forwarded({
    required String authorName,
    String? authorAvatarUrl,
    String? authorUserId,
    String? content,
    bool isMe = false,
    VoidCallback? onTap,
  }) {
    return MessageReplyInfo(
      titleOverride: authorName,
      authorAvatarUrl: authorAvatarUrl,
      authorUserId: authorUserId,
      contentOverride: content,
      isMe: isMe,
      onTap: onTap,
      isForwarded: true,
    );
  }

  static const int _kMaxPreviewCacheSize = 256;
  static final Map<int, TextSpan> _previewSpanCache = <int, TextSpan>{};

  /// Builds a single-line truncated [TextSpan] preserving the original message's
  /// formatting entities (bold, italic, underline, strikethrough, code, spoiler, link)
  /// as well as custom emojis.
  static TextSpan buildFormattedPreviewSpan({
    required String rawText,
    List<MessageEntity> entities = const [],
    bool isQuote = false,
    String? quoteText,
    int quoteOffset = 0,
    int quoteLength = 0,
    required TextStyle baseStyle,
    required Color accentColor,
    required bool isDark,
    String? prefix,
    int maxLen = 60,
  }) {
    final int cacheKey = Object.hash(
      rawText,
      entities.length,
      isQuote,
      quoteText,
      quoteOffset,
      quoteLength,
      baseStyle.color,
      baseStyle.fontSize,
      baseStyle.fontFamily,
      accentColor,
      isDark,
      prefix,
      maxLen,
    );
    final cached = _previewSpanCache[cacheKey];
    if (cached != null) return cached;

    String sourceText;
    List<MessageEntity> sourceEntities;

    if (isQuote && quoteText != null && quoteText.isNotEmpty) {
      String origText = rawText;
      List<MessageEntity> origEntities = entities;
      if (origEntities.isEmpty && origText.isNotEmpty) {
        final parsedOrig = EntityParser.parseMarkdown(origText);
        origText = parsedOrig.cleanText;
        origEntities = parsedOrig.entities;
      }

      int sliceStart = -1;
      int sliceEnd = -1;
      if (quoteLength > 0 &&
          quoteOffset >= 0 &&
          quoteOffset + quoteLength <= origText.length) {
        sliceStart = EntityParser.snapUtf16Offset(origText, quoteOffset);
        sliceEnd =
            EntityParser.snapUtf16Offset(origText, quoteOffset + quoteLength);
      } else if (origText.isNotEmpty) {
        final cleanQuote = EntityParser.parseMarkdown(quoteText).cleanText;
        if (cleanQuote.isNotEmpty) {
          final idx = origText.indexOf(cleanQuote);
          if (idx != -1) {
            sliceStart = idx;
            sliceEnd = idx + cleanQuote.length;
          }
        }
      }

      if (sliceStart != -1 && sliceEnd > sliceStart) {
        sourceText = origText.substring(sliceStart, sliceEnd);
        sourceEntities = <MessageEntity>[];
        for (final e in origEntities) {
          final s = math.max(sliceStart, e.offset);
          final end = math.min(sliceEnd, e.offset + e.length);
          if (s < end) {
            sourceEntities.add(
              e.copyWith(offset: s - sliceStart, length: end - s),
            );
          }
        }
      } else {
        final parsedQuote = EntityParser.parseMarkdown(quoteText);
        sourceText = parsedQuote.cleanText;
        sourceEntities = parsedQuote.entities;
      }
    } else {
      if (entities.isNotEmpty) {
        sourceText = rawText;
        sourceEntities = entities;
      } else {
        final parsed = EntityParser.parseMarkdown(rawText);
        sourceText = parsed.cleanText;
        sourceEntities = parsed.entities;
      }
    }

    // If there are no formatting entities, strip any leftover unclosed markdown tokens
    if (sourceEntities.isEmpty) {
      sourceText = sourceText
          .replaceAll(RegExp(r'```[a-zA-Z0-9+#]*'), '')
          .replaceAll('```', '')
          .replaceAll(RegExp(r'(?:^|\n)\s*(?:\*\*)?>\s?'), ' ');
    }

    final int effectiveMaxLen = isQuote ? math.max(maxLen, 220) : maxLen;

    // Collapse consecutive whitespace (preserving single newlines when isQuote is true) while mapping entity indices
    final indexMap = List<int>.filled(sourceText.length + 1, 0);
    final sb = StringBuffer();
    bool lastWasSpace = true; // skip leading whitespace
    bool lastWasNewline = false;
    for (int i = 0; i < sourceText.length; i++) {
      indexMap[i] = sb.length;
      final ch = sourceText[i];
      if (ch == '\r') continue;
      if (ch == '\n' && isQuote) {
        if (!lastWasNewline && sb.isNotEmpty) {
          sb.write('\n');
          lastWasNewline = true;
          lastWasSpace = true;
        }
      } else if (ch == '\n' || ch == ' ' || ch == '\t') {
        if (!lastWasSpace) {
          sb.write(' ');
          lastWasSpace = true;
          lastWasNewline = false;
        }
      } else {
        sb.write(ch);
        lastWasSpace = false;
        lastWasNewline = false;
      }
    }
    indexMap[sourceText.length] = sb.length;

    String singleLine = sb.toString().trimRight();
    final bool isTruncated = singleLine.length > effectiveMaxLen;
    if (isTruncated) {
      final cut = EntityParser.snapUtf16Offset(singleLine, effectiveMaxLen);
      singleLine = singleLine.substring(0, cut);
    }
    for (int i = 0; i <= sourceText.length; i++) {
      if (indexMap[i] > singleLine.length) {
        indexMap[i] = singleLine.length;
      }
    }

    final mappedEntities = <MessageEntity>[];
    for (final e in sourceEntities) {
      final s = EntityParser.snapUtf16Offset(
        singleLine,
        indexMap[e.offset.clamp(0, sourceText.length)],
      );
      final end = EntityParser.snapUtf16Offset(
        singleLine,
        indexMap[(e.offset + e.length).clamp(0, sourceText.length)],
      );
      if (s < end) {
        mappedEntities.add(e.copyWith(offset: s, length: end - s));
      }
    }

    final children = <InlineSpan>[];
    if (prefix != null && prefix.isNotEmpty) {
      children.add(EmojiUtils.buildEmojiTextSpan(prefix, style: baseStyle));
    }

    if (singleLine.isEmpty) {
      return TextSpan(style: baseStyle, children: children);
    }

    final points = <int>{0, singleLine.length};
    for (final e in mappedEntities) {
      points.add(e.offset);
      points.add(e.offset + e.length);
    }
    final sortedPoints = points.toList()..sort();

    for (int i = 0; i < sortedPoints.length - 1; i++) {
      final segStart = sortedPoints[i];
      final segEnd = sortedPoints[i + 1];
      if (segStart >= segEnd) continue;

      final segText = singleLine.substring(segStart, segEnd);
      final active = mappedEntities
          .where((e) => e.offset <= segStart && (e.offset + e.length) >= segEnd)
          .toList();

      TextStyle segStyle = baseStyle;
      final hasLink = active.any(
        (e) => e.type == 'text_link' || e.type == 'link' || e.type == 'url',
      );
      final hasSpoiler = active.any((e) => e.type == 'spoiler');

      if (hasLink) {
        segStyle = segStyle.copyWith(color: accentColor);
      }
      if (hasSpoiler) {
        final bool isLightText = (baseStyle.color?.computeLuminance() ?? 0.0) > 0.5;
        segStyle = segStyle.copyWith(
          backgroundColor:
              isLightText ? const Color(0x38FFFFFF) : const Color(0x22000000),
          color: isLightText ? Colors.white54 : Colors.black45,
        );
      }

      final hasStrike = active.any((e) => e.type == 'strikethrough');
      final hasUnderline = active.any((e) => e.type == 'underline') || hasLink;
      if (hasStrike && hasUnderline) {
        segStyle = segStyle.copyWith(
          decoration: TextDecoration.combine([
            TextDecoration.lineThrough,
            TextDecoration.underline,
          ]),
          decorationColor: segStyle.color,
        );
      } else if (hasStrike) {
        segStyle = segStyle.copyWith(
          decoration: TextDecoration.lineThrough,
          decorationColor: segStyle.color,
        );
      } else if (hasUnderline) {
        segStyle = segStyle.copyWith(
          decoration: TextDecoration.underline,
          decorationColor: segStyle.color,
        );
      }

      if (active.any((e) => e.type == 'bold')) {
        segStyle = segStyle.copyWith(fontWeight: FontWeight.bold);
      }
      if (active.any((e) => e.type == 'italic')) {
        segStyle = segStyle.copyWith(fontStyle: FontStyle.italic);
      }
      if (active.any((e) => e.type == 'code' || e.type == 'pre')) {
        segStyle = segStyle.copyWith(fontFamily: 'monospace');
      }

      children.add(EmojiUtils.buildEmojiTextSpan(segText, style: segStyle));
    }

    if (isTruncated) {
      children.add(TextSpan(text: '...', style: baseStyle));
    }

    final result = TextSpan(style: baseStyle, children: children);
    if (_previewSpanCache.length >= _kMaxPreviewCacheSize) {
      _previewSpanCache.remove(_previewSpanCache.keys.first);
    }
    _previewSpanCache[cacheKey] = result;
    return result;
  }

  Widget _buildMessageTypeIcon(String messageType, Color color, double size) {
    switch (messageType) {
      case 'image':
      case 'photo':
        return iconoir.MediaImage(width: size, height: size, color: color);
      case 'video':
        return iconoir.VideoCamera(width: size, height: size, color: color);
      case 'audio':
      case 'voice':
        return iconoir.Microphone(width: size, height: size, color: color);
      case 'file':
      case 'document':
        return iconoir.Page(width: size, height: size, color: color);
      case 'sticker':
        return iconoir.Emoji(width: size, height: size, color: color);
      case 'poll':
        return iconoir.StatsReport(width: size, height: size, color: color);
      case 'call':
        return Icon(Icons.phone_rounded, size: size, color: color);
      default:
        return iconoir.ChatBubble(width: size, height: size, color: color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // If no reply info AND no overrides, show nothing
    if (replyInfo == null && titleOverride == null) return const SizedBox.shrink();

    // Check if original message was deleted.
    final isDeleted = replyInfo == null ? false : replyInfo!.messageId.isEmpty;

    // Retrieve profile theme safely (optional in isolated tests)
    ProfileThemeProvider? profileTheme;
    try {
      profileTheme = context.watch<ProfileThemeProvider>();
    } on ProviderNotFoundException {
      profileTheme = null;
    }

    final bool isReplyingToMe = (replyInfo != null &&
            currentUserId != null &&
            currentUserId!.isNotEmpty &&
            replyInfo!.senderId.isNotEmpty &&
            replyInfo!.senderId != '0' &&
            replyInfo!.senderId == currentUserId) ||
        (replyInfo == null && titleOverride == null && isMe);

    // Theaver: Color and style of original message in reply preview match what that user selected in their settings
    final NameColorPreset preset;
    final ReplyStripStyle stripStyle;

    if (isReplyingToMe) {
      preset = profileTheme?.currentNameColorPreset ?? NameColorPresets.blue;
      stripStyle = profileTheme?.currentStripStyle ?? ReplyStripStyle.solid;
    } else if (replyInfo?.nameColorPresetId != null && replyInfo!.nameColorPresetId!.isNotEmpty) {
      preset = NameColorPresets.getById(replyInfo!.nameColorPresetId!);
      stripStyle = ReplyStripStyle.values.firstWhere(
        (s) => s.name == replyInfo!.replyStripStyle,
        orElse: () => ReplyStripStyle.solid,
      );
    } else if (replyInfo != null) {
      // Replying to another user whose preset is not explicitly set: use default author preset, NOT viewer's preset
      preset = NameColorPresets.getById('name_red');
      stripStyle = ReplyStripStyle.solid;
    } else {
      preset = profileTheme?.currentNameColorPreset ?? NameColorPresets.blue;
      stripStyle = profileTheme?.currentStripStyle ?? ReplyStripStyle.solid;
    }

    // Telegram-style translucent tinted reply card with adaptive WCAG contrast
    // computed against the actual composited bubble surface.
    final themeExt = Theme.of(context).extension<TheavThemeExtension>();
    final p = themeExt?.palette;
    final Color bubbleSurface = isMe
        ? (p?.chatBubbleOutgoing ??
            (isDark ? const Color(0xFF2B5278) : const Color(0xFFE3F2FD)))
        : (p?.chatBubbleIncoming ??
            (isDark ? const Color(0xFF1F232A) : Colors.white));
    final bool effectiveDarkSurface = bubbleSurface.computeLuminance() < 0.42;
    final bgColor = preset.getReplyCardBackgroundColor(
      isDark: effectiveDarkSurface,
    );
    final effectiveSurface = preset.resolveEffectiveCardSurface(
      isDark: effectiveDarkSurface,
      bubbleSurface: bubbleSurface,
    );
    final rawAccent = isReplyingToMe
        ? ((p?.hasCustomChatReplyTitle ?? false)
            ? p!.chatReplyTitle
            : preset.primaryColor)
        : preset.primaryColor;
    final accentColor = NameColorPreset.resolveReadableAccentColor(
      effectiveSurface,
      rawAccent,
    );
    final textColor = NameColorPreset.resolveReadableTextColor(
      effectiveSurface,
      configuredColor: p?.chatReplyText,
      isExplicitCustom: p?.hasCustomChatReplyText ?? false,
    );

    final effectiveEntities = entitiesOverride.isNotEmpty
        ? entitiesOverride
        : (replyInfo?.entities ?? const <MessageEntity>[]);
    final defaultTextStyle = DefaultTextStyle.of(context).style;
    final basePreviewStyle = defaultTextStyle.copyWith(
      color: textColor,
      fontSize: 12,
    );

    // Determine preview span
    TextSpan? previewSpan;
    if (isDeleted) {
      previewSpan = TextSpan(text: 'Сообщение удалено', style: basePreviewStyle);
    } else if (contentOverride != null) {
      if (contentOverride!.trim().isNotEmpty) {
        previewSpan = buildFormattedPreviewSpan(
          rawText: contentOverride!,
          entities: effectiveEntities,
          baseStyle: basePreviewStyle,
          accentColor: accentColor,
          isDark: isDark,
        );
      }
    } else if (isQuote && quoteText != null && quoteText!.isNotEmpty) {
      previewSpan = buildFormattedPreviewSpan(
        rawText: replyInfo?.content ?? quoteText!,
        entities: effectiveEntities,
        isQuote: true,
        quoteText: quoteText,
        quoteOffset: quoteOffset,
        quoteLength: quoteLength,
        baseStyle: basePreviewStyle,
        accentColor: accentColor,
        isDark: isDark,
      );
    } else if (replyInfo != null && replyInfo!.isUnsupported) {
      final unsupportedLabel = context.trOr(
        'message_unsupported_preview',
        'Сообщение не поддерживается',
      );
      previewSpan = EmojiUtils.buildEmojiTextSpan(
        unsupportedLabel,
        style: basePreviewStyle,
      );
    } else if (replyInfo != null && replyInfo!.messageType == 'call') {
      final callPreview = Chat.formatCallPreview(
        replyInfo!.content,
        currentUserId: currentUserId,
      );
      previewSpan = EmojiUtils.buildEmojiTextSpan(
        callPreview,
        style: basePreviewStyle,
      );
    } else if (replyInfo != null && replyInfo!.messageType != 'text') {
      // Show media type indicator with optional caption
      final caption = replyInfo!.content.trim();
      final hasCaption = caption.isNotEmpty && caption != replyInfo!.messageType;
      String mediaLabel;
      switch (replyInfo!.messageType) {
        case 'image':
        case 'photo':
          mediaLabel = hasCaption ? '📷 ' : '📷 Фото';
          break;
        case 'video':
          mediaLabel = hasCaption ? '🎥 ' : '🎥 Видео';
          break;
        case 'audio':
        case 'voice':
          mediaLabel = hasCaption ? '🎤 ' : '🎤 Голосовое сообщение';
          break;
        case 'file':
        case 'document':
          mediaLabel = hasCaption ? '📎 ' : '📎 Файл';
          break;
        case 'sticker':
          mediaLabel = '🎭 Стикер';
          break;
        case 'poll':
          final pollLabel = context.trOr('chat_poll', 'Опрос');
          mediaLabel = hasCaption ? '📊 ' : '📊 $pollLabel';
          break;
        default:
          mediaLabel = '';
      }
      if (hasCaption && replyInfo!.messageType != 'sticker') {
        previewSpan = buildFormattedPreviewSpan(
          rawText: replyInfo!.content,
          entities: effectiveEntities,
          prefix: mediaLabel,
          baseStyle: basePreviewStyle,
          accentColor: accentColor,
          isDark: isDark,
        );
      } else if (mediaLabel.isNotEmpty) {
        previewSpan = EmojiUtils.buildEmojiTextSpan(
          mediaLabel,
          style: basePreviewStyle,
        );
      } else if (replyInfo!.content.trim().isNotEmpty) {
        previewSpan = buildFormattedPreviewSpan(
          rawText: replyInfo!.content,
          entities: effectiveEntities,
          baseStyle: basePreviewStyle,
          accentColor: accentColor,
          isDark: isDark,
        );
      }
    } else if (replyInfo != null && replyInfo!.content.trim().isNotEmpty) {
      previewSpan = buildFormattedPreviewSpan(
        rawText: replyInfo!.content,
        entities: effectiveEntities,
        baseStyle: basePreviewStyle,
        accentColor: accentColor,
        isDark: isDark,
      );
    }

    final bool hasPreview =
        previewSpan != null && previewSpan.toPlainText().trim().isNotEmpty;

    final youTitle = context.trOr('chat_reply_you', 'Вы');
    final String? replySenderId =
        (!isReplyingToMe && replyInfo != null) ? replyInfo!.senderId.trim() : null;
    final String? effectiveReplySenderChatId =
        replySenderChatId ?? replyInfo?.senderChatId;
    final bool effectiveReplyIsAnon =
        replyIsFromAnonymousAdmin || (replyInfo?.isFromAnonymousAdmin ?? false);
    final bool canResolveContactReplyName = titleOverride == null &&
        ContactsService.shouldResolveUserIdentity(
          replySenderId,
          senderChatId: effectiveReplySenderChatId,
          isAnonymousAdmin: effectiveReplyIsAnon,
          isBot: replyIsBot,
        );
    final bool canResolveForwardAuthor = titleOverride != null &&
        ContactsService.shouldResolveUserIdentity(authorUserId);
    final bool shouldListenContacts =
        canResolveContactReplyName || canResolveForwardAuthor;

    String resolveTitleText() {
      String resolvedTitle = titleOverride ?? '';
      if (resolvedTitle.isEmpty) {
        if (isReplyingToMe) {
          resolvedTitle = youTitle;
        } else if (replyInfo != null) {
          final rawSenderName = replyInfo!.senderName;
          final contactResolved = canResolveContactReplyName
              ? ContactsService.resolvePeerName(
                  replySenderId,
                  rawSenderName,
                  senderChatId: effectiveReplySenderChatId,
                  isAnonymousAdmin: effectiveReplyIsAnon,
                  isBot: replyIsBot,
                )
              : rawSenderName;
          resolvedTitle =
              contactResolved.isNotEmpty ? contactResolved : 'Сообщение';
        } else {
          resolvedTitle = 'Сообщение';
        }
      } else if (canResolveForwardAuthor) {
        resolvedTitle = ContactsService.resolvePeerName(
          authorUserId,
          resolvedTitle,
        );
      }
      if (resolvedTitle == 'Вы' || resolvedTitle == 'You') {
        resolvedTitle = youTitle;
      }
      return resolvedTitle;
    }

    String? resolveForwardAvatarUrl() {
      if (!canResolveForwardAuthor) return authorAvatarUrl;
      return ContactsService.resolvePeerAvatarUrl(
        authorUserId,
        authorAvatarUrl,
      );
    }

    final String title = resolveTitleText();

    if (isForwarded && replyInfo == null) {
      final Color authorColor;
      final Color labelColor;
      final Color fwdPreviewTextColor;
      if (isMe) {
        authorColor = p?.chatBubbleOutgoingText ?? theme.colorScheme.onPrimary;
        labelColor =
            p?.chatBubbleOutgoingSubtext ?? authorColor.withValues(alpha: 0.78);
        fwdPreviewTextColor = authorColor.withValues(alpha: 0.9);
      } else {
        final Color incomingBg =
            p?.chatBubbleIncoming ?? theme.colorScheme.surface;
        final cachedPeer = (authorUserId != null &&
                authorUserId!.isNotEmpty &&
                authorUserId != '0')
            ? PeerCustomizationCache.instance.getSync(authorUserId!)
            : null;
        final Color rawAuthorAccent = (cachedPeer?.nameColorPresetId != null &&
                cachedPeer!.nameColorPresetId!.isNotEmpty)
            ? NameColorPresets.getById(cachedPeer.nameColorPresetId!)
                .primaryColor
            : (p?.primary ?? theme.colorScheme.primary);
        authorColor = NameColorPreset.resolveReadableAccentColor(
          incomingBg,
          rawAuthorAccent,
        );
        labelColor = authorColor.withValues(alpha: 0.82);
        fwdPreviewTextColor = p?.chatBubbleIncomingSubtext ??
            theme.colorScheme.onSurface.withValues(alpha: 0.7);
      }

      Widget buildForwardedAuthorRow(
        String displayTitle,
        String? displayAvatarUrl,
      ) {
        final avatarProvider =
            (displayAvatarUrl != null && displayAvatarUrl.isNotEmpty)
                ? avatarImageProvider(displayAvatarUrl)
                : null;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (avatarProvider != null) ...[
              CircleAvatar(
                radius: 8,
                backgroundColor: authorColor.withValues(alpha: 0.2),
                backgroundImage: avatarProvider,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                displayTitle,
                style: TextStyle(
                  color: authorColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      }

      final TextSpan? fwdPreviewSpan =
          (contentOverride != null && contentOverride!.trim().isNotEmpty)
              ? buildFormattedPreviewSpan(
                  rawText: contentOverride!,
                  entities: effectiveEntities,
                  baseStyle: DefaultTextStyle.of(context).style.copyWith(
                    color: fwdPreviewTextColor,
                    fontSize: 12,
                  ),
                  accentColor: authorColor,
                  isDark: isDark,
                )
              : null;

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isDeleted ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.trOr('chat_forwarded_from', 'Переслано от'),
                style: TextStyle(
                  color: labelColor,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (!isDeleted && title.isNotEmpty) ...[
                const SizedBox(height: 1.5),
                shouldListenContacts
                    ? ValueListenableBuilder<int>(
                        valueListenable: ContactsService.revisionNotifier,
                        builder: (_, __, ___) => buildForwardedAuthorRow(
                          resolveTitleText(),
                          resolveForwardAvatarUrl(),
                        ),
                      )
                    : buildForwardedAuthorRow(title, authorAvatarUrl),
              ],
              if (fwdPreviewSpan != null &&
                  fwdPreviewSpan.toPlainText().trim().isNotEmpty) ...[
                const SizedBox(height: 1.5),
                RichText(
                  text: fwdPreviewSpan,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final ReplyEmojiData? effectiveReplyEmoji;
    if (!isDeleted && replyInfo != null) {
      if (isReplyingToMe) {
        effectiveReplyEmoji = profileTheme?.currentReplyEmoji;
      } else {
        final bool hasReplySenderChat = effectiveReplySenderChatId != null &&
            effectiveReplySenderChatId.trim().isNotEmpty &&
            effectiveReplySenderChatId.trim() != '0';
        final cachedPeer = (!effectiveReplyIsAnon &&
                !hasReplySenderChat &&
                replyInfo!.senderId.isNotEmpty &&
                replyInfo!.senderId != '0')
            ? PeerCustomizationCache.instance.getSync(replyInfo!.senderId)
            : null;
        effectiveReplyEmoji = cachedPeer?.replyEmoji ?? replyInfo!.replyEmoji;
      }
    } else {
      effectiveReplyEmoji = null;
    }

    Widget buildHeaderRow(String displayTitle, String? displayAvatarUrl) {
      final avatarProvider =
          (displayAvatarUrl != null && displayAvatarUrl.isNotEmpty)
              ? avatarImageProvider(displayAvatarUrl)
              : null;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatarProvider != null) ...[
            CircleAvatar(
              radius: 8,
              backgroundColor: accentColor.withValues(alpha: 0.2),
              backgroundImage: avatarProvider,
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              displayTitle,
              style: TextStyle(
                color: accentColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    return GestureDetector(
      onTap: isDeleted ? null : onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
          children: [
            if (effectiveReplyEmoji != null)
              Positioned.fill(
                child: ReplyBackgroundEmojiLayer(
                  emoji: effectiveReplyEmoji,
                  color: accentColor,
                  avoidTopRightCorner: isQuote && !isDeleted,
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Stack(
                children: [
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              child: ReplyStripWidget(
                preset: preset,
                style: stripStyle,
                width: 3.5,
                borderRadius: 2,
              ),
            ),
            if (isQuote && !isDeleted)
              Positioned(
                top: 2,
                right: 0,
                child: iconoir.QuoteSolid(
                  width: 14,
                  height: 14,
                  color: accentColor.withValues(alpha: 0.45),
                ),
              ),
            Padding(
              padding: EdgeInsets.only(
                left: 11.5,
                right: (isQuote && !isDeleted) ? 16.0 : 0.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Sender name / Title (with optional 16dp forwarded author mini-avatar)
                  if (!isDeleted && title.isNotEmpty)
                    shouldListenContacts
                        ? ValueListenableBuilder<int>(
                            valueListenable: ContactsService.revisionNotifier,
                            builder: (_, __, ___) => buildHeaderRow(
                              resolveTitleText(),
                              resolveForwardAvatarUrl(),
                            ),
                          )
                        : buildHeaderRow(title, authorAvatarUrl),
                  if (!isDeleted && title.isNotEmpty && hasPreview)
                    const SizedBox(height: 2),
                  // Preview text
                  if (hasPreview)
                    if (isQuote && !isDeleted)
                      RichText(
                        text: previewSpan,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      )
                    else
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isDeleted && replyInfo != null && replyInfo!.messageType != 'text')
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: _buildMessageTypeIcon(replyInfo!.messageType, textColor, 12),
                            ),
                          Flexible(
                            child: RichText(
                              text: previewSpan,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                ],
              ),
            ),
          ],
        ),
            ),
          ],
        ),
      ),
    );
  }
}
