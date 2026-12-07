import 'package:flutter/material.dart';

import '../../models/name_color_preset.dart';
import '../../models/profile_customization.dart';
import '../../models/theav_theme.dart';
import '../common/glass_modal_sheet.dart';
import '../common/peer_badges_widget.dart';
import '../theme/baked_chat_wallpaper.dart';
import '../user/avatar_with_status.dart';
import '../user/emoji_status_badge.dart';
import 'reply_background_emoji_layer.dart';
import 'reply_strip_painter.dart';

/// Реалистичная карточка предпросмотра сообщения в групповом чате Theaver
/// поверх реальных обоев активной темы чата ([BakedChatWallpaper]):
/// аватар с рамкой, адаптивно контрастное имя, эмодзи-статус, бейдж,
/// Telegram-подобная цитата ответа и полноценное превью ссылки Theaver.
class ReplyMessagePreviewCard extends StatelessWidget {
  final NameColorPreset preset;
  final ReplyStripStyle stripStyle;
  final ReplyEmojiData? replyEmoji;
  final String userName;
  final String? avatarUrl;
  final String? userId;
  final AvatarDecorationPreset? avatarDecoration;
  final EmojiStatusData? emojiStatus;
  final UserBadge? badge;
  final EdgeInsetsGeometry margin;
  final bool? isDarkBackdropOverride;
  final bool showCanvasFrame;
  final bool useChatWallpaper;

