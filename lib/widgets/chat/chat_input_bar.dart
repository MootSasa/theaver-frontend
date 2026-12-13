import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:theav_blur/theav_blur.dart';
import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../screens/settings/voice_audio_settings_screen.dart';
import '../../services/chat_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/on_device_stt_model_manager.dart';
import '../../utils/blur_utils.dart';
import '../../utils/entity_parser.dart';
import '../design_system/theav_design_system.dart';
import '../user/avatar_with_status.dart';
import 'chat_snow_shelf.dart';
import 'link_preview_input_bar.dart';
import 'liquid_glass_input_field.dart';
import '../on_device_stt_pack_prompt_sheet.dart';
import 'recording/chat_media_recording_controller.dart';
import 'recording/voice_live_transcript_stack.dart';
import 'reply_preview_bar.dart';

/// Callback when sending message with complete rich-text and preview options.
/// May return `false` (sync or via `Future<bool>`) to cancel clearing the input.
typedef SendDetailedCallback = FutureOr<dynamic> Function(
  String cleanText,
  List<MessageEntity> entities,
  LinkPreviewOptions? linkPreviewOptions,
  bool invertMedia,
);

/// Unified chat input bar component managing text entry, attachments preview,
/// formatting toolbar, link preview configuration bar, editing banner,
/// reply/quote preview, and uploading progress.
class ChatInputBar extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hintText;
  final bool isEditing;
  final String? editingTitle;
  final VoidCallback? onCancelEditing;
  final Message? replyToMessage;
  final bool isQuote;
  final String? quoteText;
  final int quoteOffset;
  final int quoteLength;
  final VoidCallback? onCancelReply;
  final VoidCallback? onTapReply;
  final List<File> attachedFiles;
  final List<String> attachedFileNames;
  final ValueChanged<int>? onRemoveAttachment;
  final bool isUploading;
  final double uploadProgress;
  final ValueNotifier<double>? uploadProgressNotifier;
  final bool isSending;
  final ValueChanged<String>? onChanged;
  final FutureOr<dynamic> Function()? onSend;
  final SendDetailedCallback? onSendDetailed;
  final VoidCallback? onAttach;
  final VoidCallback? onEmoji;
  final VoidCallback? onVoice;
  final VoidCallback? onStartVoiceRecord;
  final ValueChanged<Offset>? onVoiceRecordMove;
  final VoidCallback? onVoiceRecordEnd;
  final VoidCallback? onVoiceRecordCancel;
  final VoidCallback? onStartVideoRecord;
  final ValueChanged<Offset>? onVideoRecordMove;
  final VoidCallback? onVideoRecordEnd;
  final VoidCallback? onVideoRecordCancel;
  final String? currentUserId;
  final Widget? trailing;
  final LinkPreviewOptions? linkPreviewOptions;
  final ValueChanged<LinkPreviewOptions?>? onLinkPreviewOptionsChanged;
  final bool invertMedia;
  final ValueChanged<bool>? onInvertMediaChanged;
  final VoidCallback? onEditLastMessage;
  final bool isEmojiPanelOpen;
  final VoidCallback? onTapInputWhenEmojiOpen;
  final bool showBotCommandsButton;
  final bool isBotCommandsOpen;
  final VoidCallback? onToggleBotCommands;
  final String? botMenuWebAppLabel;
  final VoidCallback? onOpenBotMenuWebApp;
  final bool hasReplyKeyboard;
  final bool isReplyKeyboardOpen;
  final VoidCallback? onToggleReplyKeyboard;
  final int slowmodeRemainingSeconds;
  final bool showSilentBroadcastToggle;
  final bool isSilentBroadcast;
  final ValueChanged<bool>? onToggleSilentBroadcast;
  final bool canSendMedia;
  final bool canSendStickersGifs;
  final bool canSendPolls;
  final bool isAnonymousAdmin;
  final String? anonymousGroupAvatarUrl;
  final VoidCallback? onSendLongPress;
  final Widget? forwardPreviewBanner;
  final int scheduledCount;
  final VoidCallback? onOpenScheduled;
  final Widget? sendAsLeadingWidget;
  final bool isChannelChat;
  final String? replyFallbackAuthorName;
  final bool allowEmptySend;
  final ChatMediaRecordingController? recordingController;

  const ChatInputBar({
    Key? key,
    required this.controller,
    this.focusNode,
    this.hintText,
    this.isEditing = false,
    this.editingTitle,
    this.onCancelEditing,
    this.replyToMessage,
    this.isQuote = false,
    this.quoteText,
    this.quoteOffset = 0,
    this.quoteLength = 0,
    this.onCancelReply,
    this.onTapReply,
    this.attachedFiles = const [],
    this.attachedFileNames = const [],
    this.onRemoveAttachment,
    this.isUploading = false,
    this.uploadProgress = 0.0,
    this.uploadProgressNotifier,
    this.isSending = false,
    this.onChanged,
    this.onSend,
    this.onSendDetailed,
    this.onAttach,
    this.onEmoji,
    this.onVoice,
    this.onStartVoiceRecord,
    this.onVoiceRecordMove,
    this.onVoiceRecordEnd,
    this.onVoiceRecordCancel,
    this.onStartVideoRecord,
    this.onVideoRecordMove,
    this.onVideoRecordEnd,
    this.onVideoRecordCancel,
    this.currentUserId,
    this.trailing,
    this.linkPreviewOptions,
    this.onLinkPreviewOptionsChanged,
    this.invertMedia = false,
    this.onInvertMediaChanged,
    this.onEditLastMessage,
    this.isEmojiPanelOpen = false,
    this.onTapInputWhenEmojiOpen,
    this.showBotCommandsButton = false,
    this.isBotCommandsOpen = false,
    this.onToggleBotCommands,
    this.botMenuWebAppLabel,
    this.onOpenBotMenuWebApp,
    this.hasReplyKeyboard = false,
    this.isReplyKeyboardOpen = false,
    this.onToggleReplyKeyboard,
    this.slowmodeRemainingSeconds = 0,
    this.showSilentBroadcastToggle = false,
    this.isSilentBroadcast = false,
    this.onToggleSilentBroadcast,
    this.canSendMedia = true,
    this.canSendStickersGifs = true,
    this.canSendPolls = true,
    this.isAnonymousAdmin = false,
    this.anonymousGroupAvatarUrl,
    this.onSendLongPress,
    this.forwardPreviewBanner,
    this.scheduledCount = 0,
    this.onOpenScheduled,
    this.sendAsLeadingWidget,
    this.isChannelChat = false,
    this.replyFallbackAuthorName,
    this.allowEmptySend = false,
    this.recordingController,
  }) : super(key: key);

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  bool _internalInvertMedia = false;
  LinkPreviewOptions? _internalLinkPreviewOptions;
  bool _linkPreviewDismissed = false;
  List<String> _detectedUrls = [];

  bool get _effectiveInvertMedia =>
      widget.invertMedia || _internalInvertMedia;

  LinkPreviewOptions? get _effectiveLinkPreviewOptions =>
      widget.linkPreviewOptions ?? _internalLinkPreviewOptions;

  @override
  void initState() {
    super.initState();
    _internalInvertMedia = widget.invertMedia;
    _internalLinkPreviewOptions = widget.linkPreviewOptions;
    widget.controller.addListener(_handleTextChange);
    _extractUrls(widget.controller.text, fromInit: true);
  }

  @override
  void didUpdateWidget(covariant ChatInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleTextChange);
      widget.controller.addListener(_handleTextChange);
      _extractUrls(widget.controller.text);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleTextChange);
    super.dispose();
  }

  void _handleTextChange() {
    _extractUrls(widget.controller.text);
  }

  void _extractUrls(String text, {bool fromInit = false}) {
    final urls = <String>[
      for (final u in EntityParser.extractUrls(text))
        if (!EntityParser.isInternalStorageUrl(u)) u,
    ];
    if (widget.controller is RichTextEditingController) {
      final richCtrl = widget.controller as RichTextEditingController;
      for (final span in richCtrl.spans) {
        if ((span.type == 'text_link' || span.type == 'link' || span.type == 'url') &&
            span.url != null &&
            span.url!.trim().isNotEmpty) {
          final u = EntityParser.normalizeUrl(span.url!);
          if (!EntityParser.isInternalStorageUrl(u) && !urls.contains(u)) {
            urls.add(u);
          }
        }
      }
    }

    final urlsChanged = _detectedUrls.length != urls.length ||
        !_detectedUrls.every(urls.contains);
    final shouldResetOnEmpty = !fromInit &&
        text.isEmpty &&
        (_internalInvertMedia ||
            _internalLinkPreviewOptions != null ||
            _linkPreviewDismissed);
    if (urlsChanged || shouldResetOnEmpty) {
      setState(() {
        _detectedUrls = urls;
        if (urls.isEmpty) {
          _internalInvertMedia = false;
          _internalLinkPreviewOptions = null;
          _linkPreviewDismissed = false;
        } else if (!_linkPreviewDismissed) {
          if (_internalLinkPreviewOptions == null ||
              _internalLinkPreviewOptions!.url == null ||
              !urls.contains(_internalLinkPreviewOptions!.url)) {
            _internalLinkPreviewOptions = LinkPreviewOptions(url: urls.first);
          }
        }
      });
    }
  }

  Future<void> _handleSend() async {
    if (widget.isSending || widget.slowmodeRemainingSeconds > 0) {
      return;
    }
    final hasStagedForward = widget.forwardPreviewBanner != null;
    final hasAttachments = widget.attachedFiles.isNotEmpty || hasStagedForward;
    final textBeforeSend = widget.controller.text;
    FutureOr<dynamic> rawResult;

    if (widget.onSendDetailed != null) {
      final String cleanText;
      final List<MessageEntity> entities;

      if (widget.controller is RichTextEditingController) {
        final richCtrl = widget.controller as RichTextEditingController;
        cleanText = richCtrl.cleanText;
        entities = richCtrl.entities;
      } else {
        final parsed = EntityParser.parseMarkdown(widget.controller.text);
        cleanText = parsed.cleanText;
        entities = parsed.entities;
      }

      // Trim only spaces and enters at the very end of the text.
      // Consecutive spaces and enters inside the text are preserved without changes.
      final trimmedText = cleanText.trimRight();
      if (trimmedText.isEmpty && !hasAttachments && !widget.allowEmptySend) {
        return;
      }

      final maxLen = trimmedText.length;
      final adjustedEntities = <MessageEntity>[];
      for (final e in entities) {
        if (e.offset >= maxLen) continue;
        if (e.offset + e.length > maxLen) {
          final clampedLength = maxLen - e.offset;
          if (clampedLength > 0) {
            adjustedEntities.add(e.copyWith(length: clampedLength));
          }
        } else {
          adjustedEntities.add(e);
        }
      }

      LinkPreviewOptions? sendPreviewOptions = _effectiveLinkPreviewOptions;
      if (sendPreviewOptions != null &&
          sendPreviewOptions.url != null &&
          EntityParser.isInternalStorageUrl(sendPreviewOptions.url!)) {
        sendPreviewOptions = null;
      }
      if (sendPreviewOptions == null &&
          !_linkPreviewDismissed &&
          _detectedUrls.isNotEmpty) {
        sendPreviewOptions = LinkPreviewOptions(url: _detectedUrls.first);
      }

      ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
        'chat_input_pill',
        intensity: 0.78,
      );
      ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
        'chat_input_context_pill',
        intensity: 0.85,
      );

      rawResult = widget.onSendDetailed!(
        trimmedText,
        adjustedEntities,
        sendPreviewOptions,
        _effectiveInvertMedia,
      );
    } else if (widget.onSend != null) {
      if (widget.controller.text.trim().isEmpty &&
          !hasAttachments &&
          !widget.allowEmptySend) {
        return;
      }
      ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
        'chat_input_pill',
        intensity: 0.78,
      );
      ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
        'chat_input_context_pill',
        intensity: 0.85,
      );
      rawResult = widget.onSend!();
    } else {
      return;
    }

    final bool mutatedSynchronously = widget.controller.text != textBeforeSend;

    if (rawResult == false) {
      return;
    }

    if (mutatedSynchronously) {
      if (mounted) {
        setState(() {
          _internalInvertMedia = false;
          _internalLinkPreviewOptions =
              _detectedUrls.isNotEmpty && widget.controller.text.isNotEmpty
                  ? LinkPreviewOptions(url: _detectedUrls.first)
                  : null;
          _linkPreviewDismissed = false;
        });
      }
      if (rawResult is Future) {
        await rawResult;
      }
      return;
    }

    if (rawResult is Future) {
      final dynamic resolved = await rawResult;
      if (!mounted || resolved == false) {
        return;
      }
      if (widget.controller.text == textBeforeSend) {
        widget.controller.clear();
      }
    } else {
      if (!mounted) {
        return;
      }
      if (widget.controller.text == textBeforeSend) {
        widget.controller.clear();
      }
    }

    final currentText = widget.controller.text;
    final bool userModifiedText =
        currentText.isNotEmpty && currentText != textBeforeSend;
    if (!userModifiedText) {
      setState(() {
        _internalInvertMedia = false;
        _internalLinkPreviewOptions = null;
        _linkPreviewDismissed = false;
      });
    }
  }

  void _handleSendLongPress() {
    if (widget.isSending || widget.onSendLongPress == null) return;
    final hasStagedForward = widget.forwardPreviewBanner != null;
    final hasAttachments = widget.attachedFiles.isNotEmpty || hasStagedForward;
    final hasText = widget.controller.text.trim().isNotEmpty;
    if (!hasText && !hasAttachments) return;
    widget.onSendLongPress!();
  }

  bool _isImageFile(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    return ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'].contains(ext);
  }

  Widget _buildEditingBanner(
    BuildContext context,
    bool glassEnabled,
    bool isLite,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          iconoir.EditPencil(
            color: theme.colorScheme.primary,
            width: 16,
            height: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.editingTitle ??
                  context.l10n.translate('chat_editing_title'),
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
          if (widget.onCancelEditing != null)
            IconButton(
              icon: iconoir.Xmark(
                width: 18,
                height: 18,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
              onPressed: widget.onCancelEditing,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            ),
        ],
      ),
    );

    if (glassEnabled) {
      final glassProvider = LiquidGlassProvider.maybeOf(context);
      if (glassProvider != null) {
        final style = glassProvider.createStyle(
          context: context,
          cornerRadius: 16,
          refractionIndex: 1.1,
          refractionWidth: 24,
          isLiteOverride: isLite,
        );
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: LiquidGlassLens(
            style: style,
            child: content,
          ),
        );
      }
    }

    final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
    final baseBg = Theme.of(context).colorScheme.surface;
    final bannerBg = BlurUtils.resolveMaterialHudColor(
      baseBg,
      isDark: isDark,
      blurEnabled: blurEnabled,
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: FrostedBlurSurface(
        sigma: 10.0,
        enabled: blurEnabled,
        tintColor: bannerBg,
        matteFallbackColor: bannerBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black12,
          width: blurEnabled ? 0.6 : 0.5,
        ),
        child: content,
      ),
    );
  }

  Widget _wrapContextualPill(
    BuildContext context, {
    required bool glassEnabled,
    required bool isLite,
    required Widget child,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (glassEnabled) {
      final glassProvider = LiquidGlassProvider.maybeOf(context);
      if (glassProvider != null) {
        final style = glassProvider.createStyle(
          context: context,
          cornerRadius: 16,
          refractionIndex: 1.1,
          refractionWidth: 24,
          isLiteOverride: isLite,
        );
        final bool disableAnim =
            MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: ChatSnowShelf(
            shelfId: 'chat_input_context_pill',
            cornerRadius: 16.0,
            zIndex: 10,
            child: LiquidGlassLens(
              style: style,
              touch: disableAnim
                  ? null
                  : const LiquidGlassTouch.flexing(
                      LiquidGlassFlex(
                        stretch: 4,
                        squeeze: 0.75,
                        lean: 0.2,
                        grip: 0.5,
                      ),
                    ),
              child: child,
            ),
          ),
        );
      }
    }
    final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
    final baseBg = Theme.of(context).colorScheme.surface;
    final pillBg = BlurUtils.resolveMaterialHudColor(
      baseBg,
      isDark: isDark,
      blurEnabled: blurEnabled,
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: ChatSnowShelf(
        shelfId: 'chat_input_context_pill',
        cornerRadius: 16.0,
        zIndex: 10,
        child: FrostedBlurSurface(
          sigma: 10.0,
          enabled: blurEnabled,
          tintColor: pillBg,
          matteFallbackColor: pillBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.black12,
            width: blurEnabled ? 0.6 : 0.5,
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildAnonymousAdminBanner(
    BuildContext context,
    bool glassEnabled,
    bool isLite,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final Color accentColor = isDark
        ? const Color(0xFF66C7F4)
        : theme.colorScheme.primary;
    final Color textColor = theme.colorScheme.onSurface.withValues(alpha: 0.92);
    final hasAvatar = widget.anonymousGroupAvatarUrl != null &&
        widget.anonymousGroupAvatarUrl!.trim().isNotEmpty;

    return _wrapContextualPill(
      context,
      glassEnabled: glassEnabled,
      isLite: isLite,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasAvatar) ...[
              AvatarWithStatus(
                avatarUrl: widget.anonymousGroupAvatarUrl,
                name: 'G',
                radius: 10,
                isOnline: false,
                showDecoration: false,
                animateDecoration: false,
              ),
              const SizedBox(width: 6),
            ],
            iconoir.ShieldCheck(
              width: 15,
              height: 15,
              color: accentColor,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'От имени группы',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRestrictedStickersBanner(
    BuildContext context,
    bool glassEnabled,
    bool isLite,
  ) {
    final theme = Theme.of(context);
    final Color textColor = theme.colorScheme.onSurface.withValues(alpha: 0.9);

    return _wrapContextualPill(
      context,
      glassEnabled: glassEnabled,
      isLite: isLite,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconoir.Lock(
              width: 14,
              height: 14,
              color: textColor.withValues(alpha: 0.78),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Стикеры и GIF ограничены',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBarColumn(
    BuildContext context, {
    required bool glassEnabled,
    required bool isLite,
  }) {
    final rec = widget.recordingController;
    final bool isRecActive = rec?.isActive ?? false;
    // Ref 1–3: Keep Hold clean; reveal the Telegram-style live transcript & control stack
    // smoothly when entering Locked or Paused/Preview.
    final bool showLiveTranscript = rec != null &&
        rec.hasLiveTranscript &&
        (rec.isLocked || rec.isPreview);
    final theme = Theme.of(context);
    final accentColor = theme.extension<TheavThemeExtension>()?.palette.chatSendButton ??
        theme.colorScheme.primary;

    final hasLinkPreview = !isRecActive &&
        _detectedUrls.isNotEmpty &&
        _effectiveLinkPreviewOptions != null &&
        !_effectiveLinkPreviewOptions!.isDisabled;

    final hasStagedForward = !isRecActive && widget.forwardPreviewBanner != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 0. Telegram-style 2-tier Liquid Glass live transcript stack (Locked & Paused/Preview)
        // Uses clip-free, glass-safe asymmetric bloom (zero ClipRect guillotine slicing).
        if (rec != null)
          VoiceLiveTranscriptStackAnimator(
            visible: showLiveTranscript,
            controller: rec,
            accentColor: accentColor,
            glassEnabled: glassEnabled,
            isLite: isLite,
            onOpenSettings: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const VoiceAudioSettingsScreen(),
                ),
              );
            },
            onRequestDownloadPackForLang: (langCode) async {
              final manager = OnDeviceSttModelManager.instance;
              await manager.init();
              final pack =
                  manager.catalog.findRecommendedPackForLanguage(langCode);
              if (!context.mounted || pack == null) return;
              final downloaded = await OnDeviceSttPackPromptSheet.show(
                context,
                pack: pack,
                detectedLanguageCode: langCode,
              );
              if (downloaded && context.mounted) {
                await rec.switchLiveLanguage(langCode);
              }
            },
          ),

        // 1. Link Preview Input Bar (when URLs detected and not disabled)
        _GlassSafeAnimatedSection(
          visible: hasLinkPreview,
          child: hasLinkPreview
              ? ChatSnowShelf(
                  shelfId: 'chat_input_context_pill',
                  cornerRadius: 16.0,
                  zIndex: 10,
                  inset: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: LinkPreviewInputBar(
                    options: _effectiveLinkPreviewOptions!,
                    detectedUrls: _detectedUrls,
                    enabled: glassEnabled,
                    isLite: isLite,
                    onOptionsChanged: (opts) {
                      setState(() => _internalLinkPreviewOptions = opts);
                      widget.onLinkPreviewOptionsChanged?.call(opts);
                    },
                    onRemove: () {
                      const disabled = LinkPreviewOptions(isDisabled: true);
                      setState(() {
                        _internalLinkPreviewOptions = disabled;
                        _linkPreviewDismissed = true;
                      });
                      widget.onLinkPreviewOptionsChanged?.call(disabled);
                    },
                  ),
                )
              : null,
        ),

        // 2. Editing message banner
        _GlassSafeAnimatedSection(
          visible: !isRecActive && widget.isEditing,
          child: (!isRecActive && widget.isEditing)
              ? _buildEditingBanner(context, glassEnabled, isLite)
              : null,
        ),

        // 3a. Staged forward preview bar
        _GlassSafeAnimatedSection(
          visible: hasStagedForward,
          child: hasStagedForward ? widget.forwardPreviewBanner : null,
        ),

        // 3b. Reply/Quote preview bar (preserved during recording)
        _GlassSafeAnimatedSection(
          visible: widget.replyToMessage != null,
          child: widget.replyToMessage != null
              ? ChatSnowShelf(
                  shelfId: 'chat_input_context_pill',
                  cornerRadius: 16.0,
                  zIndex: 10,
                  inset: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: ReplyPreviewBar(
                    replyToMessage: widget.replyToMessage!,
                    isQuote: widget.isQuote,
                    quoteText: widget.quoteText,
                    quoteOffset: widget.quoteOffset,
                    quoteLength: widget.quoteLength,
                    onClose: widget.onCancelReply ?? () {},
                    onTap: widget.onTapReply,
                    enabled: glassEnabled,
                    isLite: isLite,
                    currentUserId: widget.currentUserId,
                    isChannelPost: widget.isChannelChat,
                    fallbackAuthorName: widget.replyFallbackAuthorName,
                  ),
                )
              : null,
        ),

        // 4. Attached files preview list
        _GlassSafeAnimatedSection(
          visible: !isRecActive && widget.attachedFiles.isNotEmpty,
          child: (!isRecActive && widget.attachedFiles.isNotEmpty)
              ? Container(
                  height: 80,
                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.attachedFiles.length,
                    itemBuilder: (context, index) {
                      final fileName = index < widget.attachedFileNames.length
                          ? widget.attachedFileNames[index]
                          : '';
                      return Container(
                        width: 80,
                        margin: const EdgeInsets.only(right: 8),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: _isImageFile(fileName)
                                    ? Image.file(
                                        widget.attachedFiles[index],
                                        fit: BoxFit.cover,
                                      )
                                    : Container(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            iconoir.Page(
                                              width: 28,
                                              height: 28,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              fileName,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurface,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                            ),
                            if (widget.onRemoveAttachment != null)
                              Positioned(
                                top: 2,
                                right: 2,
                                child: GestureDetector(
                                  onTap: () =>
                                      widget.onRemoveAttachment!(index),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const iconoir.Xmark(
                                      color: Colors.white,
                                      width: 14,
                                      height: 14,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                )
              : null,
        ),

        // 5b. Anonymous admin banner («От имени группы») — hidden when inline Send-As selector handles persona
        _GlassSafeAnimatedSection(
          visible: !isRecActive &&
              widget.isAnonymousAdmin &&
              widget.sendAsLeadingWidget == null,
          child: (!isRecActive &&
                  widget.isAnonymousAdmin &&
                  widget.sendAsLeadingWidget == null)
              ? _buildAnonymousAdminBanner(context, glassEnabled, isLite)
              : null,
        ),

        // 5c. Stickers/GIFs restricted notice when emoji panel is open
        _GlassSafeAnimatedSection(
          visible: !isRecActive &&
              !widget.canSendStickersGifs &&
              widget.isEmojiPanelOpen,
          child: (!isRecActive &&
                  !widget.canSendStickersGifs &&
                  widget.isEmojiPanelOpen)
              ? _buildRestrictedStickersBanner(context, glassEnabled, isLite)
              : null,
        ),

        // 6. Input field row
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: LiquidGlassInputField(
                enabled: glassEnabled,
                isLite: isLite,
                controller: widget.controller,
                focusNode: widget.focusNode,
                hintText: widget.hintText ??
                    (widget.attachedFiles.isNotEmpty
                        ? context.trOr('chat_add_caption', 'Добавить подпись...')
                        : (widget.isAnonymousAdmin
                            ? context.trOr(
                                'send_as_anonymous_hint',
                                'Написать анонимно...',
                              )
                            : context.trOr('chat_type_message', 'Сообщение'))),
                onChanged: widget.onChanged,
                onSend: widget.isSending ? null : _handleSend,
                onSendLongPress: (widget.isSending || widget.onSendLongPress == null)
                    ? null
                    : _handleSendLongPress,
                onAttach: widget.canSendMedia ? widget.onAttach : null,
                onEmoji: widget.onEmoji,
                onVoice: widget.canSendMedia ? widget.onVoice : null,
                onStartVoiceRecord:
                    widget.canSendMedia ? widget.onStartVoiceRecord : null,
                onVoiceRecordMove:
                    widget.canSendMedia ? widget.onVoiceRecordMove : null,
                onVoiceRecordEnd:
                    widget.canSendMedia ? widget.onVoiceRecordEnd : null,
                onVoiceRecordCancel:
                    widget.canSendMedia ? widget.onVoiceRecordCancel : null,
                onStartVideoRecord:
                    widget.canSendMedia ? widget.onStartVideoRecord : null,
                onVideoRecordMove:
                    widget.canSendMedia ? widget.onVideoRecordMove : null,
                onVideoRecordEnd:
                    widget.canSendMedia ? widget.onVideoRecordEnd : null,
                onVideoRecordCancel:
                    widget.canSendMedia ? widget.onVideoRecordCancel : null,
                isSending: widget.isSending,
                hasAttachments:
                    widget.attachedFiles.isNotEmpty || widget.forwardPreviewBanner != null,
                onEditLastMessage: widget.isEditing ? null : widget.onEditLastMessage,
                isEmojiPanelOpen: widget.isEmojiPanelOpen,
                onTapInputWhenEmojiOpen: widget.onTapInputWhenEmojiOpen,
                showBotCommandsButton: widget.showBotCommandsButton,
                isBotCommandsOpen: widget.isBotCommandsOpen,
                onToggleBotCommands: widget.onToggleBotCommands,
                botMenuWebAppLabel: widget.botMenuWebAppLabel,
                onOpenBotMenuWebApp: widget.onOpenBotMenuWebApp,
                hasReplyKeyboard: widget.hasReplyKeyboard,
                isReplyKeyboardOpen: widget.isReplyKeyboardOpen,
                onToggleReplyKeyboard: widget.onToggleReplyKeyboard,
                slowmodeRemainingSeconds: widget.slowmodeRemainingSeconds,
                leadingIdentityWidget: widget.sendAsLeadingWidget,
                showSilentBroadcastToggle: widget.showSilentBroadcastToggle,
                isSilentBroadcast: widget.isSilentBroadcast,
                onToggleSilentBroadcast: widget.onToggleSilentBroadcast != null
                    ? () => widget.onToggleSilentBroadcast!(
                          !widget.isSilentBroadcast,
                        )
                    : null,
                isEditing: widget.isEditing,
                allowEmptySend: widget.allowEmptySend,
                recordingController: widget.recordingController,
              ),
            ),
            if (!isRecActive &&
                widget.scheduledCount > 0 &&
                widget.onOpenScheduled != null)
              Padding(
                padding: const EdgeInsets.only(right: 6, bottom: 10),
                child: TheavHeaderIconButton(
                  tooltip: 'Отложенные сообщения',
                  badgeCount: widget.scheduledCount,
                  onTap: widget.onOpenScheduled,
                  icon: iconoir.Calendar(
                    width: 20,
                    height: 20,
                    color: context.theav.appBarForeground != Colors.transparent
                        ? context.theav.appBarForeground
                        : context.theav.onSurface,
                  ),
                ),
              ),
            if (!isRecActive && widget.trailing != null) widget.trailing!,
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final glassEnabled = glassProvider?.enabled ?? false;
    final isLite = glassProvider?.isLite ?? false;

    final Widget column = widget.recordingController != null
        ? ListenableBuilder(
            listenable: widget.recordingController!,
            builder: (context, _) => _buildBarColumn(
              context,
              glassEnabled: glassEnabled,
              isLite: isLite,
            ),
          )
        : _buildBarColumn(
            context,
            glassEnabled: glassEnabled,
            isLite: isLite,
          );

    if (glassEnabled && !isLite && glassProvider != null) {
      return LiquidGlassBatch(
        child: column,
      );
    }

    return column;
  }
}

/// Geometric appear/disappear wrapper for Liquid Glass contextual bars
/// (`ReplyPreviewBar`, `LinkPreviewInputBar`, editing banner, attachments).
///
/// Strictly adheres to the Liquid Glass rule: NEVER applies `FadeTransition`
/// or `Opacity` to the `LiquidGlassLens` shape. Instead, animates height
/// (`ClipRect` + `Align(heightFactor)`) and vertical slide (`SlideTransition`),
/// retaining the last active child while animating out so closing transitions
/// play smoothly.
class _GlassSafeAnimatedSection extends StatefulWidget {
  final bool visible;
  final Widget? child;

  const _GlassSafeAnimatedSection({
    Key? key,
    required this.visible,
    required this.child,
  }) : super(key: key);

  @override
  State<_GlassSafeAnimatedSection> createState() =>
      _GlassSafeAnimatedSectionState();
}

class _GlassSafeAnimatedSectionState extends State<_GlassSafeAnimatedSection>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _heightFactor;
  late final Animation<Offset> _slideAnimation;
  Widget? _cachedChild;

  @override
  void initState() {
    super.initState();
    _cachedChild = widget.child;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: (widget.visible && widget.child != null) ? 1.0 : 0.0,
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _heightFactor = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0.0, 0.25),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant _GlassSafeAnimatedSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child != null) {
      _cachedChild = widget.child;
    }
    if (widget.visible != oldWidget.visible) {
      if (widget.visible && _cachedChild != null) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if ((_controller.isDismissed && !widget.visible) ||
            _cachedChild == null) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          ignoring: !widget.visible,
          child: ClipRect(
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: _heightFactor.value,
              child: SlideTransition(
                position: _slideAnimation,
                child: _cachedChild,
              ),
            ),
          ),
        );
      },
    );
  }
}