  const ReplyMessagePreviewCard({
    super.key,
    required this.preset,
    required this.stripStyle,
    this.replyEmoji,
    required this.userName,
    this.avatarUrl,
    this.userId,
    this.avatarDecoration,
    this.emojiStatus,
    this.badge,
    this.margin = const EdgeInsets.symmetric(horizontal: 16),
    this.isDarkBackdropOverride,
    this.showCanvasFrame = true,
    this.useChatWallpaper = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final isDark = theme.brightness == Brightness.dark;
    final isDarkCanvas = isDarkBackdropOverride ?? isDark;
    final activeStatus = emojiStatus?.activeOrNull;

    final double effectiveBubbleRadius = themeExt?.bubbleRadius ?? 16.0;

    final Color bubbleColor = themeExt?.palette.chatBubbleIncoming ??
        (isDark ? const Color(0xFF21242C) : Colors.white);

    final List<Color>? incomingGradient =
        themeExt?.palette.chatBubbleIncomingGradient;
    final bool useBubbleGradient =
        incomingGradient != null && incomingGradient.length >= 2;
    final Color effectiveBubbleBase =
        useBubbleGradient ? incomingGradient.first : bubbleColor;
    final bool isDarkBubble = effectiveBubbleBase.computeLuminance() < 0.42;

    final Color bubbleTextColor = themeExt?.palette.chatBubbleIncomingText ??
        (isDarkBubble ? Colors.white : const Color(0xFF1C1C1E));

    final Color bubbleSubtextColor =
        themeExt?.palette.chatBubbleIncomingSubtext ??
            (isDarkBubble
                ? Colors.white.withValues(alpha: 0.6)
                : Colors.black.withValues(alpha: 0.5));

    // Telegram-style translucent tinted reply/link cards + WCAG adaptive text
    // and accent colors computed against the real composited surface.
    final Color replyCardBg = preset.getReplyCardBackgroundColor(
      isDark: isDarkBubble,
    );
    final Color effectiveCardSurface = preset.resolveEffectiveCardSurface(
      isDark: isDarkBubble,
      bubbleSurface: effectiveBubbleBase,
    );
    final Color readableSenderNameColor =
        NameColorPreset.resolveReadableAccentColor(
      effectiveBubbleBase,
      preset.primaryColor,
    );
    final Color readableCardAccentColor =
        NameColorPreset.resolveReadableAccentColor(
      effectiveCardSurface,
      preset.primaryColor,
    );
    final Color readableQuoteBodyColor =
        NameColorPreset.resolveReadableTextColor(
      effectiveCardSurface,
      configuredColor: bubbleTextColor,
    );

    final chatCanvasColor = isDarkBackdropOverride != null
        ? (isDarkCanvas
            ? Colors.black.withValues(alpha: 0.24)
            : Colors.white.withValues(alpha: 0.76))
        : (isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.035));

    final rowContent = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: AvatarWithStatus(
            userId: userId,
            avatarUrl: avatarUrl,
            name: userName,
            radius: 18,
            isOnline: false,
            decorationOverride: avatarDecoration,
            showDecoration: avatarDecoration != null,
            animateDecoration: true,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
            decoration: BoxDecoration(
              color: useBubbleGradient ? null : bubbleColor,
              gradient: useBubbleGradient
                  ? LinearGradient(
                      colors: incomingGradient,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              borderRadius: BorderRadius.circular(effectiveBubbleRadius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black
                      .withValues(alpha: isDarkBubble ? 0.22 : 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Имя отправителя + эмодзи-статус + бейдж
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 220),
                        style: TextStyle(
                          color: readableSenderNameColor,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                        child: Text(
                          userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (activeStatus != null) ...[
                      const SizedBox(width: 5),
                      EmojiStatusBadge(
                        status: activeStatus,
                        size: 16,
                        animate: true,
                        interactive: false,
                        fallbackColor: readableSenderNameColor,
                      ),
                    ],
                    if (badge != null)
                      PeerBadgesRow(
                        isBot: false,
                        isVerified: false,
                        badge: badge,
                        interactiveBadge: false,
                        accentColor: readableSenderNameColor,
                      ),
                  ],
                ),
                const SizedBox(height: 6),

                // Блок цитаты ответа (Reply Quote)
                Container(
                  key: const ValueKey<String>('preview_reply_quote_card'),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: replyCardBg,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Stack(
                    children: [
                      if (replyEmoji != null)
                        Positioned.fill(
                          child: ReplyBackgroundEmojiLayer(
                            emoji: replyEmoji,
                            color: preset.primaryColor,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              ReplyStripWidget(
                                preset: preset,
                                style: stripStyle,
                                width: 3.5,
                                borderRadius: 2,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      userName,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: readableCardAccentColor,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 1.5),
                                    Text(
                                      translateOrFallback(
                                        context,
                                        'customizationChatPreviewQuote',
                                        'Ваше исходное сообщение',
                                      ),
                                      key: const ValueKey<String>(
                                        'preview_reply_quote_body',
                                      ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: readableQuoteBodyColor,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 7),

                // Текст сообщения
                Text(
                  translateOrFallback(
                    context,
                    'customizationChatPreviewMessage',
                    'Выбранным цветом выделяются Ваше имя и ответы на Ваши сообщения.',
                  ),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.28,
                    color: bubbleTextColor,
                  ),
                ),
                const SizedBox(height: 7),

                // Полноценное превью ссылки Theaver (заголовок + описание/URL)
                Container(
                  key: const ValueKey<String>('preview_link_card'),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: replyCardBg,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Stack(
                    children: [
                      if (replyEmoji != null)
                        Positioned.fill(
                          child: ReplyBackgroundEmojiLayer(
                            emoji: replyEmoji,
                            color: preset.primaryColor,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              ReplyStripWidget(
                                preset: preset,
                                style: stripStyle,
                                width: 3.5,
                                borderRadius: 2,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Theaver',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: readableCardAccentColor,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 1.5),
                                    Text(
                                      translateOrFallback(
                                        context,
                                        'customizationChatPreviewLinkDesc',
                                        'theaver.app — быстрый и безопасный мессенджер',
                                      ),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: readableQuoteBodyColor
                                            .withValues(alpha: 0.88),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),

                // Время
                Align(
                  alignment: Alignment.bottomRight,
                  child: Text(
                    '12:45',
                    style: TextStyle(
                      fontSize: 11,
                      color: bubbleSubtextColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (!showCanvasFrame) {
      return Padding(
        padding: margin,
        child: rowContent,
      );
    }

    final TheavWallpaper? wallpaper =
        useChatWallpaper ? themeExt?.wallpaper : null;

    if (wallpaper != null) {
      return RepaintBoundary(
        child: Container(
          width: double.infinity,
          margin: margin,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: isDark ? 0.12 : 0.08),
              width: 0.6,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: BakedChatWallpaper(wallpaper: wallpaper),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
                child: rowContent,
              ),
            ],
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        width: double.infinity,
        margin: margin,
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
        decoration: BoxDecoration(
          color: chatCanvasColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDarkCanvas
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.06),
            width: 0.5,
          ),
        ),
        child: rowContent,
      ),
    );
  }
}
