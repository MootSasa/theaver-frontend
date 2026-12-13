import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, debugPrint;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollCacheExtent, ScrollDirection;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/local_media_inspector.dart';
import '../../widgets/chat/message_reply_info.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import '../../services/chat_service.dart';
import '../../models/chat_draft.dart';
import '../../services/draft_service.dart';
import '../../services/chat_actions_helper.dart';
import '../../services/auth_service.dart';
import '../../services/contacts_service.dart';
import '../../services/groups_channels_parity_service.dart';
import '../../services/websocket_service.dart';
import '../../services/file_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/unread_count_provider.dart';
import '../../services/sync_service.dart';
import '../../services/chat_realtime_manager.dart';
import '../../services/notification_service.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/transcript_cache_service.dart';
import '../../services/voice_transcription_coordinator.dart';
import '../../widgets/on_device_stt_pack_prompt_sheet.dart';
import '../../services/profile_instant_cache.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/emoji_effect_cache_service.dart';
import '../../services/emoji_interaction_manager.dart';
import '../../services/sticker_service.dart';
import '../../services/database/app_database.dart';
import '../../l10n/app_localizations.dart';
import 'package:drift/drift.dart' show Value;
import '../../widgets/chat/liquid_glass_input_field.dart';
import '../../widgets/chat/floating_glass_app_bar.dart';
import '../../widgets/chat/chat_scaffold.dart';
import '../../widgets/chat/groups_channels_parity_widgets.dart';
import '../../widgets/chat/chat_input_bar.dart';
import '../../widgets/chat/visible_message_detector.dart';
import '../../widgets/chat/swipe_to_reply_wrapper.dart';
import '../../widgets/chat/unread_separator.dart';
import '../../widgets/chat/chat_history_calendar.dart';
import '../../widgets/chat/chat_messages_shimmer.dart';
import '../../widgets/chat/chat_scroll_navigator.dart';
import '../../widgets/chat/emoji_sticker_panel.dart';
import '../../widgets/message/fullscreen_photo_viewer.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'user_profile_screen.dart';
import '../settings/devices_screen.dart';
import '../settings/profile_screen.dart';
import '../../utils/swipe_back_route.dart';
import '../../services/message_context_menu_service.dart';
import '../../services/glass_toast_service.dart';
import '../../widgets/chat/forward_options_sheet.dart';
import '../../widgets/chat/send_options_popup.dart';
import '../../widgets/chat/theav_delete_messages_sheet.dart';
import '../../widgets/design_system/theav_design_system.dart';
import 'pinned_messages_screen.dart';
import 'scheduled_messages_screen.dart';
import '../../widgets/message/message_bubble.dart';
import '../../widgets/chat/reactions_panel.dart';
import '../../widgets/message/group_message_avatar_row.dart'
    show isFirstInSenderCluster, isLastInSenderCluster;
import '../../models/media_album.dart';
import '../../models/theav_media_item.dart';
import '../../widgets/media_viewer/theav_media_viewer.dart';
import '../../widgets/message/media_album_widget.dart';
import 'group_chat_screen.dart';
import 'channel_screen.dart';
import '../../utils/date_time_utils.dart';
import '../../services/video_note_recorder_service.dart';
import '../../widgets/chat/recording/chat_media_recording_controller.dart';
import '../../widgets/chat/recording/round_video_recording_stage.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../config/app_config.dart';
import '../../services/media_playback_coordinator.dart';
import '../../services/media_send_coordinator.dart';
import '../../services/video_note_playback_service.dart';
import '../../services/voice_note_recorder_service.dart';
import '../../services/voice_playback_service.dart';
import '../../services/proximity_audio_service.dart';
import '../../widgets/chat/media_note_player_header.dart';
import '../../widgets/chat/attachment_picker_bottom_sheet.dart';
import 'media_send_screen.dart';
import 'poll_create_screen.dart';
import '../../services/tiling_layout_controller.dart';
import '../../widgets/tiling/tile_viewport_scope.dart';
import '../../services/bot_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/dm_parity_service.dart';
import '../../services/account_manager.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/screen_protection_service.dart';
import '../../services/search_service.dart';
import '../../services/settings_service.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/presence_store.dart';
import 'package:geolocator/geolocator.dart';
import '../../widgets/chat/contact_picker_sheet.dart';
import '../../widgets/chat/dm_parity_sheets.dart';
import '../../widgets/chat/location_picker_sheet.dart';
import '../../widgets/chat/pinned_message_banner.dart';
import '../../widgets/chat/forward_chat_picker_sheet.dart';
import '../../widgets/chat/suggested_photo_bubble_card.dart';
import '../../widgets/message/theav_service_message_widget.dart';
import '../../widgets/chat/bot_welcome_card.dart';
import '../../widgets/chat/bot_commands_popup.dart';
import '../../widgets/chat/mention_and_bot_popup.dart';
import '../../widgets/chat/reply_keyboard_panel.dart';
import '../../widgets/bot/inline_results_popup.dart';
import '../../widgets/bot/mini_app_webview_sheet.dart';
import '../../widgets/chat/chat_export_sheet.dart';
import 'controllers/private_chat_outbox_controller.dart';
import 'controllers/private_chat_search_controller.dart';
import 'controllers/private_chat_translate_controller.dart';
import 'widgets/private_chat_banners.dart';
import 'widgets/private_chat_empty_state.dart';

class _PendingCrossChatReply {
  final Message message;
  final String fromChatId;
  final String fromChatName;
  final String? ownerUserId;

  const _PendingCrossChatReply({
    required this.message,
    required this.fromChatId,
    required this.fromChatName,
    required this.ownerUserId,
  });
}

class PrivateChatScreen extends StatefulWidget {
  final String chatId;
  final String? otherUserName;
  final String? otherUserAvatar;
  final String? initialMessageId;
  final bool? otherUserOnline;
  final DateTime? otherUserLastSeen;
  final String? otherUserLastSeenStatus;
  final String? otherUserId;
  final Message? initialReplyMessage;
  final String? initialReplyChatId;
  final String? initialReplyChatName;
  final String? initialChatType;

  const PrivateChatScreen({
    Key? key,
    required this.chatId,
    this.otherUserName,
    this.otherUserAvatar,
    this.initialMessageId,
    this.otherUserOnline,
    this.otherUserLastSeen,
    this.otherUserLastSeenStatus,
    this.otherUserId,
    this.initialReplyMessage,
    this.initialReplyChatId,
    this.initialReplyChatName,
    this.initialChatType,
  }) : super(key: key);

  /// Returns `true` when [raw] represents the default "System Notifications" chat title.
  static bool isDefaultSystemChatName(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ||
        trimmed == 'Системные уведомления' ||
        trimmed == 'System Notifications' ||
        trimmed == 'system_notifications_title';
  }

  /// Resolves the localized display title for a system chat when using the default name.
  static String resolveSystemChatTitle(BuildContext context, String raw) {
    if (isDefaultSystemChatName(raw)) {
      return context.trOr('system_notifications_title', 'Системные уведомления');
    }
    return raw;
  }

  /// Cross-chat reply handoff used when opening a target private/saved chat inside
  /// the desktop tiling workspace (`TilingLayoutController`).
  static final Map<String, _PendingCrossChatReply> _pendingCrossChatReplies = {};
  static final ValueNotifier<int> _pendingCrossChatReplyRevision =
      ValueNotifier<int>(0);

  /// Clears any pending cross-chat reply handoffs across account switches or logout
  /// so a queued reply from an outgoing account can never leak into another account.
  static void clearPendingCrossChatReplies() =>
      _pendingCrossChatReplies.clear();

  static String? _resolveActiveCrossChatOwnerUserId() {
    final activeDbUid = AppDatabase.activeUserId;
    if (activeDbUid.isNotEmpty) return activeDbUid;
    final accUid = AccountManager().currentAccount?.userId;
    return (accUid != null && accUid.isNotEmpty) ? accUid : null;
  }

  static _PendingCrossChatReply? _takePendingCrossChatReply(
    String chatId, {
    String? expectedOwnerUserId,
  }) {
    final pending = _pendingCrossChatReplies.remove(chatId);
    if (pending == null) return null;
    final activeUid = _resolveActiveCrossChatOwnerUserId();
    final effectiveUid =
        (expectedOwnerUserId != null && expectedOwnerUserId.isNotEmpty)
            ? expectedOwnerUserId
            : activeUid;
    final entryOwner = (pending.ownerUserId != null &&
            pending.ownerUserId!.isNotEmpty)
        ? pending.ownerUserId
        : null;
    if (entryOwner != activeUid || entryOwner != effectiveUid) {
      return null;
    }
    return pending;
  }

  @override
  State<PrivateChatScreen> createState() => _PrivateChatScreenState();
}

class _PrivateChatScreenState extends State<PrivateChatScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final List<Message> _messages = [];
  final MarkdownTextEditingController _textController = MarkdownTextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _inputFocusNode = FocusNode();
  bool _isLoading = true;
  bool _isSending = false;
  bool _isSyncing = false;
  int _chatSessionEpoch = 0;
  late final String? _ownerAccountId;
  late final int _ownerCacheEpoch;

  bool get _isSameAccountSession {
    if (_ownerCacheEpoch != ChatInstantCache.instance.accountEpoch) {
      return false;
    }
    final activeDbUid = AppDatabase.activeUserId;
    if (_ownerAccountId != null &&
        _ownerAccountId!.isNotEmpty &&
        activeDbUid.isNotEmpty &&
        activeDbUid != _ownerAccountId) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (_ownerAccountId != null &&
        _ownerAccountId!.isNotEmpty &&
        currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        currentAccUid != _ownerAccountId) {
      return false;
    }
    return true;
  }

  bool _isStaleChatSession(String targetChatId, int epoch) =>
      !mounted ||
      !_isSameAccountSession ||
      widget.chatId != targetChatId ||
      _chatSessionEpoch != epoch;

  Timer? _syncDebounceTimer;
  Timer? _entrySettleTimer;
  late final String _stableHeroTag;
  String? _currentUserId;
  String _chatName = '';
  String? _chatAvatar;
  String? _otherUserId;
  String? _otherUsername;
  String _chatType = 'private'; // 'private', 'saved', 'system'

  bool get _isSystemChat => _chatType == 'system';

  bool get _isReadOnlySystemChat =>
      _isSystemChat && (_otherUserId == null || _otherUserId!.isEmpty);

  bool get _isSavedChat =>
      !_isSystemChat &&
      (_chatType == 'saved' ||
          widget.chatId.startsWith('saved_') ||
          (_currentUserId != null &&
              _otherUserId != null &&
              _otherUserId!.isNotEmpty &&
              _otherUserId == _currentUserId));

  String get _rawPeerTitle =>
      _chatName.isNotEmpty ? _chatName : (widget.otherUserName ?? '');

  String get _resolvedPeerTitle {
    final raw = _rawPeerTitle;
    if (_isSavedChat || _isSystemChat || _isBot) return raw;
    return ContactsService.resolvePeerName(
      _otherUserId,
      raw,
      isBot: _isBot,
    );
  }

  String? get _resolvedPeerAvatar {
    final raw = _chatAvatar ?? widget.otherUserAvatar;
    if (_isSavedChat || _isSystemChat || _isBot) return raw;
    return ContactsService.resolvePeerAvatarUrl(
      _otherUserId,
      raw,
      isBot: _isBot,
    );
  }
  bool _isOtherUserOnline = false;
  DateTime? _otherUserLastSeen;
  String? _otherUserLastSeenStatus;
  bool _isBot = false;
  bool _isVerified = false;
  BotInfo? _botInfo;
  bool _isBotCommandsOpen = false;
  bool _isReplyKeyboardOpen = true;
  final InlineQueryController _inlineQueryController = InlineQueryController();
  List<BotInfo> _inlineDirectoryBots = const [];
  String? _activeMentionQuery;
  int _mentionTokenStart = -1;
  int _mentionTokenEnd = -1;
  bool _mentionIsAtStart = false;
  Message? _pinnedMessage;
  List<Message> _pinnedMessages = [];
  int _currentPinnedIndex = 0;
  bool _hasProtectedContent = false;
  bool _isBlockedByMe = false;
  bool _isPeerDeleted = false;
  bool _canSendMessages = true;
  bool _isUnblocking = false;
  StreamSubscription<void>? _screenshotSub;
  PrivacySettingsProvider? _boundPrivacyProvider;

  String _screenProtectionKeyFor(String chatId) =>
      'private_chat_${chatId}_${identityHashCode(this)}';

  String get _screenProtectionKey => _screenProtectionKeyFor(widget.chatId);

  bool get _canCallPeer =>
      !_isSavedChat &&
      !_isSystemChat &&
      !_isReadOnlySystemChat &&
      !_isBot &&
      !_isPeerDeleted &&
      !_isBlockedByMe &&
      _canSendMessages;

  bool get _isComposerBlockedByPeerState =>
      _isReadOnlySystemChat ||
      _isPeerDeleted ||
      _isBlockedByMe ||
      !_canSendMessages;

  bool _isEphemeralMessage(Message m) =>
      m.isViewOnce || m.isBurned || m.ttlSeconds > 0;

  void _syncScreenProtection() {
    unawaited(
      ScreenProtectionService.instance.sync(
        _screenProtectionKey,
        _hasProtectedContent,
      ),
    );
  }

  void _consumePendingCrossChatReply() {
    if (!mounted || !_isSameAccountSession) return;
    final pending = PrivateChatScreen._takePendingCrossChatReply(
      widget.chatId,
      expectedOwnerUserId: _ownerAccountId,
    );
    if (pending == null) return;
    setState(() {
      _replyToMessage = pending.message;
      _replyToChatId = pending.fromChatId;
      _replyToChatName = pending.fromChatName;
      _isQuote = false;
      _quoteText = null;
      _quoteOffset = 0;
      _quoteLength = 0;
    });
    _inputFocusNode.requestFocus();
  }

  void _onNotificationSettingsChanged() {
    if (!mounted) return;
    final muted = NotificationSettingsProvider.instance.isChatMuted(
      widget.chatId,
      chatType: _chatType,
    );
    if (muted != _isMuted) {
      setState(() => _isMuted = muted);
    }
  }

  void _onPrivacyProviderChanged() {
    if (!mounted || !_isSameAccountSession) return;
    final peerId = _otherUserId ?? widget.otherUserId;
    if (peerId == null || peerId.isEmpty || _isSavedChat || _isSystemChat) {
      return;
    }
    final provider = _boundPrivacyProvider;
    if (provider == null || !provider.hasLoadedBlocked) return;
    final blocked = provider.blockedUsers.any((u) => u.userId == peerId);
    if (blocked != _isBlockedByMe) {
      ProfileInstantCache.instance.setUserBlocked(peerId, blocked);
      setState(() {
        _isBlockedByMe = blocked;
        if (!blocked) {
          _canSendMessages = !_isPeerDeleted;
        }
      });
      if (blocked) {
        _stopMyTyping();
        _stopRecordingActionBroadcast();
      } else {
        final targetChatId = widget.chatId;
        final epoch = _chatSessionEpoch;
        unawaited(
          ChatService.getChat(targetChatId)
              .then((res) {
                if (_isStaleChatSession(targetChatId, epoch)) return;
                _applyChatDetailsResult(res);
              })
              .catchError((_) {}),
        );
      }
    }
  }

  void _onGlobalBlockEvent(WebSocketEvent event) {
    if (!mounted || !_isSameAccountSession) return;
    final isBlockEvent = event.type == WebSocketEventType.userBlocked ||
        event.rawType.toLowerCase() == 'user_blocked';
    final isUnblockEvent = event.type == WebSocketEventType.userUnblocked ||
        event.rawType.toLowerCase() == 'user_unblocked';
    if (!isBlockEvent && !isUnblockEvent) return;
    final peerId = _otherUserId ?? widget.otherUserId;
    if (peerId == null || peerId.isEmpty || _isSavedChat || _isSystemChat) {
      return;
    }
    final targetId = (event.data['blocked_user_id'] ??
            event.data['target_user_id'] ??
            event.data['user_id'])
        ?.toString();
    final actorId = (event.data['blocker_id'] ??
            event.data['actor_id'] ??
            event.data['by_user_id'])
        ?.toString();
    // Honor Telegram plausible deniability: only reflect our own block/unblock state.
    if (actorId != null &&
        actorId.isNotEmpty &&
        _currentUserId != null &&
        actorId != _currentUserId) {
      return;
    }
    if (targetId == peerId) {
      final nextBlocked = isBlockEvent;
      ProfileInstantCache.instance.setUserBlocked(peerId, nextBlocked);
      if (_isBlockedByMe != nextBlocked) {
        setState(() {
          _isBlockedByMe = nextBlocked;
          if (!nextBlocked) {
            _canSendMessages = !_isPeerDeleted;
          }
        });
        if (nextBlocked) {
          _stopMyTyping();
          _stopRecordingActionBroadcast();
        } else {
          final targetChatId = widget.chatId;
          final epoch = _chatSessionEpoch;
          unawaited(
            ChatService.getChat(targetChatId)
                .then((res) {
                  if (_isStaleChatSession(targetChatId, epoch)) return;
                  _applyChatDetailsResult(res);
                })
                .catchError((_) {}),
          );
        }
      }
    }
  }

  void _onPeerProfileUpdated(WebSocketEvent event) {
    if (!mounted || !_isSameAccountSession || _isSavedChat || _isSystemChat) {
      return;
    }
    final peerId = _otherUserId ?? widget.otherUserId;
    final userId = event.data['user_id']?.toString();
    if (peerId == null ||
        peerId.isEmpty ||
        userId == null ||
        userId != peerId) {
      return;
    }
    final hasDeletedKey = event.data.containsKey('is_deleted');
    final nextDeleted = event.data['is_deleted'] == true;
    final nextDisplayName = event.data['display_name']?.toString().trim();
    final nextUsername = event.data['username']?.toString().trim();
    final hasAvatarKey = event.data.containsKey('avatar_url');
    final rawAvatar = event.data['avatar_url']?.toString();

    setState(() {
      if (hasDeletedKey) {
        _isPeerDeleted = nextDeleted;
        if (nextDeleted) {
          _canSendMessages = false;
          _isOtherUserOnline = false;
          _otherUserLastSeen = null;
          _otherUserLastSeenStatus =
              event.data['last_seen_status']?.toString() ?? 'long_time_ago';
        } else {
          _canSendMessages = !_isBlockedByMe;
        }
      }
      if (nextDisplayName != null && nextDisplayName.isNotEmpty) {
        _chatName = nextDisplayName;
      }
      if (event.data.containsKey('username')) {
        _otherUsername =
            (nextUsername != null && nextUsername.isNotEmpty)
                ? nextUsername
                : null;
      }
      if (hasAvatarKey) {
        _chatAvatar = (rawAvatar != null && rawAvatar.isNotEmpty)
            ? (getValidAvatarUrl(rawAvatar) ?? rawAvatar)
            : null;
      }
    });
    if (_isComposerBlockedByPeerState) {
      _stopMyTyping();
      _stopRecordingActionBroadcast();
    }
    if (hasDeletedKey) {
      final targetChatId = widget.chatId;
      final epoch = _chatSessionEpoch;
      unawaited(
        ChatService.getChat(targetChatId)
            .then((res) {
              if (_isStaleChatSession(targetChatId, epoch)) return;
              _applyChatDetailsResult(res);
            })
            .catchError((_) {}),
      );
    }
  }

  int _scheduledCount = 0;
  StagedForwardPayload? _stagedForward;
  int _slowmodeRemainingSeconds = 0;
  Timer? _slowmodeTimer;
  bool _showEmojiPanel = false;
  bool _isKeyboardRising = false;
  bool _isKeyboardFalling = false;
  double _keyboardHeight = 280.0; // Better default height for most devices
  double _lastBottomInset = 0;
  Timer? _transitionTimer;
  late final AnimationController _emojiPanelController;
  late final Animation<double> _emojiPanelAnimation;
  late ChatStickerInputTarget _stickerInputTarget;
  final List<MessageEntity> _pendingCustomEmojiEntities = [];
  final Map<String, Map<String, int>> _messageReactions = {}; // msgId → {emoji → count}
  final Map<String, Set<String>> _myReactions = {}; // msgId → Set<emoji>
  final Map<String, Map<String, List<ReactionUser>>> _messageReactionUsers = {};
  final Map<String, Map<String, ReactionCustomMeta>> _messageReactionCustomMeta = {};
  Offset? _lastDoubleTapGlobalPosition;
  final ValueNotifier<bool> _showScrollDownFabNotifier = ValueNotifier<bool>(false);
  double _lastScrollOffset = 0;
  double _accumulatedScrollDown = 0;
  double _accumulatedScrollUp = 0;
  final List<String> _jumpHistory = [];
  bool _isProgrammaticJump = false;
  bool _isDetachedHistoryWindow = false;
  bool _hasMoreNewerMessages = false;
  bool _isLoadingNewer = false;
  List<Message> _detachedLatestBackup = [];
  bool _detachedBackupHasMoreOlder = true;

  // Unread messages tracking
  String?
      _firstUnreadMessageId; // ID of the oldest unread message (divider anchor)
  int _unreadCount = 0; // Number of unread messages in this chat
  bool _hasScrolledToUnread =
      false; // Whether we've scrolled to the unread area
  bool _showUnreadDivider =
      false; // Show unread divider (persists until user leaves chat)
  final Set<String> _pendingMarkRead =
      {}; // Messages queued to be marked as read (debounced)
  Timer? _markReadTimer; // Debounce timer for batch mark-as-read
  bool _isMarkingRead = false; // Prevent concurrent mark-as-read calls
  bool _forceFlushReadAfterCurrent = false;

  // WebSocket & Realtime
  final WebSocketService _wsService = WebSocketService();
  ChatSubscription? _chatSubscription;
  StreamSubscription<MediaSendEvent>? _mediaSendSub;
  bool _isTyping = false;
  String _typingAction = 'typing';
  Timer? _typingTimer;
  Timer? _recordingActionTimer;
  // ignore: unused_field
  String? _typingUserId;
  String? _watchingEmoji;
  Timer? _watchingEmojiTimer;

  // File attachment
  final FileService _fileService = FileService();
  final ImagePicker _imagePicker = ImagePicker();
  final List<File> _attachedFiles = [];
  final List<String> _attachedFileNames = [];
  final ValueNotifier<double> _uploadProgressNotifier = ValueNotifier<double>(0.0);
  double get _uploadProgress => _uploadProgressNotifier.value;
  bool _isUploading = false;

  List<FeedItem> _feedItems = [];
  int _firstUnreadFeedIndex = -1;
  final GlobalKey _unreadSeparatorKey = GlobalKey();
  final Map<String, GlobalKey> _dateSeparatorKeys = {};
  final GlobalKey _stickyDateSlotKey = GlobalKey();
  final ValueNotifier<StickyDateState> _stickyDateStateNotifier =
      ValueNotifier<StickyDateState>(StickyDateState.empty);
  List<({DateTime day, DateTime sampleDt, int newestIdx, int oldestIdx})>
      _daySpans = [];
  bool _stickyDatePostFrameScheduled = false;
  double _newestMessageHeight = 150.0;

  GlobalKey _dateSeparatorKeyFor(DateTime day, Message primaryMessage) {
    final stableId = (primaryMessage.localId != null &&
            primaryMessage.localId!.isNotEmpty)
        ? primaryMessage.localId!
        : primaryMessage.id;
    return _dateSeparatorKeys.putIfAbsent(
      '${day.millisecondsSinceEpoch}_$stableId',
      () => GlobalKey(),
    );
  }

  GlobalKey _dateSeparatorKeyForFeedIndex(DateTime day, int feedIndex) {
    if (feedIndex < 0 || feedIndex >= _feedItems.length) {
      return _dateSeparatorKeys.putIfAbsent(
        '${day.millisecondsSinceEpoch}',
        () => GlobalKey(),
      );
    }
    final item = _feedItems[feedIndex];
    final msg = item is FeedAlbumItem
        ? item.album.primaryMessage
        : (item as FeedSingleItem).message;
    return _dateSeparatorKeyFor(day, msg);
  }

  void _updateFeedItems() {
    _feedItems = groupMessagesIntoFeedItems(_messages, isReversed: true);
    if (_showUnreadDivider && _firstUnreadMessageId != null) {
      _firstUnreadFeedIndex = _feedItems.indexWhere((item) =>
          item.id == _firstUnreadMessageId ||
          (item is FeedAlbumItem &&
              item.album.items.any((ai) => ai.id == _firstUnreadMessageId)));
    } else {
      _firstUnreadFeedIndex = -1;
    }

    final spans =
        <({DateTime day, DateTime sampleDt, int newestIdx, int oldestIdx})>[];
    for (int i = 0; i < _feedItems.length; i++) {
      final (dt, day) = _resolveDates(_feedItems[i].createdAt);
      if (spans.isEmpty || spans.last.day != day) {
        spans.add((day: day, sampleDt: dt, newestIdx: i, oldestIdx: i));
      } else {
        final prev = spans.removeLast();
        spans.add((
          day: prev.day,
          sampleDt: prev.sampleDt,
          newestIdx: prev.newestIdx,
          oldestIdx: i,
        ));
      }
    }
    for (final span in spans) {
      _dateSeparatorKeyForFeedIndex(span.day, span.oldestIdx);
    }
    _daySpans = spans;

    _pruneMessageKeys();
    _scheduleStickyDateUpdate();

    _isSyncingSearch = true;
    try {
      _searchController.updateLoadedMessages(_messages);
    } finally {
      _isSyncingSearch = false;
    }

    _isSyncingOutbox = true;
    try {
      _outboxController.syncFailedMessages(_messages);
    } finally {
      _isSyncingOutbox = false;
    }

    if (!_isSavedChat &&
        !_isSystemChat &&
        !_translateController.isUnavailable &&
        _messages.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _maybeScheduleLanguageDetection();
        if (_translateController.autoTranslateEnabled &&
            !_translateController.showOriginal) {
          _maybeRequestAutoTranslation();
        }
      });
    }
  }

  void _pruneMessageKeys() {
    if (_messageKeys.length > _messages.length * 2 + 200) {
      final activeIds = <String>{
        for (final m in _messages) m.id,
        for (final m in _messages)
          if (m.localId != null && m.localId!.isNotEmpty) m.localId!,
      };
      _messageKeys.removeWhere((id, _) => !activeIds.contains(id));
    }
  }

  GlobalKey _obtainPrimaryMessageKey(Message message) {
    final hasLocalId = message.localId != null && message.localId!.isNotEmpty;
    if (hasLocalId &&
        message.localId != message.id &&
        _messageKeys.containsKey(message.localId!)) {
      final promoted = _messageKeys.remove(message.localId!)!;
      _messageKeys[message.id] = promoted;
      return promoted;
    }
    return _messageKeys.putIfAbsent(message.id, () => GlobalKey());
  }

  GlobalKey? _resolveFeedMessageKey(String? messageId) {
    if (messageId == null || messageId.isEmpty) return null;
    final idx = _findFeedIndexForMessage(messageId);
    if (idx >= 0 && idx < _feedItems.length) {
      return _messageKeys[_feedItems[idx].id];
    }
    return _messageKeys[messageId];
  }

  bool _isVideoFile(String filePath) {
    final clean = filePath.split('?').first.toLowerCase();
    return clean.endsWith('.mp4') ||
        clean.endsWith('.mov') ||
        clean.endsWith('.avi') ||
        clean.endsWith('.mkv') ||
        clean.endsWith('.webm');
  }

  bool _isImageFile(String filePath) {
    final clean = filePath.split('?').first.toLowerCase();
    return clean.endsWith('.jpg') ||
        clean.endsWith('.jpeg') ||
        clean.endsWith('.png') ||
        clean.endsWith('.webp') ||
        clean.endsWith('.heic') ||
        clean.endsWith('.gif') ||
        clean.endsWith('.bmp');
  }

  // Reply / Quote state
  Message? _replyToMessage;     // Message being replied to
  bool _isQuote = false;        // Whether this is a quote (partial text)
  String? _quoteText;           // Selected text for quote
  int _quoteOffset = 0;         // Offset of quote in original message
  int _quoteLength = 0;         // Length of quoted fragment
  String? _replyToChatId;
  String? _replyToChatName;
  String? _highlightMessageId;  // Message ID to highlight (scroll-to)
  Timer? _highlightTimer;       // Timer to clear highlight

  // Editing state
  bool _isEditing = false;
  String? _editingMessageId;
  bool _editingHasMedia = false;

  // Draft lifecycle state
  String get _draftKey => widget.chatId;
  bool _suppressDraftSave = false;
  String _lastControllerDraftText = '';
  List<MessageEntity> _lastControllerDraftEntities = const [];
  String? _lastSyncedRemoteDraftText;
  String? _pendingDraftReplyId;
  StreamSubscription<({String chatId, ChatDraft? draft})>? _draftRemoteSub;
  ({
    String text,
    List<MessageEntity> entities,
    Message? replyTo,
    bool isQuote,
    String? quoteText,
    int quoteOffset,
    int quoteLength,
    String? replyToChatId,
    String? replyToChatName,
  })? _stashedDraftBeforeEdit;

  // Wave 2B DM & Saved Messages Parity state
  int _autoDeleteSeconds = 0;
  ChatAppearanceConfig? _chatAppearance;
  final Map<String, TranslationResult> _translationsByMsgId = {};
  final Set<String> _translatingMsgIds = {};
  String? _activeLiveLocationMessageId;
  Timer? _liveLocationTimer;
  DateTime? _liveLocationExpiresAt;
  List<SavedTagItem> _savedTags = [];
  String? _selectedSavedTag;
  bool _isSavedPeersMode = false;
  List<SavedPeerItem> _savedPeers = [];
  String? _selectedSavedPeerKey;
  String? _selectedSavedPeerName;

  // Multi-message selection & desktop LMB drag state
  final Set<String> _selectedMessageIds = {};
  bool get _isSelectionMode => _selectedMessageIds.isNotEmpty;
  int? _dragSelectStartIndex;
  bool _dragSelectTargetState = true;
  Set<String> _dragSelectBaselineIds = {};
  bool _isLmbDraggingMessages = false;
  bool _isLmbDirectTextSelecting = false;
  Offset? _lmbDownGlobalPos;
  int? _lmbDownFeedIndex;
  Message? _lmbDownMessage;
  GlobalKey? _lmbDownKey;
  bool _lmbDownIsMe = false;
  bool _lmbDownInsideBubble = false;
  bool _lmbDownInsideText = false;

  // Mobile touch fast-scroll & tap-outside dismissal state
  Offset? _touchDownPos;
  Duration? _touchDownTime;
  Offset? _lastTouchPos;
  Duration? _lastTouchTime;
  double _touchVelocityY = 0.0;
  bool _dismissedOnCurrentTouch = false;
  bool _touchDownInsideBubble = false;

  // GlobalKeys for messages to allow precise scrolling
  final Map<String, GlobalKey> _messageKeys = {};
  final GlobalKey _inputKey = GlobalKey();
  double _inputHeight = 90.0;

  // Video Note («Кружочки») & Voice Note («Голосовые сообщения») unified state
  final VideoNoteRecorderService _videoRecorderService = VideoNoteRecorderService();
  final VoiceNoteRecorderService _voiceRecorderService = VoiceNoteRecorderService();
  late final ChatMediaRecordingController _recordingController;
  bool _lastScreenVoiceRec = false;
  bool _lastScreenVideoRec = false;
  bool get _isVideoRecording => _recordingController.isVideoActive;
  bool get _isVoiceRecording => _recordingController.isVoiceActive;

  // Пагинация
  bool _hasMoreMessages = true;
  bool _isLoadingMore = false;
  UnreadCountProvider? _unreadCountProvider;
  String? _registeredTileId;
  String? _lastActiveTileId;

  // UX-F3 Modular Controllers & DM Parity UX State
  final PrivateChatSearchController _searchController =
      PrivateChatSearchController();
  final PrivateChatOutboxController _outboxController =
      PrivateChatOutboxController();
  final PrivateChatTranslateController _translateController =
      PrivateChatTranslateController();
  final TextEditingController _inlineSearchController =
      TextEditingController();
  final FocusNode _inlineSearchFocusNode = FocusNode();
  final Map<String, String> _transcripts = <String, String>{};
  final Map<String, String> _transcriptLanguages = <String, String>{};
  final Set<String> _transcribingIds = <String>{};
  int? _mutualGroupsCount;
  bool _isMutualGroupsLoading = false;
  bool _nonContactBannerDismissed = false;
  bool _isNonContactActionBusy = false;
  String? _loadedNonContactPeerKey;
  bool _isDraggingFiles = false;
  bool _dropAsDocumentZone = false;
  final GlobalKey _topBannersKey = GlobalKey();
  double _measuredTopBannersHeight = 0.0;
  String _lastTopBannersSig = '';
  bool _topBannersMeasureScheduled = false;
  bool _isResettingControllers = false;
  bool _isSyncingOutbox = false;
  bool _isSyncingSearch = false;

  bool get _isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  bool get _isHumanDm =>
      !_isSavedChat &&
      !_isSystemChat &&
      !_isBot &&
      _otherUserId != null &&
      _otherUserId!.isNotEmpty;

  bool get _isPeerInContacts =>
      _isHumanDm && ContactsService.isContactSync(_otherUserId);

  bool get _shouldShowNonContactBanner =>
      _isHumanDm &&
      !_isPeerDeleted &&
      !_isBlockedByMe &&
      !_nonContactBannerDismissed &&
      !_isPeerInContacts;

  void _onRecordingControllerChanged() {
    final vActive = _recordingController.isVoiceActive;
    final vidActive = _recordingController.isVideoActive;
    if (vActive != _lastScreenVoiceRec || vidActive != _lastScreenVideoRec) {
      _lastScreenVoiceRec = vActive;
      _lastScreenVideoRec = vidActive;
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _onModularControllerChanged() {
    if (!mounted ||
        _isResettingControllers ||
        _isSyncingOutbox ||
        _isSyncingSearch) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  void _resetModularControllers({
    required String chatId,
    required int epoch,
    required String? userId,
    required String targetLang,
  }) {
    _isResettingControllers = true;
    try {
      _searchController.resetForChat(
        chatId: chatId,
        accountEpoch: epoch,
        currentUserId: userId,
      );
      _outboxController.resetForSession(
        chatId: chatId,
        accountEpoch: epoch,
        ownerUserId: userId,
      );
      _outboxController.bindExecutor(_retryMessageWithResult);
      _inlineSearchController.clear();
      _transcripts.clear();
      _transcriptLanguages.clear();
      _transcribingIds.clear();
      _mutualGroupsCount = null;
      _isMutualGroupsLoading = _isHumanDm;
      _nonContactBannerDismissed = false;
      _isNonContactActionBusy = false;
      _loadedNonContactPeerKey = null;
      _isDraggingFiles = false;
      _dropAsDocumentZone = false;
      _measuredTopBannersHeight = 0.0;
      _lastTopBannersSig = '';
    } finally {
      _isResettingControllers = false;
    }
    unawaited(_initTranslateControllerForSession(targetLang));
    unawaited(TranscriptCacheService.instance.init(userId: userId));
    unawaited(_loadNonContactMetadata());
  }

  Future<void> _initTranslateControllerForSession(String targetLang) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final userId = _currentUserId;
    await _translateController.initForSession(
      chatId: targetChatId,
      targetLang: targetLang,
      userId: userId,
      accountEpoch: epoch,
    );
    if (_isStaleChatSession(targetChatId, epoch)) return;
    _maybeScheduleLanguageDetection();
    _maybeRequestAutoTranslation();
  }

  void _maybeScheduleLanguageDetection() {
    if (!mounted ||
        _isSavedChat ||
        _isSystemChat ||
        _translateController.isUnavailable ||
        _messages.isEmpty) {
      return;
    }
    _translateController.scheduleLanguageDetection(_messages);
  }

  void _onTranslationSettingsChanged() {
    if (!mounted) return;
    final uiLang = Localizations.maybeLocaleOf(context)?.languageCode;
    _translateController.onSettingsChanged(activeUiLang: uiLang);
    _maybeScheduleLanguageDetection();
    if (_translateController.autoTranslateEnabled &&
        !_translateController.showOriginal) {
      _maybeRequestAutoTranslation();
    }
    setState(() {});
  }

  Future<void> _selectTranslateTargetLanguage() async {
    final uiLang =
        Localizations.maybeLocaleOf(context)?.languageCode ?? _translateController.uiLang;
    final picked = await showTranslateTargetLanguageSheet(
      context,
      currentTargetLang: _translateController.targetLang,
      uiLocale: uiLang,
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    _translateController.setTargetLang(picked);
    if (!_translateController.autoTranslateEnabled) {
      await _translateController.setAutoTranslateEnabled(true);
    }
    if (!mounted || _isStaleChatSession(widget.chatId, _chatSessionEpoch)) return;
    _maybeScheduleLanguageDetection();
    _maybeRequestAutoTranslation();
  }

  void _maybeRequestAutoTranslation() {
    if (!mounted ||
        _isSavedChat ||
        _isSystemChat ||
        !_translateController.autoTranslateEnabled ||
        _translateController.showOriginal ||
        _translateController.isUnavailable ||
        _messages.isEmpty) {
      return;
    }
    unawaited(_translateController.requestBatchTranslation(_messages));
  }

  Future<void> _loadNonContactMetadata() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final peerId = _otherUserId?.trim() ?? '';
    final uid = _currentUserId?.trim() ?? '';

    if (!_isHumanDm || peerId.isEmpty) {
      if (_mutualGroupsCount != null ||
          _isMutualGroupsLoading ||
          _nonContactBannerDismissed) {
        if (mounted) {
          setState(() {
            _mutualGroupsCount = null;
            _isMutualGroupsLoading = false;
            _nonContactBannerDismissed = false;
          });
        }
      }
      return;
    }

    final cacheKey = '$uid:$peerId:$targetChatId';
    if (_loadedNonContactPeerKey == cacheKey) return;
    _loadedNonContactPeerKey = cacheKey;

    if (mounted) {
      setState(() => _isMutualGroupsLoading = true);
    } else {
      _isMutualGroupsLoading = true;
    }

    final dismissedKey = uid.isNotEmpty
        ? 'user_${uid}_dismissed_non_contact_$peerId'
        : 'device_dismissed_non_contact_$peerId';

    bool dismissed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      dismissed = prefs.getBool(dismissedKey) ?? false;
    } catch (_) {}

    if (_isStaleChatSession(targetChatId, epoch)) return;
    if (dismissed != _nonContactBannerDismissed && mounted) {
      setState(() => _nonContactBannerDismissed = dismissed);
    }

    final groups = await DmParityService.getCommonGroups(peerId);
    if (_isStaleChatSession(targetChatId, epoch)) return;
    if (mounted) {
      setState(() {
        _mutualGroupsCount = groups.length;
        _isMutualGroupsLoading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _recordingController = ChatMediaRecordingController(
      voiceRecorder: _voiceRecorderService,
      videoRecorder: _videoRecorderService,
      onSendVoice: (res) async {
        _stopRecordingActionBroadcast();
        await _sendVoiceMessage(res);
      },
      onSendVoiceAsText: (text) async {
        _stopRecordingActionBroadcast();
        await _sendMessage(cleanText: text);
      },
      onSendVideo: (file) async {
        _stopRecordingActionBroadcast();
        await _sendRoundVideoMessage(file);
      },
      onVoiceTooShort: () {
        _stopRecordingActionBroadcast();
        if (!mounted) return;
        HapticFeedback.selectionClick();
        GlassToastService().show(
          context,
          context.l10n.translate('chat_voice_too_short'),
          duration: const Duration(seconds: 2),
        );
      },
      onVideoTooShort: _onVideoRecordingTooShort,
      onCancelled: _stopRecordingActionBroadcast,
    )..addListener(_onRecordingControllerChanged);
    final activeDbUid = AppDatabase.activeUserId;
    _ownerAccountId = activeDbUid.isNotEmpty
        ? activeDbUid
        : AccountManager().currentAccount?.userId;
    _ownerCacheEpoch = ChatInstantCache.instance.accountEpoch;
    _emojiPanelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _emojiPanelAnimation = CurvedAnimation(
      parent: _emojiPanelController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    if (widget.otherUserOnline != null) {
      _isOtherUserOnline = widget.otherUserOnline!;
    }
    if (widget.otherUserLastSeen != null) {
      _otherUserLastSeen = widget.otherUserLastSeen;
    }
    if (widget.otherUserLastSeenStatus != null &&
        widget.otherUserLastSeenStatus!.isNotEmpty) {
      _otherUserLastSeenStatus = widget.otherUserLastSeenStatus;
    }
    if (widget.initialReplyMessage != null) {
      _replyToMessage = widget.initialReplyMessage;
      _replyToChatId = widget.initialReplyChatId;
      _replyToChatName = widget.initialReplyChatName;
    } else {
      final pendingCrossReply = PrivateChatScreen._takePendingCrossChatReply(
        widget.chatId,
        expectedOwnerUserId: _ownerAccountId,
      );
      if (pendingCrossReply != null) {
        _replyToMessage = pendingCrossReply.message;
        _replyToChatId = pendingCrossReply.fromChatId;
        _replyToChatName = pendingCrossReply.fromChatName;
      }
    }
    PrivateChatScreen._pendingCrossChatReplyRevision
        .addListener(_consumePendingCrossChatReply);

    _currentUserId = AccountManager().currentAccount?.userId;
    _unreadCountProvider = UnreadCountProvider.activeInstance;
    final instant = ChatInstantCache.instance.getSync(widget.chatId);
    final bool inferredSystemFromArgs = widget.initialChatType == 'system' ||
        instant?.chatDetails?.chatType == 'system' ||
        instant?.chat?.chatType == 'system';
    final bool inferredSavedFromArgs = !inferredSystemFromArgs &&
        (widget.initialChatType == 'saved' ||
            widget.chatId.startsWith('saved_') ||
            instant?.chat?.chatType == 'saved' ||
            instant?.chatDetails?.chatType == 'saved' ||
            (widget.otherUserId == null &&
                (widget.otherUserName == 'Избранное' ||
                    widget.otherUserName == 'Saved Messages' ||
                    widget.otherUserName == 'chat_saved_messages')));
    _chatType = inferredSystemFromArgs
        ? 'system'
        : (inferredSavedFromArgs
            ? 'saved'
            : (instant?.chatDetails?.chatType ??
                instant?.chat?.chatType ??
                'private'));
    _otherUserId =
        widget.otherUserId ?? instant?.chat?.otherUserId ?? _otherUserId;
    if (_otherUserLastSeenStatus == null &&
        instant?.chat?.lastSeenStatus != null) {
      _otherUserLastSeenStatus = instant!.chat!.lastSeenStatus;
    }
    final livePresence = PresenceStore.instance.get(_otherUserId);
    if (livePresence != null) {
      _isOtherUserOnline = livePresence.isOnline;
      _otherUserLastSeen = livePresence.lastSeenUtc;
      _otherUserLastSeenStatus = livePresence.lastSeenStatus;
    }
    PresenceStore.instance.addListener(_onPresenceStoreChanged);
    _chatName = (instant?.chatDetails?.name.isNotEmpty == true)
        ? instant!.chatDetails!.name
        : (instant?.chat?.name.isNotEmpty == true
            ? instant!.chat!.name
            : (widget.otherUserName ?? _chatName));
    _chatAvatar = instant?.chatDetails?.avatarUrl ??
        instant?.chat?.avatarUrl ??
        widget.otherUserAvatar ??
        _chatAvatar;
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    _otherUsername = instant?.username ?? instant?.chat?.username;
    _isMuted = NotificationSettingsProvider.instance.isChatMuted(
          widget.chatId,
          chatType: _chatType,
        ) ||
        ProfileInstantCache.instance.isChatMutedSync(widget.chatId);
    _keyboardHeight =
        instant?.keyboardHeight ?? ChatInstantCache.instance.globalKeyboardHeight;
    if (instant?.inputHeight != null) {
      _inputHeight = instant!.inputHeight!;
    }
    _chatAppearance =
        (instant?.appearance == null || instant!.appearance!.isEmpty)
            ? null
            : instant.appearance;
    _hasProtectedContent = instant?.hasProtectedContent ?? false;
    _isPeerDeleted = instant?.chatDetails?.otherUserIsDeleted ??
        instant?.chat?.otherUserIsDeleted ??
        instant?.otherUserIsDeleted ??
        false;
    final bool? cachedBlockedByMe = instant?.chatDetails?.isBlockedByMe ??
        instant?.chat?.isBlockedByMe ??
        instant?.isBlockedByMe;
    _isBlockedByMe = cachedBlockedByMe ??
        (!_isSavedChat &&
            !_isSystemChat &&
            _otherUserId != null &&
            _otherUserId!.isNotEmpty &&
            ProfileInstantCache.instance.isUserBlockedSync(_otherUserId!));
    _canSendMessages = instant?.chatDetails?.canSendMessages ??
        instant?.chat?.canSendMessages ??
        instant?.canSendMessages ??
        true;
    _syncScreenProtection();
    _screenshotSub = ScreenProtectionService.instance.onScreenshotTaken.listen((_) {
      if (!mounted) return;
      if (_isSavedChat || _isSystemChat || widget.chatId.isEmpty) return;
      if (!_isAppResumed || !_isTileVisible) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      unawaited(DmParityService.reportScreenshot(widget.chatId));
    });
    _wsService.subscribe(WebSocketEventType.userBlocked, _onGlobalBlockEvent);
    _wsService.subscribe(WebSocketEventType.userUnblocked, _onGlobalBlockEvent);
    _wsService.subscribe(
      WebSocketEventType.userProfileUpdated,
      _onPeerProfileUpdated,
    );
    NotificationSettingsProvider.instance
        .addListener(_onNotificationSettingsChanged);
    _autoDeleteSeconds = instant?.messageAutoDeleteTime ?? 0;
    final instantPinned = instant?.effectivePinnedMessage;
    if (instantPinned != null) {
      _pinnedMessage = instantPinned;
      _pinnedMessages = instant?.pinnedMessages ?? [instantPinned];
    }

    final unameLower = (_otherUsername ?? '').toLowerCase();
    final dnameLower = _chatName.toLowerCase();
    _isBot = (instant?.isBot ?? false) ||
        (instant?.chat?.isBot ?? false) ||
        unameLower == 'botmother' ||
        dnameLower == 'botmother' ||
        unameLower == 'walt' ||
        dnameLower == 'walt' ||
        unameLower.endsWith('bot');
    _isVerified = _isSystemChat ||
        (instant?.isVerified ?? false) ||
        (instant?.chat?.isVerified ?? false) ||
        unameLower == 'botmother' ||
        unameLower == 'walt';
    if (_otherUserId != null && _otherUserId!.isNotEmpty) {
      final cachedBot =
          BotService.getCachedBotInfo(_otherUserId!, chatId: widget.chatId);
      if (cachedBot != null) {
        _botInfo = cachedBot;
        _isBot = true;
        if (cachedBot.isVerified) {
          _isVerified = true;
        }
      }
    }
    _stableHeroTag = _chatType == 'saved'
        ? 'self'
        : (_isSystemChat
            ? 'system_${widget.chatId}'
            : ((_otherUserId != null && _otherUserId!.isNotEmpty)
                ? _otherUserId!
                : 'chat_${widget.chatId}'));

    _searchController.addListener(_onModularControllerChanged);
    _outboxController.addListener(_onModularControllerChanged);
    _translateController.addListener(_onModularControllerChanged);
    SettingsService()
        .translateEntireChatsNotifier
        .addListener(_onTranslationSettingsChanged);
    SettingsService()
        .doNotTranslateLanguagesNotifier
        .addListener(_onTranslationSettingsChanged);
    SettingsService()
        .showTranslateButtonNotifier
        .addListener(_onTranslationSettingsChanged);
    _resetModularControllers(
      chatId: widget.chatId,
      epoch: _chatSessionEpoch,
      userId: _currentUserId,
      targetLang: WidgetsBinding.instance.platformDispatcher.locale.languageCode,
    );

    if (instant != null && instant.hasMessages) {
      _messages.addAll(instant.messages!);
      for (final m in _messages) {
        if (m.reactions.isNotEmpty) {
          _messageReactions[m.id] = Map<String, int>.from(m.reactions);
        }
        if (m.myReactions.isNotEmpty) {
          _myReactions[m.id] = Set<String>.from(m.myReactions);
        }
      }
      _isLoading = false;
      _hasMoreMessages = _messages.length >= 35;
      _seedLocalUnreadDividerIfNeeded();
      _updateFeedItems();
      _scheduleViewportUnreadCapture();
    }
    WidgetsBinding.instance.addObserver(this);
    _initWebSocket();
    _mediaSendSub = MediaSendCoordinator.instance.events.listen(
      _onMediaSendEvent,
    );
    // Start loading messages and unread state immediately so the unread divider
    // and read-tracking become ready without waiting for route transition settle.
    unawaited(_loadData());
    _entrySettleTimer = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      if (_otherUserId != null && _otherUserId!.isNotEmpty) {
        ProfileInstantCache.instance.prefetchUser(
          _otherUserId!,
          chatId: widget.chatId,
        );
      }
      ProfileInstantCache.instance.prefetchSharedContent(widget.chatId);
      unawaited(_loadInlineDirectoryBots());
    });
    _scrollController.addListener(_onScroll);
    _inputFocusNode.addListener(_onFocusChanged);
    TilingLayoutController.instance.addListener(_onTilingLayoutChanged);
    HardwareKeyboard.instance.addHandler(_handleGlobalDesktopKeyEvent);

    // Restore draft if exists
    final draft = DraftService().getDraft(_draftKey);
    if (draft != null && draft.isNotEmpty) {
      _suppressDraftSave = true;
      _textController.loadMessage(draft.text, draft.entities);
      _lastControllerDraftText = _textController.cleanText;
      _lastControllerDraftEntities =
          List<MessageEntity>.from(_textController.entities);
      _lastSyncedRemoteDraftText = draft.text;
      _suppressDraftSave = false;
      if (_replyToMessage == null &&
          draft.replyToMessageId != null &&
          draft.replyToMessageId!.isNotEmpty) {
        _pendingDraftReplyId = draft.replyToMessageId;
      }
      if (draft.quoteText != null && draft.quoteText!.isNotEmpty) {
        _isQuote = draft.isQuote;
        _quoteText = draft.quoteText;
        _quoteOffset = draft.quoteOffset;
        _quoteLength = draft.quoteLength;
      }
      _resolvePendingDraftReply();
    }
    _draftRemoteSub = DraftService().remoteUpdatesStream.listen((event) {
      if (event.chatId == _draftKey) {
        _applyRemoteDraft(event.draft);
      }
    });
    _textController.addListener(_onControllerDraftSync);
    DeepLinkService.pendingInlinePrefill.addListener(
      _onPendingInlinePrefillChanged,
    );
    final pendingPrefill = DeepLinkService.consumeInlinePrefill(widget.chatId);
    final initialInlineText =
        (pendingPrefill != null && pendingPrefill.isNotEmpty)
            ? pendingPrefill
            : (draft != null &&
                    BotService.parseInlineBotInput(draft.text) != null
                ? draft.text
                : null);
    if (initialInlineText != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _insertInlineQueryText(initialInlineText);
      });
    }

    // Connect continuous media playback (voice + video notes) with coordinator
    MediaPlaybackCoordinator.instance.registerChat(
      widget.chatId,
      _buildChatPlaybackCallbacks(widget.chatId, _chatSessionEpoch),
    );
    ProximityAudioService.instance.registerOpenChat(
      widget.chatId,
      onRaiseToListenFirstUnplayed: _onRaiseToListenFirstUnplayed,
    );
    _stickerInputTarget = ChatStickerInputTarget(
      chatId: widget.chatId,
      chatTitle: widget.otherUserName,
      avatarUrl: widget.otherUserAvatar,
      onInsertEmoji: _insertEmojiText,
      onBackspace: _handleBackspace,
      onInsertCustomEmoji: _insertCustomEmojiItem,
      onSendSticker: _sendStickerMessage,
      onSendGif: _sendGifMessage,
    );
    StickerService.instance.registerInputTarget(_stickerInputTarget);

    // Notify provider that this chat is open (only when tile is visible)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _unreadCountProvider = context.read<UnreadCountProvider>();
      } catch (_) {}
      _isTileVisible = TileViewportScope.isTileVisibleOf(context);
      _setChatActiveInNotifications(_isTileVisible);
      if (_isTileVisible) {
        NotificationService().cancelChatNotifications(widget.chatId, chatTitle: widget.otherUserName);
      }
      if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
        final activeTileId = TilingLayoutController.instance.activeTileId;
        if (_registeredTileId == null || activeTileId == _registeredTileId) {
          _inputFocusNode.requestFocus();
          final len = _textController.text.length;
          _textController.selection = TextSelection.collapsed(offset: len);
        }
      }
    });
  }

  ChatPlaybackCallbacks _buildChatPlaybackCallbacks(
    String targetChatId,
    int epoch,
  ) {
    return ChatPlaybackCallbacks(
      onScrollToMessage: (id) => _scrollToMessage(id),
      onPlayNext: _playNextMediaNote,
      onBuildPlaylist: (id) => _buildPlaylistFrom(id),
      onMessageListenedLocally: (messageId, listenedAt) {
        if (_isStaleChatSession(targetChatId, epoch)) return;
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == messageId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              isListened: true,
              listenedAt: _messages[idx].listenedAt ?? listenedAt,
            );
            _updateFeedItems();
          }
        });
      },
    );
  }

  bool _isTileVisible = true;
  bool _isAppResumed =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool _isInitialPositionReady = false;
  bool _isRegisteredAsActive = false;
  int _unreadReactionsCount = 0;
  final Set<String> _unreadReactionMessageIds = <String>{};
  final Set<String> _pendingMarkReactionsRead = <String>{};
  Timer? _markReactionsReadTimer;
  bool _isMarkingReactionsRead = false;
  bool _forceFlushReactionsReadAfterCurrent = false;
  bool _isJumpingToReaction = false;
  int _readRetryToken = 0;
  int _reactionReadRetryToken = 0;
  bool _unreadDividerSeededLocally = false;
  final Set<String> _observedVisibleUnreadIds = <String>{};
  bool _hasObservedForegroundViewport = false;
  bool _viewportSweepScheduled = false;
  bool _viewportSweepQueueIfReady = false;
  late final String _detectorScopeId =
      'dm_${widget.chatId}_${identityHashCode(this)}';

  bool get _canActivelyRead =>
      _isInitialPositionReady &&
      _isTileVisible &&
      _isAppResumed &&
      !_isProgrammaticJump;

  bool _isIncomingMessage(Message m) =>
      _isReadOnlySystemChat ||
      (_currentUserId != null &&
          _currentUserId!.isNotEmpty &&
          m.senderId != _currentUserId);

  int _knownUnreadCountForQuickClose() {
    final providerCount = _unreadCountProvider?.getCount(widget.chatId) ??
        UnreadCountProvider.activeInstance?.getCount(widget.chatId) ??
        0;
    final localCount = _unreadCount > 0 ? _unreadCount : 0;
    return math.max(providerCount, localCount);
  }

  bool _seedLocalUnreadDividerIfNeeded() {
    if (_showUnreadDivider || _messages.isEmpty) return false;
    if (!_isReadOnlySystemChat &&
        (_currentUserId == null || _currentUserId!.isEmpty)) {
      return false;
    }
    final knownUnread = _unreadCountProvider?.getCount(widget.chatId) ??
        UnreadCountProvider.activeInstance?.getCount(widget.chatId) ??
        0;
    if (knownUnread <= 0) return false;
    final firstUnread = resolveLocalFirstUnreadMessageId<Message>(
      messagesOldestFirst: _messages.reversed.toList(),
      knownUnreadCount: knownUnread,
      isIncoming: _isIncomingMessage,
      isUnread: (m) => !m.isRead,
      idOf: (m) => m.id,
    );
    if (firstUnread == null) return false;
    _unreadCount = knownUnread;
    _firstUnreadMessageId = firstUnread;
    _showUnreadDivider = true;
    _unreadDividerSeededLocally = true;
    return true;
  }

  void _onMessageVisibilityObserved(String messageId, bool isVisible) {
    if (isVisible) {
      if (_isTileVisible && _isAppResumed) {
        _hasObservedForegroundViewport = true;
      }
      _observedVisibleUnreadIds.add(messageId);
    } else {
      _observedVisibleUnreadIds.remove(messageId);
    }
  }

  List<String> _captureViewportVisibleUnreadIds({bool queueIfReady = false}) {
    if (!mounted || !_scrollController.hasClients || _feedItems.isEmpty) {
      return const [];
    }
    if (!_isReadOnlySystemChat &&
        (_currentUserId == null || _currentUserId!.isEmpty)) {
      return const [];
    }
    if (_isTileVisible && _isAppResumed) {
      _hasObservedForegroundViewport = true;
    }

    final candidates = <({String id, GlobalKey? key})>[];
    final albumExtraIds = <String, List<String>>{};
    for (final item in _feedItems) {
      if (item is FeedAlbumItem) {
        final primary = item.album.primaryMessage;
        if (!_isIncomingMessage(primary) || item.album.isRead) continue;
        final unreadIds = item.album.items
            .where((ai) => !ai.message.isRead)
            .map((ai) => ai.id)
            .toList();
        if (unreadIds.isEmpty) continue;
        final repId = unreadIds.last;
        candidates.add((id: repId, key: _messageKeys[item.id]));
        albumExtraIds[repId] = unreadIds;
      } else if (item is FeedSingleItem) {
        final m = item.message;
        if (!_isIncomingMessage(m) || m.isRead) continue;
        candidates.add((id: m.id, key: _messageKeys[item.id]));
      }
    }
    if (candidates.isEmpty) {
      _observedVisibleUnreadIds.clear();
      return const [];
    }

    final visibleRepIds = collectVisibleMessageIds(
      scrollController: _scrollController,
      candidates: candidates,
    );
    final resolvedVisible = <String>[];
    for (final repId in visibleRepIds) {
      final extras = albumExtraIds[repId];
      if (extras != null) {
        resolvedVisible.addAll(extras);
      } else {
        resolvedVisible.add(repId);
      }
    }

    _observedVisibleUnreadIds
      ..clear()
      ..addAll(resolvedVisible);

    if (queueIfReady && _canActivelyRead && resolvedVisible.isNotEmpty) {
      for (final id in resolvedVisible) {
        _onMessageVisible(id);
      }
    }
    return resolvedVisible;
  }

  void _scheduleViewportUnreadCapture({bool queueIfReady = false}) {
    if (queueIfReady) {
      _viewportSweepQueueIfReady = true;
    }
    if (_viewportSweepScheduled || !mounted) return;
    _viewportSweepScheduled = true;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportSweepScheduled = false;
      final shouldQueue = _viewportSweepQueueIfReady;
      _viewportSweepQueueIfReady = false;
      if (!mounted) return;
      _captureViewportVisibleUnreadIds(queueIfReady: shouldQueue);
    });
  }

  void _flushVisibleUnreadOnExitOrPause() {
    if (!_isSameAccountSession) {
      _markReadTimer?.cancel();
      return;
    }
    if (mounted && _scrollController.hasClients) {
      final live = _captureViewportVisibleUnreadIds(queueIfReady: false);
      if (live.isNotEmpty) {
        _observedVisibleUnreadIds.addAll(live);
      }
    }

    final stillUnreadObserved = _observedVisibleUnreadIds.where((id) {
      final idx = _messages.indexWhere((m) => m.id == id);
      if (idx == -1) return true;
      final m = _messages[idx];
      return _isIncomingMessage(m) && !m.isRead;
    }).toList();

    final toFlush = selectQuickCloseUnreadIdsToFlush(
      visibleUnreadIds: stillUnreadObserved,
      isInitialPositionReady: _isInitialPositionReady,
      knownUnreadCount: _knownUnreadCountForQuickClose(),
      canReadBeforeReady: _hasObservedForegroundViewport &&
          _isTileVisible &&
          _isAppResumed &&
          !_isDetachedHistoryWindow &&
          widget.initialMessageId == null,
    );
    if (toFlush.isNotEmpty) {
      _pendingMarkRead.addAll(toFlush);
    }

    final providerMarked =
        (_unreadCountProvider ?? UnreadCountProvider.activeInstance)
                ?.isMarkedUnread(widget.chatId) ??
            false;
    if (providerMarked &&
        _hasObservedForegroundViewport &&
        _isTileVisible &&
        _isAppResumed &&
        _knownUnreadCountForQuickClose() == 0) {
      unawaited(_autoUnmarkManualUnreadIfNeeded());
    }

    _markReadTimer?.cancel();
    unawaited(_flushMarkRead(force: true));
  }

  void _clearUnreadDividerState() {
    _showUnreadDivider = false;
    _firstUnreadMessageId = null;
    _firstUnreadFeedIndex = -1;
    _unreadDividerSeededLocally = false;
  }

  void _advanceFirstUnreadAnchorIfNeeded(Set<String> removedIds) {
    if (_firstUnreadMessageId == null ||
        !removedIds.contains(_firstUnreadMessageId)) {
      return;
    }
    String? nextAnchor;
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      final isIncoming = _isReadOnlySystemChat || m.senderId != _currentUserId;
      if (isIncoming && !m.isRead) {
        nextAnchor = m.id;
        break;
      }
    }
    _firstUnreadMessageId = nextAnchor;
    if (nextAnchor == null) {
      _showUnreadDivider = false;
      _firstUnreadFeedIndex = -1;
    }
  }

  String? _findNewestNumericMessageId() {
    for (final m in _messages) {
      final id = int.tryParse(m.id);
      if (id != null && id > 0) return m.id;
    }
    return null;
  }

  Future<void> _autoUnmarkManualUnreadIfNeeded({
    bool forceFromServer = false,
  }) async {
    if (!_isSameAccountSession || !_isTileVisible || !_isAppResumed) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final providerMarked =
        _unreadCountProvider?.isMarkedUnread(targetChatId) ?? false;
    if (!forceFromServer && !providerMarked && _unreadCount != -1) return;
    _unreadCountProvider?.clear(targetChatId);
    try {
      await AppDatabase().updateUnreadCount(targetChatId, 0);
    } catch (_) {}
    if (!_isSameAccountSession) return;
    if (!_isStaleChatSession(targetChatId, epoch) && _unreadCount == -1) {
      setState(() => _unreadCount = 0);
    }
    unawaited(ChatService.unmarkChatUnread(targetChatId));
  }

  void _setChatActiveInNotifications(bool active, {String? chatIdOverride}) {
    final targetChatId = chatIdOverride ?? widget.chatId;
    if (active == _isRegisteredAsActive && chatIdOverride == null) return;
    _isRegisteredAsActive = active;
    if (active) {
      if (_unreadCountProvider != null) {
        _unreadCountProvider!.openChat(targetChatId);
      } else {
        NotificationService().addActiveChat(targetChatId);
      }
    } else {
      if (_unreadCountProvider != null) {
        _unreadCountProvider!.closeChat(targetChatId);
      } else {
        NotificationService().removeActiveChat(targetChatId);
      }
    }
  }

  Future<void> _refreshUnreadReactionIds() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final res = await GroupsChannelsParityService.getUnreadReactions(
        targetChatId,
      );
      if (_isStaleChatSession(targetChatId, epoch) || !res.success) return;
      final nextIds = res.messageIds
          .where((id) => !_pendingMarkReactionsRead.contains(id))
          .toSet();
      final changed = nextIds.length != _unreadReactionMessageIds.length ||
          !_unreadReactionMessageIds.containsAll(nextIds) ||
          res.count != _unreadReactionsCount;
      if (changed) {
        setState(() {
          _unreadReactionMessageIds
            ..clear()
            ..addAll(nextIds);
          _unreadReactionsCount = res.count;
        });
      }
    } catch (_) {}
  }

  void _onReactionMessageVisible(String messageId) {
    if (!_canActivelyRead || !_unreadReactionMessageIds.contains(messageId)) {
      return;
    }
    if (_pendingMarkReactionsRead.contains(messageId)) return;
    _pendingMarkReactionsRead.add(messageId);
    _markReactionsReadTimer?.cancel();
    _markReactionsReadTimer = Timer(
      const Duration(milliseconds: 350),
      _flushMarkReactionsRead,
    );
  }

  Future<void> _flushMarkReactionsRead({bool force = false}) async {
    if (!_isSameAccountSession ||
        (!force && (!_isTileVisible || !_isAppResumed)) ||
        _pendingMarkReactionsRead.isEmpty) {
      return;
    }
    if (_isMarkingReactionsRead) {
      if (force) {
        _forceFlushReactionsReadAfterCurrent = true;
      }
      return;
    }
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _isMarkingReactionsRead = true;
    _forceFlushReactionsReadAfterCurrent = false;
    final idsToMark = _pendingMarkReactionsRead.toList();
    _pendingMarkReactionsRead.clear();
    bool succeeded = false;
    try {
      final remaining = await GroupsChannelsParityService.markUnreadReactionsRead(
        targetChatId,
        messageIds: idsToMark,
      );
      if (!_isSameAccountSession) return;
      if (remaining != null) {
        succeeded = true;
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            _unreadReactionMessageIds.removeAll(idsToMark);
            _unreadReactionsCount = remaining;
          });
        }
      } else if (!_isStaleChatSession(targetChatId, epoch)) {
        // Re-queue failed reaction reads so they retry on next reconnect/resume/scroll
        _pendingMarkReactionsRead.addAll(idsToMark);
      }
    } catch (_) {
      if (_isSameAccountSession && !_isStaleChatSession(targetChatId, epoch)) {
        _pendingMarkReactionsRead.addAll(idsToMark);
      }
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isMarkingReactionsRead = false;
        final drainForced = _forceFlushReactionsReadAfterCurrent;
        _forceFlushReactionsReadAfterCurrent = false;
        // Only auto-drain IDs queued during this flight when the request succeeded
        // (avoid infinite retry storm while offline or unauthorized).
        if (!_isSameAccountSession) {
          _pendingMarkReactionsRead.clear();
        } else if (succeeded && _pendingMarkReactionsRead.isNotEmpty) {
          if (!_isStaleChatSession(targetChatId, epoch) &&
              ((_isTileVisible && _isAppResumed) || drainForced)) {
            _markReactionsReadTimer?.cancel();
            if (drainForced && !(_isTileVisible && _isAppResumed)) {
              unawaited(_flushMarkReactionsRead(force: true));
            } else {
              _markReactionsReadTimer = Timer(
                const Duration(milliseconds: 400),
                () {
                  if (!_isStaleChatSession(targetChatId, epoch)) {
                    unawaited(_flushMarkReactionsRead());
                  }
                },
              );
            }
          } else if (!mounted &&
              _isSameAccountSession &&
              widget.chatId == targetChatId) {
            final remIds = _pendingMarkReactionsRead.toList();
            _pendingMarkReactionsRead.clear();
            unawaited(
              GroupsChannelsParityService.markUnreadReactionsRead(
                targetChatId,
                messageIds: remIds,
              ),
            );
          }
        }
      }
    }
  }

  void _onUnreadBadgesUpdated(WebSocketEvent event) {
    if (!mounted) return;
    if (!event.data.containsKey('unread_reactions_count')) return;
    final rawReacts = event.data['unread_reactions_count'];
    final nextReacts = math.max(
      0,
      rawReacts is num
          ? rawReacts.toInt()
          : (int.tryParse(rawReacts?.toString() ?? '') ?? _unreadReactionsCount),
    );
    if (nextReacts == 0) {
      _pendingMarkReactionsRead.clear();
      _markReactionsReadTimer?.cancel();
    }
    final bool reactedUp = nextReacts > _unreadReactionsCount;
    if (nextReacts != _unreadReactionsCount ||
        (nextReacts == 0 && _unreadReactionMessageIds.isNotEmpty)) {
      setState(() {
        _unreadReactionsCount = nextReacts;
        if (nextReacts == 0) {
          _unreadReactionMessageIds.clear();
        } else if (reactedUp) {
          _reactionReadRetryToken++;
        }
      });
    }
    if (nextReacts > 0) {
      unawaited(_refreshUnreadReactionIds());
    }
  }

  Future<void> _jumpToNextUnreadReaction() async {
    if (_isJumpingToReaction) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _isJumpingToReaction = true;
    try {
      final res = await GroupsChannelsParityService.getUnreadReactions(
        targetChatId,
      );
      if (_isStaleChatSession(targetChatId, epoch) || !res.success) return;
      if (res.messageIds.isEmpty) {
        setState(() {
          _unreadReactionsCount = res.count;
          _unreadReactionMessageIds.clear();
        });
        return;
      }
      final targetId = res.messageIds.first;
      await _scrollToMessage(targetId);
      if (_isStaleChatSession(targetChatId, epoch)) return;
      final loadedTarget = _messages.any((m) => m.id == targetId);
      if (!loadedTarget) return;
      final remaining =
          await GroupsChannelsParityService.markUnreadReactionsRead(
        targetChatId,
        messageIds: [targetId],
      );
      if (!_isStaleChatSession(targetChatId, epoch) && remaining != null) {
        setState(() {
          _unreadReactionMessageIds.remove(targetId);
          _pendingMarkReactionsRead.remove(targetId);
          _unreadReactionsCount = remaining;
        });
      }
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isJumpingToReaction = false;
      }
    }
  }

  Future<void> _markAllReactionsRead() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _pendingMarkReactionsRead.clear();
    _markReactionsReadTimer?.cancel();
    final remaining = await GroupsChannelsParityService.markUnreadReactionsRead(
      targetChatId,
    );
    if (!_isStaleChatSession(targetChatId, epoch) && remaining != null) {
      setState(() {
        _unreadReactionMessageIds.clear();
        _unreadReactionsCount = remaining;
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    try {
      _unreadCountProvider = context.read<UnreadCountProvider>();
    } catch (_) {}
    final visible = TileViewportScope.isTileVisibleOf(context);
    if (visible != _isTileVisible) {
      if (!visible) {
        // Flush any visible/seen reads before hiding the tile, and stop timers
        _flushVisibleUnreadOnExitOrPause();
        _markReactionsReadTimer?.cancel();
        if (_pendingMarkReactionsRead.isNotEmpty) {
          unawaited(_flushMarkReactionsRead(force: true));
        }
      }
      _isTileVisible = visible;
      _setChatActiveInNotifications(visible);
      if (visible) {
        NotificationService().cancelChatNotifications(
          widget.chatId,
          chatTitle: widget.otherUserName,
        );
        if (_isInitialPositionReady && _isAppResumed) {
          unawaited(_autoUnmarkManualUnreadIfNeeded());
          _scheduleViewportUnreadCapture(queueIfReady: true);
          if (_pendingMarkRead.isNotEmpty) {
            unawaited(_flushMarkRead());
          }
          if (_pendingMarkReactionsRead.isNotEmpty) {
            unawaited(_flushMarkReactionsRead());
          } else if (_unreadReactionsCount > 0 &&
              _unreadReactionMessageIds.isEmpty) {
            unawaited(_refreshUnreadReactionIds());
          }
          _readRetryToken++;
          _reactionReadRetryToken++;
        }
      }
    }
    final tileId = TileViewportScope.maybeTileIdOf(context);
    if (tileId != _registeredTileId) {
      if (_registeredTileId != null) {
        TilingLayoutController.instance.unregisterTileBackHandler(
          _registeredTileId!,
          _handleTileBack,
        );
        TilingLayoutController.instance.unregisterTileJumpToMessageHandler(
          _registeredTileId!,
          _handleTileJumpToMessage,
        );
      }
      _registeredTileId = tileId;
      _lastActiveTileId = TilingLayoutController.instance.activeTileId;
      if (tileId != null) {
        TilingLayoutController.instance.registerTileBackHandler(
          tileId,
          _handleTileBack,
        );
        TilingLayoutController.instance.registerTileJumpToMessageHandler(
          tileId,
          widget.chatId,
          _handleTileJumpToMessage,
        );
      }
    }
    PrivacySettingsProvider? privacyProvider;
    try {
      privacyProvider = context.read<PrivacySettingsProvider>();
    } catch (_) {}
    if (privacyProvider != _boundPrivacyProvider) {
      _boundPrivacyProvider?.removeListener(_onPrivacyProviderChanged);
      _boundPrivacyProvider = privacyProvider;
      _boundPrivacyProvider?.addListener(_onPrivacyProviderChanged);
      _onPrivacyProviderChanged();
    }
    final localeLang = Localizations.maybeLocaleOf(context)?.languageCode;
    if (localeLang != null &&
        localeLang.isNotEmpty &&
        localeLang.toLowerCase() != _translateController.uiLang) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_initTranslateControllerForSession(localeLang));
      });
    }
  }

  @override
  void didUpdateWidget(covariant PrivateChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chatId != oldWidget.chatId) {
      // Invalidate any in-flight async work belonging to the previous chat session.
      _chatSessionEpoch++;
      // Safely transition all chat-scoped subscriptions, caches, and protection locks
      final wasActiveInNotifications = _isRegisteredAsActive;
      if (wasActiveInNotifications) {
        _setChatActiveInNotifications(false, chatIdOverride: oldWidget.chatId);
      }
      unawaited(
        ScreenProtectionService.instance
            .release(_screenProtectionKeyFor(oldWidget.chatId)),
      );
      if (!_isEditing && _isSameAccountSession) {
        DraftService().flushDraft(oldWidget.chatId);
      }
      _stopMyTyping(chatIdOverride: oldWidget.chatId);
      _stopRecordingActionBroadcast(chatIdOverride: oldWidget.chatId);
      unawaited(_recordingController.resetForChatSwitch());
      _lastScreenVoiceRec = false;
      _lastScreenVideoRec = false;
      _isVoicePointerDown = false;
      _pendingVoiceDragOffset = null;
      _isVideoPointerDown = false;
      _pendingVideoDragOffset = null;
      _typingTimer?.cancel();
      _typingTimer = null;
      _watchingEmojiTimer?.cancel();
      _watchingEmojiTimer = null;
      _slowmodeTimer?.cancel();
      _slowmodeTimer = null;
      _syncDebounceTimer?.cancel();
      _syncDebounceTimer = null;
      _entrySettleTimer?.cancel();
      _entrySettleTimer = null;
      _liveLocationTimer?.cancel();
      _liveLocationTimer = null;
      _activeLiveLocationMessageId = null;
      _liveLocationExpiresAt = null;
      _markReadTimer?.cancel();
      _markReadTimer = null;
      _pendingMarkRead.clear();
      _isMarkingRead = false;
      _forceFlushReadAfterCurrent = false;
      _markReactionsReadTimer?.cancel();
      _markReactionsReadTimer = null;
      _pendingMarkReactionsRead.clear();
      _isMarkingReactionsRead = false;
      _forceFlushReactionsReadAfterCurrent = false;
      _isJumpingToReaction = false;
      _hasScrolledToUnread = false;
      _isProgrammaticJump = false;
      _highlightTimer?.cancel();
      _highlightTimer = null;
      _highlightMessageId = null;
      _isInitialPositionReady = false;
      _hasObservedForegroundViewport = false;
      _observedVisibleUnreadIds.clear();
      _messageKeys.clear();
      _isLoadingMore = false;
      _isLoadingNewer = false;
      _isSyncing = false;
      _isSending = false;
      _isUploading = false;
      _uploadProgressNotifier.value = 0.0;
      _inlineQueryController.clear();
      _chatSubscription?.cancel();
      _chatSubscription = null;
      StickerService.instance.unregisterInputTarget(_stickerInputTarget);
      MediaPlaybackCoordinator.instance.unregisterChat(oldWidget.chatId);
      ProximityAudioService.instance.unregisterOpenChat(oldWidget.chatId);
      if (_registeredTileId != null) {
        TilingLayoutController.instance.registerTileJumpToMessageHandler(
          _registeredTileId!,
          widget.chatId,
          _handleTileJumpToMessage,
        );
      }

      final instant = ChatInstantCache.instance.getSync(widget.chatId);
      final nextDraft = DraftService().getDraft(widget.chatId);
      _suppressDraftSave = true;
      try {
        _textController.clear();
        _lastControllerDraftText = '';
        _lastControllerDraftEntities = const [];
        _lastSyncedRemoteDraftText = null;
        _pendingDraftReplyId = null;
        _stashedDraftBeforeEdit = null;
        _pendingCustomEmojiEntities.clear();

        bool restoredIsQuote = false;
        String? restoredQuoteText;
        int restoredQuoteOffset = 0;
        int restoredQuoteLength = 0;
        if (nextDraft != null && nextDraft.isNotEmpty) {
          _textController.loadMessage(nextDraft.text, nextDraft.entities);
          _lastControllerDraftText = _textController.cleanText;
          _lastControllerDraftEntities =
              List<MessageEntity>.from(_textController.entities);
          _lastSyncedRemoteDraftText = nextDraft.text;
          if (nextDraft.replyToMessageId != null &&
              nextDraft.replyToMessageId!.isNotEmpty) {
            _pendingDraftReplyId = nextDraft.replyToMessageId;
          }
          if (nextDraft.quoteText != null && nextDraft.quoteText!.isNotEmpty) {
            restoredIsQuote = nextDraft.isQuote;
            restoredQuoteText = nextDraft.quoteText;
            restoredQuoteOffset = nextDraft.quoteOffset;
            restoredQuoteLength = nextDraft.quoteLength;
          }
        }

        final nextPinned = instant?.effectivePinnedMessage;
        setState(() {
          _messages.clear();
          _messageReactions.clear();
          _myReactions.clear();
          _messageReactionUsers.clear();
          _messageReactionCustomMeta.clear();
          _detachedLatestBackup = [];
          _isDetachedHistoryWindow = false;
          _hasMoreNewerMessages = false;
          _hasMoreMessages = instant == null ||
              !instant.hasMessages ||
              instant.messages!.length >= 35;
          _pinnedMessage = nextPinned;
          _pinnedMessages = nextPinned != null
              ? (instant?.pinnedMessages != null &&
                      instant!.pinnedMessages!.isNotEmpty
                  ? List<Message>.from(instant.pinnedMessages!)
                  : [nextPinned])
              : [];
          _currentPinnedIndex = 0;
          _selectedMessageIds.clear();
          _replyToMessage = null;
          _replyToChatId = null;
          _replyToChatName = null;
          _isQuote = restoredIsQuote;
          _quoteText = restoredQuoteText;
          _quoteOffset = restoredQuoteOffset;
          _quoteLength = restoredQuoteLength;
          _isEditing = false;
          _editingMessageId = null;
          _editingHasMedia = false;
          _attachedFiles.clear();
          _attachedFileNames.clear();
          _stagedForward = null;
          _activeMentionQuery = null;
          _isBotCommandsOpen = false;
          _isReplyKeyboardOpen = false;
          _isTyping = false;
          _typingAction = 'typing';
          _typingUserId = null;
          _watchingEmoji = null;
          _isUnblocking = false;
          _scheduledCount = 0;
          _slowmodeRemainingSeconds = 0;
          _selectedSavedTag = null;
          _selectedSavedPeerKey = null;
          _selectedSavedPeerName = null;
          _isSavedPeersMode = false;
          _savedTags = [];
          _savedPeers = [];
          _unreadCount = 0;
          _clearUnreadDividerState();
          _unreadReactionsCount = 0;
          _unreadReactionMessageIds.clear();
          _translationsByMsgId.clear();
          _translatingMsgIds.clear();
          _jumpHistory.clear();
          _chatName = instant?.chatDetails?.name ??
              instant?.chat?.name ??
              widget.otherUserName ??
              '';
          _chatAvatar = instant?.chatDetails?.avatarUrl ??
              instant?.chat?.avatarUrl ??
              widget.otherUserAvatar;
          _otherUserId = widget.otherUserId ?? instant?.chat?.otherUserId;
          _otherUsername = instant?.username ?? instant?.chat?.username;
          final livePresence = PresenceStore.instance.get(_otherUserId);
          _isOtherUserOnline =
              livePresence?.isOnline ?? widget.otherUserOnline ?? false;
          _otherUserLastSeen =
              livePresence?.lastSeenUtc ?? widget.otherUserLastSeen;
          _otherUserLastSeenStatus = livePresence?.lastSeenStatus ??
              widget.otherUserLastSeenStatus ??
              instant?.chat?.lastSeenStatus;
          _chatType = widget.initialChatType ??
              instant?.chatDetails?.chatType ??
              instant?.chat?.chatType ??
              'private';
          _isMuted = NotificationSettingsProvider.instance.isChatMuted(
                widget.chatId,
                chatType: _chatType,
              ) ||
              ProfileInstantCache.instance.isChatMutedSync(widget.chatId);
          final unameLower = (_otherUsername ?? '').toLowerCase();
          final dnameLower = _chatName.toLowerCase();
          _isBot = (instant?.isBot ?? false) ||
              (instant?.chat?.isBot ?? false) ||
              unameLower == 'botmother' ||
              dnameLower == 'botmother' ||
              unameLower == 'walt' ||
              dnameLower == 'walt' ||
              unameLower.endsWith('bot');
          _isVerified = _isSystemChat ||
              (instant?.isVerified ?? false) ||
              (instant?.chat?.isVerified ?? false) ||
              unameLower == 'botmother' ||
              unameLower == 'walt';
          _botInfo = null;
          if (_otherUserId != null && _otherUserId!.isNotEmpty) {
            final cachedBot = BotService.getCachedBotInfo(
              _otherUserId!,
              chatId: widget.chatId,
            );
            if (cachedBot != null) {
              _botInfo = cachedBot;
              _isBot = true;
              if (cachedBot.isVerified) {
                _isVerified = true;
              }
            }
          }
          _hasProtectedContent = instant?.hasProtectedContent ?? false;
          _isPeerDeleted = instant?.chatDetails?.otherUserIsDeleted ??
              instant?.chat?.otherUserIsDeleted ??
              instant?.otherUserIsDeleted ??
              false;
          final bool? cachedBlockedByMe = instant?.chatDetails?.isBlockedByMe ??
              instant?.chat?.isBlockedByMe ??
              instant?.isBlockedByMe;
          _isBlockedByMe = cachedBlockedByMe ??
              (!_isSavedChat &&
                  !_isSystemChat &&
                  _otherUserId != null &&
                  _otherUserId!.isNotEmpty &&
                  ProfileInstantCache.instance
                      .isUserBlockedSync(_otherUserId!));
          _canSendMessages = instant?.chatDetails?.canSendMessages ??
              instant?.chat?.canSendMessages ??
              instant?.canSendMessages ??
              true;
          _chatAppearance =
              (instant?.appearance == null || instant!.appearance!.isEmpty)
                  ? null
                  : instant.appearance;
          _autoDeleteSeconds = instant?.messageAutoDeleteTime ?? 0;
          _isLoading = instant == null || !instant.hasMessages;
          if (instant != null && instant.hasMessages) {
            _messages.addAll(instant.messages!);
            for (final m in _messages) {
              if (m.reactions.isNotEmpty) {
                _messageReactions[m.id] = Map<String, int>.from(m.reactions);
              }
              if (m.myReactions.isNotEmpty) {
                _myReactions[m.id] = Set<String>.from(m.myReactions);
              }
            }
          }
          _resetModularControllers(
            chatId: widget.chatId,
            epoch: _chatSessionEpoch,
            userId: _currentUserId,
            targetLang:
                Localizations.maybeLocaleOf(context)?.languageCode ?? 'ru',
          );
          _updateFeedItems();
        });
      } finally {
        _suppressDraftSave = false;
      }
      _lastScrollOffset = 0;
      _accumulatedScrollDown = 0;
      _accumulatedScrollUp = 0;
      if (_scrollController.hasClients) {
        _isProgrammaticJump = true;
        try {
          _scrollController.jumpTo(0);
        } finally {
          _isProgrammaticJump = false;
        }
      }
      _showScrollDownFabNotifier.value = false;
      _stickyDateStateNotifier.value = StickyDateState.empty;
      _resolvePendingDraftReply();
      if (wasActiveInNotifications || _isTileVisible) {
        _setChatActiveInNotifications(true, chatIdOverride: widget.chatId);
      }
      _syncScreenProtection();
      _initWebSocket();
      MediaPlaybackCoordinator.instance.registerChat(
        widget.chatId,
        _buildChatPlaybackCallbacks(widget.chatId, _chatSessionEpoch),
      );
      ProximityAudioService.instance.registerOpenChat(
        widget.chatId,
        onRaiseToListenFirstUnplayed: _onRaiseToListenFirstUnplayed,
      );
      _stickerInputTarget = ChatStickerInputTarget(
        chatId: widget.chatId,
        chatTitle: _chatName.isNotEmpty ? _chatName : widget.otherUserName,
        avatarUrl: _chatAvatar ?? widget.otherUserAvatar,
        onInsertEmoji: _insertEmojiText,
        onBackspace: _handleBackspace,
        onInsertCustomEmoji: _insertCustomEmojiItem,
        onSendSticker: _sendStickerMessage,
        onSendGif: _sendGifMessage,
      );
      StickerService.instance.registerInputTarget(_stickerInputTarget);
      _consumePendingCrossChatReply();
      unawaited(_loadData());
      return;
    }
    final nextId = widget.initialMessageId?.trim();
    final prevId = oldWidget.initialMessageId?.trim();
    if (nextId != null && nextId.isNotEmpty && nextId != prevId) {
      unawaited(_scrollToMessage(nextId));
    }
  }

  Future<void> _handleTileJumpToMessage(String messageId) async {
    final cleanId = messageId.trim();
    if (!mounted || cleanId.isEmpty) return;
    await _scrollToMessage(cleanId);
  }

  void _onTilingLayoutChanged() {
    if (!mounted) return;
    final activeId = TilingLayoutController.instance.activeTileId;
    if (activeId != _lastActiveTileId) {
      final wasActive = _lastActiveTileId == _registeredTileId;
      _lastActiveTileId = activeId;
      if (!wasActive &&
          _registeredTileId != null &&
          activeId == _registeredTileId &&
          !kIsWeb &&
          !Platform.isAndroid &&
          !Platform.isIOS) {
        StickerService.instance.registerInputTarget(_stickerInputTarget);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !_isSelectionMode &&
              !_isVoiceRecording &&
              !_isVideoRecording &&
              !MessageContextMenuService().isShowing) {
            _inputFocusNode.requestFocus();
          }
        });
      }
    }
  }

  void _openInlineSearch() {
    if (!_searchController.isActive) {
      _searchController.open();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchController.isActive) {
        _inlineSearchFocusNode.requestFocus();
      }
    });
  }

  void _closeInlineSearch() {
    _inlineSearchController.clear();
    _searchController.close();
    if (_inlineSearchFocusNode.hasFocus) {
      _inlineSearchFocusNode.unfocus();
    }
  }

  void _toggleInlineSearch() {
    if (_searchController.isActive) {
      if (_inlineSearchFocusNode.hasFocus) {
        _closeInlineSearch();
      } else {
        _inlineSearchFocusNode.requestFocus();
      }
    } else {
      _openInlineSearch();
    }
  }

  void _jumpToActiveSearchMatch() {
    final matchId = _searchController.currentMatchId;
    if (matchId == null || matchId.isEmpty) return;
    _pushCurrentPositionToJumpHistory();
    unawaited(_scrollToMessage(matchId, highlight: true));
  }

  Future<bool> _tryPasteClipboardMedia({
    required String targetChatId,
    required int epoch,
  }) async {
    if (!_isDesktopPlatform || _isComposerBlockedByPeerState) return false;
    try {
      final filePaths = await Pasteboard.files();
      if (_isStaleChatSession(targetChatId, epoch)) return true;
      final existingFiles = filePaths
          .map((path) => File(path))
          .where((f) => f.path.isNotEmpty && f.existsSync())
          .toList();
      if (existingFiles.isNotEmpty) {
        await _openMediaSendScreen(existingFiles);
        return true;
      }
    } catch (_) {}

    try {
      final imageBytes = await Pasteboard.image;
      if (_isStaleChatSession(targetChatId, epoch)) return true;
      if (imageBytes != null && imageBytes.isNotEmpty) {
        final tempDir = await getTemporaryDirectory();
        final outPath = p.join(
          tempDir.path,
          'theaver_paste_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        final imgFile = File(outPath);
        await imgFile.writeAsBytes(imageBytes, flush: true);
        if (!_isStaleChatSession(targetChatId, epoch)) {
          await _openMediaSendScreen([imgFile], initialAsDocument: false);
        }
        return true;
      }
    } catch (_) {}

    return false;
  }

  Future<void> _pasteMediaIfAvailableOnDesktop() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    await _tryPasteClipboardMedia(
      targetChatId: targetChatId,
      epoch: epoch,
    );
  }

  Future<void> _handleDesktopPaste() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final handledMedia = await _tryPasteClipboardMedia(
      targetChatId: targetChatId,
      epoch: epoch,
    );
    if (handledMedia || _isStaleChatSession(targetChatId, epoch)) return;

    _inputFocusNode.requestFocus();
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (_isStaleChatSession(targetChatId, epoch) ||
          data?.text == null ||
          data!.text!.isEmpty) {
        return;
      }
      final text = _textController.text;
      final sel = _textController.selection;
      final start = sel.isValid ? sel.start : text.length;
      final end = sel.isValid ? sel.end : text.length;
      final newText = text.replaceRange(start, end, data.text!);
      _textController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start + data.text!.length),
      );
    } catch (_) {}
  }

  bool _handleGlobalDesktopKeyEvent(KeyEvent event) {
    if (kIsWeb || Platform.isAndroid || Platform.isIOS) return false;
    if (!mounted || event is! KeyDownEvent) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (_registeredTileId != null) {
      final activeTileId = TilingLayoutController.instance.activeTileId;
      if (activeTileId != _registeredTileId) {
        return false;
      }
    }

    final hw = HardwareKeyboard.instance;
    final isCtrlOrMeta = hw.isControlPressed || hw.isMetaPressed;
    final isAlt = hw.isAltPressed;

    if (isCtrlOrMeta &&
        !isAlt &&
        (event.logicalKey == LogicalKeyboardKey.keyF ||
            event.physicalKey == PhysicalKeyboardKey.keyF)) {
      _toggleInlineSearch();
      return true;
    }

    if (!isCtrlOrMeta &&
        !isAlt &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      if (_searchController.isActive) {
        _closeInlineSearch();
        return true;
      }
      if (_handleTileBack()) {
        return true;
      }
    }

    if (_inputFocusNode.hasFocus) {
      if (isCtrlOrMeta &&
          !isAlt &&
          (event.logicalKey == LogicalKeyboardKey.keyV ||
              event.physicalKey == PhysicalKeyboardKey.keyV)) {
        unawaited(_pasteMediaIfAvailableOnDesktop());
      }
      return false;
    }

    if (_isSelectionMode ||
        _isVoiceRecording ||
        _isVideoRecording ||
        MessageContextMenuService().isShowing) {
      return false;
    }

    final primaryFocus = FocusManager.instance.primaryFocus;
    final focusCtx = primaryFocus?.context;
    if (focusCtx != null) {
      if (focusCtx.widget is EditableText ||
          focusCtx.findAncestorWidgetOfExactType<EditableText>() != null ||
          focusCtx.findAncestorWidgetOfExactType<TextField>() != null) {
        return false;
      }
    }

    if (!isCtrlOrMeta &&
        !isAlt &&
        !hw.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        _textController.text.isEmpty &&
        !_isEditing &&
        _replyToMessage == null &&
        !_isComposerBlockedByPeerState) {
      _editLastOwnMessage();
      return true;
    }

    if (isCtrlOrMeta &&
        !isAlt &&
        (event.logicalKey == LogicalKeyboardKey.keyV ||
            event.physicalKey == PhysicalKeyboardKey.keyV)) {
      unawaited(_handleDesktopPaste());
      return true;
    }

    if (!isCtrlOrMeta && !isAlt) {
      final char = event.character;
      if (char != null &&
          char.isNotEmpty &&
          char.codeUnitAt(0) >= 32 &&
          char != '\x7f') {
        _inputFocusNode.requestFocus();
        final text = _textController.text;
        final sel = _textController.selection;
        final start = sel.isValid ? sel.start : text.length;
        final end = sel.isValid ? sel.end : text.length;
        final newText = text.replaceRange(start, end, char);
        _textController.value = TextEditingValue(
          text: newText,
          selection: TextSelection.collapsed(offset: start + char.length),
        );
        return true;
      }
    }

    return false;
  }

  bool _handleTileBack() {
    if (!mounted) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (_searchController.isActive) {
      _closeInlineSearch();
      return true;
    }
    if (MessageContextMenuService().isShowing) {
      MessageContextMenuService().dismiss();
      return true;
    }
    if (_isSelectionMode) {
      _clearSelection();
      return true;
    }
    if (_recordingController.isActive) {
      unawaited(
        _recordingController.cancel(
          animateVideoFlyToTrash: _recordingController.isVideoActive,
        ),
      );
      return true;
    }
    if (_showEmojiPanel) {
      _closeEmojiPanel();
      return true;
    }
    if (_isEditing) {
      _cancelEditing();
      return true;
    }
    if (_replyToMessage != null) {
      _cancelReply();
      return true;
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextResumed = state == AppLifecycleState.resumed;
    if (nextResumed != _isAppResumed) {
      _isAppResumed = nextResumed;
      if (mounted) {
        setState(() {});
      }
    }
    if (nextResumed) {
      _onAppResumed();
    } else {
      _onAppPaused();
    }
  }

  void _onAppResumed() {
    if (!_wsService.isConnected) {
      _wsService.connect();
    }
    if (_isInitialPositionReady && _isTileVisible) {
      unawaited(_autoUnmarkManualUnreadIfNeeded());
      _scheduleViewportUnreadCapture(queueIfReady: true);
      if (_pendingMarkRead.isNotEmpty) {
        unawaited(_flushMarkRead());
      }
      if (_pendingMarkReactionsRead.isNotEmpty) {
        unawaited(_flushMarkReactionsRead());
      }
      if (mounted) {
        setState(() {
          _readRetryToken++;
          _reactionReadRetryToken++;
        });
      }
    }
    _triggerSilentSync();
  }

  void _onAppPaused() {
    _flushVisibleUnreadOnExitOrPause();
    _markReactionsReadTimer?.cancel();
    unawaited(_flushMarkReactionsRead(force: true));
    _stopMyTyping();
  }

  void _triggerSilentSync() {
    _syncDebounceTimer?.cancel();
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _syncDebounceTimer = Timer(const Duration(milliseconds: 400), () {
      if (!_isStaleChatSession(targetChatId, epoch)) {
        _syncLatestMessages();
      }
    });
  }

  /// Silently synchronizes latest messages from server without flashing a loading spinner
  /// or interrupting the user's scroll position.
  Future<void> _syncLatestMessages() async {
    if (_isSyncing || !mounted) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _isSyncing = true;

    try {
      final result =
          await ChatService.getMessages(chatId: targetChatId, limit: 50);
      if (_isStaleChatSession(targetChatId, epoch)) return;
      if (result['success'] == true) {
        final serverMessages = result['messages'] as List<Message>;
        final db = AppDatabase();

        if (_isDetachedHistoryWindow) {
          final backupMerged = <String, Message>{};
          for (final m in _detachedLatestBackup) {
            backupMerged[m.id] = m;
          }
          for (final m in serverMessages) {
            if (m.localId != null && m.localId!.isNotEmpty) {
              backupMerged.removeWhere((_, existing) =>
                  existing.id != m.id && existing.localId == m.localId);
            }
            backupMerged[m.id] = m;
          }
          final updatedBackup = backupMerged.values.toList()
            ..sort((a, b) {
              final ta = DateTimeUtils.parseUtcDateTime(a.createdAt)
                      ?.millisecondsSinceEpoch ??
                  0;
              final tb = DateTimeUtils.parseUtcDateTime(b.createdAt)
                      ?.millisecondsSinceEpoch ??
                  0;
              final cmp = tb.compareTo(ta);
              if (cmp != 0) return cmp;
              return (int.tryParse(b.id) ?? 0)
                  .compareTo(int.tryParse(a.id) ?? 0);
            });
          _detachedLatestBackup = updatedBackup;
        } else {
          setState(() {
            final pendingMessages = _messages
                .where((m) => m.sendStatus != 1 && m.localId != null)
                .toList();

            final Map<String, Message> merged = {};
            for (final m in _messages) {
              merged[m.id] = m;
              if (m.localId != null && m.localId!.isNotEmpty) {
                merged[m.localId!] = m;
              }
            }
            for (final m in serverMessages) {
              if (m.localId != null && m.localId!.isNotEmpty) {
                merged.removeWhere((_, existing) =>
                    existing.id != m.id && existing.localId == m.localId);
              }
              merged[m.id] = m;
              if (m.localId != null && m.localId!.isNotEmpty) {
                merged[m.localId!] = m;
              }
            }
            for (final pending in pendingMessages) {
              final key = pending.localId ?? pending.id;
              if (!merged.containsKey(key) && !merged.containsKey(pending.id)) {
                merged[key] = pending;
              }
            }

            _messages.clear();
            final Map<String, Message> dedupedById = {};
            for (final m in merged.values) {
              dedupedById[m.id] = m;
            }
            _messages.addAll(dedupedById.values);

            for (final m in _messages) {
              if (m.reactions.isNotEmpty) {
                _messageReactions[m.id] = Map.from(m.reactions);
              }
              if (m.myReactions.isNotEmpty) {
                _myReactions[m.id] = Set.from(m.myReactions);
              }
            }

            _sortMessagesDescending(_messages);

            _updateFeedItems();
          });
        }
        _resolvePendingDraftReply(serverLoaded: true);

        try {
          db.saveMessages(serverMessages.map((m) => _messageToCompanion(m)).toList());
        } catch (e) {
          debugPrint('Drift saveMessages error in sync: $e');
        }

        if (_canActivelyRead) {
          if (_pendingMarkRead.isNotEmpty) {
            await _flushMarkRead();
            if (_isStaleChatSession(targetChatId, epoch)) return;
          }
          if (_pendingMarkReactionsRead.isNotEmpty) {
            await _flushMarkReactionsRead();
            if (_isStaleChatSession(targetChatId, epoch)) return;
          }
        }

        // Update unread count
        try {
          final unreadInfo =
              await ChatService.getUnreadInfo(chatId: targetChatId);
          if (!mounted || _isStaleChatSession(targetChatId, epoch)) {
            return;
          }
          if (unreadInfo['success'] == true) {
            final serverUnreadCount = unreadInfo['unread_count'] as int? ?? 0;
            final isMarkedUnread = unreadInfo['is_marked_unread'] == true;
            final firstUnreadId =
                unreadInfo['first_unread_message_id'] as String?;
            final serverReactionsCount =
                unreadInfo['unread_reactions_count'] as int? ??
                    _unreadReactionsCount;
            setState(() {
              _unreadCount = (serverUnreadCount == 0 &&
                      isMarkedUnread &&
                      (!_isTileVisible || !_isAppResumed))
                  ? -1
                  : serverUnreadCount;
              _unreadReactionsCount = serverReactionsCount;
              if (serverReactionsCount == 0) {
                _unreadReactionMessageIds.clear();
              }
              if (serverUnreadCount > 0 &&
                  firstUnreadId != null &&
                  !_showUnreadDivider) {
                _firstUnreadMessageId = firstUnreadId;
                _showUnreadDivider = true;
                _updateFeedItems();
              }
            });
            if (serverReactionsCount > 0) {
              unawaited(_refreshUnreadReactionIds());
            }
            if (serverUnreadCount == 0 && isMarkedUnread && _canActivelyRead) {
              unawaited(_autoUnmarkManualUnreadIfNeeded(forceFromServer: true));
            } else {
              try {
                context.read<UnreadCountProvider>().setCount(
                      targetChatId,
                      (serverUnreadCount == 0 && isMarkedUnread)
                          ? -1
                          : serverUnreadCount,
                    );
              } catch (_) {}
            }
          }
        } catch (_) {}

        // Refresh partner online status
        try {
          final chatResult = await ChatService.getChat(targetChatId);
          if (_isStaleChatSession(targetChatId, epoch)) return;
          if (chatResult['success'] == true) {
            final chat = chatResult['chat'] as ChatDetails;
            if (chat.unreadReactionsCount != _unreadReactionsCount) {
              setState(() {
                _unreadReactionsCount = chat.unreadReactionsCount;
                if (chat.unreadReactionsCount == 0) {
                  _unreadReactionMessageIds.clear();
                }
              });
            }
            if (chat.unreadReactionsCount > 0) {
              unawaited(_refreshUnreadReactionIds());
            }
            for (var participant in chat.participants) {
              if (participant.id != _currentUserId) {
                setState(() {
                  _isOtherUserOnline = participant.isOnline;
                  _otherUserLastSeen = participant.lastSeen;
                  _otherUserLastSeenStatus = participant.lastSeenStatus;
                });
                final lastSeenIso =
                    participant.lastSeen?.toUtc().toIso8601String();
                try {
                  await db.updateChatPresence(
                    targetChatId,
                    otherUserId: participant.id,
                    isOnline: participant.isOnline,
                    lastSeen: lastSeenIso,
                    lastSeenStatus: participant.lastSeenStatus,
                  );
                  if (_isStaleChatSession(targetChatId, epoch)) return;
                  await db.updateUserStatus(
                    participant.id,
                    isOnline: participant.isOnline,
                    lastSeen: lastSeenIso,
                    lastSeenStatus: participant.lastSeenStatus,
                    clearLastSeen: participant.lastSeen == null,
                  );
                  if (_isStaleChatSession(targetChatId, epoch)) return;
                } catch (_) {}
                break;
              }
            }
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('PrivateChatScreen: _syncLatestMessages error: $e');
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isSyncing = false;
      }
    }
  }

  void _onFocusChanged() {
    if (_inputFocusNode.hasFocus) {
      StickerService.instance.registerInputTarget(_stickerInputTarget);
    }
    if (!_inputFocusNode.hasFocus &&
        !_showEmojiPanel &&
        !_isEditing &&
        _isSameAccountSession) {
      DraftService().flushDraft(_draftKey);
    }
  }

  void _onContactsRevisionChanged() {
    if (!mounted) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final uid = _otherUserId;
    if (uid != null && uid.isNotEmpty) {
      final contact = ContactsService.getCached(uid);
      if (contact != null) {
        final origName =
            (contact.originalDisplayName?.trim().isNotEmpty ?? false)
                ? contact.originalDisplayName!.trim()
                : (contact.displayName.trim().isNotEmpty
                    ? contact.displayName.trim()
                    : null);
        if (origName != null && origName.isNotEmpty) {
          _chatName = origName;
        }
        if (!contact.hasCustomAvatar) {
          final origAvatar =
              (contact.originalAvatarUrl?.trim().isNotEmpty ?? false)
                  ? contact.originalAvatarUrl!.trim()
                  : (contact.avatarUrl.trim().isNotEmpty
                      ? contact.avatarUrl.trim()
                      : null);
          if (origAvatar != null) {
            _chatAvatar = origAvatar;
          }
        }
      } else {
        unawaited(() async {
          try {
            final dbChat = await AppDatabase().getChat(targetChatId);
            if (_isStaleChatSession(targetChatId, epoch) || dbChat == null) {
              return;
            }
            setState(() {
              if (dbChat.name.trim().isNotEmpty) {
                _chatName = dbChat.name;
              }
              _chatAvatar = dbChat.avatarUrl;
            });
          } catch (_) {}
        }());
      }

      for (int i = 0; i < _messages.length; i++) {
        final m = _messages[i];
        if (m.senderId == uid &&
            ContactsService.shouldResolveUserIdentity(
              uid,
              senderChatId: m.senderChatId,
              isAnonymousAdmin: m.isFromAnonymousAdmin,
              isMirroredChannelPost: m.isMirroredChannelPost,
              isBot: _isBot,
            )) {
          final nextName = ContactsService.resolvePeerName(
            uid,
            m.senderName,
            senderChatId: m.senderChatId,
            isAnonymousAdmin: m.isFromAnonymousAdmin,
            isMirroredChannelPost: m.isMirroredChannelPost,
            isBot: _isBot,
          );
          final nextAvatar = ContactsService.resolvePeerAvatarUrl(
            uid,
            m.senderAvatarUrl,
            senderChatId: m.senderChatId,
            isAnonymousAdmin: m.isFromAnonymousAdmin,
            isMirroredChannelPost: m.isMirroredChannelPost,
            isBot: _isBot,
          );
          if (nextName != m.senderName || nextAvatar != m.senderAvatarUrl) {
            _messages[i] = m.copyWith(
              senderName: nextName,
              senderAvatarUrl: nextAvatar,
            );
          }
        }
      }
    }
    setState(() {});
  }

  void _initWebSocket() {
    _chatSubscription = ChatRealtimeManager().bindChat(
      chatId: widget.chatId,
      onNewMessage: _onNewMessage,
      onNewAlbum: _onNewAlbum,
      onMessageEdited: _onMessageEdited,
      onMessageDeleted: _onMessageDeleted,
      onReactionUpdated: _onMessageReactionUpdated,
      onMessageRead: _onMessageRead,
      onMessageListened: _onMessageListened,
      onTyping: _onTypingIndicator,
      onEmojiInteraction: _onEmojiInteraction,
      onUserStatus: _onUserStatusUpdate,
      onUnreadCountUpdated: _onUnreadCountUpdated,
      onUnreadBadgesUpdated: _onUnreadBadgesUpdated,
      onUserAppearanceUpdated: _onUserAppearanceUpdated,
      onMessagePinned: _onMessagePinned,
      onMessageUnpinned: _onMessageUnpinned,
      onScheduledMessagesUpdated: (_) => unawaited(_loadScheduledCount()),
      onChatSettingsUpdated: (e) {
        if (mounted && e.data.containsKey('has_protected_content')) {
          final val = e.data['has_protected_content'];
          final nextProtected = val == true || val == 1 || val == 'true';
          setState(() => _hasProtectedContent = nextProtected);
          _syncScreenProtection();
        }
      },
      onChatHistoryCleared: (_) => _resetStateForClearedHistory(),
      onMessageBurned: _onMessageBurned,
      onChatAutoDeleteUpdated: _onChatAutoDeleteUpdated,
      onChatAppearanceUpdated: _onChatAppearanceUpdated,
      onScreenshotTaken: _onScreenshotTaken,
      onCallbackQueryAnswer: _onCallbackQueryAnswer,
      onUserAvatarUpdated: (event) {
        final userId = event.data['user_id']?.toString();
        final rawAvatarUrl = event.data['avatar_url']?.toString();
        if (userId == null || !mounted || !_isSameAccountSession) return;
        final avatarUrl = (rawAvatarUrl != null && rawAvatarUrl.isNotEmpty)
            ? (getValidAvatarUrl(rawAvatarUrl) ?? rawAvatarUrl)
            : rawAvatarUrl;
        ProfileInstantCache.instance.updateUserAvatar(userId, avatarUrl);
        if (userId == widget.otherUserId || userId == _otherUserId) {
          final urlsToEvict = <String>{
            if (_chatAvatar != null && _chatAvatar!.isNotEmpty) _chatAvatar!,
            if (widget.otherUserAvatar != null &&
                widget.otherUserAvatar!.isNotEmpty)
              widget.otherUserAvatar!,
            if (avatarUrl != null && avatarUrl.isNotEmpty) avatarUrl,
          };
          for (final url in urlsToEvict) {
            final provider = avatarImageProvider(url);
            if (provider != null) {
              unawaited(provider.evict());
            }
          }
          final effectiveAvatar =
              ContactsService.resolveAvatarUrl(userId, avatarUrl);
          setState(() {
            _chatAvatar = effectiveAvatar;
            for (int i = 0; i < _messages.length; i++) {
              if (_messages[i].senderId == userId) {
                _messages[i] =
                    _messages[i].copyWith(senderAvatarUrl: effectiveAvatar);
              }
            }
          });
        }
      },
      onReconnect: () {
        _triggerSilentSync();
        unawaited(_outboxController.onWebSocketConnected());
      },
    );
  }

  Future<void> _loadPinnedMessagesList() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final res = await ChatService.getPinnedMessagesResult(targetChatId);
      if (_isStaleChatSession(targetChatId, epoch) || res['success'] != true) {
        return;
      }
      final rawMessages = res['messages'];
      final list = rawMessages is List<Message>
          ? rawMessages
          : (rawMessages is List
              ? rawMessages.whereType<Message>().toList()
              : const <Message>[]);
      ChatInstantCache.instance.putPinnedMessages(targetChatId, list);
      final nextIndex =
          list.isNotEmpty ? _currentPinnedIndex.clamp(0, list.length - 1) : 0;
      final nextPinned = list.isNotEmpty ? list[nextIndex] : null;
      bool listUnchanged = _pinnedMessages.length == list.length;
      if (listUnchanged) {
        for (int i = 0; i < list.length; i++) {
          final current = _pinnedMessages[i];
          final incoming = list[i];
          if (current.id != incoming.id ||
              current.content != incoming.content ||
              current.isBurned != incoming.isBurned ||
              current.fileUrl != incoming.fileUrl) {
            listUnchanged = false;
            break;
          }
        }
      }
      final unchanged = listUnchanged &&
          _currentPinnedIndex == nextIndex &&
          _pinnedMessage?.id == nextPinned?.id &&
          _pinnedMessage?.content == nextPinned?.content &&
          _pinnedMessage?.isBurned == nextPinned?.isBurned &&
          _pinnedMessage?.fileUrl == nextPinned?.fileUrl;
      if (unchanged) return;
      setState(() {
        _pinnedMessages = List<Message>.from(list);
        if (list.isNotEmpty) {
          _currentPinnedIndex = nextIndex;
          _pinnedMessage = nextPinned;
        } else {
          _pinnedMessage = null;
          _currentPinnedIndex = 0;
        }
      });
    } catch (_) {}
  }

  Future<void> _loadScheduledCount() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final items = await ChatService.getScheduledMessages(targetChatId);
      if (!_isStaleChatSession(targetChatId, epoch) &&
          _scheduledCount != items.length) {
        setState(() => _scheduledCount = items.length);
      }
    } catch (_) {}
  }

  void _onMessagePinned(WebSocketEvent event) {
    if (!mounted) return;
    final msgMap = event.data['message'] is Map
        ? Map<String, dynamic>.from(event.data['message'] as Map)
        : null;
    final msgId = event.data['message_id']?.toString() ??
        msgMap?['id']?.toString();
    setState(() {
      Message? parsed;
      if (msgMap != null) {
        parsed = Message.fromJson(msgMap);
      } else if (msgId != null && msgId.isNotEmpty) {
        final idx = _messages.indexWhere((m) => m.id == msgId);
        if (idx != -1) parsed = _messages[idx];
      }
      if (parsed != null) {
        _pinnedMessages.removeWhere((m) => m.id == parsed!.id);
        _pinnedMessages.insert(0, parsed);
        _currentPinnedIndex = 0;
        _pinnedMessage = parsed;
      }
    });
    unawaited(_loadPinnedMessagesList());
  }

  void _onMessageUnpinned(WebSocketEvent event) {
    if (!mounted) return;
    final rawPinnedIds = event.data['pinned_message_ids'];
    final bool unpinnedAll = event.data['unpinned_all'] == true;
    final String? msgId = event.data['message_id']?.toString();
    setState(() {
      if (rawPinnedIds is List) {
        final allowedIds = rawPinnedIds
            .map((e) => e?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
        _pinnedMessages.removeWhere((m) => !allowedIds.contains(m.id));
      } else if (unpinnedAll) {
        _pinnedMessages.clear();
      } else if (msgId != null && msgId.isNotEmpty) {
        _pinnedMessages.removeWhere((m) => m.id == msgId);
      }

      if (_pinnedMessages.isEmpty) {
        _pinnedMessage = null;
        _currentPinnedIndex = 0;
      } else {
        _currentPinnedIndex =
            _currentPinnedIndex.clamp(0, _pinnedMessages.length - 1);
        _pinnedMessage = _pinnedMessages[_currentPinnedIndex];
      }
    });
    unawaited(_loadPinnedMessagesList());
  }

  Message _burnMessagePayload(
    Message message, {
    String? viewedAt,
    String? expiresAt,
  }) {
    return message.copyWith(
      isBurned: true,
      viewedAt: viewedAt ?? message.viewedAt,
      expiresAt: expiresAt ?? message.expiresAt,
      fileUrl: '',
      mediaPayload: const <String, dynamic>{},
    );
  }

  void _onMessageBurned(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final messageId =
        (event.data['message_id'] ?? event.data['id'])?.toString();
    if (messageId == null || messageId.isEmpty) return;
    final bool isBurned = event.data['is_burned'] == true;
    final viewedAt = event.data['viewed_at']?.toString();
    final expiresAt = event.data['expires_at']?.toString();

    unawaited(
      AppDatabase().markMessageBurned(
        messageId,
        isBurned: isBurned,
        viewedAt: viewedAt,
        expiresAt: expiresAt,
      ),
    );

    Message applyBurnOrCountdown(Message msg) {
      if (isBurned) {
        return _burnMessagePayload(
          msg,
          viewedAt: viewedAt,
          expiresAt: expiresAt,
        );
      }
      return msg.copyWith(
        viewedAt: viewedAt ?? msg.viewedAt,
        expiresAt: expiresAt ?? msg.expiresAt,
      );
    }

    bool backupUpdated = false;
    final backupIdx =
        _detachedLatestBackup.indexWhere((m) => m.id == messageId);
    if (backupIdx != -1) {
      _detachedLatestBackup[backupIdx] =
          applyBurnOrCountdown(_detachedLatestBackup[backupIdx]);
      backupUpdated = true;
    }

    if (mounted) {
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx != -1) {
        setState(() {
          _messages[idx] = applyBurnOrCountdown(_messages[idx]);
          _updateFeedItems();
        });
      }
    }

    final latestSnapshot =
        _isDetachedHistoryWindow && _detachedLatestBackup.isNotEmpty
            ? _detachedLatestBackup
            : _messages;
    if (latestSnapshot.isNotEmpty || backupUpdated) {
      ChatInstantCache.instance.putMessages(widget.chatId, latestSnapshot);
    }
  }

  void _onChatAutoDeleteUpdated(WebSocketEvent event) {
    if (!mounted) return;
    final raw =
        event.data['message_auto_delete_time'] ?? event.data['ttl_seconds'];
    final sec = raw is int ? raw : int.tryParse(raw?.toString() ?? '') ?? 0;
    setState(() => _autoDeleteSeconds = sec);
  }

  void _onChatAppearanceUpdated(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final raw = event.data['appearance'];
    if (raw is Map) {
      final cfg = ChatAppearanceConfig.fromJson(
        Map<String, dynamic>.from(raw),
      );
      final nextCfg = cfg.isEmpty ? null : cfg;
      if (nextCfg != null) {
        ChatInstantCache.instance.putAppearance(widget.chatId, nextCfg);
      } else {
        unawaited(ChatInstantCache.instance.clearAppearance(widget.chatId));
      }
      if (mounted) {
        setState(() => _chatAppearance = nextCfg);
      }
    } else if (event.data['cleared'] == true || raw == null) {
      unawaited(ChatInstantCache.instance.clearAppearance(widget.chatId));
      if (mounted) {
        setState(() => _chatAppearance = null);
      }
    }
  }

  void _onScreenshotTaken(WebSocketEvent event) {
    if (!mounted) return;
    final actor = event.data['actor_name']?.toString().trim() ?? '';
    GlassToastService().show(
      context,
      actor.isNotEmpty
          ? '$actor сделал(а) снимок экрана'
          : 'Сделан снимок экрана',
    );
  }

  void _onCallbackQueryAnswer(WebSocketEvent event) {
    if (!mounted) return;
    final text = event.data['text']?.toString();
    final showAlert = event.data['show_alert'] == true;
    final url = event.data['url']?.toString();
    if (url != null && url.isNotEmpty) {
      unawaited(LinkOpener.openUrl(context, url));
    }
    if (text != null && text.isNotEmpty) {
      if (showAlert) {
        showTheavDialog<void>(
          context: context,
          message: text,
          actions: const [
            TheavDialogAction<void>(label: 'OK', isPrimary: true),
          ],
        );
      } else {
        GlassToastService().show(context, text);
      }
    }
  }

  Future<void> _saveKeyboardHeight(double height) async {
    if (_isSameAccountSession) {
      ChatInstantCache.instance.setKeyboardHeight(height, chatId: widget.chatId);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('keyboard_height', height);
    } catch (e) {
      debugPrint('Error saving keyboard height: $e');
    }
  }

  void _onUserAppearanceUpdated(WebSocketEvent event) {
    final userId = event.data['user_id']?.toString();
    final nameColorPresetId = event.data['name_color_preset_id']?.toString();
    final replyStripStyle = event.data['reply_strip_style']?.toString();
    if (userId == null || !mounted || !_isSameAccountSession) return;
    PeerCustomizationCache.instance.mergeFromJson(userId, event.data);
    final updatedCust = PeerCustomizationCache.instance.getSync(userId);

    setState(() {
      for (int i = 0; i < _messages.length; i++) {
        final m = _messages[i];
        bool changed = false;
        String? newSenderColor = m.senderNameColorId;
        String? newSenderStrip = m.senderReplyStripStyle;
        ReplyInfo? newReplyInfo = m.replyInfo;

        if (m.senderId == userId) {
          if (nameColorPresetId != null) newSenderColor = nameColorPresetId;
          if (replyStripStyle != null) newSenderStrip = replyStripStyle;
          changed = true;
        }

        if (m.replyInfo != null && m.replyInfo!.senderId == userId) {
          newReplyInfo = m.replyInfo!.copyWith(
            nameColorPresetId: nameColorPresetId ?? m.replyInfo!.nameColorPresetId,
            replyStripStyle: replyStripStyle ?? m.replyInfo!.replyStripStyle,
            replyEmoji: updatedCust?.replyEmoji,
            clearReplyEmoji: updatedCust != null && updatedCust.replyEmoji == null,
          );
          changed = true;
        }

        if (changed) {
          _messages[i] = m.copyWith(
            senderNameColorId: newSenderColor,
            senderReplyStripStyle: newSenderStrip,
            replyInfo: newReplyInfo,
          );
        }
      }

      if (updatedCust != null) {
        for (int i = 0; i < _messages.length; i++) {
          if (_messages[i].senderId == userId) {
            _messages[i] = _messages[i].copyWith(senderCustomization: updatedCust);
          }
        }
      }
      if (_replyToMessage != null && _replyToMessage!.senderId == userId) {
        _replyToMessage = _replyToMessage!.copyWith(
          senderNameColorId: nameColorPresetId ?? _replyToMessage!.senderNameColorId,
          senderReplyStripStyle: replyStripStyle ?? _replyToMessage!.senderReplyStripStyle,
          senderCustomization: updatedCust ?? _replyToMessage!.senderCustomization,
        );
      }
      _updateFeedItems();
    });
  }

  void _onMessageReactionUpdated(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final messageId = event.data['message_id']?.toString();
    if (messageId == null || messageId.isEmpty) return;

    final existingSnap = _currentReactionSnapshot(messageId);
    final merged = ParsedMessageReactions.mergeFromWebSocket(
      event.data,
      currentUserId: _currentUserId,
      existingMyReactions: existingSnap.myReactions,
    );
    _applyReactionSnapshot(messageId, merged);
  }

  void _onMessageDeleted(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final rawIds = event.data['message_ids'];
    final deletedIds = <String>{
      if (event.data['message_id'] != null) event.data['message_id'].toString(),
      if (rawIds is List) ...rawIds.map((e) => e.toString()),
    };
    if (deletedIds.isEmpty) return;

    if (mounted) {
      final bool replyDeleted =
          _replyToMessage != null && deletedIds.contains(_replyToMessage!.id);
      if (_stashedDraftBeforeEdit?.replyTo != null &&
          deletedIds.contains(_stashedDraftBeforeEdit!.replyTo!.id)) {
        final s = _stashedDraftBeforeEdit!;
        _stashedDraftBeforeEdit = (
          text: s.text,
          entities: s.entities,
          replyTo: null,
          isQuote: false,
          quoteText: null,
          quoteOffset: 0,
          quoteLength: 0,
          replyToChatId: null,
          replyToChatName: null,
        );
      }
      setState(() {
        _messages.removeWhere((m) => deletedIds.contains(m.id));
        _detachedLatestBackup.removeWhere((m) => deletedIds.contains(m.id));
        _selectedMessageIds.removeAll(deletedIds);
        _pendingMarkRead.removeAll(deletedIds);
        _pendingMarkReactionsRead.removeAll(deletedIds);
        _unreadReactionMessageIds.removeAll(deletedIds);
        _advanceFirstUnreadAnchorIfNeeded(deletedIds);
        if (replyDeleted) {
          _replyToMessage = null;
          _isQuote = false;
          _quoteText = null;
          _quoteOffset = 0;
          _quoteLength = 0;
          _replyToChatId = null;
          _replyToChatName = null;
        }
        _updateFeedItems();
      });
      if (replyDeleted) {
        _saveCurrentDraft();
      }
    }

    try {
      AppDatabase().deleteMessagesBatch(deletedIds.toList());
    } catch (e) {
      debugPrint('PrivateChatScreen: error deleting message from DB: $e');
    }
  }

  void _onMessageEdited(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final messageId = event.data['message_id']?.toString();
    final newContent = event.data['content']?.toString();
    if (messageId == null) return;

    List<MessageEntity>? newEntities;
    if (event.data['entities'] != null) {
      try {
        final list = event.data['entities'] as List;
        newEntities = list
            .map((e) => MessageEntity.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    Map<String, dynamic>? newMediaPayload;
    if (event.data['media_payload'] is Map) {
      newMediaPayload =
          Map<String, dynamic>.from(event.data['media_payload'] as Map);
    } else if (event.data['poll'] is Map) {
      newMediaPayload = Map<String, dynamic>.from(event.data['poll'] as Map);
    }
    final dynamic replyMarkup = event.data['reply_markup'];

    final newFileUrl = event.data['file_url']?.toString();
    final newFileName = event.data['file_name']?.toString();
    final newMsgType = event.data['message_type']?.toString();
    final bool hasNewInvert = event.data.containsKey('invert_media');
    final bool newInvert = event.data['invert_media'] == true;

    final isPollEvent = newMsgType == 'poll' ||
        event.data['poll'] is Map ||
        (newMediaPayload != null &&
            (newMediaPayload.containsKey('poll_id') ||
                newMediaPayload.containsKey('options')));
    if (newContent == null &&
        newMediaPayload == null &&
        newEntities == null &&
        replyMarkup == null &&
        newFileUrl == null &&
        !hasNewInvert) {
      return;
    }

    String? effectiveContent = newContent;
    Map<String, dynamic>? mergedPayloadForDb = newMediaPayload != null
        ? ChatService.mergeIncomingMediaPayload(
            null,
            newMediaPayload,
            replyMarkup: replyMarkup,
          )
        : (replyMarkup != null
            ? ChatService.mergeIncomingMediaPayload(
                null,
                null,
                replyMarkup: replyMarkup,
              )
            : null);
    bool effectiveIsEdited = event.data.containsKey('is_edited')
        ? event.data['is_edited'] == true
        : !isPollEvent;

    if (mounted) {
      setState(() {
        final index = _messages.indexWhere((m) => m.id == messageId);
        if (index != -1) {
          final current = _messages[index];
          effectiveContent ??= current.content;
          final isPollMsg = current.messageType == 'poll' || isPollEvent;
          final mergedMedia = ChatService.mergeIncomingMediaPayload(
            current.mediaPayload,
            newMediaPayload,
            replyMarkup: replyMarkup,
          );
          mergedPayloadForDb = mergedMedia;
          final bool nextIsEdited = event.data.containsKey('is_edited')
              ? (event.data['is_edited'] == true ? true : current.isEdited)
              : (isPollMsg ? current.isEdited : true);
          effectiveIsEdited = nextIsEdited;
          _messages[index] = current.copyWith(
            content: effectiveContent,
            entities: newEntities ?? current.entities,
            fileUrl: newFileUrl ?? current.fileUrl,
            fileName: newFileName ?? current.fileName,
            messageType: newMsgType ?? current.messageType,
            invertMedia: hasNewInvert ? newInvert : current.invertMedia,
            mediaPayload: mergedMedia,
            isEdited: nextIsEdited,
          );
          _updateFeedItems();
        }
      });
    }

    try {
      AppDatabase().updateMessageContent(
        messageId,
        effectiveContent ?? '',
        newEntities != null && newEntities.isNotEmpty
            ? jsonEncode(newEntities.map((e) => e.toJson()).toList())
            : null,
        mergedPayloadForDb != null ? jsonEncode(mergedPayloadForDb) : null,
        effectiveIsEdited,
      );
    } catch (_) {}
  }

  void _onUnreadCountUpdated(WebSocketEvent event) {
    if (!event.data.containsKey('unread_count')) return;
    final rawCount = event.data['unread_count'];
    final newUnreadCount = rawCount is num
        ? rawCount.toInt()
        : int.tryParse(rawCount?.toString() ?? '');
    if (newUnreadCount == null) return;
    if (mounted) {
      setState(() {
        _unreadCount = newUnreadCount;
        // Keep _showUnreadDivider and _firstUnreadMessageId during the active chat session
        // (Theaver behavior: unread banner stays until user sends a message or re-enters chat)
      });
      try {
        _unreadCountProvider?.setCount(widget.chatId, newUnreadCount);
      } catch (_) {}
    }
  }

  void _onMediaSendEvent(MediaSendEvent event) {
    if (!mounted || !_isSameAccountSession) return;
    if (event.chatId != widget.chatId) return;
    if (event.threadRootMessageId != null &&
        event.threadRootMessageId!.isNotEmpty) {
      return;
    }

    switch (event.type) {
      case MediaSendEventType.inserted:
        setState(() {
          _clearUnreadDividerState();
          final targetList =
              _isDetachedHistoryWindow ? _detachedLatestBackup : _messages;
          for (final msg in event.messages) {
            final keyId = (msg.localId != null && msg.localId!.isNotEmpty)
                ? msg.localId!
                : msg.id;
            final exists = targetList.any((m) =>
                (m.localId != null && m.localId == keyId) ||
                m.id == msg.id ||
                m.id == keyId);
            if (!exists) {
              targetList.insert(0, msg);
            }
          }
          if (!_isDetachedHistoryWindow) {
            _updateFeedItems();
          }
        });
        if (!_isDetachedHistoryWindow) {
          if (_messages.isNotEmpty) {
            ChatInstantCache.instance.putMessages(widget.chatId, _messages);
          }
          _scrollToBottom();
        }
        break;

      case MediaSendEventType.updated:
      case MediaSendEventType.replacedWithServer:
      case MediaSendEventType.failed:
      case MediaSendEventType.albumDowngradedToSingle:
        setState(() {
          final targetList =
              _isDetachedHistoryWindow ? _detachedLatestBackup : _messages;
          final maxLen = math.max(event.localIds.length, event.messages.length);
          for (int i = 0; i < maxLen; i++) {
            final targetLocalId = i < event.localIds.length
                ? event.localIds[i]
                : event.messages[i].localId;
            final incoming = i < event.messages.length ? event.messages[i] : null;
            if (targetLocalId == null && incoming == null) continue;

            final idx = targetList.indexWhere((m) =>
                (targetLocalId != null &&
                    targetLocalId.isNotEmpty &&
                    ((m.localId != null && m.localId == targetLocalId) ||
                        m.id == targetLocalId)) ||
                (incoming != null && m.id == incoming.id));

            if (idx != -1) {
              final existing = targetList[idx];
              if (incoming != null) {
                final resolvedLocalId =
                    (incoming.localId != null && incoming.localId!.isNotEmpty)
                        ? incoming.localId
                        : (existing.localId ?? targetLocalId);
                final updatedMsg = incoming.copyWith(
                  localId: resolvedLocalId,
                  sendStatus: event.type == MediaSendEventType.replacedWithServer
                      ? 1
                      : incoming.sendStatus,
                  replyInfo: incoming.replyInfo ?? existing.replyInfo,
                  reactions: incoming.reactions.isNotEmpty
                      ? incoming.reactions
                      : existing.reactions,
                  myReactions: incoming.myReactions.isNotEmpty
                      ? incoming.myReactions
                      : existing.myReactions,
                  isQuote: incoming.isQuote || existing.isQuote,
                  quoteText: incoming.quoteText ?? existing.quoteText,
                  quoteOffset: incoming.quoteOffset != 0
                      ? incoming.quoteOffset
                      : existing.quoteOffset,
                  quoteLength: incoming.quoteLength != 0
                      ? incoming.quoteLength
                      : existing.quoteLength,
                );
                targetList[idx] = updatedMsg;
                for (int k = targetList.length - 1; k >= 0; k--) {
                  if (k == idx) continue;
                  final other = targetList[k];
                  final dupId = other.id == updatedMsg.id;
                  final dupLocal = resolvedLocalId != null &&
                      resolvedLocalId.isNotEmpty &&
                      ((other.localId != null &&
                              other.localId == resolvedLocalId) ||
                          other.id == resolvedLocalId);
                  if (dupId || dupLocal) {
                    targetList.removeAt(k);
                    if (k < idx) {
                      // No further index usage needed after removal
                    }
                  }
                }
                if (event.type == MediaSendEventType.replacedWithServer &&
                    targetLocalId != null &&
                    _selectedMessageIds.remove(targetLocalId)) {
                  _selectedMessageIds.add(updatedMsg.id);
                }
              } else if (event.type == MediaSendEventType.failed) {
                targetList[idx] = existing.copyWith(sendStatus: 2);
              }
            } else if (incoming != null &&
                event.type == MediaSendEventType.replacedWithServer) {
              targetList.insert(0, incoming.copyWith(sendStatus: 1));
            }
          }
          if (!_isDetachedHistoryWindow) {
            _updateFeedItems();
          }
        });
        if (event.type == MediaSendEventType.replacedWithServer &&
            !_isDetachedHistoryWindow) {
          for (final m in event.messages) {
            ChatInstantCache.instance.upsertMessage(widget.chatId, m);
          }
          if (_messages.isNotEmpty) {
            ChatInstantCache.instance.putMessages(widget.chatId, _messages);
          }
          _resolvePendingDraftReply();
        }
        break;

      case MediaSendEventType.cancelled:
        final cancelSet =
            event.localIds.where((id) => id.isNotEmpty).toSet();
        if (cancelSet.isEmpty) return;
        setState(() {
          final targetList =
              _isDetachedHistoryWindow ? _detachedLatestBackup : _messages;
          targetList.removeWhere((m) =>
              cancelSet.contains(m.id) ||
              (m.localId != null && cancelSet.contains(m.localId)));
          _selectedMessageIds.removeAll(cancelSet);
          if (!_isDetachedHistoryWindow) {
            _updateFeedItems();
          }
        });
        ChatInstantCache.instance.removeMessages(widget.chatId, cancelSet);
        break;
    }
  }

  void _onNewMessage(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    final messageData = (event.data['message'] as Map<String, dynamic>?) ??
        (event.data.containsKey('content') && event.data.containsKey('id')
            ? event.data
            : null);
    if (messageData == null) return;

    final message = Message.fromJson(messageData);

    // Дедупликация / обновление: проверяем есть ли уже сообщение по serverId или localId
    final existingIndex = _messages.indexWhere((m) =>
        m.id == message.id ||
        (message.localId != null &&
            message.localId!.isNotEmpty &&
            ((m.localId != null && m.localId == message.localId) ||
                m.id == message.localId)));

    if (existingIndex != -1) {
      // Сообщение уже в списке (отправлено с этого устройства). Обновляем id, статус и обогащенный replyInfo от сервера
      if (mounted) {
        late Message updatedMsg;
        setState(() {
          final existing = _messages[existingIndex];
          updatedMsg = message.copyWith(
            localId: existing.localId ?? message.localId,
            sendStatus: 1,
            replyInfo: message.replyInfo ?? existing.replyInfo,
            groupedId: message.groupedId ?? existing.groupedId,
            isQuote: message.isQuote || existing.isQuote,
            quoteText: message.quoteText ?? existing.quoteText,
            quoteOffset: message.quoteOffset != 0 ? message.quoteOffset : existing.quoteOffset,
            quoteLength: message.quoteLength != 0 ? message.quoteLength : existing.quoteLength,
          );
          _messages[existingIndex] = updatedMsg;
          _updateFeedItems();
        });
        ChatInstantCache.instance.upsertMessage(widget.chatId, updatedMsg);
      }
      _resolvePendingDraftReply();
      return;
    }

    // Сохранить в Drift для оффлайн-доступа
    final db = AppDatabase();
    try {
      db.saveMessage(_messageToCompanion(message));
    } catch (_) {}

    if (mounted) {
      final isFromOther = _isReadOnlySystemChat || message.senderId != _currentUserId;
      final isNearBottom = !_isDetachedHistoryWindow &&
          (!_scrollController.hasClients || _scrollController.offset <= 150.0);
      final isActivelyViewingBottom = isNearBottom && _canActivelyRead;

      setState(() {
        // If typing user sent message, immediately cancel typing
        if (_typingUserId == message.senderId || _isTyping) {
          _typingTimer?.cancel();
          _isTyping = false;
          _typingUserId = null;
        }
        if (_isDetachedHistoryWindow) {
          final backupIdx = _detachedLatestBackup.indexWhere((m) =>
              m.id == message.id ||
              (message.localId != null &&
                  message.localId!.isNotEmpty &&
                  ((m.localId != null && m.localId == message.localId) ||
                      m.id == message.localId)));
          if (backupIdx != -1) {
            final existing = _detachedLatestBackup[backupIdx];
            _detachedLatestBackup[backupIdx] = message.copyWith(
              localId: existing.localId ?? message.localId,
              sendStatus: 1,
              replyInfo: message.replyInfo ?? existing.replyInfo,
              groupedId: message.groupedId ?? existing.groupedId,
            );
          } else {
            _detachedLatestBackup.insert(0, message);
          }
          _hasMoreNewerMessages = true;
        } else {
          _messages.insert(0, message);
        }
        final countsAsUnread = isFromOther &&
            message.messageType != 'system' &&
            !message.isRead;
        if (!isFromOther) {
          _clearUnreadDividerState();
        } else if (countsAsUnread && !isActivelyViewingBottom) {
          _unreadCount = (_unreadCount < 0 ? 0 : _unreadCount) + 1;
          if (!_showUnreadDivider) {
            _firstUnreadMessageId = message.id;
            _showUnreadDivider = true;
          }
        }
        _updateFeedItems();
      });

      // Only mark as read automatically if the user is actively viewing the bottom of this chat
      if (isFromOther &&
          message.messageType != 'system' &&
          !message.isRead &&
          isActivelyViewingBottom) {
        _onMessageVisible(message.id);
      }
    }
  }

  void _onNewAlbum(WebSocketEvent event) {
    final rawList = event.data['messages'];
    if (rawList is! List || rawList.isEmpty || !mounted || !_isSameAccountSession) {
      return;
    }

    final incoming = <Message>[];
    for (final raw in rawList) {
      if (raw is Map) {
        try {
          incoming.add(Message.fromJson(Map<String, dynamic>.from(raw)));
        } catch (_) {}
      }
    }
    if (incoming.isEmpty) return;

    final isNearBottom = !_isDetachedHistoryWindow &&
        (!_scrollController.hasClients || _scrollController.offset <= 150.0);
    final isActivelyViewingBottom = isNearBottom && _canActivelyRead;
    final visibleToMark = <String>[];

    setState(() {
      for (final message in incoming) {
        final existingIndex = _messages.indexWhere((m) =>
            m.id == message.id ||
            (message.localId != null &&
                message.localId!.isNotEmpty &&
                ((m.localId != null && m.localId == message.localId) ||
                    m.id == message.localId)));
        if (existingIndex != -1) {
          final existing = _messages[existingIndex];
          final updated = message.copyWith(
            localId: existing.localId ?? message.localId,
            sendStatus: 1,
            replyInfo: message.replyInfo ?? existing.replyInfo,
            groupedId: message.groupedId ?? existing.groupedId,
            mediaPayload: (message.mediaPayload != null &&
                    message.mediaPayload!.isNotEmpty)
                ? message.mediaPayload
                : existing.mediaPayload,
          );
          _messages[existingIndex] = updated;
          ChatInstantCache.instance.upsertMessage(widget.chatId, updated);
          continue;
        }

        final isFromOther =
            _isReadOnlySystemChat || message.senderId != _currentUserId;
        if (_typingUserId == message.senderId || _isTyping) {
          _typingTimer?.cancel();
          _isTyping = false;
          _typingUserId = null;
        }
        if (_isDetachedHistoryWindow) {
          if (!_detachedLatestBackup.any((m) => m.id == message.id)) {
            _detachedLatestBackup.insert(0, message);
          }
          _hasMoreNewerMessages = true;
        } else {
          _messages.insert(0, message);
        }
        if (!isFromOther) {
          _clearUnreadDividerState();
        } else if (!isActivelyViewingBottom) {
          // Keep per-message unread count (+1 per item in album per user rule)
          _unreadCount = (_unreadCount < 0 ? 0 : _unreadCount) + 1;
          if (!_showUnreadDivider) {
            _firstUnreadMessageId = message.id;
            _showUnreadDivider = true;
          }
        } else {
          visibleToMark.add(message.id);
        }
      }
      _updateFeedItems();
    });

    for (final mid in visibleToMark) {
      _onMessageVisible(mid);
    }
  }

  void _onTypingIndicator(WebSocketEvent event) {
    final chatId = event.data['chat_id']?.toString();
    if (chatId != widget.chatId) return;

    final typingUserId = event.data['user_id']?.toString();
    if (typingUserId == _currentUserId) return;

    final bool isTyping = event.data['is_typing'] != false;
    final String action = event.data['action']?.toString() ?? 'typing';

    if (mounted) {
      if (!isTyping || action == 'stop') {
        // User stopped typing / recording
        _typingTimer?.cancel();
        setState(() {
          _isTyping = false;
          _typingAction = 'typing';
          _typingUserId = null;
        });
        return;
      }

      setState(() {
        _typingUserId = typingUserId;
        _isTyping = true;
        _typingAction = action;
      });

      // Clear typing indicator after 4 seconds (classic smooth safety window)
      _typingTimer?.cancel();
      _typingTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) {
          setState(() {
            _isTyping = false;
            _typingAction = 'typing';
            _typingUserId = null;
          });
        }
      });
    }
  }

  void _onEmojiInteraction(WebSocketEvent event) {
    final chatId = event.data['chat_id']?.toString();
    if (chatId != widget.chatId) return;

    final senderId = event.data['user_id']?.toString();
    if (senderId == _currentUserId) return;

    final action = event.data['action']?.toString() ?? 'tap';
    final emoji = event.data['emoji']?.toString() ?? '';
    final messageId = event.data['message_id']?.toString() ?? '';

    if (mounted) {
      if (action == 'tap') {
        // The other user tapped on an emoji message.
        // Play animation, haptics, and effect ONLY if this emoji is currently visible on screen.
        final wasVisible = EmojiInteractionManager.instance.trigger(messageId);
        if (wasVisible && EmojiEffectCacheService.instance.hasAnimatedEmoji(emoji)) {
          // Since we are viewing and playing the emoji animation, notify the sender that we are watching!
          _wsService.sendEmojiInteraction(
            widget.chatId,
            messageId: messageId,
            emoji: emoji,
            action: 'watching',
          );
        }
      } else if (action == 'watching') {
        // The recipient is currently watching our tapped emoji animation on their screen!
        if (EmojiEffectCacheService.instance.hasAnimatedEmoji(emoji)) {
          setState(() {
            _watchingEmoji = emoji;
          });
          _watchingEmojiTimer?.cancel();
          _watchingEmojiTimer = Timer(const Duration(milliseconds: 3800), () {
            if (mounted) {
              setState(() {
                _watchingEmoji = null;
              });
            }
          });
        }
      }
    }
  }

  void _dismissKeyboardAndEmoji() {
    if (_showEmojiPanel || _isKeyboardRising) {
      _closeEmojiPanel();
    }
    if (_inputFocusNode.hasFocus) {
      _inputFocusNode.unfocus();
    }
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    }
  }

  void _focusInputField() {
    if (!mounted) return;
    if (_showEmojiPanel && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      _onEmojiToggle();
      return;
    }
    _inputFocusNode.requestFocus();
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      SystemChannels.textInput.invokeMethod('TextInput.show');
    }
    final len = _textController.text.length;
    _textController.selection = TextSelection.collapsed(offset: len);
  }

  void _enterEditMode(Message message, {bool hasMedia = false}) {
    if (!_isEditing) {
      _stashedDraftBeforeEdit = (
        text: _textController.cleanText,
        entities: List<MessageEntity>.from(_textController.entities),
        replyTo: _replyToMessage,
        isQuote: _isQuote,
        quoteText: _quoteText,
        quoteOffset: _quoteOffset,
        quoteLength: _quoteLength,
        replyToChatId: _replyToChatId,
        replyToChatName: _replyToChatName,
      );
    }
    _suppressDraftSave = true;
    try {
      setState(() {
        _isEditing = true;
        _editingMessageId = message.id;
        _editingHasMedia = hasMedia;
        _replyToMessage = null;
        _isQuote = false;
        _quoteText = null;
        _quoteOffset = 0;
        _quoteLength = 0;
        _replyToChatId = null;
        _replyToChatName = null;
        _textController.loadMessage(message.content, message.entities);
      });
    } finally {
      _suppressDraftSave = false;
    }
    _focusInputField();
  }

  void _editLastOwnMessage() {
    if (_isEditing || _currentUserId == null) return;
    for (final m in _messages) {
      if (m.senderId == _currentUserId &&
          !m.isRound &&
          m.messageType != 'voice' &&
          m.messageType != 'poll' &&
          m.content.trim().isNotEmpty) {
        _enterEditMode(
          m,
          hasMedia: m.fileUrl != null && m.fileUrl!.isNotEmpty,
        );
        break;
      }
    }
  }

  void _closeEmojiPanel() {
    if (!_showEmojiPanel && !_isKeyboardRising && _emojiPanelController.value == 0.0) {
      return;
    }
    _transitionTimer?.cancel();
    final wasKeyboardRising = _isKeyboardRising;
    setState(() {
      _showEmojiPanel = false;
      _isKeyboardRising = false;
      _isKeyboardFalling = false;
    });
    _emojiPanelController.reverse();
    if (!wasKeyboardRising && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      final bottomInset = MediaQuery.maybeOf(context)?.viewInsets.bottom ?? 0;
      if (bottomInset == 0 && _inputFocusNode.hasFocus) {
        _inputFocusNode.unfocus();
      }
    }
  }

  void _onEmojiToggle() {
    StickerService.instance.registerInputTarget(_stickerInputTarget);
    if (TilingLayoutController.instance.isWorkspaceMounted &&
        !TilingLayoutController.instance.isSinglePane) {
      if (_registeredTileId != null) {
        TilingLayoutController.instance.setFocusedTile(_registeredTileId!);
      }
      TilingLayoutController.instance.toggleEmojiSidecar();
      return;
    }

    final bool isMobilePlatform = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    _transitionTimer?.cancel();

    if (_showEmojiPanel || _isKeyboardRising) {
      if (_isKeyboardRising && !_showEmojiPanel) {
        // User clicked while transitioning, force close panel
        _closeEmojiPanel();
        _inputFocusNode.unfocus();
        SystemChannels.textInput.invokeMethod('TextInput.hide');
        return;
      }

      // Panel is open, switch to keyboard
      _emojiPanelController.value = 1.0;
      setState(() {
        _isKeyboardRising = true;
        // Keep _showEmojiPanel = true to prevent jump, will be hidden in build()
      });
      // Request focus and show soft keyboard AFTER LiquidGlassInputField rebuilds
      // with isEmojiPanelOpen: false (readOnly: false).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!_inputFocusNode.hasFocus) {
          _inputFocusNode.requestFocus();
        }
        if (isMobilePlatform) {
          SystemChannels.textInput.invokeMethod('TextInput.show');
        }
      });

      // Safety for floating windows: if no inset change in 600ms, hide panel smoothly
      _transitionTimer = Timer(const Duration(milliseconds: 600), () {
        if (mounted && _isKeyboardRising && _showEmojiPanel) {
          _closeEmojiPanel();
        }
      });
    } else {
      // Switch to panel:
      // If keyboard is already open, lock panel at full height underneath keyboard first
      // so there is zero jump while the keyboard slides down.
      // If closed (bottomInset == 0), animate the panel smoothly from 0 -> 1.
      if (bottomInset > 0) {
        _emojiPanelController.value = 1.0;
      } else {
        _emojiPanelController.forward();
      }
      if (!_textController.selection.isValid) {
        _textController.selection = TextSelection.collapsed(
          offset: _textController.text.length,
        );
      }
      setState(() {
        _showEmojiPanel = true;
        _isKeyboardRising = false;
        if (bottomInset > 0) {
          _isKeyboardFalling = true;
        }
      });
      if (isMobilePlatform) {
        SystemChannels.textInput.invokeMethod('TextInput.hide');
      }
      // Request focus AFTER build() sets readOnly: true so EditableTextState
      // does not attach a TextInputConnection and pop up the soft keyboard.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_showEmojiPanel || _isKeyboardRising) return;
        if (!_inputFocusNode.hasFocus) {
          _inputFocusNode.requestFocus();
        }
        if (isMobilePlatform) {
          SystemChannels.textInput.invokeMethod('TextInput.hide');
        }
      });
    }
  }

  void _handleBackspace() {
    final text = _textController.text;
    final selection = _textController.selection;

    if (!selection.isValid || (selection.isCollapsed && selection.start == 0)) {
      return;
    }

    if (selection.isCollapsed) {
      final textBefore = text.substring(0, selection.start);
      final charBefore = textBefore.characters.last;
      final newText = text.replaceRange(
        selection.start - charBefore.length,
        selection.start,
        '',
      );
      _textController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: selection.start - charBefore.length,
        ),
      );
      _onInputTextChanged(newText);
    } else {
      final newText = text.replaceRange(selection.start, selection.end, '');
      _textController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: selection.start),
      );
      _onInputTextChanged(newText);
    }
  }

  void _insertEmojiText(String emoji) {
    final text = _textController.text;
    final selection = _textController.selection;
    int start = selection.start;
    int end = selection.end;
    if (start < 0 || end < 0) {
      start = text.length;
      end = text.length;
    }
    final newText = text.replaceRange(start, end, emoji);
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    _onInputTextChanged(newText);
    if (!_inputFocusNode.hasFocus) {
      _inputFocusNode.requestFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_inputFocusNode.hasFocus) {
        _inputFocusNode.requestFocus();
      }
    });
  }

  void _insertCustomEmojiItem(StickerItem item) {
    _textController.insertCustomEmoji(item);
    _onInputTextChanged(_textController.text);
    if (!_inputFocusNode.hasFocus) {
      _inputFocusNode.requestFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_inputFocusNode.hasFocus) {
        _inputFocusNode.requestFocus();
      }
    });
  }

  Future<void> _sendStickerMessage(StickerItem item) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final replyTo = _replyToMessage;
    _cancelReply();
    final fallback = item.emojis.isNotEmpty ? item.emojis.first : '😀';
    final localId = 'local_sticker_${DateTime.now().microsecondsSinceEpoch}';
    final payload = <String, dynamic>{
      'url': item.fileUrl,
      if (item.thumbnailUrl.isNotEmpty) 'thumbnail_url': item.thumbnailUrl,
      'width': item.width,
      'height': item.height,
      'format': item.format,
      'sticker_id': item.id,
      'pack_id': item.packId,
      if (item.effectAnimationUrl.isNotEmpty)
        'effect_animation_url': item.effectAnimationUrl,
    };
    final optimistic = Message(
      id: localId,
      localId: localId,
      chatId: targetChatId,
      senderId: _currentUserId ?? '',
      content: fallback,
      messageType: 'sticker',
      fileUrl: item.fileUrl,
      fileName: 'sticker.${item.format}',
      mediaPayload: payload,
      replyToMessageId: replyTo?.id,
      isEdited: false,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      senderName: 'You',
      sendStatus: 0,
    );
    if (mounted) {
      setState(() {
        _clearUnreadDividerState();
        _messages.insert(0, optimistic);
        _updateFeedItems();
      });
      _scrollToBottom();
    }
    try {
      final res = await ChatService.sendMessage(
        chatId: targetChatId,
        content: fallback,
        messageType: 'sticker',
        fileUrl: item.fileUrl,
        fileName: 'sticker.${item.format}',
        mediaPayload: payload,
        replyToMessageId: replyTo?.id,
        localId: localId,
      );
      if (res['success'] == true && res['message'] is Message) {
        final sent = res['message'] as Message;
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            final idx = _messages.indexWhere(
              (m) => m.localId == localId || m.id == localId || m.id == sent.id,
            );
            if (idx != -1) {
              _messages[idx] = sent.copyWith(localId: localId, sendStatus: 1);
            } else {
              _messages.insert(0, sent);
            }
            _updateFeedItems();
          });
          _scrollToBottom();
        }
        if (_isSameAccountSession) {
          await AppDatabase().saveMessage(
            _messageToCompanion(sent, chatIdOverride: targetChatId),
          );
        }
      } else {
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            _messages.removeWhere((m) => m.localId == localId || m.id == localId);
            _updateFeedItems();
          });
          if (res['message'] != null) {
            GlassToastService().show(context, res['message'].toString());
          }
        }
      }
    } catch (e) {
      debugPrint('Error sending sticker: $e');
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _messages.removeWhere((m) => m.localId == localId || m.id == localId);
          _updateFeedItems();
        });
        _resolvePendingDraftReply();
      }
    }
  }

  Future<void> _sendGifMessage(GifItemModel gif) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final replyTo = _replyToMessage;
    _cancelReply();
    final localId = 'local_gif_${DateTime.now().microsecondsSinceEpoch}';
    final payload = <String, dynamic>{
      'url': gif.url,
      'preview_url': gif.previewUrl,
      'width': gif.width,
      'height': gif.height,
      'gif_id': gif.id,
    };
    final optimistic = Message(
      id: localId,
      localId: localId,
      chatId: targetChatId,
      senderId: _currentUserId ?? '',
      content: 'GIF',
      messageType: 'gif',
      fileUrl: gif.url,
      fileName: 'animation.gif',
      mediaPayload: payload,
      replyToMessageId: replyTo?.id,
      isEdited: false,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      senderName: 'You',
      sendStatus: 0,
    );
    if (mounted) {
      setState(() {
        _clearUnreadDividerState();
        _messages.insert(0, optimistic);
        _updateFeedItems();
      });
      _scrollToBottom();
    }
    try {
      final res = await ChatService.sendMessage(
        chatId: targetChatId,
        content: 'GIF',
        messageType: 'gif',
        fileUrl: gif.url,
        fileName: 'animation.gif',
        mediaPayload: payload,
        replyToMessageId: replyTo?.id,
        localId: localId,
      );
      if (res['success'] == true && res['message'] is Message) {
        final sent = res['message'] as Message;
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            final idx = _messages.indexWhere(
              (m) => m.localId == localId || m.id == localId || m.id == sent.id,
            );
            if (idx != -1) {
              _messages[idx] = sent.copyWith(localId: localId, sendStatus: 1);
            } else {
              _messages.insert(0, sent);
            }
            _updateFeedItems();
          });
          _scrollToBottom();
        }
        if (_isSameAccountSession) {
          await AppDatabase().saveMessage(
            _messageToCompanion(sent, chatIdOverride: targetChatId),
          );
        }
      } else {
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            _messages.removeWhere((m) => m.localId == localId || m.id == localId);
            _updateFeedItems();
          });
          GlassToastService().show(
            context,
            res['message']?.toString() ?? 'Не удалось отправить GIF',
          );
        }
      }
    } catch (e) {
      debugPrint('Error sending gif: $e');
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _messages.removeWhere((m) => m.localId == localId || m.id == localId);
          _updateFeedItems();
        });
        _resolvePendingDraftReply();
      }
    }
  }

  void _onPresenceStoreChanged() {
    if (!mounted || _otherUserId == null || _otherUserId!.isEmpty) return;
    final entry = PresenceStore.instance.get(_otherUserId);
    if (entry == null) return;
    if (_isOtherUserOnline == entry.isOnline &&
        _otherUserLastSeen == entry.lastSeenUtc &&
        _otherUserLastSeenStatus == entry.lastSeenStatus) {
      return;
    }
    setState(() {
      _isOtherUserOnline = entry.isOnline;
      _otherUserLastSeen = entry.lastSeenUtc;
      _otherUserLastSeenStatus = entry.lastSeenStatus;
    });
  }

  void _onUserStatusUpdate(WebSocketEvent event) {
    final userId = event.data['user_id']?.toString();
    if (userId != _otherUserId) return;

    final updated = PresenceStore.instance.applyWebSocketStatus(event.data);
    if (updated == null || !mounted) return;
    setState(() {
      _isOtherUserOnline = updated.isOnline;
      _otherUserLastSeen = updated.lastSeenUtc;
      _otherUserLastSeenStatus = updated.lastSeenStatus;
    });
  }

  Timer? _typingKeepAliveTimer;
  bool _amITyping = false;

  Future<void> _loadInlineDirectoryBots() async {
    final bots = await BotService.getBotsDirectory(inlineOnly: true);
    if (mounted && bots.isNotEmpty) {
      setState(() => _inlineDirectoryBots = bots);
    }
  }

  void _updateMentionAutocompleteState() {
    if (!mounted) return;
    if (_inlineQueryController.isActive) {
      if (_activeMentionQuery != null) {
        setState(() {
          _activeMentionQuery = null;
          _mentionTokenStart = -1;
          _mentionTokenEnd = -1;
          _mentionIsAtStart = false;
        });
      }
      return;
    }

    final sel = _textController.selection;
    final cursor = sel.isValid ? sel.extentOffset : _textController.text.length;
    final token = BotService.parseActiveMentionToken(_textController.text, cursor);
    if (token == null) {
      if (_activeMentionQuery != null) {
        setState(() {
          _activeMentionQuery = null;
          _mentionTokenStart = -1;
          _mentionTokenEnd = -1;
          _mentionIsAtStart = false;
        });
      }
      return;
    }

    if (_activeMentionQuery != token.query ||
        _mentionTokenStart != token.start ||
        _mentionTokenEnd != token.end ||
        _mentionIsAtStart != token.isAtMessageStart) {
      setState(() {
        _activeMentionQuery = token.query;
        _mentionTokenStart = token.start;
        _mentionTokenEnd = token.end;
        _mentionIsAtStart = token.isAtMessageStart;
      });
    }
  }

  void _applyMentionSelection(String username) {
    final text = _textController.text;
    final cleanUname = username.trim().replaceFirst(RegExp(r'^@+'), '');
    if (cleanUname.isEmpty) return;

    final start = _mentionTokenStart;
    final end = _mentionTokenEnd;
    if (start < 0 || end < start || end > text.length) {
      _insertInlineQueryText('@$cleanUname ');
      return;
    }

    final insertion = '@$cleanUname ';
    final updated = text.replaceRange(start, end, insertion);
    final newCursor = start + insertion.length;
    setState(() {
      _activeMentionQuery = null;
      _mentionTokenStart = -1;
      _mentionTokenEnd = -1;
      _mentionIsAtStart = false;
    });
    _textController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: newCursor),
    );
    _inputFocusNode.requestFocus();
    _onInputTextChanged(updated);
  }

  void _saveCurrentDraft({bool immediate = false}) {
    if (_suppressDraftSave || _isEditing || !_isSameAccountSession) return;
    DraftService().saveDraft(
      _draftKey,
      text: _textController.cleanText,
      entities: _textController.entities,
      replyToMessageId: _replyToMessage?.id,
      quoteText: _quoteText,
      isQuote: _isQuote,
      quoteOffset: _quoteOffset,
      quoteLength: _quoteLength,
      immediate: immediate,
    );
  }

  void _applyRemoteDraft(ChatDraft? draft) {
    if (!mounted || _isEditing) return;
    final bool isClearing = draft == null || draft.isEmpty;
    if (isClearing) {
      final hasUnsyncedLocalEdit = _inputFocusNode.hasFocus &&
          DraftService().hasPendingLocalChanges(_draftKey) &&
          _textController.cleanText.trimRight() !=
              (_lastSyncedRemoteDraftText ?? '').trimRight();
      if (hasUnsyncedLocalEdit) return;
    } else if (_inputFocusNode.hasFocus) {
      return;
    }
    _suppressDraftSave = true;
    try {
      if (isClearing) {
        _textController.clear();
        _lastControllerDraftText = '';
        _lastControllerDraftEntities = const [];
        _lastSyncedRemoteDraftText = null;
        setState(() {
          _replyToMessage = null;
          _isQuote = false;
          _quoteText = null;
          _quoteOffset = 0;
          _quoteLength = 0;
          _replyToChatId = null;
          _replyToChatName = null;
          _pendingDraftReplyId = null;
        });
      } else {
        _textController.loadMessage(draft.text, draft.entities);
        _lastControllerDraftText = _textController.cleanText;
        _lastControllerDraftEntities =
            List<MessageEntity>.from(_textController.entities);
        _lastSyncedRemoteDraftText = draft.text;
        Message? resolvedReply;
        if (draft.replyToMessageId != null &&
            draft.replyToMessageId!.isNotEmpty) {
          for (final m in _messages) {
            if (m.id == draft.replyToMessageId) {
              resolvedReply = m;
              break;
            }
          }
        }
        setState(() {
          _replyToMessage = resolvedReply;
          _pendingDraftReplyId =
              resolvedReply == null ? draft.replyToMessageId : null;
          _isQuote =
              draft.isQuote &&
              draft.quoteText != null &&
              draft.quoteText!.isNotEmpty;
          _quoteText = _isQuote ? draft.quoteText : null;
          _quoteOffset = _isQuote ? draft.quoteOffset : 0;
          _quoteLength = _isQuote ? draft.quoteLength : 0;
        });
      }
    } finally {
      _suppressDraftSave = false;
    }
  }

  void _resolvePendingDraftReply({bool serverLoaded = false}) {
    final pendingId = _pendingDraftReplyId;
    if (pendingId == null || pendingId.isEmpty) return;
    Message? found;
    for (final m in _messages) {
      if (m.id == pendingId) {
        found = m;
        break;
      }
    }
    if (found != null) {
      _pendingDraftReplyId = null;
      if (!_isEditing && _replyToMessage == null && mounted) {
        setState(() => _replyToMessage = found);
      }
      return;
    }
    if (serverLoaded) {
      _pendingDraftReplyId = null;
      if (!_isEditing && mounted && (_isQuote || _quoteText != null)) {
        setState(() {
          _isQuote = false;
          _quoteText = null;
          _quoteOffset = 0;
          _quoteLength = 0;
        });
      }
      _saveCurrentDraft(immediate: true);
    }
  }

  void _onControllerDraftSync() {
    final cleanText = _textController.cleanText;
    final entities = _textController.entities;
    if (_suppressDraftSave || _isEditing) {
      _lastControllerDraftText = cleanText;
      _lastControllerDraftEntities = List<MessageEntity>.from(entities);
      _updateMentionAutocompleteState();
      return;
    }
    if (cleanText != _lastControllerDraftText ||
        !DraftService.sameEntities(entities, _lastControllerDraftEntities)) {
      _lastControllerDraftText = cleanText;
      _lastControllerDraftEntities = List<MessageEntity>.from(entities);
      if (_lastSyncedRemoteDraftText != null &&
          cleanText.trimRight() != _lastSyncedRemoteDraftText!.trimRight()) {
        _lastSyncedRemoteDraftText = null;
      }
      _saveCurrentDraft();
    }
    _updateMentionAutocompleteState();
  }

  void _onInputTextChanged(String text) {
    _saveCurrentDraft();

    if (_isBot && (_botInfo?.commands.isNotEmpty ?? false)) {
      final shouldShowCommands =
          text.startsWith('/') && !text.contains(' ') && !text.contains('\n');
      if (_isBotCommandsOpen != shouldShowCommands) {
        setState(() {
          _isBotCommandsOpen = shouldShowCommands;
        });
      }
    }

    _inlineQueryController.onTextChanged(
      text,
      chatId: widget.chatId,
      chatType: _chatType,
    );
    _updateMentionAutocompleteState();

    final bool hasText = text.trim().isNotEmpty;
    if (hasText && !_isComposerBlockedByPeerState && !_isSavedChat) {
      if (!_amITyping) {
        _amITyping = true;
        _wsService.sendTypingIndicator(widget.chatId, isTyping: true);
      }
      _typingKeepAliveTimer ??= Timer.periodic(const Duration(milliseconds: 2000), (_) {
        if (!_isComposerBlockedByPeerState &&
            !_isSavedChat &&
            _textController.text.trim().isNotEmpty) {
          _wsService.sendTypingIndicator(widget.chatId, isTyping: true);
        } else {
          _stopMyTyping();
        }
      });
    } else {
      _stopMyTyping();
    }
  }

  void _stopMyTyping({String? chatIdOverride}) {
    _typingKeepAliveTimer?.cancel();
    _typingKeepAliveTimer = null;
    if (_amITyping) {
      _amITyping = false;
      _wsService.sendTypingIndicator(
        chatIdOverride ?? widget.chatId,
        isTyping: false,
      );
    }
  }

  void _startRecordingActionBroadcast(String action) {
    if (_isComposerBlockedByPeerState || _isSavedChat) return;
    _recordingActionTimer?.cancel();
    _wsService.sendTypingIndicator(widget.chatId, isTyping: true, action: action);
    _recordingActionTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_isComposerBlockedByPeerState &&
          !_isSavedChat &&
          ((_isVoiceRecording && !_voiceRecorderService.isPreview) ||
              (_isVideoRecording && !_videoRecorderService.isPreview))) {
        _wsService.sendTypingIndicator(widget.chatId, isTyping: true, action: action);
      } else {
        _stopRecordingActionBroadcast();
      }
    });
  }

  void _stopRecordingActionBroadcast({String? chatIdOverride}) {
    if (_recordingActionTimer != null) {
      _recordingActionTimer?.cancel();
      _recordingActionTimer = null;
      _wsService.sendTypingIndicator(
        chatIdOverride ?? widget.chatId,
        isTyping: false,
        action: 'stop',
      );
    }
  }

  void _onMessageRead(WebSocketEvent event) {
    if (!_isSameAccountSession) return;
    // Handle read status update - mark our sent messages up to up_to_message_id as read
    final readerId = event.data['reader_id']?.toString();
    if (readerId == _currentUserId) return; // We are the reader, not the sender
    final readAt = event.data['read_at']?.toString() ??
        DateTime.now().toUtc().toIso8601String();
    final rawUpTo = event.data['up_to_message_id'] ??
        event.data['last_read_outbox_message_id'] ??
        event.data['max_id'];
    final upToId = rawUpTo is num
        ? rawUpTo.toInt()
        : int.tryParse(rawUpTo?.toString() ?? '');

    bool shouldMarkMessage(Message m) {
      if (m.senderId != _currentUserId || m.sendStatus != 1) return false;
      if (upToId != null && upToId > 0) {
        final msgNum = int.tryParse(m.id);
        return msgNum != null && msgNum > 0 && msgNum <= upToId;
      }
      return true;
    }

    if (mounted) {
      setState(() {
        for (int i = 0; i < _messages.length; i++) {
          if (shouldMarkMessage(_messages[i]) && !_messages[i].isRead) {
            _messages[i] = _messages[i].copyWith(
              isRead: true,
              readAt: _messages[i].readAt ?? readAt,
            );
          }
        }
        for (int i = 0; i < _detachedLatestBackup.length; i++) {
          if (shouldMarkMessage(_detachedLatestBackup[i]) &&
              !_detachedLatestBackup[i].isRead) {
            _detachedLatestBackup[i] = _detachedLatestBackup[i].copyWith(
              isRead: true,
              readAt: _detachedLatestBackup[i].readAt ?? readAt,
            );
          }
        }
        _updateFeedItems();
      });

      // Обновить статус isRead и read_at в Drift с учётом HWM
      final db = AppDatabase();
      try {
        if (upToId != null && upToId > 0) {
          db.markOutboxMessagesReadUpTo(
            widget.chatId,
            _currentUserId ?? '',
            upToId,
            readAt: readAt,
          );
        } else {
          db.markMessagesAsRead(
            widget.chatId,
            _currentUserId ?? '',
            readAt: readAt,
          );
        }
      } catch (e) {
        debugPrint('Drift markMessagesAsRead error: $e');
      }
    }
  }

  void _onMessageListened(WebSocketEvent event) {
    final messageId = event.data['message_id']?.toString();
    final listenedAt = event.data['listened_at']?.toString() ??
        DateTime.now().toUtc().toIso8601String();
    if (messageId == null || !mounted || !_isSameAccountSession) return;

    setState(() {
      final idx = _messages.indexWhere((m) => m.id == messageId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          isListened: true,
          listenedAt: _messages[idx].listenedAt ?? listenedAt,
          isRead: true,
          readAt: _messages[idx].readAt ?? listenedAt,
        );
        _updateFeedItems();
      }
    });
    try {
      AppDatabase().updateMessageReadAndListened(
        messageId,
        isRead: true,
        readAt: listenedAt,
        isListened: true,
        listenedAt: listenedAt,
      );
    } catch (_) {}
  }

  /// Called by VisibleMessageDetector when an unread incoming message becomes visible.
  /// Queues the message for batch mark-as-read (debounced).
  void _onMessageVisible(String messageId) {
    if (!_canActivelyRead) return;
    final parsedId = int.tryParse(messageId);
    if (parsedId == null || parsedId <= 0) return;
    if (_pendingMarkRead.contains(messageId)) return;
    _pendingMarkRead.add(messageId);

    // Debounce: flush quickly after new visible messages settle
    _markReadTimer?.cancel();
    _markReadTimer = Timer(const Duration(milliseconds: 150), () {
      unawaited(_flushMarkRead());
    });
  }

  /// Flush pending mark-as-read: find the highest numeric server message ID and mark up to it.
  /// When [force] is true (e.g. on pause/dispose), flushes already-queued seen messages even if
  /// the screen is leaving or another flush is in flight so seen messages are never dropped.
  Future<void> _flushMarkRead({bool force = false}) async {
    if (!_isSameAccountSession ||
        (!force && !_canActivelyRead) ||
        _pendingMarkRead.isEmpty) {
      return;
    }

    int maxServerId = 0;
    for (final id in _pendingMarkRead) {
      final parsed = int.tryParse(id);
      if (parsed != null && parsed > maxServerId) {
        maxServerId = parsed;
      }
    }

    if (_isMarkingRead) {
      if (force && maxServerId > 0) {
        _forceFlushReadAfterCurrent = true;
      }
      return;
    }

    if (maxServerId <= 0) {
      _pendingMarkRead.clear();
      return;
    }

    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _isMarkingRead = true;
    _forceFlushReadAfterCurrent = false;
    final batch = Set<String>.from(_pendingMarkRead);
    _pendingMarkRead.clear();
    bool succeeded = false;

    try {
      final result = await ChatService.markMessagesReadUpTo(
        chatId: targetChatId,
        messageId: maxServerId.toString(),
      );
      if (!_isSameAccountSession) return;

      if (result['success'] == true) {
        succeeded = true;
        final rawServerUnread = result['unread_count'];
        final serverUnread = rawServerUnread is num
            ? rawServerUnread.toInt()
            : int.tryParse(rawServerUnread?.toString() ?? '');

        void applyReadUpTo(List<Message> list) {
          for (int i = 0; i < list.length; i++) {
            final m = list[i];
            final isIncoming =
                _isReadOnlySystemChat || m.senderId != _currentUserId;
            final msgId = int.tryParse(m.id);
            if (isIncoming &&
                !m.isRead &&
                msgId != null &&
                msgId > 0 &&
                msgId <= maxServerId) {
              list[i] = m.copyWith(isRead: true);
            }
          }
        }

        if (serverUnread != null) {
          try {
            (_unreadCountProvider ?? UnreadCountProvider.activeInstance)
                ?.setCount(targetChatId, serverUnread);
          } catch (_) {}
        }

        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {
            applyReadUpTo(_messages);
            applyReadUpTo(_detachedLatestBackup);
            if (serverUnread != null) {
              _unreadCount = serverUnread;
            }
            _updateFeedItems();
          });
          if (!_isDetachedHistoryWindow && _messages.isNotEmpty) {
            ChatInstantCache.instance.putMessages(
              targetChatId,
              List<Message>.from(_messages),
            );
          }
          _resolvePendingDraftReply();
        } else if (!mounted &&
            _isSameAccountSession &&
            widget.chatId == targetChatId &&
            _chatSessionEpoch == epoch) {
          applyReadUpTo(_messages);
          if (!_isDetachedHistoryWindow && _messages.isNotEmpty) {
            ChatInstantCache.instance.putMessages(
              targetChatId,
              List<Message>.from(_messages),
            );
          }
        }
      } else if (result['permanent_error'] != true &&
          !_isStaleChatSession(targetChatId, epoch)) {
        // Transient network/server failure — re-queue batch without poisoning local isRead
        _pendingMarkRead.addAll(batch);
      }
    } catch (_) {
      if (_isSameAccountSession && !_isStaleChatSession(targetChatId, epoch)) {
        _pendingMarkRead.addAll(batch);
      }
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isMarkingRead = false;
        final drainForced = _forceFlushReadAfterCurrent;
        _forceFlushReadAfterCurrent = false;
        if (!_isSameAccountSession) {
          _pendingMarkRead.clear();
        } else if (succeeded && _pendingMarkRead.isNotEmpty) {
          if (!_isStaleChatSession(targetChatId, epoch) &&
              (_canActivelyRead || drainForced)) {
            _markReadTimer?.cancel();
            if (drainForced && !_canActivelyRead) {
              unawaited(_flushMarkRead(force: true));
            } else {
              _markReadTimer = Timer(
                const Duration(milliseconds: 400),
                () {
                  if (!_isStaleChatSession(targetChatId, epoch)) {
                    unawaited(_flushMarkRead());
                  }
                },
              );
            }
          } else if (!mounted &&
              _isSameAccountSession &&
              widget.chatId == targetChatId) {
            int remainingMax = 0;
            for (final id in _pendingMarkRead) {
              final parsed = int.tryParse(id);
              if (parsed != null && parsed > remainingMax) {
                remainingMax = parsed;
              }
            }
            _pendingMarkRead.clear();
            if (remainingMax > 0) {
              unawaited(
                ChatService.markMessagesReadUpTo(
                  chatId: targetChatId,
                  messageId: remainingMax.toString(),
                ),
              );
            }
          }
        }
      }
    }
  }

  /// Mark all unread messages in this chat as read (fallback when no unread anchor exists)
  Future<void> _markAllMessagesAsRead() async {
    if (!_isSameAccountSession || !_isTileVisible || !_isAppResumed) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final targetTitle = widget.otherUserName;
    // Prefer read-up-to newest numeric message so unseen unread reactions are NOT wiped
    final newestId = _findNewestNumericMessageId();
    final Map<String, dynamic> result;
    if (newestId != null) {
      result = await ChatService.markMessagesReadUpTo(
        chatId: targetChatId,
        messageId: newestId,
      );
    } else {
      result = await ChatService.markMessagesAsRead(
        chatId: targetChatId,
        chatTitle: targetTitle,
      );
    }
    if (!_isSameAccountSession) return;
    final markedCount = result['marked_count'] as int? ?? 0;

    if (result['success'] == true || markedCount > 0) {
      final rawServerUnread = result['unread_count'];
      final serverUnread = rawServerUnread is num
          ? rawServerUnread.toInt()
          : (int.tryParse(rawServerUnread?.toString() ?? '') ?? 0);
      try {
        _unreadCountProvider?.setCount(targetChatId, serverUnread);
      } catch (_) {}

      // Optimistically clear unread count, but KEEP the divider
      // (_showUnreadDivider and _firstUnreadMessageId persist until user leaves chat)
      if (_isStaleChatSession(targetChatId, epoch)) return;
      setState(() {
        _unreadCount = serverUnread;
        if (newestId != null) {
          final maxId = int.tryParse(newestId) ?? 0;
          for (int i = 0; i < _messages.length; i++) {
            final m = _messages[i];
            final isIncoming =
                _isReadOnlySystemChat || m.senderId != _currentUserId;
            final msgId = int.tryParse(m.id);
            if (isIncoming &&
                !m.isRead &&
                msgId != null &&
                msgId > 0 &&
                msgId <= maxId) {
              _messages[i] = m.copyWith(isRead: true);
            }
          }
          _updateFeedItems();
        }
      });
    }
  }

  // === Reply / Quote methods ===

  /// Start a reply to a message (full message reply)
  void _startReply(Message message) {
    final stashed = _stashedDraftBeforeEdit;
    _stashedDraftBeforeEdit = null;
    _suppressDraftSave = true;
    try {
      setState(() {
        if (_isEditing) {
          _isEditing = false;
          _editingMessageId = null;
          _editingHasMedia = false;
          if (stashed != null && stashed.text.isNotEmpty) {
            _textController.loadMessage(stashed.text, stashed.entities);
          } else {
            _textController.clear();
          }
        }
        _replyToMessage = message;
        _pendingDraftReplyId = null;
        _isQuote = false;
        _quoteText = null;
        _quoteOffset = 0;
        _quoteLength = 0;
      });
    } finally {
      _suppressDraftSave = false;
    }
    _saveCurrentDraft();
    _focusInputField();
  }

  /// Start a quote reply (partial text)
  void _startQuote(Message message, String selectedText, int offset, int length) {
    final stashed = _stashedDraftBeforeEdit;
    _stashedDraftBeforeEdit = null;
    _suppressDraftSave = true;
    try {
      setState(() {
        if (_isEditing) {
          _isEditing = false;
          _editingMessageId = null;
          _editingHasMedia = false;
          if (stashed != null && stashed.text.isNotEmpty) {
            _textController.loadMessage(stashed.text, stashed.entities);
          } else {
            _textController.clear();
          }
        }
        _replyToMessage = message;
        _pendingDraftReplyId = null;
        _isQuote = true;
        _quoteText = selectedText;
        _quoteOffset = offset;
        _quoteLength = length;
      });
    } finally {
      _suppressDraftSave = false;
    }
    _saveCurrentDraft();
    _focusInputField();
  }

  /// Cancel the current reply/quote
  void _cancelReply() {
    setState(() {
      _replyToMessage = null;
      _pendingDraftReplyId = null;
      _isQuote = false;
      _quoteText = null;
      _quoteOffset = 0;
      _quoteLength = 0;
      _replyToChatId = null;
      _replyToChatName = null;
    });
    _saveCurrentDraft(immediate: true);
  }

  /// Cancel current message editing
  void _cancelEditing() {
    _stopMyTyping();
    final stashed = _stashedDraftBeforeEdit;
    _stashedDraftBeforeEdit = null;
    _suppressDraftSave = true;
    try {
      setState(() {
        _isEditing = false;
        _editingMessageId = null;
        _editingHasMedia = false;
        if (stashed != null) {
          _textController.loadMessage(stashed.text, stashed.entities);
          _replyToMessage = stashed.replyTo;
          _isQuote = stashed.isQuote;
          _quoteText = stashed.quoteText;
          _quoteOffset = stashed.quoteOffset;
          _quoteLength = stashed.quoteLength;
          _replyToChatId = stashed.replyToChatId;
          _replyToChatName = stashed.replyToChatName;
        } else {
          _textController.clear();
        }
      });
    } finally {
      _suppressDraftSave = false;
    }
  }

  int _findFeedIndexForMessage(String messageId) {
    return _feedItems.indexWhere((item) =>
        item.id == messageId ||
        (item is FeedSingleItem && item.message.localId == messageId) ||
        (item is FeedAlbumItem &&
            item.album.items.any((ai) =>
                ai.id == messageId || ai.message.localId == messageId)));
  }

  String _resolveCanonicalHighlightId(String messageId, int feedIndex) {
    if (feedIndex < 0 || feedIndex >= _feedItems.length) return messageId;
    final item = _feedItems[feedIndex];
    if (item is FeedSingleItem) {
      return item.message.id;
    }
    if (item is FeedAlbumItem) {
      for (final ai in item.album.items) {
        if (ai.id == messageId || ai.message.localId == messageId) {
          return ai.id;
        }
      }
      return item.album.primaryMessage.id;
    }
    return messageId;
  }

  void _sortMessagesDescending(List<Message> list) {
    list.sort((a, b) {
      final cmp = b.createdAtEpochMs.compareTo(a.createdAtEpochMs);
      if (cmp != 0) return cmp;
      return (int.tryParse(b.id) ?? 0).compareTo(int.tryParse(a.id) ?? 0);
    });
  }

  /// Restores the contiguous latest messages tail when leaving a detached history window.
  Future<void> _restoreLatestMessagesTail({bool scrollToBottom = false}) async {
    if (!_isDetachedHistoryWindow || !mounted) {
      if (scrollToBottom && _scrollController.hasClients) {
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }

    if (_detachedLatestBackup.isEmpty) {
      setState(() {
        _isDetachedHistoryWindow = false;
        _hasMoreNewerMessages = false;
      });
      await _loadMessages();
      return;
    }

    setState(() {
      _messages
        ..clear()
        ..addAll(_detachedLatestBackup);
      _sortMessagesDescending(_messages);
      _hasMoreMessages = _detachedBackupHasMoreOlder;
      _isDetachedHistoryWindow = false;
      _hasMoreNewerMessages = false;
      _detachedLatestBackup = [];
      for (final m in _messages) {
        if (m.reactions.isNotEmpty) {
          _messageReactions[m.id] = Map.from(m.reactions);
        }
        if (m.myReactions.isNotEmpty) {
          _myReactions[m.id] = Set.from(m.myReactions);
        }
      }
      _updateFeedItems();
    });

    if (scrollToBottom) {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
        _showScrollDownFabNotifier.value = false;
      }
    }
  }

  /// Loads messages needed to reach [targetMessageId] without creating gaps:
  /// - If [targetMessageId] is in [_detachedLatestBackup], restores the latest tail.
  /// - If [targetMessageId] is close to the loaded tail, fetches the contiguous bridge.
  /// - If [targetMessageId] is deep in history, switches to a focused history window.
  Future<bool> _fetchMessagesAround(String targetMessageId) async {
    final targetInt = int.tryParse(targetMessageId);
    if (targetInt == null) return false;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;

    // 1. Check if target is in the backed-up latest tail
    if (_isDetachedHistoryWindow &&
        _detachedLatestBackup.any((m) => m.id == targetMessageId)) {
      await _restoreLatestMessagesTail();
      await WidgetsBinding.instance.endOfFrame;
      if (_isStaleChatSession(targetChatId, epoch)) return false;
      return _findFeedIndexForMessage(targetMessageId) != -1;
    }

    // 2. If not detached and target is relatively close to oldest loaded message,
    // fetch a contiguous bridge so there is no gap.
    int? oldestServerId;
    for (int i = _messages.length - 1; i >= 0; i--) {
      final parsed = int.tryParse(_messages[i].id);
      if (parsed != null) {
        oldestServerId = parsed;
        break;
      }
    }

    if (!_isDetachedHistoryWindow &&
        oldestServerId != null &&
        targetInt < oldestServerId &&
        (oldestServerId - targetInt) <= 160) {
      final bridgeRes = await ChatService.getMessages(
        chatId: targetChatId,
        beforeMessageId: oldestServerId.toString(),
        untilMessageId: targetMessageId,
        limit: 170,
      );
      if (_isStaleChatSession(targetChatId, epoch)) return false;
      if (bridgeRes['success'] == true) {
        final bridgeMsgs = bridgeRes['messages'] as List<Message>? ?? [];
        if (bridgeMsgs.any((m) => m.id == targetMessageId)) {
          try {
            await AppDatabase().saveMessages(
              bridgeMsgs
                  .map((m) => _messageToCompanion(m, chatIdOverride: targetChatId))
                  .toList(),
            );
          } catch (_) {}
          if (_isStaleChatSession(targetChatId, epoch)) return false;
          setState(() {
            final existingIds = <String>{
              for (final m in _messages) m.id,
              for (final m in _messages)
                if (m.localId != null && m.localId!.isNotEmpty) m.localId!,
            };
            for (final m in bridgeMsgs) {
              if (!existingIds.contains(m.id)) {
                _messages.add(m);
                existingIds.add(m.id);
                if (m.reactions.isNotEmpty) {
                  _messageReactions[m.id] = Map.from(m.reactions);
                }
                if (m.myReactions.isNotEmpty) {
                  _myReactions[m.id] = Set.from(m.myReactions);
                }
              }
            }
            _sortMessagesDescending(_messages);
            _hasMoreMessages =
                bridgeRes['has_more'] as bool? ?? (bridgeMsgs.length >= 170);
            _updateFeedItems();
          });
          await WidgetsBinding.instance.endOfFrame;
          if (_isStaleChatSession(targetChatId, epoch)) return false;
          return _findFeedIndexForMessage(targetMessageId) != -1;
        }
      }
    }

    // 3. Fetch focused window around targetMessageId
    final res = await ChatService.getMessages(
      chatId: targetChatId,
      aroundMessageId: targetMessageId,
      limit: 80,
    );
    if (res['success'] != true || _isStaleChatSession(targetChatId, epoch)) {
      return false;
    }
    final fetched = res['messages'] as List<Message>? ?? [];
    if (fetched.isEmpty) return false;

    final bool hasMoreNewer = res['has_more_newer'] as bool? ?? false;
    final existingIds = <String>{for (final m in _messages) m.id};
    final bool overlapsCurrent =
        fetched.any((m) => existingIds.contains(m.id));

    if (_isStaleChatSession(targetChatId, epoch)) return false;

    if (!_isDetachedHistoryWindow && (!hasMoreNewer || overlapsCurrent)) {
      // Window connects contiguously with our current messages — merge without gap
      try {
        await AppDatabase().saveMessages(
          fetched
              .map((m) => _messageToCompanion(m, chatIdOverride: targetChatId))
              .toList(),
        );
      } catch (_) {}
      if (_isStaleChatSession(targetChatId, epoch)) return false;
      setState(() {
        for (final m in fetched) {
          if (!existingIds.contains(m.id)) {
            _messages.add(m);
            existingIds.add(m.id);
            if (m.reactions.isNotEmpty) {
              _messageReactions[m.id] = Map.from(m.reactions);
            }
            if (m.myReactions.isNotEmpty) {
              _myReactions[m.id] = Set.from(m.myReactions);
            }
          }
        }
        _sortMessagesDescending(_messages);
        _hasMoreMessages = res['has_more'] as bool? ?? (fetched.length >= 80);
        _updateFeedItems();
      });
    } else {
      // Deep history jump: switch to isolated history window (Theaver)
      setState(() {
        if (!_isDetachedHistoryWindow && _messages.isNotEmpty) {
          _detachedLatestBackup = List<Message>.from(_messages);
          _detachedBackupHasMoreOlder = _hasMoreMessages;
        }
        _messages
          ..clear()
          ..addAll(fetched);
        _sortMessagesDescending(_messages);
        for (final m in _messages) {
          if (m.reactions.isNotEmpty) {
            _messageReactions[m.id] = Map.from(m.reactions);
          }
          if (m.myReactions.isNotEmpty) {
            _myReactions[m.id] = Set.from(m.myReactions);
          }
        }
        _isDetachedHistoryWindow = true;
        _hasMoreNewerMessages = true;
        _hasMoreMessages = res['has_more'] as bool? ?? (fetched.length >= 80);
        _showScrollDownFabNotifier.value = true;
        _updateFeedItems();
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }

    await WidgetsBinding.instance.endOfFrame;
    if (_isStaleChatSession(targetChatId, epoch)) return false;
    return _findFeedIndexForMessage(targetMessageId) != -1;
  }

  /// Loads newer messages when scrolling down inside a detached history window.
  Future<void> _loadNewerMessages() async {
    if (_isLoadingNewer ||
        !_isDetachedHistoryWindow ||
        !_hasMoreNewerMessages ||
        _messages.isEmpty) {
      return;
    }

    String? afterServerId;
    for (int i = 0; i < _messages.length; i++) {
      if (int.tryParse(_messages[i].id) != null) {
        afterServerId = _messages[i].id;
        break;
      }
    }
    if (afterServerId == null) return;

    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _isLoadingNewer = true;

    // Capture a currently mounted anchor item and its viewport offset before prepending
    String? anchorItemId;
    double? anchorDeltaFromScroll;
    if (_scrollController.hasClients) {
      for (int i = 0; i < _feedItems.length; i++) {
        final key = _messageKeys[_feedItems[i].id];
        final ro = key?.currentContext?.findRenderObject();
        if (ro is RenderBox && ro.attached && ro.hasSize) {
          final vp = RenderAbstractViewport.maybeOf(ro);
          if (vp != null) {
            anchorItemId = _feedItems[i].id;
            anchorDeltaFromScroll =
                vp.getOffsetToReveal(ro, 0.5).offset - _scrollController.offset;
            break;
          }
        }
      }
    }

    try {
      final res = await ChatService.getMessages(
        chatId: targetChatId,
        afterMessageId: afterServerId,
        limit: 50,
      );
      if (res['success'] != true || _isStaleChatSession(targetChatId, epoch)) {
        return;
      }

      final newerMsgs = res['messages'] as List<Message>? ?? [];
      final bool moreNewer = res['has_more_newer'] as bool? ?? false;

      final backupIds = <String>{for (final m in _detachedLatestBackup) m.id};
      final bool reachedLatestTail = !moreNewer ||
          newerMsgs.isEmpty ||
          newerMsgs.any((m) => backupIds.contains(m.id));

      setState(() {
        final mergedById = <String, Message>{
          for (final m in _messages) m.id: m,
          for (final m in newerMsgs) m.id: m,
          if (reachedLatestTail)
            for (final m in _detachedLatestBackup) m.id: m,
        };
        _messages
          ..clear()
          ..addAll(mergedById.values);
        _sortMessagesDescending(_messages);
        for (final m in newerMsgs) {
          if (m.reactions.isNotEmpty) {
            _messageReactions[m.id] = Map.from(m.reactions);
          }
          if (m.myReactions.isNotEmpty) {
            _myReactions[m.id] = Set.from(m.myReactions);
          }
        }
        if (reachedLatestTail) {
          _isDetachedHistoryWindow = false;
          _hasMoreNewerMessages = false;
          _detachedLatestBackup = [];
        } else {
          _hasMoreNewerMessages = true;
        }
        _updateFeedItems();
      });

      // Maintain visual position of the anchor item after prepending at index 0
      if (anchorItemId != null && anchorDeltaFromScroll != null) {
        await WidgetsBinding.instance.endOfFrame;
        if (!_isStaleChatSession(targetChatId, epoch) &&
            _scrollController.hasClients &&
            _scrollController.position.hasContentDimensions) {
          final key = _messageKeys[anchorItemId];
          final ro = key?.currentContext?.findRenderObject();
          final vp = ro != null ? RenderAbstractViewport.maybeOf(ro) : null;
          if (ro != null && vp != null) {
            final newReveal = vp.getOffsetToReveal(ro, 0.5).offset;
            final correctedOffset = (newReveal - anchorDeltaFromScroll).clamp(
              _scrollController.position.minScrollExtent,
              _scrollController.position.maxScrollExtent,
            );
            _scrollController.jumpTo(correctedOffset);
          }
        }
      }
    } catch (e) {
      debugPrint('PrivateChatScreen: _loadNewerMessages error: $e');
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isLoadingNewer = false;
      }
    }
  }

  /// Scroll to a specific message and highlight it using Theaver anchor navigation.
  Future<bool> _scrollToMessage(
    String messageId, {
    int retryCount = 0,
    double alignment = 0.5,
    bool highlight = true,
  }) async {
    if (!mounted) return false;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;

    _isProgrammaticJump = true;
    try {
      if (_isDetachedHistoryWindow &&
          _findFeedIndexForMessage(messageId) == -1 &&
          _detachedLatestBackup.any(
            (m) => m.id == messageId || m.localId == messageId,
          )) {
        await _restoreLatestMessagesTail();
        if (_isStaleChatSession(targetChatId, epoch)) return false;
      }

      int index = _findFeedIndexForMessage(messageId);
      if (index == -1) {
        await _fetchMessagesAround(messageId);
        if (_isStaleChatSession(targetChatId, epoch)) return false;
        index = _findFeedIndexForMessage(messageId);
        int loadRetries = 0;
        while (index == -1 &&
            _hasMoreMessages &&
            loadRetries < 3 &&
            !_isStaleChatSession(targetChatId, epoch)) {
          await _loadMoreMessages();
          if (_isStaleChatSession(targetChatId, epoch)) return false;
          loadRetries++;
          index = _findFeedIndexForMessage(messageId);
        }
        if (index == -1 || _isStaleChatSession(targetChatId, epoch)) {
          return false;
        }
      }

      final highlightId = _resolveCanonicalHighlightId(messageId, index);
      bool highlighted = false;
      void triggerHighlightOnce() {
        if (highlight &&
            !highlighted &&
            !_isStaleChatSession(targetChatId, epoch)) {
          highlighted = true;
          _setHighlight(highlightId);
        }
      }

      if (!_scrollController.hasClients) {
        await WidgetsBinding.instance.endOfFrame;
        if (_isStaleChatSession(targetChatId, epoch)) return false;
      }

      Future<bool> attemptScroll() {
        if (_isStaleChatSession(targetChatId, epoch)) {
          return Future<bool>.value(false);
        }
        final liveIndex = _findFeedIndexForMessage(messageId);
        if (liveIndex == -1) return Future<bool>.value(false);
        return ChatScrollNavigator.scrollToTarget(
          scrollController: _scrollController,
          targetIndex: liveIndex,
          itemCount: _feedItems.length,
          resolveTargetKey: () => _resolveFeedMessageKey(messageId),
          keyForIndex: (idx) => idx >= 0 && idx < _feedItems.length
              ? _messageKeys[_feedItems[idx].id]
              : null,
          isMounted: () => !_isStaleChatSession(targetChatId, epoch),
          alignment: alignment,
          onTargetMounted: triggerHighlightOnce,
        );
      }

      bool reached = await attemptScroll();
      if (_isStaleChatSession(targetChatId, epoch)) return false;
      if (!reached) {
        await WidgetsBinding.instance.endOfFrame;
        if (_isStaleChatSession(targetChatId, epoch)) return false;
        reached = await attemptScroll();
        if (_isStaleChatSession(targetChatId, epoch)) return false;
      }

      if (reached) {
        triggerHighlightOnce();
      }
      return reached;
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isProgrammaticJump = false;
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {});
          if (_scrollController.hasClients) {
            final shouldShowFab = _isDetachedHistoryWindow ||
                _jumpHistory.isNotEmpty ||
                _scrollController.offset > _newestMessageHeight;
            if (_showScrollDownFabNotifier.value != shouldShowFab) {
              _showScrollDownFabNotifier.value = shouldShowFab;
            }
            _scheduleStickyDateUpdate();
          }
        }
      }
    }
  }

  void _setHighlight(String messageId) {
    if (!mounted) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    setState(() {
      _highlightMessageId = messageId;
    });

    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _highlightMessageId = null;
        });
      }
    });
  }

  /// Handles tapping on a reply/forward header: scrolls locally or navigates to another chat
  Future<void> _handleReplyTap(String messageId, String? originalChatId, {String? fromMessageId}) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    // If original message is in this chat, just scroll to it
    if (originalChatId == null || originalChatId == targetChatId) {
      if (fromMessageId != null && (_jumpHistory.isEmpty || _jumpHistory.last != fromMessageId)) {
        _jumpHistory.add(fromMessageId);
        _showScrollDownFabNotifier.value = true;
      }
      await _scrollToMessage(messageId);
      if (_isStaleChatSession(targetChatId, epoch)) return;
      return;
    }

    // Original message is in a DIFFERENT chat.
    // 1. Check if we have access and get chat details
    final result = await ChatService.getChat(originalChatId);
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    if (result['success'] == true) {
      final chat = result['chat'] as ChatDetails;
      
      // 2. Navigate to the appropriate screen
      Widget targetScreen;
      if (chat.chatType == 'group') {
        targetScreen = GroupChatScreen(chatId: chat.id, initialMessageId: messageId);
      } else if (chat.chatType == 'channel') {
        targetScreen = ChannelScreen(channelId: chat.id, highlightMessageId: messageId);
      } else {
        targetScreen = PrivateChatScreen(
          chatId: chat.id,
          otherUserName: chat.name,
          otherUserAvatar: chat.avatarUrl,
          initialMessageId: messageId,
        );
      }

      Navigator.push(
        context,
        SwipeBackPageRoute(builder: (_) => targetScreen),
      );
    } else {
      // User doesn't have access or network error
      GlassToastService().show(
        context,
        result['message'] ?? 'У вас нет доступа к этому сообщению',
        isError: true,
      );
    }
  }

  /// Handle scroll events — пагинация при прокрутке вверх/вниз + FAB visibility + плавающая плашка даты
  void _onScroll() {
    if (!_scrollController.hasClients || _messages.isEmpty) return;

    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.offset;

    if (!_isProgrammaticJump) {
      // Пагинация вверх: загрузить старые сообщения
      if (_hasMoreMessages && !_isLoadingMore) {
        if (maxScroll > 0 &&
            (currentScroll >= maxScroll * 0.75 ||
                (maxScroll - currentScroll) < 600)) {
          _loadMoreMessages();
        }
      }

      // Пагинация вниз в режиме «Окна истории»: загрузить более новые сообщения
      if (_isDetachedHistoryWindow &&
          _hasMoreNewerMessages &&
          !_isLoadingNewer &&
          currentScroll < 500) {
        _loadNewerMessages();
      }
    }

    // Show/hide scroll-down FAB logic: 
    // - Hide if scrolling UP (towards older messages)
    // - Show if scrolling DOWN (towards newer messages)
    // - Hide if we reached the top of the newest message
    final offset = _scrollController.offset;
    final delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;

    if (delta < 0) {
      // Scrolling DOWN (towards 0, newer messages in reverse list)
      _accumulatedScrollDown -= delta;
      _accumulatedScrollUp = 0;
    } else if (delta > 0) {
      // Scrolling UP (towards older messages)
      _accumulatedScrollUp += delta;
      _accumulatedScrollDown = 0;
    }

    final isScrollingDown = _scrollController.position.userScrollDirection == ScrollDirection.forward;
    
    // Clear jump history only when near the real bottom of the chat
    if (!_isDetachedHistoryWindow && offset < 100 && _jumpHistory.isNotEmpty) {
      _jumpHistory.clear();
    }

    // Dynamic threshold: cached height of newest message
    if (!_isDetachedHistoryWindow && offset < 50 && _messages.isNotEmpty) {
      final firstMsgId = _messages.first.id;
      final key = _feedItems.isNotEmpty
          ? _messageKeys[_feedItems.first.id]
          : _resolveFeedMessageKey(firstMsgId);
      final renderBox = key?.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null && renderBox.hasSize && renderBox.size.height > 20.0) {
        _newestMessageHeight = renderBox.size.height;
      }
      if (!_isProgrammaticJump && _canActivelyRead && _unreadCount > 0) {
        final newestNumericId = _findNewestNumericMessageId();
        if (newestNumericId != null) {
          _onMessageVisible(newestNumericId);
        }
      }
    }
    final double threshold = _newestMessageHeight;
    
    final bool currentFabVisible = _showScrollDownFabNotifier.value;
    bool shouldShow = currentFabVisible;
    if (_isDetachedHistoryWindow || _jumpHistory.isNotEmpty) {
      shouldShow = true;
    } else if (offset <= threshold) {
      shouldShow = false;
    } else if (delta < 0 && _accumulatedScrollDown >= 80.0 && isScrollingDown) {
      shouldShow = true;
    } else if (delta > 0 && _accumulatedScrollUp >= 120.0) {
      shouldShow = false;
    }

    if (shouldShow != currentFabVisible) {
      _showScrollDownFabNotifier.value = shouldShow;
      if (shouldShow) {
        _accumulatedScrollDown = 0;
      } else {
        _accumulatedScrollUp = 0;
      }
    }

    if ((offset - _lastStickyDateEvalOffset).abs() >= 48.0) {
      _lastStickyDateEvalOffset = offset;
      _scheduleStickyDateUpdate();
    }
  }

  double _lastStickyDateEvalOffset = -1000.0;
  bool _hasOpenedEmojiPanelOnce = false;

  void _scheduleStickyDateUpdate() {
    if (_stickyDatePostFrameScheduled) return;
    _stickyDatePostFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stickyDatePostFrameScheduled = false;
      if (mounted) {
        _updateFloatingDateOnScroll();
      }
    });
  }

  /// Updates which day span owns the top sticky date slot.
  /// Exact inline-vs-sticky visibility and push-handoff are evaluated during
  /// flushPaint() by InlineChatDateHeader and FloatingChatDateHeader.
  void _updateFloatingDateOnScroll() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      _scheduleStickyDateUpdate();
      return;
    }

    if (!mounted || _daySpans.isEmpty) {
      if (_stickyDateStateNotifier.value != StickyDateState.empty) {
        _stickyDateStateNotifier.value = StickyDateState.empty;
      }
      return;
    }

    final stickyBox =
        _stickyDateSlotKey.currentContext?.findRenderObject() as RenderBox?;
    if (stickyBox == null || !stickyBox.attached || !stickyBox.hasSize) {
      _scheduleStickyDateUpdate();
      return;
    }
    final stickyTopY = stickyBox.localToGlobal(Offset.zero).dy;

    int? minActiveIdx;
    int? maxActiveIdx;
    bool activeRangeComputed = false;
    void ensureActiveRange() {
      if (activeRangeComputed) return;
      activeRangeComputed = true;
      for (int i = 0; i < _feedItems.length; i++) {
        final key = _messageKeys[_feedItems[i].id];
        final box = key?.currentContext?.findRenderObject() as RenderBox?;
        if (isChatRenderBoxActivelyLaidOut(box)) {
          minActiveIdx ??= i;
          maxActiveIdx = i;
        }
      }
    }

    int? activeSpanIdx;
    for (int s = 0; s < _daySpans.length; s++) {
      final span = _daySpans[s];
      final sepKey = _dateSeparatorKeyForFeedIndex(span.day, span.oldestIdx);
      final sepBox = sepKey.currentContext?.findRenderObject() as RenderBox?;

      bool isAtOrAboveSticky;
      if (isChatRenderBoxActivelyLaidOut(sepBox)) {
        final sepTopY = sepBox!.localToGlobal(Offset.zero).dy;
        isAtOrAboveSticky = sepTopY <= stickyTopY + 0.5;
      } else {
        final oldestItemKey = _messageKeys[_feedItems[span.oldestIdx].id];
        final oldestItemBox =
            oldestItemKey?.currentContext?.findRenderObject() as RenderBox?;
        if (isChatRenderBoxActivelyLaidOut(oldestItemBox)) {
          final itemTopY = oldestItemBox!.localToGlobal(Offset.zero).dy;
          isAtOrAboveSticky = itemTopY <= stickyTopY + 0.5;
        } else {
          ensureActiveRange();
          if (maxActiveIdx != null && minActiveIdx != null) {
            if (span.oldestIdx > maxActiveIdx!) {
              isAtOrAboveSticky = true;
            } else if (span.oldestIdx < minActiveIdx!) {
              isAtOrAboveSticky = false;
            } else {
              isAtOrAboveSticky = false;
              for (int i = span.oldestIdx; i >= minActiveIdx!; i--) {
                final k = _messageKeys[_feedItems[i].id];
                final b = k?.currentContext?.findRenderObject() as RenderBox?;
                if (isChatRenderBoxActivelyLaidOut(b)) {
                  isAtOrAboveSticky =
                      b!.localToGlobal(Offset.zero).dy <= stickyTopY + 0.5;
                  break;
                }
              }
            }
          } else {
            isAtOrAboveSticky = false;
          }
        }
      }

      if (isAtOrAboveSticky) {
        activeSpanIdx = s;
        break;
      }
    }

    final effectiveSpanIdx = activeSpanIdx ?? (_daySpans.length - 1);
    final activeSpan = _daySpans[effectiveSpanIdx];
    final nextNewerSpan =
        effectiveSpanIdx > 0 ? _daySpans[effectiveSpanIdx - 1] : null;

    final nextState = StickyDateState(
      day: activeSpan.day,
      label: _formatDateLabel(activeSpan.sampleDt),
      sameDaySepKey:
          _dateSeparatorKeyForFeedIndex(activeSpan.day, activeSpan.oldestIdx),
      nextDaySepKey: nextNewerSpan != null
          ? _dateSeparatorKeyForFeedIndex(
              nextNewerSpan.day,
              nextNewerSpan.oldestIdx,
            )
          : null,
      hasOlderDay: effectiveSpanIdx < _daySpans.length - 1,
    );

    if (_stickyDateStateNotifier.value != nextState) {
      _stickyDateStateNotifier.value = nextState;
    }
  }

  /// Opens the Theaver chat media calendar at [initialDate] and jumps to the selected day.
  Future<void> _openCalendarForDate(DateTime initialDate) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _dismissKeyboardAndEmoji();
    final selectedDay = await ChatHistoryCalendar.show(
      context: context,
      chatId: targetChatId,
      initialDate: initialDate,
      currentMessages: _messages,
    );
    if (selectedDay == null ||
        selectedDay.firstMessageId.isEmpty ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    await _jumpToCalendarDay(selectedDay);
  }

  void _pushCurrentPositionToJumpHistory() {
    if (_feedItems.isEmpty) return;
    String fromId = _feedItems.first.id;
    for (int i = 0; i < _feedItems.length; i++) {
      final box = _messageKeys[_feedItems[i].id]
          ?.currentContext
          ?.findRenderObject() as RenderBox?;
      if (box != null && box.attached && box.hasSize) {
        fromId = _feedItems[i].id;
        break;
      }
    }
    if (fromId.isNotEmpty &&
        (_jumpHistory.isEmpty || _jumpHistory.last != fromId)) {
      _jumpHistory.add(fromId);
      _showScrollDownFabNotifier.value = true;
    }
  }

  Future<void> _jumpToCalendarDay(ChatCalendarDayInfo dayInfo) async {
    // Save current visible message into _jumpHistory so ScrollDownFab returns back
    _pushCurrentPositionToJumpHistory();

    await _scrollToMessage(
      dayInfo.firstMessageId,
      alignment: 0.78,
      highlight: true,
    );
  }

  void _applyChatDetailsResult(Map<String, dynamic> chatResult) {
    if (!_isSameAccountSession) return;
    if (chatResult['success'] != true || !mounted) return;
    final chat = chatResult['chat'] as ChatDetails;
    if (chat.id != widget.chatId) return;
    ChatInstantCache.instance.putChatDetails(chat);
    final chatPinned = chat.pinnedMessage;
    final bool serverHasPins = chatPinned != null ||
        (chat.pinnedMessageId != null && chat.pinnedMessageId! > 0) ||
        chat.pinnedMessageIds.isNotEmpty;
    final prevChatType = _chatType;
    final prevProtected = _hasProtectedContent;
    final peerIdForBlock = _otherUserId ??
        widget.otherUserId ??
        chat.participants
            .where((p) => p.id != _currentUserId)
            .map((p) => p.id)
            .firstOrNull;
    final bool nextBlockedByMe =
        chat.chatType == 'private' && chat.isBlockedByMe;
    if (chat.chatType == 'private' &&
        peerIdForBlock != null &&
        peerIdForBlock.isNotEmpty) {
      ProfileInstantCache.instance.setUserBlocked(
        peerIdForBlock,
        chat.isBlockedByMe,
      );
    }
    final bool nextPeerDeleted =
        chat.chatType == 'private' && chat.otherUserIsDeleted;
    final bool nextCanSend = chat.canSendMessages;
    final bool chatMetaChanged = _chatType != chat.chatType ||
        _hasProtectedContent != chat.hasProtectedContent ||
        _autoDeleteSeconds != chat.messageAutoDeleteTime ||
        _isBlockedByMe != nextBlockedByMe ||
        _isPeerDeleted != nextPeerDeleted ||
        _canSendMessages != nextCanSend ||
        (chat.chatType == 'system' &&
            ((chat.name.isNotEmpty && _chatName != chat.name) ||
                _chatAvatar != chat.avatarUrl ||
                !_isVerified)) ||
        (!serverHasPins &&
            (_pinnedMessage != null || _pinnedMessages.isNotEmpty)) ||
        (chatPinned != null && _pinnedMessage?.id != chatPinned.id);
    if (chatMetaChanged) {
      setState(() {
        _chatType = chat.chatType;
        _hasProtectedContent = chat.hasProtectedContent;
        _autoDeleteSeconds = chat.messageAutoDeleteTime;
        _isBlockedByMe = nextBlockedByMe;
        _isPeerDeleted = nextPeerDeleted;
        _canSendMessages = nextCanSend;
        if (chat.chatType == 'system') {
          if (chat.name.isNotEmpty) {
            _chatName = chat.name;
          }
          if (chat.avatarUrl != null && chat.avatarUrl!.isNotEmpty) {
            _chatAvatar = chat.avatarUrl;
          }
          _isVerified = true;
        }
        if (!serverHasPins) {
          _pinnedMessage = null;
          _pinnedMessages = [];
          _currentPinnedIndex = 0;
        } else if (chatPinned != null) {
          _pinnedMessage = chatPinned;
          if (_pinnedMessages.isEmpty) {
            _pinnedMessages = [chatPinned];
            _currentPinnedIndex = 0;
          } else {
            _currentPinnedIndex =
                _currentPinnedIndex.clamp(0, _pinnedMessages.length - 1);
          }
        }
      });
      if (prevProtected != _hasProtectedContent) {
        _syncScreenProtection();
      }
      if (_isComposerBlockedByPeerState) {
        _stopMyTyping();
        _stopRecordingActionBroadcast();
      }
      if (prevChatType != _chatType && _chatType == 'system') {
        _scheduleViewportUnreadCapture(queueIfReady: _canActivelyRead);
      }
    }
    unawaited(_loadChatAppearance());
    if (chat.chatType == 'saved') {
      unawaited(_loadSavedTags());
    }
    if (serverHasPins) {
      unawaited(_loadPinnedMessagesList());
    }
    unawaited(_loadScheduledCount());
    // Find the other participant for private chat
    for (var participant in chat.participants) {
      if (participant.id != _currentUserId) {
        final unameLower = participant.username.toLowerCase();
        final dnameLower = participant.displayName.toLowerCase();
        final isBotPeer = participant.isBot ||
            unameLower == 'botmother' ||
            dnameLower == 'botmother' ||
            unameLower == 'walt' ||
            dnameLower == 'walt' ||
            unameLower.endsWith('bot');
        final isVerifiedPeer = participant.isVerified ||
            chat.isVerified ||
            unameLower == 'botmother' ||
            unameLower == 'walt';
        final nextName = participant.displayName.isNotEmpty
            ? participant.displayName
            : participant.username;
        ChatInstantCache.instance.putPrivatePeerMeta(
          widget.chatId,
          isBot: isBotPeer,
          isVerified: isVerifiedPeer,
          username: participant.username,
        );
        final bool peerChanged = _chatName != nextName ||
            _chatAvatar != participant.avatarUrl ||
            _otherUserId != participant.id ||
            _otherUsername != participant.username ||
            _isOtherUserOnline != participant.isOnline ||
            _otherUserLastSeen != participant.lastSeen ||
            _otherUserLastSeenStatus != participant.lastSeenStatus ||
            _isBot != isBotPeer ||
            _isVerified != isVerifiedPeer;
        if (peerChanged) {
          setState(() {
            _chatName = nextName;
            _chatAvatar = participant.avatarUrl;
            _otherUserId = participant.id;
            _otherUsername = participant.username;
            _isOtherUserOnline = participant.isOnline;
            _otherUserLastSeen = participant.lastSeen;
            _otherUserLastSeenStatus = participant.lastSeenStatus;
            _isBot = isBotPeer;
            _isVerified = isVerifiedPeer;
          });
        }
        if (isBotPeer && participant.id.isNotEmpty) {
          final targetChatId = widget.chatId;
          final epoch = _chatSessionEpoch;
          unawaited(
            BotService.getBotInfo(
              participant.id,
              chatId: targetChatId,
              forceRefresh: true,
            ).then((info) {
              if (_isStaleChatSession(targetChatId, epoch) || info == null) {
                return;
              }
              final prevJson =
                  _botInfo != null ? jsonEncode(_botInfo!.toJson()) : null;
              final nextJson = jsonEncode(info.toJson());
              if (prevJson != nextJson) {
                setState(() => _botInfo = info);
              }
            }),
          );
        }
        final lastSeenIso = participant.lastSeen?.toUtc().toIso8601String();
        try {
          final db = AppDatabase();
          unawaited(db.updateChatPresence(
            widget.chatId,
            otherUserId: participant.id,
            isOnline: participant.isOnline,
            lastSeen: lastSeenIso,
            lastSeenStatus: participant.lastSeenStatus,
          ));
          unawaited(db.updateUserStatus(
            participant.id,
            isOnline: participant.isOnline,
            lastSeen: lastSeenIso,
            lastSeenStatus: participant.lastSeenStatus,
            clearLastSeen: participant.lastSeen == null,
          ));
        } catch (_) {}
        ProfileInstantCache.instance.prefetchUser(
          participant.id,
          chatId: widget.chatId,
        );
        unawaited(_loadNonContactMetadata());
        break;
      }
    }
  }

  Future<void> _loadSavedKeyboardHeight() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedHeight = prefs.getDouble('keyboard_height');
      if (savedHeight != null &&
          savedHeight > 100 &&
          !_isStaleChatSession(targetChatId, epoch)) {
        ChatInstantCache.instance
            .setKeyboardHeight(savedHeight, chatId: targetChatId);
        if ((savedHeight - _keyboardHeight).abs() > 0.5) {
          setState(() {
            _keyboardHeight = savedHeight;
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading keyboard height: $e');
    }
  }

  Future<void> _loadData() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    // Launch messages, user ID, chat details, and unread info in parallel so
    // unread divider & read tracking never block on chat metadata.
    final loadMessagesFuture = _loadMessages();
    final userIdFuture = AuthService.getUserId();
    final unreadFuture = ChatService.getUnreadInfo(chatId: targetChatId);
    final chatFuture = ChatService.getChat(targetChatId);
    unawaited(_loadSavedKeyboardHeight());

    final initialMsgId = widget.initialMessageId?.trim();
    bool reachedInitialMessage = false;
    if (initialMsgId != null &&
        initialMsgId.isNotEmpty &&
        _findFeedIndexForMessage(initialMsgId) != -1) {
      reachedInitialMessage = await _scrollToMessage(initialMsgId);
      if (_isStaleChatSession(targetChatId, epoch)) return;
    }

    final userId = await userIdFuture;
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    if (userId != _currentUserId) {
      setState(() {
        _currentUserId = userId;
        if (_seedLocalUnreadDividerIfNeeded()) {
          _updateFeedItems();
        }
      });
      _searchController.resetForChat(
        chatId: targetChatId,
        accountEpoch: epoch,
        currentUserId: userId,
      );
      _searchController.updateLoadedMessages(_messages);
      _outboxController.resetForSession(
        chatId: targetChatId,
        accountEpoch: epoch,
        ownerUserId: userId,
      );
      _outboxController.bindExecutor(_retryMessageWithResult);
      _outboxController.syncFailedMessages(_messages);
      unawaited(
        _initTranslateControllerForSession(
          Localizations.maybeLocaleOf(context)?.languageCode ?? 'ru',
        ),
      );
      unawaited(_loadNonContactMetadata());
    }

    // Apply chat details as soon as available without blocking unread positioning
    unawaited(
      chatFuture.then((res) {
        if (_isStaleChatSession(targetChatId, epoch)) return;
        _applyChatDetailsResult(res);
      }).catchError((_) {}),
    );

    // Get unread info
    try {
      try {
        final unreadInfo = await unreadFuture;
        if (_isStaleChatSession(targetChatId, epoch)) return;
        if (unreadInfo['success'] == true) {
          final serverUnread = unreadInfo['unread_count'] as int? ?? 0;
          final isMarkedUnread = unreadInfo['is_marked_unread'] == true ||
              ((_unreadCountProvider ?? UnreadCountProvider.activeInstance)
                      ?.isMarkedUnread(targetChatId) ??
                  false);
          final serverReactions =
              unreadInfo['unread_reactions_count'] as int? ??
                  _unreadReactionsCount;
          final bool keepManualMarkHidden = serverUnread == 0 &&
              isMarkedUnread &&
              (!_isTileVisible || !_isAppResumed);
          final serverFirstUnread =
              unreadInfo['first_unread_message_id'] as String?;
          setState(() {
            _unreadCount = keepManualMarkHidden ? -1 : serverUnread;
            _unreadReactionsCount = serverReactions;
            if (serverReactions == 0) {
              _unreadReactionMessageIds.clear();
            }
            if (serverUnread > 0 && serverFirstUnread != null) {
              _firstUnreadMessageId = serverFirstUnread;
              _showUnreadDivider = true;
              _unreadDividerSeededLocally = false;
            } else if (serverUnread == 0 && _unreadDividerSeededLocally) {
              _clearUnreadDividerState();
            } else if (serverFirstUnread != null) {
              _firstUnreadMessageId = serverFirstUnread;
            }
            _updateFeedItems();
          });
          if (serverReactions > 0) {
            unawaited(_refreshUnreadReactionIds());
          }
          if (serverUnread == 0 && isMarkedUnread && _isTileVisible && _isAppResumed) {
            (_unreadCountProvider ?? UnreadCountProvider.activeInstance)
                ?.clear(targetChatId);
            try {
              await AppDatabase().updateUnreadCount(targetChatId, 0);
            } catch (_) {}
            if (_isStaleChatSession(targetChatId, epoch)) return;
            unawaited(ChatService.unmarkChatUnread(targetChatId));
          } else {
            try {
              (_unreadCountProvider ?? UnreadCountProvider.activeInstance)
                  ?.setCount(
                targetChatId,
                keepManualMarkHidden ? -1 : serverUnread,
              );
            } catch (_) {}
          }
        }
      } catch (_) {}

      // Ensure message loading has completed
      await loadMessagesFuture;
      if (_isStaleChatSession(targetChatId, epoch)) return;

      // Scroll to initial message if specified (e.g. from cross-chat or storage navigation)
      if (initialMsgId != null && initialMsgId.isNotEmpty) {
        if (!reachedInitialMessage) {
          await _scrollToMessage(initialMsgId);
          if (_isStaleChatSession(targetChatId, epoch)) return;
        }
      } else if (_firstUnreadMessageId != null) {
        // Scroll to first unread message if exists (before marking as read,
        // so user can see where they left off)
        await _scrollToFirstUnread();
        if (_isStaleChatSession(targetChatId, epoch)) return;
      } else if (_unreadCount > 0 && _isTileVisible && _isAppResumed) {
        // If user opened chat without an unread divider anchor, mark messages as read
        await _markAllMessagesAsRead();
        if (_isStaleChatSession(targetChatId, epoch)) return;
      }
    } finally {
      if (!_isStaleChatSession(targetChatId, epoch) &&
          !_isInitialPositionReady) {
        _isInitialPositionReady = true;
        setState(() {});
        _scheduleViewportUnreadCapture(queueIfReady: true);
      }
    }
  }

  Future<void> _loadMessages() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final bool hadInitialMessages = _messages.isNotEmpty;
    if (_messages.isEmpty && !_isLoading) {
      setState(() => _isLoading = true);
    }

    final bool hasSavedFilter = _chatType == 'saved' &&
        ((_selectedSavedTag != null && _selectedSavedTag!.isNotEmpty) ||
            (_selectedSavedPeerKey != null &&
                _selectedSavedPeerKey!.isNotEmpty));

    if (hasSavedFilter) {
      final result = await ChatService.getMessages(
        chatId: targetChatId,
        limit: 50,
        tag: _selectedSavedTag,
        savedPeerKey: _selectedSavedPeerKey,
      );
      if (_isStaleChatSession(targetChatId, epoch)) return;
      setState(() {
        _isLoading = false;
        if (result['success'] == true) {
          final serverMessages = result['messages'] as List<Message>;
          _hasMoreMessages = false;
          _messages
            ..clear()
            ..addAll(serverMessages);
          _sortMessagesDescending(_messages);
          _updateFeedItems();
        }
      });
      return;
    }

    // 1. Сначала загрузить из Drift (мгновенно, offline-first)
    final db = AppDatabase();
    List<DbMessage> localMessages = [];
    try {
      localMessages = await db.getMessages(targetChatId, limit: 50);
    } catch (e) {
      debugPrint('Drift getMessages error: $e');
    }
    if (_isStaleChatSession(targetChatId, epoch)) return;

    if (localMessages.isNotEmpty) {
      // Обработать "зависшие" sending-сообщения:
      // - Если serverId уже установлен → сообщение было подтверждено, исправить на sent
      // - Если localId активно загружается в MediaSendCoordinator → оставить sending
      // - Если serverId null и не активно → приложение закрылось до подтверждения, пометить как failed
      final activeLocalIds = MediaSendCoordinator.instance.activeLocalIds;
      final fixedMessages = localMessages.map((m) {
        if (m.sendStatus == MessageSendStatus.sending.index) {
          if (m.serverId != null) {
            // Сообщение было подтверждено сервером, но статус не обновился
            db.updateMessageSendStatus(
                m.localId, m.serverId!, MessageSendStatus.sent.index);
            return m.copyWith(sendStatus: MessageSendStatus.sent.index);
          } else if (activeLocalIds.contains(m.localId) ||
              (_isSending &&
                  _messages.any(
                      (em) => em.localId == m.localId && em.sendStatus == 0))) {
            return m;
          } else {
            // Действительно зависшее сообщение
            db.updateMessageStatus(m.localId, MessageSendStatus.failed.index);
            return m.copyWith(sendStatus: MessageSendStatus.failed.index);
          }
        }
        return m;
      }).toList();

      final parsedLocal =
          fixedMessages.map((m) => Message.fromDbMessage(m)).toList();
      _sortMessagesDescending(parsedLocal);
      ChatInstantCache.instance.putMessages(targetChatId, parsedLocal);

      final bool needsLocalUiUpdate = _isLoading ||
          !ChatInstantCache.messagesEqual(_messages, parsedLocal) ||
          (_showUnreadDivider &&
              _firstUnreadMessageId != null &&
              _firstUnreadFeedIndex == -1);
      if (needsLocalUiUpdate) {
        setState(() {
          _isLoading = false;
          _messages.clear();
          _messages.addAll(parsedLocal);
          _hasMoreMessages = localMessages.length >= 50;
          for (final m in _messages) {
            if (m.reactions.isNotEmpty) {
              _messageReactions[m.id] = Map.from(m.reactions);
            }
            if (m.myReactions.isNotEmpty) {
              _myReactions[m.id] = Set.from(m.myReactions);
            }
          }
          _seedLocalUnreadDividerIfNeeded();
          _updateFeedItems();
        });
      } else if (_seedLocalUnreadDividerIfNeeded()) {
        setState(() {
          _updateFeedItems();
        });
      }
      _scheduleViewportUnreadCapture(queueIfReady: _canActivelyRead);
      _resolvePendingDraftReply();

      if (!hadInitialMessages &&
          widget.initialMessageId == null &&
          (_firstUnreadMessageId == null || _unreadCount == 0)) {
        _scrollToBottom();
      }
    }

    // 2. Затем загрузить с сервера (обновление)
    final result =
        await ChatService.getMessages(chatId: targetChatId, limit: 50);
    if (_isStaleChatSession(targetChatId, epoch)) return;

    if (result['success'] == true) {
      final serverMessages = result['messages'] as List<Message>;
      final nextHasMore =
          result['has_more'] as bool? ?? (serverMessages.length >= 50);

      // Сохранить pending/failed сообщения из текущего списка и Drift (их нет на сервере)
      final activeLocalIds = MediaSendCoordinator.instance.activeLocalIds;
      final Map<String, Message> pendingByKey = {};
      try {
        final dbRows = await db.getMessages(targetChatId, limit: 50);
        if (_isStaleChatSession(targetChatId, epoch)) return;
        for (final row in dbRows) {
          if (row.sendStatus == 0 || row.sendStatus == 2) {
            if (row.sendStatus == 0 &&
                row.serverId == null &&
                !activeLocalIds.contains(row.localId) &&
                !(_isSending &&
                    _messages.any((em) =>
                        em.localId == row.localId && em.sendStatus == 0))) {
              await db.updateMessageStatus(
                  row.localId, MessageSendStatus.failed.index);
              if (_isStaleChatSession(targetChatId, epoch)) return;
              final failedMsg = Message.fromDbMessage(
                  row.copyWith(sendStatus: MessageSendStatus.failed.index));
              pendingByKey[failedMsg.localId ?? failedMsg.id] = failedMsg;
            } else {
              final pendingMsg = Message.fromDbMessage(row);
              pendingByKey[pendingMsg.localId ?? pendingMsg.id] = pendingMsg;
            }
          }
        }
      } catch (e) {
        debugPrint('Drift unsent messages merge error: $e');
      }
      if (_isStaleChatSession(targetChatId, epoch)) return;
      for (final m in _messages) {
        if (m.sendStatus != 1 && m.localId != null) {
          pendingByKey.putIfAbsent(m.localId!, () => m);
        }
      }
      final pendingMessages = pendingByKey.values.toList();

      // Merge server messages without truncating older messages already loaded into _messages
      final Map<String, Message> mergedById = {};
      final Map<String, Message> existingByLocalId = {};
      for (final m in _messages) {
        mergedById[m.id] = m;
        if (m.localId != null && m.localId!.isNotEmpty) {
          existingByLocalId[m.localId!] = m;
        }
      }
      final Set<String> serverLocalIds = {};
      for (final m in serverMessages) {
        if (m.localId != null && m.localId!.isNotEmpty) {
          serverLocalIds.add(m.localId!);
        }
        final existing = mergedById[m.id] ??
            (m.localId != null && m.localId!.isNotEmpty
                ? existingByLocalId[m.localId!]
                : null);
        if (existing != null) {
          if (existing.id != m.id) {
            mergedById.remove(existing.id);
          }
          mergedById[m.id] = m.copyWith(
            localId: m.localId ?? existing.localId,
            isQuote: m.isQuote || existing.isQuote,
            quoteText: m.quoteText ?? existing.quoteText,
            quoteOffset:
                m.quoteOffset != 0 ? m.quoteOffset : existing.quoteOffset,
            quoteLength:
                m.quoteLength != 0 ? m.quoteLength : existing.quoteLength,
          );
        } else {
          mergedById[m.id] = m;
        }
      }
      for (final pending in pendingMessages) {
        final lId = pending.localId;
        final alreadyPresentByLocal = lId != null &&
            lId.isNotEmpty &&
            (serverLocalIds.contains(lId) ||
                mergedById.values.any((m) => m.localId == lId));
        if (!mergedById.containsKey(pending.id) && !alreadyPresentByLocal) {
          mergedById[pending.id] = pending;
        }
      }

      final mergedList = mergedById.values.toList();
      _sortMessagesDescending(mergedList);
      ChatInstantCache.instance.putMessages(targetChatId, mergedList);

      final bool needsUiUpdate = _isLoading ||
          _hasMoreMessages != nextHasMore ||
          !ChatInstantCache.messagesEqual(_messages, mergedList) ||
          (_showUnreadDivider &&
              _firstUnreadMessageId != null &&
              _firstUnreadFeedIndex == -1);

      if (needsUiUpdate) {
        setState(() {
          _isLoading = false;
          _hasMoreMessages = nextHasMore;
          _messages.clear();
          _messageReactions.clear();
          _myReactions.clear();
          _messageReactionUsers.clear();
          _messageReactionCustomMeta.clear();
          _messages.addAll(mergedList);

          for (final m in _messages) {
            if (m.reactions.isNotEmpty) {
              _messageReactions[m.id] = Map.from(m.reactions);
            }
            if (m.myReactions.isNotEmpty) {
              _myReactions[m.id] = Set.from(m.myReactions);
            }
            if (m.reactionUsers.isNotEmpty) {
              _messageReactionUsers[m.id] = {
                for (final e in m.reactionUsers.entries)
                  e.key: List<ReactionUser>.from(e.value),
              };
            }
            if (m.reactionCustomMeta.isNotEmpty) {
              _messageReactionCustomMeta[m.id] =
                  Map<String, ReactionCustomMeta>.from(m.reactionCustomMeta);
            }
          }
          _seedLocalUnreadDividerIfNeeded();
          _updateFeedItems();
        });
      } else if (_seedLocalUnreadDividerIfNeeded()) {
        setState(() {
          _updateFeedItems();
        });
      }
      _scheduleViewportUnreadCapture(queueIfReady: _canActivelyRead);
      _resolvePendingDraftReply(serverLoaded: true);

      // Сохранить в Drift для оффлайн-доступа
      try {
        db.saveMessages(
            serverMessages.map((m) => _messageToCompanion(m)).toList());
        if (serverMessages.isNotEmpty) {
          final latest = serverMessages.first;
          db.updateChatLastMessage(
            chatId: targetChatId,
            content: latest.content,
            createdAt: latest.createdAt,
            messageType: latest.messageType,
            isRound: latest.isRound,
            fileUrl: latest.fileUrl,
            groupedId: latest.groupedId,
          );
        }
      } catch (e) {
        debugPrint('Drift saveMessages error: $e');
      }
    } else if (_isLoading) {
      setState(() => _isLoading = false);
    }

    if (!hadInitialMessages &&
        widget.initialMessageId == null &&
        (_firstUnreadMessageId == null || _unreadCount == 0)) {
      _scrollToBottom();
    }
  }

  /// Загрузить старые сообщения (пагинация вверх)
  Future<void> _loadMoreMessages() async {
    if (_isLoadingMore || !_hasMoreMessages) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;

    setState(() => _isLoadingMore = true);

    try {
      final lastMessage = _messages.isNotEmpty ? _messages.last : null;
      final db = AppDatabase();

      String? beforeServerId;
      for (int i = _messages.length - 1; i >= 0; i--) {
        if (int.tryParse(_messages[i].id) != null) {
          beforeServerId = _messages[i].id;
          break;
        }
      }

      final result = await ChatService.getMessages(
        chatId: targetChatId,
        beforeMessageId: beforeServerId,
        beforeCreatedAt: lastMessage?.createdAt,
        limit: 50,
      );
      if (_isStaleChatSession(targetChatId, epoch)) return;

      if (result['success'] == true) {
        final newMessages = result['messages'] as List<Message>;
        _hasMoreMessages =
            result['has_more'] as bool? ?? (newMessages.length >= 50);

        if (!_isDetachedHistoryWindow && newMessages.isNotEmpty) {
          try {
            db.saveMessages(
                newMessages.map((m) => _messageToCompanion(m)).toList());
          } catch (e) {
            debugPrint('Drift saveMessages error: $e');
          }
        }

        setState(() {
          final existingIds = <String>{
            for (final m in _messages) m.id,
            for (final m in _messages)
              if (m.localId != null && m.localId!.isNotEmpty) m.localId!,
          };
          for (final m in newMessages) {
            if (!existingIds.contains(m.id) &&
                (m.localId == null || !existingIds.contains(m.localId))) {
              _messages.add(m);
              existingIds.add(m.id);
              if (m.localId != null && m.localId!.isNotEmpty) {
                existingIds.add(m.localId!);
              }
              if (m.reactions.isNotEmpty) {
                _messageReactions[m.id] = Map.from(m.reactions);
              }
              if (m.myReactions.isNotEmpty) {
                _myReactions[m.id] = Set.from(m.myReactions);
              }
            }
          }
          _sortMessagesDescending(_messages);
          _updateFeedItems();
          _isLoadingMore = false;
        });
        return;
      }

      // Offline fallback: load from local SQLite only when not in a detached history window
      if (!_isDetachedHistoryWindow) {
        try {
          final localMessages = await db.getMessages(
            targetChatId,
            beforeCreatedAt: lastMessage?.createdAt,
            limit: 50,
          );
          if (_isStaleChatSession(targetChatId, epoch)) return;

          if (localMessages.isNotEmpty) {
            setState(() {
              final existingIds = <String>{
                for (final m in _messages) m.id,
                for (final m in _messages)
                  if (m.localId != null && m.localId!.isNotEmpty) m.localId!,
              };
              for (final m
                  in localMessages.map((m) => Message.fromDbMessage(m))) {
                if (!existingIds.contains(m.id) &&
                    (m.localId == null || !existingIds.contains(m.localId))) {
                  _messages.add(m);
                  existingIds.add(m.id);
                  if (m.localId != null && m.localId!.isNotEmpty) {
                    existingIds.add(m.localId!);
                  }
                  if (m.reactions.isNotEmpty) {
                    _messageReactions[m.id] = Map.from(m.reactions);
                  }
                  if (m.myReactions.isNotEmpty) {
                    _myReactions[m.id] = Set.from(m.myReactions);
                  }
                }
              }
              _sortMessagesDescending(_messages);
              _hasMoreMessages = localMessages.length >= 50;
              _updateFeedItems();
              _isLoadingMore = false;
            });
            return;
          }
        } catch (e) {
          debugPrint('Drift loadMore fallback error: $e');
        }
      }
    } finally {
      if (_chatSessionEpoch == epoch) {
        if (mounted && _isLoadingMore) {
          setState(() => _isLoadingMore = false);
        } else {
          _isLoadingMore = false;
        }
      }
    }
  }

  /// Конвертация Message → MessagesCompanion для Drift
  MessagesCompanion _messageToCompanion(
    Message msg, {
    String? chatIdOverride,
  }) {
    final hasServerId = msg.sendStatus == 1 && msg.id.isNotEmpty;
    final effectiveChatId =
        msg.chatId.isNotEmpty ? msg.chatId : (chatIdOverride ?? widget.chatId);
    return MessagesCompanion(
      serverId: hasServerId ? Value(msg.id) : const Value.absent(),
      localId: Value(msg.localId ?? msg.id),
      chatId: Value(effectiveChatId),
      senderId: Value(msg.senderId),
      content: Value(msg.content),
      messageType: Value(msg.messageType),
      fileUrl: Value(msg.fileUrl),
      fileName: Value(msg.fileName),
      replyToMessageId: Value(msg.replyToMessageId),
      isQuote: Value(msg.isQuote),
      quoteText: Value(msg.quoteText),
      quoteOffset: Value(msg.quoteOffset),
      quoteLength: Value(msg.quoteLength),
      replyToSenderId: Value(msg.replyInfo?.senderId),
      replyToSenderName: Value(msg.replyInfo?.senderName),
      replyToContent: Value(msg.replyInfo?.content),
      replyToMessageType: Value(msg.replyInfo?.messageType ?? 'text'),
      isRead: Value(msg.isRead),
      isEdited: Value(msg.isEdited),
      sendStatus: Value(msg.sendStatus),
      senderName: Value(msg.senderName),
      senderAvatarUrl: Value(msg.senderAvatarUrl),
      createdAt: Value(msg.createdAt),
      reactions: msg.reactions.isNotEmpty || msg.myReactions.isNotEmpty
          ? Value(jsonEncode({
              'reactions': msg.reactions,
              'my_reactions': msg.myReactions.toList(),
            }))
          : const Value.absent(),
      isRound: Value(msg.isRound),
      groupedId: Value(msg.groupedId),
      entities: msg.entities.isNotEmpty
          ? Value(jsonEncode(msg.entities.map((e) => e.toJson()).toList()))
          : const Value.absent(),
      linkPreviewOptions: msg.linkPreviewOptions != null
          ? Value(jsonEncode(msg.linkPreviewOptions!.toJson()))
          : const Value.absent(),
      mediaPayload: (msg.mediaPayload != null && msg.mediaPayload!.isNotEmpty) ||
              msg.readAt != null ||
              msg.listenedAt != null ||
              msg.isListened
          ? Value(jsonEncode({
              if (msg.mediaPayload != null) ...msg.mediaPayload!,
              if (msg.readAt != null) 'read_at': msg.readAt,
              if (msg.listenedAt != null) 'listened_at': msg.listenedAt,
              if (msg.isListened) 'is_listened': true,
            }))
          : const Value.absent(),
      invertMedia: Value(msg.invertMedia),
      isForward: Value(msg.isForward),
      forwardFromId: Value(msg.forwardFromId),
      forwardFromName: Value(msg.forwardFromName),
      forwardFromAvatarUrl: Value(msg.forwardFromAvatarUrl),
      senderCustomizationJson: Value(msg.senderCustomization?.toJsonString()),
      hasMediaSpoiler: Value(msg.hasMediaSpoiler),
      expiresAt: Value(msg.expiresAt),
      ttlSeconds: Value(msg.ttlSeconds),
      isViewOnce: Value(msg.isViewOnce),
      viewedAt: Value(msg.viewedAt),
      isBurned: Value(msg.isBurned),
      replyToChatId: Value(msg.replyToChatId),
      replyToChatName: Value(msg.replyToChatName),
      replyToChatType: Value(msg.replyToChatType),
      effectId: Value(msg.effectId),
      savedTagsJson: msg.savedTags.isNotEmpty
          ? Value(jsonEncode(msg.savedTags))
          : const Value.absent(),
    );
  }

  /// Scroll to the first unread message with mounted-anchor navigation
  Future<void> _scrollToFirstUnread() async {
    if (_firstUnreadMessageId == null || _hasScrolledToUnread) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final targetUnreadMessageId = _firstUnreadMessageId!;
    _hasScrolledToUnread = true;

    await ensureEndOfFrame();
    if (_isStaleChatSession(targetChatId, epoch) ||
        !_scrollController.hasClients) {
      return;
    }

    const double topReadingAlignment = 0.82;
    _isProgrammaticJump = true;
    try {
      if (_unreadSeparatorKey.currentContext != null) {
        await Scrollable.ensureVisible(
          _unreadSeparatorKey.currentContext!,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: topReadingAlignment,
        );
        if (_isStaleChatSession(targetChatId, epoch)) return;
        return;
      }

      int targetFeedIndex = _firstUnreadFeedIndex;
      if (targetFeedIndex == -1 && _firstUnreadMessageId != null) {
        targetFeedIndex = _findFeedIndexForMessage(_firstUnreadMessageId!);
      }

      if (targetFeedIndex == -1 && _firstUnreadMessageId != null) {
        final found = await _fetchMessagesAround(_firstUnreadMessageId!);
        if (_isStaleChatSession(targetChatId, epoch)) return;
        if (found && _firstUnreadMessageId != null) {
          targetFeedIndex = _findFeedIndexForMessage(_firstUnreadMessageId!);
        }
      }

      if (_isStaleChatSession(targetChatId, epoch) ||
          !_scrollController.hasClients ||
          targetFeedIndex == -1) {
        return;
      }

      await ChatScrollNavigator.scrollToTarget(
        scrollController: _scrollController,
        targetIndex: targetFeedIndex,
        itemCount: _feedItems.length,
        resolveTargetKey: () => _unreadSeparatorKey.currentContext != null
            ? _unreadSeparatorKey
            : _resolveFeedMessageKey(
                _firstUnreadMessageId ?? targetUnreadMessageId,
              ),
        keyForIndex: (idx) => idx >= 0 && idx < _feedItems.length
            ? _messageKeys[_feedItems[idx].id]
            : null,
        isMounted: () => !_isStaleChatSession(targetChatId, epoch),
        alignment: topReadingAlignment,
      );
      if (_isStaleChatSession(targetChatId, epoch)) return;
    } finally {
      if (_chatSessionEpoch == epoch) {
        _isProgrammaticJump = false;
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() {});
          _scheduleStickyDateUpdate();
        }
      }
    }
  }

  Future<bool> _sendMessage({
    String? cleanText,
    List<MessageEntity>? entities,
    LinkPreviewOptions? linkPreviewOptions,
    bool invertMedia = false,
    bool isSilent = false,
    bool hasMediaSpoiler = false,
    bool asDocument = false,
    bool groupItems = true,
    bool? compressImages,
    bool isViewOnce = false,
    int ttlSeconds = 0,
    String? effectId,
    bool preserveComposerDraft = false,
    List<File>? overrideFiles,
    Map<String, String>? captionsByPath,
  }) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final String controllerCleanText = _textController.cleanText.trimRight();
    final List<MessageEntity> controllerEntities = _textController.entities;
    final String text = (cleanText ?? controllerCleanText).trimRight();
    final List<MessageEntity> resolvedEntities = entities ?? controllerEntities;
    final bool hasOverrideFiles =
        overrideFiles != null && overrideFiles.isNotEmpty;
    final bool hasFilesToSend = hasOverrideFiles || _attachedFiles.isNotEmpty;
    if (_isComposerBlockedByPeerState) {
      return false;
    }
    if ((text.trim().isEmpty &&
            !(_isEditing && _editingHasMedia) &&
            !hasFilesToSend &&
            _stagedForward == null) ||
        (!hasFilesToSend && _isSending)) {
      return false;
    }

    if (!_isEditing && _stagedForward != null) {
      final staged = _stagedForward!;
      setState(() => _stagedForward = null);
      final fwdRes = await ChatService.forwardMessages(
        toChatId: targetChatId,
        fromChatId: staged.fromChatId,
        messageIds: staged.messages.map((m) => m.id).toList(),
        hideSender: staged.hideSender,
        hideCaption: staged.hideCaption,
      );
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        if (fwdRes['success'] == true) {
          setState(() => _clearUnreadDividerState());
          _triggerSilentSync();
        } else {
          GlassToastService().showError(
            context,
            fwdRes['message']?.toString() ?? 'Ошибка пересылки',
          );
        }
      }
      if (_isStaleChatSession(targetChatId, epoch)) {
        return false;
      }
      if (text.trim().isEmpty && !hasFilesToSend) {
        return fwdRes['success'] == true;
      }
    }

    if (_isEditing && _editingMessageId != null) {
      final messageId = _editingMessageId!;
      final List<File> replacementFiles = List<File>.from(_attachedFiles);
      if (replacementFiles.isNotEmpty) {
        _clearAttachedFiles();
      }
      _cancelEditing();
      try {
        final String effectiveText = text;
        final List<MessageEntity>? effectiveEntities =
            resolvedEntities.isNotEmpty ? resolvedEntities : null;
        String? repFileUrl;
        String? repFileName;
        String? repMsgType;
        Map<String, dynamic>? repPayload;
        if (replacementFiles.isNotEmpty) {
          final file = replacementFiles.first;
          final isVideo = _isVideoFile(file.path);
          final isImg = _isImageFile(file.path);
          final up = await _fileService.uploadFileChunked(
            file,
            compressImage: isImg,
          );
          repFileUrl = up.url;
          repFileName = up.fileName;
          repMsgType = isVideo
              ? 'video'
              : (isImg ? 'image' : _getMessageTypeFromMimeType(up.mimeType));
          repPayload = up.toMediaPayload();
          if (!_isSameAccountSession) return false;
        }

        final res = await ChatService.editMessage(
          chatId: targetChatId,
          messageId: messageId,
          content: effectiveText,
          entities: effectiveEntities,
          fileUrl: repFileUrl,
          fileName: repFileName,
          messageType: repMsgType,
          mediaPayload: repPayload,
        );
        if (res['success'] == true) {
          if (!_isStaleChatSession(targetChatId, epoch)) {
            setState(() {
              final idx = _messages.indexWhere((m) => m.id == messageId);
              if (idx != -1) {
                _messages[idx] = _messages[idx].copyWith(
                  content: effectiveText,
                  entities: effectiveEntities,
                  fileUrl: repFileUrl ?? _messages[idx].fileUrl,
                  fileName: repFileName ?? _messages[idx].fileName,
                  messageType: repMsgType ?? _messages[idx].messageType,
                  mediaPayload: repPayload ?? _messages[idx].mediaPayload,
                  isEdited: true,
                );
                _updateFeedItems();
              }
            });
          }
          if (_isSameAccountSession) {
            await AppDatabase().updateMessageContent(
              messageId,
              effectiveText,
              effectiveEntities != null && effectiveEntities.isNotEmpty
                  ? jsonEncode(effectiveEntities.map((e) => e.toJson()).toList())
                  : null,
              repPayload != null ? jsonEncode(repPayload) : null,
              true,
              null,
              repFileUrl,
              repFileName,
              repMsgType,
            );
          }
        } else {
          if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
            GlassToastService().showError(
              context,
              res['message']?.toString() ??
                  context.l10n.translate('chat_edit_error'),
            );
          }
        }
      } catch (e) {
        debugPrint('Error editing message: $e');
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          GlassToastService().showError(
            context,
            context.l10n.translate('chat_edit_error'),
          );
        }
      }
      return false;
    }

    // Capture reply/quote state and files before clearing
    final replyTo = _replyToMessage;
    final replyIsQuote = _isQuote;
    final replyQuoteText = _quoteText;
    final replyQuoteOffset = _quoteOffset;
    final replyQuoteLength = _quoteLength;
    final replyChatId = _replyToChatId;
    final replyChatName = _replyToChatName;
    final List<File> filesToSend = hasOverrideFiles
        ? List<File>.from(overrideFiles)
        : List<File>.from(_attachedFiles);
    final bool isMediaSend = filesToSend.isNotEmpty;

    final String effectiveContentText = text;
    final List<MessageEntity> mergedEntities = preserveComposerDraft
        ? List<MessageEntity>.from(resolvedEntities)
        : [
            ...resolvedEntities,
            ..._pendingCustomEmojiEntities.where(
              (ce) =>
                  ce.offset >= 0 &&
                  ce.offset + ce.length <= effectiveContentText.length,
            ),
          ];
    if (!preserveComposerDraft) {
      _pendingCustomEmojiEntities.clear();
    }
    final List<MessageEntity>? effectiveEntities =
        mergedEntities.isNotEmpty ? mergedEntities : null;

    _stopMyTyping(chatIdOverride: targetChatId);
    _suppressDraftSave = true;
    try {
      setState(() {
        if (_isDetachedHistoryWindow && _detachedLatestBackup.isNotEmpty) {
          _messages
            ..clear()
            ..addAll(_detachedLatestBackup);
          _sortMessagesDescending(_messages);
          _hasMoreMessages = _detachedBackupHasMoreOlder;
          _isDetachedHistoryWindow = false;
          _hasMoreNewerMessages = false;
          _detachedLatestBackup = [];
        }
        if (!isMediaSend) {
          _isSending = true;
        }
        _attachedFiles.clear();
        _attachedFileNames.clear();
        // Clear unread banner on user sending a message (Theaver behavior)
        _showUnreadDivider = false;
        _firstUnreadMessageId = null;
        _firstUnreadFeedIndex = -1;
        // Clear reply state BEFORE clearing text controller so no reply-only draft is saved
        _replyToMessage = null;
        _pendingDraftReplyId = null;
        _isQuote = false;
        _quoteText = null;
        _quoteOffset = 0;
        _quoteLength = 0;
        _replyToChatId = null;
        _replyToChatName = null;
        _updateFeedItems();
      });
      if (!preserveComposerDraft) {
        _lastControllerDraftText = '';
        _lastControllerDraftEntities = const [];
        _lastSyncedRemoteDraftText = null;
        _textController.clear();
      }
    } finally {
      _suppressDraftSave = false;
    }
    if (!preserveComposerDraft) {
      DraftService().clearLocalDraftOnSend(
        targetChatId,
        sentText: effectiveContentText,
      );
    } else if (replyTo != null) {
      _saveCurrentDraft(immediate: true);
    }
    _scrollToBottom();

    if (isMediaSend) {
      try {
        await MediaSendCoordinator.instance.enqueueMediaOrFiles(
          chatId: targetChatId,
          files: filesToSend,
          asDocument: asDocument,
          groupItems: groupItems,
          compressImages: compressImages,
          caption: effectiveContentText,
          captionsByPath: captionsByPath,
          entities: effectiveEntities,
          invertMedia: invertMedia,
          replyToMessageId: replyTo?.id,
          isQuote: replyIsQuote,
          quoteText: replyQuoteText,
          quoteOffset: replyQuoteOffset,
          quoteLength: replyQuoteLength,
          replyToSenderId: replyTo?.senderId,
          replyToSenderName: replyTo?.senderName,
          replyToContent: replyTo?.content,
          replyToMessageType: replyTo?.messageType ?? 'text',
          replyToChatId: replyChatId,
          replyToChatName: replyChatName,
          effectId: effectId,
          isSilent: isSilent,
          hasMediaSpoiler: hasMediaSpoiler,
          isViewOnce: isViewOnce,
          ttlSeconds: ttlSeconds,
          senderId: _currentUserId,
        );
      } catch (e) {
        debugPrint('Enqueue media send error: $e');
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          GlassToastService().show(context, 'Failed to send: $e');
        }
      }
      return true;
    }

    try {
      // Text-only send
      const String messageType = 'text';
      final String content = effectiveContentText;
      const String? fileUrl = null;
      const String? fileName = null;
      const Map<String, dynamic>? singleMediaPayload = null;

      final syncService = SyncService();
      String? pendingLocalId;
      DbMessage? pendingMsg;
      try {
        pendingMsg = await syncService.createPendingMessage(
          chatId: targetChatId,
          senderId: _currentUserId ?? '',
          content: content,
          messageType: messageType,
          fileUrl: fileUrl,
          fileName: fileName,
          replyToMessageId: replyTo?.id,
          isQuote: replyIsQuote,
          quoteText: replyQuoteText,
          quoteOffset: replyQuoteOffset,
          quoteLength: replyQuoteLength,
          replyToSenderId: replyTo?.senderId,
          replyToSenderName: replyTo?.senderName,
          replyToContent: replyTo?.content,
          replyToMessageType: replyTo?.messageType ?? 'text',
          entities: effectiveEntities,
          linkPreviewOptions: linkPreviewOptions,
          invertMedia: invertMedia,
          mediaPayload: singleMediaPayload,
          hasMediaSpoiler: hasMediaSpoiler,
        );
      } catch (e) {
        debugPrint('SyncService createPendingMessage error: $e');
      }
      if (!_isSameAccountSession) return false;

      // 2. Мгновенно добавить в UI со статусом "sending" (API-отправка и confirm/fail
      // выполняются всегда при наличии pendingMsg, даже если виджет размонтировался!)
      if (pendingMsg != null) {
        pendingLocalId = pendingMsg.localId; // non-null capture для замыканий
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          final profileTheme = context.read<ProfileThemeProvider>();
          var message = Message.fromDbMessage(pendingMsg).copyWith(
            isViewOnce: isViewOnce,
            ttlSeconds: ttlSeconds,
            effectId: effectId,
            replyToChatId: replyChatId,
            replyToChatName: replyChatName,
          );
          if (replyTo != null) {
            final isReplyToMe = replyTo.senderId == _currentUserId;
            message = message.copyWith(
              replyInfo: ReplyInfo(
                messageId: replyTo.id,
                senderId: replyTo.senderId,
                senderName: replyTo.senderName,
                senderChatId: replyTo.senderChatId,
                isFromAnonymousAdmin: replyTo.isFromAnonymousAdmin,
                content: replyTo.content,
                messageType: replyTo.messageType,
                entities: replyTo.entities,
                nameColorPresetId: isReplyToMe
                    ? profileTheme.currentNameColorPreset.id
                    : (replyTo.senderNameColorId ?? 'name_red'),
                replyStripStyle: isReplyToMe
                    ? profileTheme.currentStripStyle.name
                    : (replyTo.senderReplyStripStyle ?? 'solid'),
                replyEmoji: isReplyToMe
                    ? profileTheme.currentReplyEmoji
                    : PeerCustomizationCache.instance
                        .getSync(replyTo.senderId)
                        ?.replyEmoji,
              ),
            );
          }
          setState(() {
            _messages.insert(0, message);
            _updateFeedItems();
            _isSending = false;
          });
          _scrollToBottom();
        }

        // 3. Отправить на сервер в фоне
        try {
          final result = await ChatService.sendMessage(
            chatId: targetChatId,
            content: content,
            messageType: messageType,
            localId: pendingLocalId,
            fileUrl: fileUrl,
            fileName: fileName,
            replyToMessageId: replyTo?.id,
            replyToChatId: replyChatId,
            isQuote: replyIsQuote,
            quoteText: replyQuoteText,
            quoteOffset: replyQuoteOffset,
            quoteLength: replyQuoteLength,
            entities: effectiveEntities,
            linkPreviewOptions: linkPreviewOptions,
            invertMedia: invertMedia,
            mediaPayload: singleMediaPayload,
            isSilent: isSilent,
            hasMediaSpoiler: hasMediaSpoiler,
            isViewOnce: isViewOnce,
            ttlSeconds: ttlSeconds,
            effectId: effectId,
          );

          if (result['success'] == true) {
            // 4. Подтвердить — заменить localId на serverId и обновить сообщение из ответа сервера
            final sentMessage = result['message'];
            final serverId = sentMessage is Message ? sentMessage.id : null;
            if (serverId != null && serverId.isNotEmpty) {
              if (_isSameAccountSession) {
                await syncService.confirmMessageSent(pendingLocalId, serverId);
                if (sentMessage is Message && _isSameAccountSession) {
                  try {
                    await AppDatabase().saveMessage(
                      _messageToCompanion(
                        sentMessage.copyWith(
                          localId: pendingLocalId,
                          sendStatus: 1,
                          isQuote: sentMessage.isQuote || replyIsQuote,
                          quoteText: sentMessage.quoteText ?? replyQuoteText,
                          quoteOffset: sentMessage.quoteOffset != 0
                              ? sentMessage.quoteOffset
                              : replyQuoteOffset,
                          quoteLength: sentMessage.quoteLength != 0
                              ? sentMessage.quoteLength
                              : replyQuoteLength,
                        ),
                        chatIdOverride: targetChatId,
                      ),
                    );
                  } catch (_) {}
                }
              }
              // Обновить в UI
              if (!_isStaleChatSession(targetChatId, epoch)) {
                setState(() {
                  final idx =
                      _messages.indexWhere((m) => m.localId == pendingLocalId);
                  if (idx != -1) {
                    if (sentMessage is Message) {
                      final existing = _messages[idx];
                      _messages[idx] = sentMessage.copyWith(
                        localId: pendingLocalId,
                        sendStatus: 1, // sent
                        replyInfo: sentMessage.replyInfo ?? existing.replyInfo,
                        isQuote: sentMessage.isQuote || existing.isQuote || replyIsQuote,
                        quoteText: sentMessage.quoteText ?? existing.quoteText ?? replyQuoteText,
                        quoteOffset: sentMessage.quoteOffset != 0
                            ? sentMessage.quoteOffset
                            : (existing.quoteOffset != 0 ? existing.quoteOffset : replyQuoteOffset),
                        quoteLength: sentMessage.quoteLength != 0
                            ? sentMessage.quoteLength
                            : (existing.quoteLength != 0 ? existing.quoteLength : replyQuoteLength),
                      );
                    } else {
                      _messages[idx] = _messages[idx].copyWith(
                        id: serverId,
                        sendStatus: 1, // sent
                      );
                    }
                    _updateFeedItems();
                  }
                });
              }
            }
          } else {
            // 5. Пометить как failed
            final errMsg = result['message']?.toString() ?? 'Failed to send message';
            final retryAfter = result['retry_after'];
            if (retryAfter is int &&
                retryAfter > 0 &&
                !_isStaleChatSession(targetChatId, epoch)) {
              _startSlowmodeCountdown(retryAfter);
            }
            debugPrint('ChatService.sendMessage returned false: $errMsg');
            if (_isSameAccountSession) {
              await syncService.markMessageFailed(pendingLocalId);
            }
            if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
              setState(() {
                final idx =
                    _messages.indexWhere((m) => m.localId == pendingLocalId);
                if (idx != -1) {
                  _messages[idx] =
                      _messages[idx].copyWith(sendStatus: 2); // failed
                  _updateFeedItems();
                }
              });
              GlassToastService().show(
                context,
                retryAfter is int && retryAfter > 0
                    ? 'Подождите $retryAfter сек. перед отправкой'
                    : errMsg,
                icon: Icons.error_outline,
              );
            }
          }
        } catch (e) {
          debugPrint('ChatService.sendMessage exception: $e');
          if (_isSameAccountSession) {
            await syncService.markMessageFailed(pendingLocalId);
          }
          if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
            setState(() {
              final idx =
                  _messages.indexWhere((m) => m.localId == pendingLocalId);
              if (idx != -1) {
                _messages[idx] =
                    _messages[idx].copyWith(sendStatus: 2); // failed
                _updateFeedItems();
              }
            });
            GlassToastService().show(context, 'Failed to send message: $e');
          }
        }
      } else {
        // Fallback: SyncService недоступен — отправить напрямую через API
        final result = await ChatService.sendMessage(
          chatId: targetChatId,
          content: content,
          messageType: messageType,
          fileUrl: fileUrl,
          fileName: fileName,
          replyToMessageId: replyTo?.id,
          replyToChatId: replyChatId,
          isQuote: replyIsQuote,
          quoteText: replyQuoteText,
          quoteOffset: replyQuoteOffset,
          quoteLength: replyQuoteLength,
          entities: effectiveEntities,
          linkPreviewOptions: linkPreviewOptions,
          invertMedia: invertMedia,
          mediaPayload: singleMediaPayload,
          isSilent: isSilent,
          hasMediaSpoiler: hasMediaSpoiler,
          isViewOnce: isViewOnce,
          ttlSeconds: ttlSeconds,
          effectId: effectId,
        );

        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          if (result['success'] == true) {
            final sentMsg = result['message'] as Message;
            setState(() {
              // Дедупликация: не добавлять если WS уже принёс это сообщение
              if (!_messages.any((m) => m.id == sentMsg.id)) {
                _messages.insert(0, sentMsg);
                _updateFeedItems();
              }
              _isSending = false;
            });
            _scrollToBottom();
          } else {
            setState(() => _isSending = false);
            GlassToastService().show(context, result['message'] ?? 'Failed to send message');
          }
        }
      }
    } catch (e) {
      debugPrint('Send message error: $e');
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(context, 'Failed to send: $e');
      }
    } finally {
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _isSending = false;
          _isUploading = false;
          _uploadProgressNotifier.value = 0.0;
        });
      }
    }
    return true;
  }

  /// Повторить отправку failed-сообщения
  Future<void> _retryMessage(Message message) async {
    await _retryMessageWithResult(message);
  }

  Future<bool> _retryMessageWithResult(Message message) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final localId = (message.localId != null && message.localId!.isNotEmpty)
        ? message.localId!
        : message.id;
    if (localId.isEmpty) return false;
    final syncService = SyncService();

    // Обновить UI на "sending"
    setState(() {
      final idx = _messages.indexWhere(
        (m) =>
            (m.localId != null && m.localId == localId) || m.id == localId,
      );
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(sendStatus: 0);
        _updateFeedItems();
      }
    });

    final bool isMediaRetry = message.messageType != 'text' ||
        (message.fileUrl != null && message.fileUrl!.isNotEmpty) ||
        (message.groupedId != null && message.groupedId!.isNotEmpty);

    Completer<bool>? mediaCompleter;
    StreamSubscription<MediaSendEvent>? mediaSub;
    if (isMediaRetry) {
      mediaCompleter = Completer<bool>();
      mediaSub = MediaSendCoordinator.instance.events.listen((event) {
        if (mediaCompleter == null || mediaCompleter.isCompleted) return;
        final matchesId = event.localIds.contains(localId) ||
            (message.groupedId != null &&
                message.groupedId!.isNotEmpty &&
                event.groupedId == message.groupedId);
        if (!matchesId) return;
        if (event.type == MediaSendEventType.replacedWithServer) {
          mediaCompleter.complete(true);
        } else if (event.type == MediaSendEventType.failed ||
            event.type == MediaSendEventType.cancelled) {
          mediaCompleter.complete(false);
        }
      });
    }

    try {
      await syncService.retryFailedMessage(localId);
      if (_isStaleChatSession(targetChatId, epoch)) return false;

      if (mediaCompleter != null &&
          (mediaCompleter.isCompleted ||
              MediaSendCoordinator.instance.hasActiveUploadJob(
                localId,
                groupedId: message.groupedId,
              ))) {
        final bool mediaSucceeded = await mediaCompleter.future.timeout(
          const Duration(seconds: 60),
          onTimeout: () => false,
        );
        if (_isStaleChatSession(targetChatId, epoch)) return false;
        if (mediaSucceeded) {
          return true;
        }
      }
    } finally {
      await mediaSub?.cancel();
    }

    // Перезагрузить сообщение из БД (reconcile if skipped, failed, or timed out).
    final db = AppDatabase();
    try {
      final updated = await db.getMessageByLocalId(localId);
      if (_isStaleChatSession(targetChatId, epoch)) return false;
      if (updated != null && updated.chatId == targetChatId) {
        final bool stillHasActiveJob = isMediaRetry &&
            MediaSendCoordinator.instance.hasActiveUploadJob(
              localId,
              groupedId: message.groupedId,
            );
        final int targetSendStatus =
            (updated.sendStatus == 0 && !stillHasActiveJob)
                ? 2
                : updated.sendStatus;
        setState(() {
          final idx = _messages.indexWhere(
            (m) =>
                (m.localId != null && m.localId == localId) ||
                m.id == localId,
          );
          if (idx != -1 &&
              !(_messages[idx].sendStatus == 1 && targetSendStatus == 1)) {
            _messages[idx] = Message.fromDbMessage(updated).copyWith(
              sendStatus: targetSendStatus,
            );
            _updateFeedItems();
          }
        });
        return updated.sendStatus == 1;
      }
    } catch (e) {
      debugPrint('Retry getMessageByLocalId error: $e');
    }
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return false;
    final bool hasActiveUpload = isMediaRetry &&
        MediaSendCoordinator.instance.hasActiveUploadJob(
          localId,
          groupedId: message.groupedId,
        );
    final liveIdx = _messages.indexWhere(
      (m) => (m.localId != null && m.localId == localId) || m.id == localId,
    );
    if (liveIdx != -1 &&
        _messages[liveIdx].sendStatus == 0 &&
        !hasActiveUpload) {
      setState(() {
        _messages[liveIdx] = _messages[liveIdx].copyWith(sendStatus: 2);
        _updateFeedItems();
      });
    }
    return liveIdx != -1 && _messages[liveIdx].sendStatus == 1;
  }

  /// Get message type from mime type
  String _getMessageTypeFromMimeType(String mimeType) {
    if (mimeType == 'image/gif') return 'gif';
    if (mimeType.startsWith('image/')) return 'image';
    if (mimeType.startsWith('video/')) return 'video';
    if (mimeType.startsWith('audio/')) return 'audio';
    return 'file';
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.minScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _formatTime(String timestamp) {
    return DateTimeUtils.formatTimeHHmm(timestamp);
  }

  /// Validates and returns a valid avatar URL, or null if invalid
  // ignore: unused_element
  String? _getValidAvatarUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    try {
      final uri = Uri.parse(url);
      if (uri.hasScheme && (uri.scheme == 'http' || uri.scheme == 'https')) {
        return url;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  Widget _buildSystemAvatarWidget(BuildContext context) {
    final primary = context.theav.primary;
    final secondary = Color.lerp(primary, Colors.black, 0.18)!;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [primary, secondary],
        ),
      ),
      alignment: Alignment.center,
      child: const iconoir.ShieldCheck(
        width: 22,
        height: 22,
        color: Colors.white,
      ),
    );
  }

  bool _isLoginSecurityAlert(Message message) {
    final hasDeviceMeta = message.mediaPayload != null &&
        message.mediaPayload!['device_id'] != null;
    if (hasDeviceMeta) return true;
    final text = message.content;
    return text.contains('Новый вход') ||
        text.contains('New login') ||
        text.contains('system_alert_login_title');
  }

  Widget _buildLoginAlertDevicesButton(BuildContext context) {
    final palette = context.theav;
    return Padding(
      padding: const EdgeInsets.only(left: 8.0, top: 4.0, bottom: 4.0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              SwipeBackPageRoute(builder: (_) => const DevicesScreen()),
            );
          },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 7.0),
            decoration: BoxDecoration(
              color: palette.surface.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: palette.primary.withValues(alpha: 0.28),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconoir.Laptop(
                  width: 15,
                  height: 15,
                  color: palette.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  context.trOr('devices_title', 'Устройства'),
                  style: TextStyle(
                    color: palette.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(width: 4),
                iconoir.NavArrowRight(
                  width: 15,
                  height: 15,
                  color: palette.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReadOnlySystemBottomBar(BuildContext context) {
    final palette = context.theav;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: SizedBox(
        height: 48,
        child: TheavFloatingSurface(
          borderRadius: 24.0,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              iconoir.ShieldCheck(
                width: 18,
                height: 18,
                color: palette.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.trOr(
                    'system_read_only_banner',
                    'Это системный чат только для чтения',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: palette.subtext,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleMuteNotifications,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: _isMuted
                      ? iconoir.BellOff(
                          width: 19,
                          height: 19,
                          color: palette.subtext,
                        )
                      : iconoir.Bell(
                          width: 19,
                          height: 19,
                          color: palette.primary,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDisabledPeerBottomBar(
    BuildContext context, {
    required Widget icon,
    required String label,
  }) {
    final palette = context.theav;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: SizedBox(
        height: 48,
        child: TheavFloatingSurface(
          borderRadius: 24.0,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              icon,
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: palette.subtext,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBlockedByMeBottomBar(BuildContext context) {
    final palette = context.theav;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: SizedBox(
        height: 48,
        child: TheavFloatingSurface(
          borderRadius: 24.0,
          padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
          child: Row(
            children: [
              iconoir.Prohibition(
                width: 18,
                height: 18,
                color: palette.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Вы заблокировали этого пользователя',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: palette.subtext,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _isUnblocking ? null : _handleUnblockPeer,
                style: TextButton.styleFrom(
                  foregroundColor: palette.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: _isUnblocking
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.primary,
                        ),
                      )
                    : const Text(
                        'Разблокировать',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleUnblockPeer() async {
    final peerId = _otherUserId ?? widget.otherUserId;
    if (peerId == null || peerId.isEmpty || _isUnblocking) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    setState(() => _isUnblocking = true);
    bool ok = false;
    try {
      try {
        final privacyProvider = context.read<PrivacySettingsProvider>();
        ok = await privacyProvider.unblockUser(peerId);
      } catch (_) {
        final res = await ChatService.unblockUser(userId: peerId);
        ok = res['success'] == true;
      }
      if (!_isSameAccountSession) return;
      if (ok) {
        ProfileInstantCache.instance.setUserBlocked(peerId, false);
      }
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (ok) {
        setState(() {
          _isBlockedByMe = false;
          _canSendMessages = !_isPeerDeleted;
          _isUnblocking = false;
        });
        unawaited(
          ChatService.getChat(targetChatId)
              .then((res) {
                if (!_isStaleChatSession(targetChatId, epoch)) {
                  _applyChatDetailsResult(res);
                }
              })
              .catchError((_) {}),
        );
        GlassToastService().show(context, 'Пользователь разблокирован');
      } else {
        setState(() => _isUnblocking = false);
        GlassToastService().showError(
          context,
          'Не удалось разблокировать пользователя',
        );
      }
    } catch (_) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        setState(() => _isUnblocking = false);
        GlassToastService().showError(
          context,
          'Не удалось разблокировать пользователя',
        );
      }
    }
  }

  Future<void> _openHashtagSearchSheet(String rawTag) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final trimmed = rawTag.trim();
    final initialQuery =
        trimmed.isEmpty ? '' : (trimmed.startsWith('#') ? trimmed : '#$trimmed');
    if (initialQuery.isEmpty) {
      _searchMessages();
      return;
    }
    final pickedMsgId = await showTheavModalSheet<String>(
      context: context,
      title: initialQuery,
      showCloseButton: true,
      builder: (ctx) => _HashtagSearchSheetBody(
        chatId: targetChatId,
        initialQuery: initialQuery,
      ),
    );
    if (!_isStaleChatSession(targetChatId, epoch) &&
        pickedMsgId != null &&
        pickedMsgId.isNotEmpty) {
      unawaited(_scrollToMessage(pickedMsgId));
    }
  }

  Future<void> _openChatExportSheet() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final title = _isSavedChat
        ? context.l10n.translate('chat_saved_messages')
        : (_isSystemChat
            ? PrivateChatScreen.resolveSystemChatTitle(
                context,
                _resolvedPeerTitle,
              )
            : (_resolvedPeerTitle.isNotEmpty
                ? _resolvedPeerTitle
                : (_chatName.isNotEmpty ? _chatName : 'Чат')));
    await showChatExportSheet(
      context,
      chatId: targetChatId,
      chatTitle: title,
      chatType: _chatType,
      hasProtectedContent: _hasProtectedContent,
      ownerUserId: _ownerAccountId,
      accountEpoch: epoch,
      sessionValidator: (ownerUid, expectedEpoch) =>
          !_isStaleChatSession(targetChatId, expectedEpoch ?? epoch) &&
          ownerUid == _ownerAccountId,
    );
  }

  Future<void> _toggleAutoTranslateFromMenu() async {
    if (_translateController.isUnavailable) {
      GlassToastService().show(
        context,
        'Автоперевод временно недоступен на сервере',
      );
      return;
    }
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final next = !_translateController.autoTranslateEnabled;
    await _translateController.setAutoTranslateEnabled(next);
    if (next && mounted && !_isStaleChatSession(targetChatId, epoch)) {
      _maybeRequestAutoTranslation();
    }
  }

  Future<void> _openInlineSearchDateFilter() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final picked = await showDatePicker(
      context: context,
      initialDate: _searchController.filterDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      cancelText: _searchController.filterDate != null ? 'Сбросить' : null,
    );
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    if (picked != null) {
      _searchController.setFilterDate(picked);
    } else if (_searchController.filterDate != null) {
      _searchController.setFilterDate(null);
    }
  }

  Future<void> _handleNonContactAddContact() async {
    final peerId = _otherUserId?.trim() ?? '';
    if (peerId.isEmpty || _isNonContactActionBusy) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    setState(() => _isNonContactActionBusy = true);
    final res = await ContactsService.addContact(
      userId: peerId,
      username: _otherUsername,
      firstName: _resolvedPeerTitle.isNotEmpty ? _resolvedPeerTitle : _chatName,
    );
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    setState(() => _isNonContactActionBusy = false);
    if (res['success'] == true) {
      GlassToastService().show(context, 'Контакт добавлен');
    } else {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось добавить контакт',
      );
    }
  }

  Future<void> _handleNonContactBlock() async {
    final peerId = _otherUserId ?? widget.otherUserId;
    if (peerId == null || peerId.isEmpty || _isNonContactActionBusy) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    setState(() => _isNonContactActionBusy = true);
    bool ok = false;
    try {
      try {
        final privacyProvider = context.read<PrivacySettingsProvider>();
        ok = await privacyProvider.blockUser(peerId);
      } catch (_) {
        final res = await ChatService.blockUser(userId: peerId);
        ok = res['success'] == true;
      }
      if (!_isSameAccountSession) return;
      if (ok) {
        ProfileInstantCache.instance.setUserBlocked(peerId, true);
      }
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (ok) {
        setState(() {
          _isBlockedByMe = true;
          _canSendMessages = false;
          _isNonContactActionBusy = false;
        });
        _stopMyTyping();
        _stopRecordingActionBroadcast();
        GlassToastService().show(context, 'Пользователь заблокирован');
      } else {
        setState(() => _isNonContactActionBusy = false);
        GlassToastService().showError(
          context,
          'Не удалось заблокировать пользователя',
        );
      }
    } catch (_) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        setState(() => _isNonContactActionBusy = false);
        GlassToastService().showError(
          context,
          'Не удалось заблокировать пользователя',
        );
      }
    }
  }

  Future<void> _handleNonContactDismiss() async {
    final peerId = _otherUserId?.trim() ?? '';
    final uid = _currentUserId?.trim() ?? '';
    setState(() => _nonContactBannerDismissed = true);
    if (peerId.isEmpty) return;
    final dismissedKey = uid.isNotEmpty
        ? 'user_${uid}_dismissed_non_contact_$peerId'
        : 'device_dismissed_non_contact_$peerId';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(dismissedKey, true);
    } catch (_) {}
  }

  Future<void> _cancelAllOutboxMessages() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final toRemove = List<Message>.from(_outboxController.queuedMessages);
    _outboxController.cancelAll();
    if (toRemove.isEmpty) return;

    final removeIds = <String>{
      for (final m in toRemove) ...[
        if (m.id.isNotEmpty) m.id,
        if (m.localId != null && m.localId!.isNotEmpty) m.localId!,
      ],
    };

    if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
      setState(() {
        _messages.removeWhere(
          (m) =>
              removeIds.contains(m.id) ||
              (m.localId != null && removeIds.contains(m.localId!)),
        );
        _updateFeedItems();
      });
    }

    if (_isSameAccountSession) {
      ChatInstantCache.instance.removeMessages(targetChatId, removeIds);
      final db = AppDatabase();
      final cancelledAlbums = <String>{};
      bool deletedPlainText = false;
      for (final m in toRemove) {
        if (!_isSameAccountSession) break;
        final String? gid =
            (m.groupedId != null && m.groupedId!.trim().isNotEmpty)
                ? m.groupedId!.trim()
                : null;
        if (gid != null) {
          if (cancelledAlbums.add(gid)) {
            try {
              await MediaSendCoordinator.instance
                  .cancelAlbum(targetChatId, gid);
            } catch (_) {}
          }
          continue;
        }
        final lid = (m.localId != null && m.localId!.isNotEmpty)
            ? m.localId!
            : m.id;
        final bool isMediaItem = m.messageType != 'text' ||
            (m.fileUrl != null && m.fileUrl!.isNotEmpty) ||
            (lid.isNotEmpty &&
                MediaSendCoordinator.instance.hasActiveUploadJob(lid));
        try {
          if (isMediaItem && lid.isNotEmpty) {
            await MediaSendCoordinator.instance.cancelUpload(lid);
          } else {
            if (m.localId != null && m.localId!.isNotEmpty) {
              await db.deleteMessage(m.localId!);
              deletedPlainText = true;
            }
            if (!_isSameAccountSession) break;
            if (m.id.isNotEmpty && m.id != m.localId) {
              await db.deleteMessage(m.id);
              deletedPlainText = true;
            }
          }
        } catch (_) {}
      }
      if (deletedPlainText && _isSameAccountSession) {
        try {
          await db.refreshChatLastMessageFromDb(
            targetChatId,
            allowClear: true,
          );
        } catch (_) {}
      }
    }
  }

  Future<void> _handleTranscribeMessage(
    Message message, {
    String? forceLanguage,
  }) async {
    final msgId = message.id.trim();
    if (msgId.isEmpty) return;
    if (_transcribingIds.contains(msgId)) return;
    final bool isForce =
        forceLanguage != null && forceLanguage.trim().isNotEmpty;
    if (!isForce && _transcripts.containsKey(msgId)) return;

    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final bool cacheable = TranscriptCacheService.isMessageCacheable(message);
    final String? mediaUrl = message.fileUrl;

    if (!isForce && cacheable) {
      final cachedEntry = TranscriptCacheService.instance.getEntrySync(
        messageId: msgId,
        mediaUrl: mediaUrl,
      );
      if (cachedEntry != null && cachedEntry.text.isNotEmpty) {
        final cachedLang = (cachedEntry.language ?? '').trim();
        setState(() {
          _transcripts[msgId] = cachedEntry.text;
          if (cachedLang.isNotEmpty) {
            _transcriptLanguages[msgId] = cachedLang;
          }
        });
        return;
      }
    }

    setState(() => _transcribingIds.add(msgId));

    final outcome = await VoiceTranscriptionCoordinator.instance.transcribe(
      chatId: targetChatId,
      message: message,
      userId: _currentUserId,
      force: isForce,
      forceLanguage: forceLanguage,
    );

    if (_isStaleChatSession(targetChatId, epoch)) return;
    final cleanText = outcome.text.trim();
    final cleanLang = outcome.language.trim();
    setState(() {
      _transcribingIds.remove(msgId);
      if (outcome.isSuccess && cleanText.isNotEmpty) {
        _transcripts[msgId] = cleanText;
        if (cleanLang.isNotEmpty) {
          _transcriptLanguages[msgId] = cleanLang;
        }
      }
    });

    if (!mounted) return;
    switch (outcome.status) {
      case VoiceTranscriptionStatus.success:
        if (cleanText.isEmpty) {
          GlassToastService().show(context, 'Речь не распознана');
        }
        break;
      case VoiceTranscriptionStatus.missingPack:
        final pack = outcome.suggestedPack;
        if (pack != null) {
          final downloaded = await OnDeviceSttPackPromptSheet.show(
            context,
            pack: pack,
            detectedLanguageCode: outcome.detectedLanguageCode,
          );
          if (downloaded && !_isStaleChatSession(targetChatId, epoch)) {
            unawaited(
              _handleTranscribeMessage(message, forceLanguage: forceLanguage),
            );
          }
        } else {
          GlassToastService().show(
            context,
            'Скачайте языковой пакет в настройках «Голос и аудио»',
          );
        }
        break;
      case VoiceTranscriptionStatus.unavailable:
        GlassToastService().showError(
          context,
          outcome.errorMessage ??
              'Локальная расшифровка недоступна на этом устройстве',
        );
        break;
      case VoiceTranscriptionStatus.notConfigured:
        GlassToastService().show(
          context,
          'Расшифровка голосовых не настроена на сервере',
        );
        break;
      case VoiceTranscriptionStatus.error:
        GlassToastService().showError(
          context,
          outcome.errorMessage ?? 'Не удалось расшифровать сообщение',
        );
        break;
    }
  }

  bool _computeDropAsDocumentZone(Offset localPosition) {
    final width = TileViewportScope.widthOf(context);
    if (width >= 560) {
      return localPosition.dx > width * 0.5;
    }
    return localPosition.dy > (TileViewportScope.heightOf(context) * 0.55);
  }

  void _scheduleTopBannersMeasure(String sig, bool hasAnyTopBanner) {
    if (!hasAnyTopBanner) {
      if (_measuredTopBannersHeight != 0.0) {
        _measuredTopBannersHeight = 0.0;
        _lastTopBannersSig = '';
      }
      return;
    }
    if (_lastTopBannersSig == sig && _measuredTopBannersHeight > 0.0) {
      return;
    }
    if (_topBannersMeasureScheduled) return;
    _topBannersMeasureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _topBannersMeasureScheduled = false;
      if (!mounted) return;
      final box =
          _topBannersKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final h = box.size.height;
        _lastTopBannersSig = sig;
        if ((h - _measuredTopBannersHeight).abs() > 0.5) {
          setState(() {
            _measuredTopBannersHeight = h;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _updateInputHeight();
    final isSavedChat = _isSavedChat;
    final isSystemChat = _isSystemChat;
    final resolvedPeerName = _resolvedPeerTitle;
    final displayName = (isSavedChat ||
            resolvedPeerName == 'chat_saved_messages' ||
            resolvedPeerName == 'chat_saved')
        ? context.l10n.translate('chat_saved_messages')
        : (isSystemChat
            ? PrivateChatScreen.resolveSystemChatTitle(
                context,
                resolvedPeerName,
              )
            : resolvedPeerName);
    final resolvedPeerAvatar = _resolvedPeerAvatar;

    return Consumer<LiquidGlassProvider>(
      builder: (context, glassProvider, _) {
        final glassEnabled = glassProvider.enabled;

        final metrics = _preparePrivateChatLayoutMetrics(context);
        final bool isKeyboardVisible = metrics.bottomInset > 0;

        return ChatScaffold(
          effectChatType: 'private',
          customBackground: buildChatAppearanceBackgroundWidget(_chatAppearance),
          modalBackdropOverlay: _isVideoRecording
              ? RoundVideoRecordingStage(
                  controller: _recordingController,
                )
              : null,
          floatingBottomOverlay: _buildPrivateFloatingBottomOverlay(metrics),
          swipeBackBlocked: _isSelectionMode ||
              _isVoiceRecording ||
              _isVideoRecording,
          canPop: !_isSelectionMode &&
              !_showEmojiPanel &&
              !isKeyboardVisible &&
              !_isVoiceRecording &&
              !_isVideoRecording,
          onPopInvoked: (didPop, _) {
            if (!didPop) {
              if (_isSelectionMode) {
                _clearSelection();
              } else if (_showEmojiPanel) {
                _closeEmojiPanel();
              } else if (isKeyboardVisible) {
                FocusScope.of(context).unfocus();
              } else if (_recordingController.isActive) {
                unawaited(
                  _recordingController.cancel(
                    animateVideoFlyToTrash: _recordingController.isVideoActive,
                  ),
                );
              }
            }
          },
          appBar: Builder(
            builder: (context) {
              final heroTag = _stableHeroTag;
              return FloatingGlassAppBar(
                name: displayName,
                avatarUrl: resolvedPeerAvatar,
                avatarWidget: (isSystemChat &&
                        (resolvedPeerAvatar == null ||
                            resolvedPeerAvatar.isEmpty))
                    ? _buildSystemAvatarWidget(context)
                    : null,
                isOnline: _isReadOnlySystemChat ? false : _isOtherUserOnline,
                lastSeen: _isReadOnlySystemChat ? null : _otherUserLastSeen,
                lastSeenStatus:
                    _isReadOnlySystemChat ? null : _otherUserLastSeenStatus,
                statusText: _watchingEmoji != null
                    ? context.l10n.translate('chat_watching_emoji', {'emoji': _watchingEmoji!})
                    : (_isTyping
                        ? (_typingAction == 'record_voice'
                            ? context.l10n.translate('chat_status_recording_voice')
                            : (_typingAction == 'record_round'
                                ? context.l10n.translate('chat_status_recording_round')
                                : (_typingAction == 'uploading_photo'
                                    ? 'отправляет фото'
                                    : (_typingAction == 'uploading_video'
                                        ? 'отправляет видео'
                                        : (_typingAction == 'uploading_file'
                                            ? 'отправляет файл'
                                            : context.l10n.translate('chat_typing'))))))
                        : (_isReadOnlySystemChat
                            ? context.trOr(
                                'system_notifications_subtitle',
                                'Служебный чат',
                              )
                            : null)),
                isChannel: false,
                isMuted: _isMuted,
                isBot: _isBot,
                isVerified: _isVerified || isSystemChat,
                isSavedChat: isSavedChat,
                autoDeleteSeconds: _autoDeleteSeconds,
                isSavedPeersMode: _isSavedPeersMode,
                heroTag: heroTag,
                onBack: () => TilingLayoutController.popOrCloseChatTile(context),
                onTitleTap: _viewUserProfile,
                onViewProfile: _viewUserProfile,
                profileScreenBuilder: (routeContext) => _isReadOnlySystemChat
                    ? ProfileScreen(
                        entityType: ProfileEntityType.system,
                        initialName: displayName,
                        initialAvatarUrl: resolvedPeerAvatar,
                        chatId: widget.chatId,
                        heroTag: heroTag,
                        onSearchInChat: _searchMessages,
                        onJumpToMessageId: _scrollToMessage,
                      )
                    : UserProfileScreen(
                        userId: isSavedChat ? '' : (_otherUserId ?? ''),
                        initialName: isSavedChat ? null : displayName,
                        initialAvatarUrl: resolvedPeerAvatar,
                        isOnline: isSavedChat ? null : _isOtherUserOnline,
                        lastSeen: isSavedChat ? null : _otherUserLastSeen,
                        lastSeenStatus:
                            isSavedChat ? null : _otherUserLastSeenStatus,
                        chatId: widget.chatId,
                        heroTag: heroTag,
                        onVoiceCall: _canCallPeer ? _startVoiceCall : null,
                        onVideoCall: _canCallPeer ? _startVideoCall : null,
                        onSearchInChat: _searchMessages,
                        onJumpToMessageId: _scrollToMessage,
                      ),
                onVoiceCall: _canCallPeer ? _startVoiceCall : null,
                onVideoCall: _canCallPeer ? _startVideoCall : null,
                onSearch: _toggleInlineSearch,
                onToggleMute: _toggleMuteNotifications,
                onClearHistory: _showClearHistoryDialog,
                onReport:
                    (isSavedChat || isSystemChat) ? null : _openChatAbuseReportSheet,
                onAutoDelete:
                    (isSavedChat || _isReadOnlySystemChat) ? null : _openAutoDeleteSheet,
                onChatAppearance: _openChatAppearanceSheet,
                onToggleSavedViewMode: isSavedChat ? _toggleSavedPeersMode : null,
                extraMenuItems: [
                  if (!isSavedChat && !isSystemChat && !_isPeerDeleted)
                    FloatingChatMenuItem(
                      label: _translateController.autoTranslateEnabled
                          ? 'Отключить автоперевод'
                          : 'Перевести чат',
                      iconBuilder: (color) => iconoir.Translate(
                        width: 18,
                        height: 18,
                        color: color,
                      ),
                      onTap: _toggleAutoTranslateFromMenu,
                    ),
                  FloatingChatMenuItem(
                    label: 'Экспорт истории',
                    iconBuilder: (color) => iconoir.Download(
                      width: 18,
                      height: 18,
                      color: color,
                    ),
                    onTap: _openChatExportSheet,
                  ),
                  if (_scheduledCount > 0 && !_isReadOnlySystemChat)
                    FloatingChatMenuItem(
                      label: 'Отложенные ($_scheduledCount)',
                      iconBuilder: (color) => iconoir.Calendar(
                        width: 18,
                        height: 18,
                        color: color,
                      ),
                      onTap: _openScheduledMessages,
                    ),
                ],
                isSelectionMode: _isSelectionMode,
                selectedCount: _selectedMessageIds.length,
                hasProtectedContent: _hasProtectedContent,
                onCancelSelection: _clearSelection,
                onReplySelected: (!_isComposerBlockedByPeerState &&
                        _selectedMessageIds.length == 1)
                    ? () {
                        final id = _selectedMessageIds.first;
                        final msg = _messages.where((m) => m.id == id).firstOrNull;
                        _clearSelection();
                        if (msg != null) _startReply(msg);
                      }
                    : null,
                onCopySelected: _copySelectedMessages,
                onPinSelected: (() {
                  if (_isReadOnlySystemChat ||
                      _selectedMessageIds.length != 1) {
                    return null;
                  }
                  final id = _selectedMessageIds.first;
                  final msg = _messages.where((m) => m.id == id).firstOrNull;
                  if (msg == null || _isEphemeralMessage(msg)) {
                    return null;
                  }
                  return () {
                    _clearSelection();
                    _togglePinMessage(msg);
                  };
                })(),
                onForwardSelected: _forwardSelectedMessages,
                onDeleteSelected: _deleteSelectedMessages,
              );
            },
          ),
          body: _buildChatContent(glassEnabled, metrics),
        );
      },
    );
  }

  ({
    double topPadding,
    double bottomInset,
    double safeBottom,
    double targetPanelHeight,
    bool shouldShowPanel,
    bool isSearchingInPanel,
    double closedBottom,
    double openBottom,
  }) _preparePrivateChatLayoutMetrics(BuildContext context) {
    final topSafePadding = MediaQuery.paddingOf(context).top;
    final screenHeight = TileViewportScope.heightOf(context);

    final hasSavedFilterBar = _chatType == 'saved' &&
        !_isSavedPeersMode &&
        (_savedTags.isNotEmpty ||
            _selectedSavedTag != null ||
            _selectedSavedPeerKey != null);
    final savedBarOffset = hasSavedFilterBar ? 44.0 : 0.0;
    final pinnedOffset = _pinnedMessage != null ? 48.0 : 0.0;
    final bool showSearchBanner = _searchController.isActive;
    final bool showNonContactBanner = _shouldShowNonContactBanner;
    final bool showAutoTranslateBanner = !_isSavedChat &&
        !_isSystemChat &&
        !_translateController.isUnavailable &&
        (_translateController.autoTranslateEnabled ||
            _translateController.shouldOfferBanner(_messages));
    final bool showOutboxBanner = _outboxController.hasQueuedMessages;
    final bool hasAnyTopBanner = showSearchBanner ||
        showNonContactBanner ||
        showAutoTranslateBanner ||
        showOutboxBanner;
    final double estimatedBannersHeight = (showSearchBanner ? 96.0 : 0.0) +
        (showNonContactBanner ? 88.0 : 0.0) +
        (showAutoTranslateBanner ? 52.0 : 0.0) +
        (showOutboxBanner ? 56.0 : 0.0);
    final int viewportWidthPx = TileViewportScope.widthOf(context).round();
    final String topBannersSig =
        '$viewportWidthPx|$showSearchBanner|$showNonContactBanner|$showAutoTranslateBanner|${_translateController.autoTranslateEnabled}|${_translateController.showOriginal}|${_translateController.targetLang}|${_translateController.isTranslating}|$showOutboxBanner|${_outboxController.isRetrying}|${_mutualGroupsCount ?? -1}|${_outboxController.queuedCount}';
    _scheduleTopBannersMeasure(topBannersSig, hasAnyTopBanner);
    final double topBannersOffset = hasAnyTopBanner
        ? (_measuredTopBannersHeight > 0.0
            ? _measuredTopBannersHeight
            : estimatedBannersHeight)
        : 0.0;
    final topPadding = topSafePadding +
        kToolbarHeight +
        16.0 +
        pinnedOffset +
        savedBarOffset +
        topBannersOffset;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    final double maxPossibleHeight = math.max(200.0, screenHeight - topPadding - 120.0);
    if (bottomInset > 100 && bottomInset > _keyboardHeight) {
      _keyboardHeight = bottomInset;
    }
    final double targetPanelHeight = _keyboardHeight.clamp(0.0, maxPossibleHeight);

    if (_isKeyboardFalling && bottomInset == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isKeyboardFalling) {
          setState(() => _isKeyboardFalling = false);
        }
      });
    }

    if (_lastBottomInset > 0 &&
        bottomInset == 0 &&
        !_showEmojiPanel &&
        !_isKeyboardRising &&
        !kIsWeb &&
        (Platform.isAndroid || Platform.isIOS)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_showEmojiPanel &&
            !_isKeyboardRising &&
            MediaQuery.viewInsetsOf(context).bottom == 0 &&
            _inputFocusNode.hasFocus) {
          _inputFocusNode.unfocus();
        }
      });
    }

    if (_isKeyboardRising && _showEmojiPanel) {
      final bool keyboardCoveredPanel = bottomInset >= targetPanelHeight - 5;
      final bool keyboardIsStable =
          bottomInset > 100 && bottomInset == _lastBottomInset;
      if (keyboardCoveredPanel || keyboardIsStable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isKeyboardRising) {
            _transitionTimer?.cancel();
            _emojiPanelController.value = 0.0;
            setState(() {
              _keyboardHeight = bottomInset;
              _isKeyboardRising = false;
              _showEmojiPanel = false;
            });
            _saveKeyboardHeight(bottomInset);
          }
        });
      }
    }

    _lastBottomInset = bottomInset;

    final bool shouldShowPanel = _showEmojiPanel || _isKeyboardRising;
    final bool isSearchingInPanel = _showEmojiPanel &&
        bottomInset > 0 &&
        !_isKeyboardRising &&
        !_isKeyboardFalling;

    final double safeBottom = MediaQuery.paddingOf(context).bottom;
    final double closedBottom = bottomInset > 0 ? bottomInset : safeBottom;
    final double openBottom = isSearchingInPanel
        ? (targetPanelHeight + bottomInset)
        : math.max(targetPanelHeight, bottomInset);

    return (
      topPadding: topPadding,
      bottomInset: bottomInset,
      safeBottom: safeBottom,
      targetPanelHeight: targetPanelHeight,
      shouldShowPanel: shouldShowPanel,
      isSearchingInPanel: isSearchingInPanel,
      closedBottom: closedBottom,
      openBottom: openBottom,
    );
  }

  Widget _buildPrivateFloatingBottomOverlay(
    ({
      double topPadding,
      double bottomInset,
      double safeBottom,
      double targetPanelHeight,
      bool shouldShowPanel,
      bool isSearchingInPanel,
      double closedBottom,
      double openBottom,
    }) metrics,
  ) {
    final messageInput = _buildMessageInput();
    return AnimatedBuilder(
      animation: _emojiPanelAnimation,
      builder: (context, _) {
        final double panelProgress =
            metrics.shouldShowPanel && !_emojiPanelController.isAnimating
                ? 1.0
                : _emojiPanelAnimation.value;
        final bool isPanelRendered = metrics.shouldShowPanel ||
            _emojiPanelController.isAnimating ||
            panelProgress > 0.0;
        if (isPanelRendered) {
          _hasOpenedEmojiPanelOnce = true;
        }
        final double bottomOffset = metrics.closedBottom +
            (metrics.openBottom - metrics.closedBottom) * panelProgress;

        return Stack(
          fit: StackFit.expand,
          children: [
            if (_hasOpenedEmojiPanelOnce || isPanelRendered)
              Positioned(
                key: const ValueKey<String>('private_emoji_panel_slot'),
                left: 0,
                right: 0,
                bottom: metrics.isSearchingInPanel ? metrics.bottomInset : 0,
                child: IgnorePointer(
                  ignoring: !metrics.shouldShowPanel,
                  child: ClipRect(
                    clipBehavior:
                        panelProgress < 0.999 ? Clip.hardEdge : Clip.none,
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        (1.0 - panelProgress) * metrics.targetPanelHeight,
                      ),
                      child: RepaintBoundary(
                        child: TickerMode(
                          enabled: isPanelRendered,
                          child: Offstage(
                            offstage: !isPanelRendered,
                            child: SizedBox(
                              height: metrics.targetPanelHeight,
                              child: EmojiStickerPanel(
                                controller: _textController,
                                focusNode: _inputFocusNode,
                                onEmojiSelected: _insertEmojiText,
                                onBackspace: _handleBackspace,
                                onClose: _closeEmojiPanel,
                                height: metrics.targetPanelHeight,
                                isVisible: isPanelRendered,
                                onCustomEmojiSelected: _insertCustomEmojiItem,
                                onStickerSelected: _sendStickerMessage,
                                onGifSelected: _sendGifMessage,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              key: const ValueKey<String>('private_input_slot'),
              left: 0,
              right: 0,
              bottom: bottomOffset,
              child: Container(
                key: _inputKey,
                child: messageInput,
              ),
            ),
          ],
        );
      },
    );
  }

  // Выделен метод для построения контента чата (сообщения + баннеры)
  Widget _buildChatContent(
    bool glassEnabled,
    ({
      double topPadding,
      double bottomInset,
      double safeBottom,
      double targetPanelHeight,
      bool shouldShowPanel,
      bool isSearchingInPanel,
      double closedBottom,
      double openBottom,
    }) metrics,
  ) {
    final topPadding = metrics.topPadding;
    final safeBottom = metrics.safeBottom;
    final shouldShowPanel = metrics.shouldShowPanel;
    final closedBottom = metrics.closedBottom;
    final openBottom = metrics.openBottom;
    final bool showSearchBanner = _searchController.isActive;
    final bool showNonContactBanner = _shouldShowNonContactBanner;
    final bool showAutoTranslateBanner = !_isSavedChat &&
        !_isSystemChat &&
        !_translateController.isUnavailable &&
        (_translateController.autoTranslateEnabled ||
            _translateController.shouldOfferBanner(_messages));
    final bool showOutboxBanner = _outboxController.hasQueuedMessages;
    final bool hasAnyTopBanner = showSearchBanner ||
        showNonContactBanner ||
        showAutoTranslateBanner ||
        showOutboxBanner;
    final hasSavedFilterBar = _chatType == 'saved' &&
        !_isSavedPeersMode &&
        (_savedTags.isNotEmpty ||
            _selectedSavedTag != null ||
            _selectedSavedPeerKey != null);
    final savedBarOffset = hasSavedFilterBar ? 44.0 : 0.0;
    final pinnedOffset = _pinnedMessage != null ? 48.0 : 0.0;
    final double estimatedBannersHeight = (showSearchBanner ? 96.0 : 0.0) +
        (showNonContactBanner ? 88.0 : 0.0) +
        (showAutoTranslateBanner ? 52.0 : 0.0) +
        (showOutboxBanner ? 56.0 : 0.0);
    final double topBannersOffset = hasAnyTopBanner
        ? (_measuredTopBannersHeight > 0.0
            ? _measuredTopBannersHeight
            : estimatedBannersHeight)
        : 0.0;

    Widget buildMessageList(double bottomOffset) {
      Widget listContent;
      if (_chatType == 'saved' && _isSavedPeersMode) {
        listContent = _buildSavedPeersList(
          topPadding,
          _inputHeight + bottomOffset,
        );
      } else if (_isLoading && _messages.isEmpty) {
        listContent = ChatMessagesShimmerSkeleton(
          key: const ValueKey('private_chat_shimmer'),
          topPadding: topPadding,
          bottomPadding: _inputHeight + bottomOffset,
        );
      } else if (_messages.isEmpty) {
        if (_isBot) {
          final appUrl = _botInfo?.effectiveWebAppUrl;
          final isMenuWebApp = _botInfo?.menuButton.isWebApp ?? false;
          listContent = KeyedSubtree(
            key: const ValueKey('private_chat_bot_welcome'),
            child: BotWelcomeCard(
              botName: _resolvedPeerTitle.isNotEmpty
                  ? _resolvedPeerTitle
                  : (widget.otherUserName ?? _chatName),
              botUsername: _otherUsername,
              botInfo: _botInfo,
              onCommandTap: (cmd) => _sendMessage(cleanText: cmd),
              onOpenMainApp: appUrl != null
                  ? () => _openBotMiniApp(
                        url: appUrl,
                        mode: isMenuWebApp ? 'menu' : 'main',
                      )
                  : null,
              openAppLabel: (isMenuWebApp && _botInfo!.menuButton.text.isNotEmpty)
                  ? _botInfo!.menuButton.text
                  : null,
            ),
          );
        } else if (_isSystemChat) {
          final palette = context.theav;
          listContent = Center(
            key: const ValueKey('private_chat_system_empty'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: palette.primary.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: iconoir.ShieldCheck(
                      width: 38,
                      height: 38,
                      color: palette.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.trOr('system_no_notifications', 'Нет уведомлений'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: palette.onSurface,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.trOr(
                      'system_no_notifications_desc',
                      'Здесь будут отображаться важные сообщения безопасности о вашем аккаунте.',
                    ),
                    style: TextStyle(
                      fontSize: 13.5,
                      color: palette.subtext,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        } else if (_isSavedChat) {
          listContent = const KeyedSubtree(
            key: ValueKey('private_chat_saved_empty'),
            child: PrivateChatSavedEmptyCard(),
          );
        } else {
          final isContact = ContactsService.isContactSync(_otherUserId);
          listContent = KeyedSubtree(
            key: const ValueKey('private_chat_dm_empty'),
            child: PrivateChatDmEmptyCard(
              peerName: _resolvedPeerTitle.isNotEmpty
                  ? _resolvedPeerTitle
                  : (_chatName.isNotEmpty
                      ? _chatName
                      : (widget.otherUserName ?? '')),
              avatarUrl: _resolvedPeerAvatar,
              userId: _otherUserId,
              isInContacts: isContact,
              mutualGroupsCount: _mutualGroupsCount,
              isMutualGroupsLoading: _isMutualGroupsLoading,
              isBlocked: _isBlockedByMe,
              isDeleted: _isPeerDeleted,
              onWaveTap: !_isComposerBlockedByPeerState
                  ? () => _sendMessage(cleanText: '👋')
                  : null,
            ),
          );
        }
      } else {
        final int baseCount = _feedItems.length;
        final int totalItemCount = baseCount + (_isLoadingMore ? 1 : 0);

        listContent = ListView.builder(
          key: const ValueKey('private_chat_messages_list'),
          controller: _scrollController,
          reverse: true,
          scrollCacheExtent: const ScrollCacheExtent.pixels(500.0),
          addRepaintBoundaries: false,
          // В glass-режиме добавляем верхний отступ,
          // чтобы сообщения не прятались за glass AppBar
          padding: EdgeInsets.only(
            top: topPadding,
            bottom: _inputHeight + bottomOffset,
          ),
          itemCount: totalItemCount,
          itemBuilder: (context, index) {
            // Older messages loading shimmer at the top of the reversed list
            if (_isLoadingMore && index == baseCount) {
              return const ChatHistoryLoadMoreShimmer();
            }

            if (index < 0 || index >= _feedItems.length) {
              return const SizedBox.shrink();
            }

            return _buildFeedItem(index);
          },
        );
      }

      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: listContent,
      );
    }

    final bool canAcceptDrop = _isDesktopPlatform &&
        !_isPeerDeleted &&
        !_isBlockedByMe &&
        !_isReadOnlySystemChat &&
        _canSendMessages &&
        !_isSelectionMode;

    Widget chatBody = Column(
      children: [
        Expanded(
          child: AnimatedBuilder(
            animation: _emojiPanelAnimation,
            builder: (context, _) {
              final double panelProgress = shouldShowPanel && !_emojiPanelController.isAnimating
                  ? 1.0
                  : _emojiPanelAnimation.value;
                final bool isPanelRendered = shouldShowPanel ||
                    _emojiPanelController.isAnimating ||
                    panelProgress > 0.0;
                if (isPanelRendered) {
                  _hasOpenedEmojiPanelOnce = true;
                }

                // Synchronized offset for message list and scroll-to-bottom FABs.
                final double bottomOffset =
                    closedBottom + (openBottom - closedBottom) * panelProgress;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Сообщения на весь экран (с верхним отступом через ListView.padding)
                    Positioned.fill(
                      child: Listener(
                        onPointerDown: _handleChatPointerDown,
                        onPointerMove: _handleChatPointerMove,
                        onPointerUp: _handleChatPointerUp,
                        onPointerCancel: _handleChatPointerCancel,
                        behavior: HitTestBehavior.translucent,
                        child: buildMessageList(bottomOffset),
                      ),
                    ),
                    // Нижний scroll edge блюр: ПОД полем ввода (над сообщениями, но под полем ввода)
                    ChatBottomScrollEdge(
                      height: math.max(safeBottom + 52.0, 52.0),
                    ),
                    // Баннер закреплённого сообщения
                    Positioned(
                      top: MediaQuery.paddingOf(context).top +
                          kFloatingAppBarTotalHeight +
                          4,
                      left: 0,
                      right: 0,
                      child: PinnedMessageBanner(
                        message: _pinnedMessage,
                        totalPinnedCount: math.max(1, _pinnedMessages.length),
                        currentPinnedIndex: _currentPinnedIndex,
                        onTap: () {
                          _pushCurrentPositionToJumpHistory();
                          if (_pinnedMessages.isNotEmpty) {
                            final idx = _currentPinnedIndex.clamp(0, _pinnedMessages.length - 1);
                            final msg = _pinnedMessages[idx];
                            _scrollToMessage(msg.id);
                            if (_pinnedMessages.length > 1) {
                              setState(() {
                                _currentPinnedIndex = (idx + 1) % _pinnedMessages.length;
                                _pinnedMessage = _pinnedMessages[_currentPinnedIndex];
                              });
                            }
                          } else {
                            final msg = _pinnedMessage;
                            if (msg != null) _scrollToMessage(msg.id);
                          }
                        },
                        onOpenPinnedList: () async {
                          final targetChatId = widget.chatId;
                          final epoch = _chatSessionEpoch;
                          final jumpId = await Navigator.of(context).push<String>(
                            SwipeBackPageRoute(
                              builder: (_) => PinnedMessagesScreen(
                                chatId: targetChatId,
                                chatTitle: _isSavedChat
                                    ? context.l10n
                                        .translate('chat_saved_messages')
                                    : (_isSystemChat
                                        ? PrivateChatScreen.resolveSystemChatTitle(
                                            context,
                                            _resolvedPeerTitle,
                                          )
                                        : (_resolvedPeerTitle.isNotEmpty
                                            ? _resolvedPeerTitle
                                            : 'Чат')),
                                canPinMessages: !_isReadOnlySystemChat,
                                initialPinnedMessages: _pinnedMessages,
                              ),
                            ),
                          );
                          if (_isStaleChatSession(targetChatId, epoch)) return;
                          unawaited(_loadPinnedMessagesList());
                          if (jumpId != null && jumpId.isNotEmpty) {
                            _pushCurrentPositionToJumpHistory();
                            _scrollToMessage(jumpId);
                          }
                        },
                        onUnpin: _isReadOnlySystemChat
                            ? null
                            : () {
                                final msg = _pinnedMessage;
                                if (msg != null) _togglePinMessage(msg);
                              },
                      ),
                    ),
                    if (hasSavedFilterBar)
                      Positioned(
                        top: MediaQuery.paddingOf(context).top +
                            kFloatingAppBarTotalHeight +
                            pinnedOffset +
                            2,
                        left: 0,
                        right: 0,
                        child: _buildSavedFilterBar(),
                      ),
                    if (hasAnyTopBanner)
                      Positioned(
                        top: MediaQuery.paddingOf(context).top +
                            kFloatingAppBarTotalHeight +
                            pinnedOffset +
                            savedBarOffset,
                        left: 0,
                        right: 0,
                        child: Column(
                          key: _topBannersKey,
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showSearchBanner)
                              InlineChatSearchBar(
                                controller: _inlineSearchController,
                                focusNode: _inlineSearchFocusNode,
                                onChanged: _searchController.setQuery,
                                onSubmitted: (_) =>
                                    _jumpToActiveSearchMatch(),
                                currentMatch: _searchController.matches.isEmpty
                                    ? 0
                                    : (_searchController.currentMatchIndex + 1),
                                totalMatches: _searchController.matches.length,
                                isSearching: _searchController.isLoading,
                                onPrevious: () {
                                  _searchController.nextMatch();
                                  _jumpToActiveSearchMatch();
                                },
                                onNext: () {
                                  _searchController.previousMatch();
                                  _jumpToActiveSearchMatch();
                                },
                                senderFilter: switch (
                                    _searchController.senderFilter) {
                                  ChatSearchSenderFilter.all =>
                                    InlineChatSearchSenderFilter.all,
                                  ChatSearchSenderFilter.mine =>
                                    InlineChatSearchSenderFilter.me,
                                  ChatSearchSenderFilter.peer =>
                                    InlineChatSearchSenderFilter.peer,
                                },
                                onSenderFilterChanged: (filter) {
                                  _searchController.setSenderFilter(
                                    switch (filter) {
                                      InlineChatSearchSenderFilter.all =>
                                        ChatSearchSenderFilter.all,
                                      InlineChatSearchSenderFilter.me =>
                                        ChatSearchSenderFilter.mine,
                                      InlineChatSearchSenderFilter.peer =>
                                        ChatSearchSenderFilter.peer,
                                    },
                                  );
                                },
                                onDateFilterTap: _openInlineSearchDateFilter,
                                hasDateFilter:
                                    _searchController.filterDate != null,
                                onClose: _closeInlineSearch,
                              ),
                            if (showNonContactBanner)
                              NonContactBanner(
                                mutualGroupsCount: _mutualGroupsCount,
                                isBusy: _isNonContactActionBusy,
                                onAddContact: _handleNonContactAddContact,
                                onBlock: _handleNonContactBlock,
                                onReport: _openChatAbuseReportSheet,
                                onDismiss: _handleNonContactDismiss,
                              ),
                            if (showAutoTranslateBanner)
                              ChatAutoTranslateBanner(
                                isEnabled:
                                    _translateController.autoTranslateEnabled,
                                langLabel:
                                    _translateController.targetLang.toUpperCase(),
                                targetLangCode: _translateController.targetLang,
                                detectedLangCode:
                                    _translateController.detectedDominantLang,
                                uiLocale: _translateController.uiLang,
                                showingOriginal:
                                    _translateController.showOriginal,
                                isTranslating:
                                    _translateController.isTranslating,
                                onTranslateTap: () {
                                  unawaited(() async {
                                    await _translateController
                                        .setAutoTranslateEnabled(true);
                                    if (!_isStaleChatSession(
                                        widget.chatId, _chatSessionEpoch)) {
                                      _maybeRequestAutoTranslation();
                                    }
                                  }());
                                },
                                onToggleOriginalTap: () {
                                  _translateController.toggleShowOriginal();
                                  if (!_translateController.showOriginal) {
                                    _maybeRequestAutoTranslation();
                                  }
                                },
                                onDisableTap: () => unawaited(
                                  _translateController
                                      .setAutoTranslateEnabled(false),
                                ),
                                onDismissTap: _translateController.dismissOffer,
                                onSelectTargetLanguageTap: () =>
                                    unawaited(_selectTranslateTargetLanguage()),
                                onDoNotTranslateLangTap: _translateController
                                        .detectedDominantLang.isNotEmpty
                                    ? () => unawaited(
                                          _translateController.excludeLanguage(
                                            _translateController
                                                .detectedDominantLang,
                                          ),
                                        )
                                    : null,
                              ),
                            if (showOutboxBanner)
                              ChatOutboxStatusBanner(
                                count: _outboxController.queuedCount,
                                isRetrying: _outboxController.isRetrying,
                                onRetryAll: () =>
                                    unawaited(_outboxController.retryAll()),
                                onCancel: _cancelAllOutboxMessages,
                              ),
                          ],
                        ),
                      ),
                    // Плеер видео/аудио (помещаем в корневой Stack, чтобы hitTest работал)
                    Positioned(
                      top: MediaQuery.paddingOf(context).top +
                          kFloatingAppBarTotalHeight +
                          pinnedOffset +
                          savedBarOffset +
                          topBannersOffset,
                      left: 0,
                      right: 0,
                      child: MediaNotePlayerHeader(
                        chatId: widget.chatId,
                        onScrollToActive: () {
                          final activeId = VoicePlaybackService().activeMessageId ??
                              VideoNotePlaybackService().activeMessageId;
                          if (activeId != null) {
                            _scrollToMessage(activeId);
                          }
                        },
                      ),
                    ),
                    // Закреплённая (sticky) плашка с датой вверху области чтения чата
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        VoicePlaybackService(),
                        VideoNotePlaybackService(),
                      ]),
                      builder: (context, child) {
                        final hasMediaNote = VoicePlaybackService().hasActiveAudio ||
                            VideoNotePlaybackService().hasActiveVideo;
                        final activeMediaChatId =
                            MediaPlaybackCoordinator.instance.activeTrack?.chatId ??
                                VoicePlaybackService().activeChatId ??
                                VideoNotePlaybackService().activeChatId;
                        final bool isHeaderVisibleForChat = hasMediaNote &&
                            (activeMediaChatId == null ||
                                activeMediaChatId.isEmpty ||
                                activeMediaChatId == widget.chatId);
                        final double mediaHeaderOffset =
                            isHeaderVisibleForChat ? 52.0 : 0.0;
                        return Positioned(
                          top: MediaQuery.paddingOf(context).top +
                              kFloatingAppBarTotalHeight +
                              pinnedOffset +
                              savedBarOffset +
                              topBannersOffset +
                              mediaHeaderOffset,
                          left: 0,
                          right: 0,
                          child: child!,
                        );
                      },
                      child: Center(
                        child: ValueListenableBuilder<StickyDateState>(
                          valueListenable: _stickyDateStateNotifier,
                          builder: (context, stickyState, _) {
                            return FloatingChatDateHeader(
                              key: _stickyDateSlotKey,
                              state: stickyState,
                              scrollListenable: _scrollController,
                              hiddenBySelectionMode: _isSelectionMode,
                              onTapDay: _openCalendarForDate,
                              onNeedsSync: _scheduleStickyDateUpdate,
                            );
                          },
                        ),
                      ),
                    ),
                    // Кнопка перехода к реакциям и прокрутки вниз
                    Positioned(
                      right: 14,
                      bottom: _inputHeight + 10 + bottomOffset,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (_jumpHistory.isNotEmpty) ...[
                            ReplyJumpBackChip(
                              onTap: () {
                                if (_jumpHistory.isEmpty) return;
                                final lastId = _jumpHistory.removeLast();
                                _scrollToMessage(lastId);
                                setState(() {});
                              },
                            ),
                            const SizedBox(height: 8),
                          ],
                          UnreadJumpFabsColumn(
                            unreadMentionsCount: 0,
                            unreadReactionsCount: _unreadReactionsCount,
                            onReactionsTap: _jumpToNextUnreadReaction,
                            onReactionsLongPress: _markAllReactionsRead,
                          ),
                          if (_unreadReactionsCount > 0)
                            const SizedBox(height: 10),
                          ValueListenableBuilder<bool>(
                            valueListenable: _showScrollDownFabNotifier,
                            builder: (context, showFab, _) => ScrollDownFab(
                              visible: showFab,
                              unreadCount: _unreadCount,
                              onPressed: () {
                                if (_jumpHistory.isNotEmpty) {
                                  final lastId = _jumpHistory.removeLast();
                                  _scrollToMessage(lastId);
                                } else if (_isDetachedHistoryWindow) {
                                  _restoreLatestMessagesTail(scrollToBottom: true);
                                } else {
                                  _scrollController.animateTo(
                                    0,
                                    duration: const Duration(milliseconds: 300),
                                    curve: Curves.easeOut,
                                  );
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_isDraggingFiles && canAcceptDrop)
                      DesktopDropOverlay(
                        visible: true,
                        asDocumentZone: _dropAsDocumentZone,
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      );

    if (_isDesktopPlatform) {
      chatBody = DropTarget(
        enable: canAcceptDrop,
        onDragEntered: (details) {
          if (!canAcceptDrop) return;
          setState(() {
            _isDraggingFiles = true;
            _dropAsDocumentZone =
                _computeDropAsDocumentZone(details.localPosition);
          });
        },
        onDragUpdated: (details) {
          if (!canAcceptDrop) return;
          final nextDoc = _computeDropAsDocumentZone(details.localPosition);
          if (!_isDraggingFiles || nextDoc != _dropAsDocumentZone) {
            setState(() {
              _isDraggingFiles = true;
              _dropAsDocumentZone = nextDoc;
            });
          }
        },
        onDragExited: (_) {
          if (_isDraggingFiles || _dropAsDocumentZone) {
            setState(() {
              _isDraggingFiles = false;
              _dropAsDocumentZone = false;
            });
          }
        },
        onDragDone: (details) {
          final asDoc = _dropAsDocumentZone;
          setState(() {
            _isDraggingFiles = false;
            _dropAsDocumentZone = false;
          });
          if (!canAcceptDrop) return;
          final files = details.files
              .map((xf) => File(xf.path))
              .where((f) => f.path.isNotEmpty && f.existsSync())
              .toList();
          if (files.isNotEmpty) {
            unawaited(_openMediaSendScreen(files, initialAsDocument: asDoc));
          }
        },
        child: chatBody,
      );
    }

    return chatBody;
  }

  Widget _buildFeedItem(int index) {
    if (index < 0 || index >= _feedItems.length) {
      return const SizedBox.shrink();
    }
    final item = _feedItems[index];
    if (item is FeedAlbumItem) {
      return _buildAlbumFeedItem(item.album, index);
    } else if (item is FeedSingleItem) {
      return _buildMessageItem(item.message, index);
    }
    return const SizedBox.shrink();
  }

  void _openChatMediaViewer(
    Message targetMessage, {
    String? localFilePath,
  }) {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final bool isStandaloneGif =
        TheavMediaItem.classifyMessageKind(targetMessage) == TheavMediaKind.gif;
    final List<TheavMediaItem> items;
    int initialIndex = 0;
    if (isStandaloneGif) {
      items = <TheavMediaItem>[
        TheavMediaItem.fromMessage(
          targetMessage,
          localFilePathOverride: localFilePath,
          hasProtectedContent: _hasProtectedContent,
        ),
      ];
    } else {
      final timeline = buildChatMediaTimeline(
        _messages,
        isReversed: true,
        hasProtectedContent: _hasProtectedContent,
      );
      initialIndex = timeline.indexWhere(
        (it) =>
            it.messageId == targetMessage.id ||
            (targetMessage.localId != null && it.id == targetMessage.localId),
      );
      if (initialIndex == -1 || timeline.isEmpty) {
        items = <TheavMediaItem>[
          TheavMediaItem.fromMessage(
            targetMessage,
            localFilePathOverride: localFilePath,
            hasProtectedContent: _hasProtectedContent,
          ),
        ];
        initialIndex = 0;
      } else {
        items = timeline;
      }
    }

    TheavMediaViewer.open<void>(
      context,
      items: items,
      initialIndex: initialIndex,
      config: TheavMediaViewerConfig(
        onJumpToMessage: (viewerCtx, item) {
          Navigator.of(viewerCtx).pop();
          if (_isStaleChatSession(targetChatId, epoch)) return;
          final mid = item.messageId;
          if (mid != null && mid.isNotEmpty) {
            unawaited(_scrollToMessage(mid));
          }
        },
        onReplyItem: _isReadOnlySystemChat
            ? null
            : (viewerCtx, item) {
                Navigator.of(viewerCtx).pop();
                if (_isStaleChatSession(targetChatId, epoch)) return;
                final mid = item.messageId;
                if (mid == null || mid.isEmpty) return;
                final idx = _messages.indexWhere((m) => m.id == mid);
                if (idx != -1) {
                  _startReply(_messages[idx]);
                }
              },
        onForwardItem: _hasProtectedContent
            ? null
            : (viewerCtx, item) async {
                if (!_isSameAccountSession) return;
                final mid = item.messageId;
                if (mid != null && mid.isNotEmpty) {
                  await ForwardChatPickerSheet.show(
                    viewerCtx,
                    fromChatId: targetChatId,
                    messageIds: <String>[mid],
                  );
                }
              },
        onDeleteItem: (viewerCtx, item, _) async {
          if (_isStaleChatSession(targetChatId, epoch)) return false;
          final mid = item.messageId;
          if (mid == null || mid.isEmpty) return false;
          final idx = _messages.indexWhere((m) => m.id == mid);
          if (idx == -1) return false;
          final target = _messages[idx];
          await _deleteMessagesWithSheet([target]);
          if (_isStaleChatSession(targetChatId, epoch)) return false;
          return !_messages.any((m) => m.id == mid);
        },
      ),
    );
  }

  Widget? _buildAlbumReplyOrForwardWidget(Message message, bool isMe) {
    final theme = Theme.of(context);
    final Color subtextColor = isMe
        ? theme.colorScheme.onPrimary.withValues(alpha: 0.76)
        : theme.colorScheme.onSurface.withValues(alpha: 0.65);

    if (message.hasReply) {
      final Widget baseReply = MessageReplyInfo(
        replyInfo: message.replyInfo,
        isQuote: message.isQuote,
        quoteText: message.quoteText,
        quoteOffset: message.quoteOffset,
        quoteLength: message.quoteLength,
        isMe: isMe,
        currentUserId: _currentUserId,
        replySenderChatId: message.replyInfo?.senderChatId ??
            (message.replyToChatType == 'channel'
                ? message.replyToChatId
                : null),
        replyIsFromAnonymousAdmin:
            message.replyInfo?.isFromAnonymousAdmin ?? false,
        replyIsBot: _isBot && message.replyInfo?.senderId == _otherUserId,
        onTap: _isSelectionMode
            ? null
            : () => _handleReplyTap(
                  message.replyToMessageId!,
                  message.replyInfo?.chatId,
                  fromMessageId: message.id,
                ),
      );
      final String? originChatName = message.replyToChatName?.trim();
      if (originChatName != null && originChatName.isNotEmpty) {
        return Column(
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
                  color: subtextColor,
                ),
              ),
            ),
            baseReply,
          ],
        );
      }
      return baseReply;
    }

    if (message.forwardFromName != null &&
        message.forwardFromName!.trim().isNotEmpty) {
      return MessageReplyInfo.forwarded(
        authorName: message.forwardFromName!,
        authorAvatarUrl: message.forwardFromAvatarUrl,
        authorUserId: message.forwardedFromUserId,
        isMe: isMe,
      );
    }
    return null;
  }

  Message? _feedItemMessage(int idx) {
    if (idx < 0 || idx >= _feedItems.length) return null;
    final item = _feedItems[idx];
    if (item is FeedSingleItem) return item.message;
    if (item is FeedAlbumItem) return item.album.primaryMessage;
    return null;
  }

  (bool isFirst, bool isLast) _resolvePrivateCluster(int index, Message current) {
    // ListView is reverse: true -> index + 1 is older (above), index - 1 is newer (below).
    final Message? olderMsg = _feedItemMessage(index + 1);
    final Message? newerMsg = _feedItemMessage(index - 1);
    final bool unreadBreaksAbove =
        _showUnreadDivider && index == _firstUnreadFeedIndex;
    final bool unreadBreaksBelow =
        _showUnreadDivider && index - 1 == _firstUnreadFeedIndex;
    final bool loginBtnBreaksAbove = _isSystemChat &&
        olderMsg != null &&
        olderMsg.inlineKeyboard.isEmpty &&
        _isLoginSecurityAlert(olderMsg);
    final bool loginBtnBreaksBelow = _isSystemChat &&
        current.inlineKeyboard.isEmpty &&
        _isLoginSecurityAlert(current);

    final bool firstInCluster = unreadBreaksAbove ||
        loginBtnBreaksAbove ||
        isFirstInSenderCluster(current: current, olderNeighbor: olderMsg);
    final bool lastInCluster = unreadBreaksBelow ||
        loginBtnBreaksBelow ||
        isLastInSenderCluster(current: current, newerNeighbor: newerMsg);
    return (firstInCluster, lastInCluster);
  }

  Widget _buildAlbumFeedItem(MediaAlbum album, int index) {
    final message = album.primaryMessage;
    final key = _obtainPrimaryMessageKey(message);
    final bool isMe = !_isReadOnlySystemChat && message.senderId == _currentUserId;

    final bool isAlbumTargeted = _highlightMessageId == message.id ||
        album.items.any((ai) => ai.id == _highlightMessageId);
    final bool isSelected = _selectedMessageIds.contains(message.id) ||
        album.items.any((ai) => _selectedMessageIds.contains(ai.id));

    final (isFirstInCluster, isLastInCluster) =
        _resolvePrivateCluster(index, message);
    final Widget? replyOrForwardWidget =
        _buildAlbumReplyOrForwardWidget(message, isMe);

    Widget albumWidget = MediaAlbumWidget(
      key: key,
      album: album,
      isMe: isMe,
      currentUserId: _currentUserId ?? '',
      chatType: _chatType,
      chatTitle: _resolvedPeerTitle,
      replyOrForwardWidget: replyOrForwardWidget,
      reactions: _messageReactions[message.id] ??
          (message.reactions.isNotEmpty ? message.reactions : null),
      myReactions: _myReactions[message.id] ??
          (message.myReactions.isNotEmpty ? message.myReactions : null),
      reactionUsers: _messageReactionUsers[message.id] ??
          (message.reactionUsers.isNotEmpty ? message.reactionUsers : null),
      reactionCustomMeta: _messageReactionCustomMeta[message.id] ??
          (message.reactionCustomMeta.isNotEmpty
              ? message.reactionCustomMeta
              : null),
      onReactionTap: (emoji) {
        if (_isSelectionMode) {
          _toggleMessageSelection(message);
          return;
        }
        _toggleReaction(message.id, emoji);
      },
      isFirstInCluster: isFirstInCluster,
      isLastInCluster: isLastInCluster,
      formatTime: _formatTime,
      onFileTap: (url, name, type) => _openFile(url, name, type),
      onAlbumItemTap: _isSelectionMode
          ? null
          : (_, __, item) => _openChatMediaViewer(item.message),
      isHighlighted: isAlbumTargeted,
      highlightItemId: _highlightMessageId,
      isSelected: isSelected,
      isSelectionMode: _isSelectionMode,
      selectedMessageIds: _selectedMessageIds,
      onToggleItemSelect: _toggleSingleItemSelection,
      hasProtectedContent: _hasProtectedContent,
    );

    albumWidget = SwipeToReplyWrapper(
      onReply: () => _startReply(message),
      enabled: !_isSelectionMode && !_isReadOnlySystemChat,
      child: albumWidget,
    );

    if (!isMe && !album.isRead) {
      final latestAlbumItemId =
          album.items.isNotEmpty ? album.items.last.id : message.id;
      albumWidget = VisibleMessageDetector(
        scopeId: _detectorScopeId,
        retryToken: _readRetryToken,
        enabled: _canActivelyRead,
        messageId: latestAlbumItemId,
        onVisibilityStateChanged: (isVisible) {
          for (final ai in album.items) {
            _onMessageVisibilityObserved(ai.id, isVisible);
          }
        },
        onMessageSeen: () {
          for (final ai in album.items) {
            _onMessageVisible(ai.id);
          }
        },
        visibilityThreshold: 0.3,
        visibleDuration: const Duration(milliseconds: 150),
        child: albumWidget,
      );
    }

    if (_unreadReactionMessageIds.isNotEmpty) {
      final unreadReactionIds = album.items
          .where((ai) => _unreadReactionMessageIds.contains(ai.id))
          .map((ai) => ai.id)
          .toList();
      if (unreadReactionIds.isNotEmpty) {
        albumWidget = VisibleMessageDetector(
          keyPrefix: 'reaction_visibility_',
          scopeId: _detectorScopeId,
          retryToken: _reactionReadRetryToken,
          enabled: _canActivelyRead,
          messageId: unreadReactionIds.first,
          onMessageSeen: () {
            for (final id in unreadReactionIds) {
              _onReactionMessageVisible(id);
            }
          },
          visibilityThreshold: 0.3,
          visibleDuration: const Duration(milliseconds: 300),
          child: albumWidget,
        );
      }
    }

    final platform = Theme.of(context).platform;
    final bool isDesktop = platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;

    albumWidget = Listener(
      onPointerDown: (event) =>
          _handleRowPointerDown(event, index, message, isMe, key),
      behavior: HitTestBehavior.translucent,
      child: GestureDetector(
        onTap: _isSelectionMode
            ? () => _toggleMessageSelection(message)
            : (isDesktop
                ? null
                : () {
                    _showContextMenu(message, isMe, key, enableBlur: true);
                  }),
        onDoubleTapDown: _isSelectionMode
            ? null
            : (details) => _lastDoubleTapGlobalPosition = details.globalPosition,
        onDoubleTap: _isSelectionMode
            ? null
            : () => _handleDoubleTapReaction(message),
        onLongPress: isDesktop
            ? null
            : () {
                _enterSelectionMode(message);
              },
        onSecondaryTapUp: (details) {
          if (_isSelectionMode) {
            _toggleMessageSelection(message);
            return;
          }
          final insideBubble = MessageBubble.isGlobalPointInsideBubble(
            key.currentContext,
            details.globalPosition,
          );
          _showContextMenu(
            message,
            isMe,
            key,
            forceOpen: true,
            enableBlur: insideBubble,
          );
        },
        behavior: HitTestBehavior.opaque,
        child: albumWidget,
      ),
    );

    albumWidget = ValueListenableBuilder<String?>(
      valueListenable: MessageContextMenuService().activeBlurMessageId,
      builder: (context, activeBlurId, child) {
        final isSeparatedForBlur = activeBlurId != null &&
            (activeBlurId == message.id ||
                album.items.any((ai) => ai.id == activeBlurId));
        return Visibility(
          visible: !isSeparatedForBlur,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: child!,
        );
      },
      child: albumWidget,
    );

    final prevItem =
        index < _feedItems.length - 1 ? _feedItems[index + 1] : null;
    final (currentDt, currentDate) = _resolveDates(message.createdAt);
    final prevDate = prevItem != null ? _resolveDates(prevItem.createdAt).$2 : null;

    final items = <Widget>[];
    if (currentDate != prevDate) {
      final sepKey = _dateSeparatorKeyFor(currentDate, message);
      items.add(
        RepaintBoundary(
          child: InlineChatDateHeader(
            key: sepKey,
            day: currentDate,
            scrollListenable: _scrollController,
            stickySlotKey: _stickyDateSlotKey,
            stickyStateListenable: _stickyDateStateNotifier,
            onNeedsSync: _scheduleStickyDateUpdate,
            child: DateSeparator(
              key: ValueKey<DateTime>(currentDate),
              dateLabel: _formatDateLabel(currentDt),
              onTap: () => _openCalendarForDate(currentDt),
            ),
          ),
        ),
      );
    }

    // Place UnreadSeparator below DateSeparator (Theaver layout: Date pill -> Unread banner -> First unread message)
    if (_showUnreadDivider && index == _firstUnreadFeedIndex) {
      items.add(UnreadSeparator(key: _unreadSeparatorKey));
    }

    items.add(albumWidget);

    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
  }

  Widget _buildMessageItem(Message message, int index) {
    final GlobalKey key = _obtainPrimaryMessageKey(message);
    final hasLocalId = message.localId != null && message.localId!.isNotEmpty;
    final bool isMe = !_isReadOnlySystemChat && message.senderId == _currentUserId;

    if (message.messageType == 'system') {
      final payload = message.mediaPayload;
      final sysAction =
          (payload?['system_action'] ?? payload?['action'] ?? '')
              .toString()
              .trim();
      Widget systemWidget;
      if (sysAction == 'suggest_profile_photo') {
        systemWidget = SuggestedPhotoBubbleCard(
          key: key,
          message: message,
          currentUserId: _currentUserId ?? '',
        );
      } else {
        systemWidget = TheavServiceMessageWidget(
          key: key,
          message: message,
          isChannel: false,
          onTapUser: (uid) => _openUserProfileById(uid),
          onTapChangeAppearance: (sysAction == 'chat_appearance_updated' ||
                  sysAction == 'appearance_updated')
              ? _openChatAppearanceSheet
              : null,
        );
      }
      if (!isMe && !message.isRead) {
        systemWidget = VisibleMessageDetector(
          scopeId: _detectorScopeId,
          retryToken: _readRetryToken,
          enabled: _canActivelyRead,
          messageId: message.id,
          onVisibilityStateChanged: (isVisible) =>
              _onMessageVisibilityObserved(message.id, isVisible),
          onMessageSeen: () => _onMessageVisible(message.id),
          visibilityThreshold: 0.3,
          visibleDuration: const Duration(milliseconds: 150),
          child: systemWidget,
        );
      }

      final prevItem =
          index < _feedItems.length - 1 ? _feedItems[index + 1] : null;
      final (currentDt, currentDate) = _resolveDates(message.createdAt);
      final prevDate =
          prevItem != null ? _resolveDates(prevItem.createdAt).$2 : null;
      final items = <Widget>[];
      if (currentDate != prevDate) {
        final sepKey = _dateSeparatorKeyFor(currentDate, message);
        items.add(
          RepaintBoundary(
            child: InlineChatDateHeader(
              key: sepKey,
              day: currentDate,
              scrollListenable: _scrollController,
              stickySlotKey: _stickyDateSlotKey,
              stickyStateListenable: _stickyDateStateNotifier,
              onNeedsSync: _scheduleStickyDateUpdate,
              child: DateSeparator(
                key: ValueKey<DateTime>(currentDate),
                dateLabel: _formatDateLabel(currentDt),
                onTap: () => _openCalendarForDate(currentDt),
              ),
            ),
          ),
        );
      }
      if (_showUnreadDivider && index == _firstUnreadFeedIndex) {
        items.add(UnreadSeparator(key: _unreadSeparatorKey));
      }
      items.add(systemWidget);
      return RepaintBoundary(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: items,
        ),
      );
    }

    final isHighlighted = _highlightMessageId == message.id;
    final bool isSelected = _selectedMessageIds.contains(message.id);
    final String resolvedChatTitle = _resolvedPeerTitle;
    final (isFirstInCluster, isLastInCluster) =
        _resolvePrivateCluster(index, message);
    final TranslationResult? autoTranslation =
        (!_translateController.showOriginal &&
                _translateController.autoTranslateEnabled)
            ? _translateController.translationFor(message.id)
            : null;
    final TranslationResult? effectiveTranslation =
        _translationsByMsgId[message.id] ?? autoTranslation;
    final bool canTranscribe = !_isEphemeralMessage(message) &&
        message.sendStatus == 1 &&
        (message.messageType == 'voice' ||
            message.messageType == 'audio' ||
            message.isRound);

    Widget messageWidget = MessageBubble(
      key: key,
      message: message,
      isMe: isMe,
      currentUserId: _currentUserId ?? '',
      chatType: _chatType,
      chatTitle: resolvedChatTitle,
      isFirstInCluster: isFirstInCluster,
      isLastInCluster: isLastInCluster,
      isHighlighted: isHighlighted,
      isSelected: isSelected,
      isSelectionMode: _isSelectionMode,
      reactions: _messageReactions[message.id] ?? (message.reactions.isNotEmpty ? message.reactions : null),
      myReactions: _myReactions[message.id] ?? (message.myReactions.isNotEmpty ? message.myReactions : null),
      reactionUsers: _messageReactionUsers[message.id] ?? (message.reactionUsers.isNotEmpty ? message.reactionUsers : null),
      reactionCustomMeta: _messageReactionCustomMeta[message.id] ?? (message.reactionCustomMeta.isNotEmpty ? message.reactionCustomMeta : null),
      onReactionTap: (emoji) => _toggleReaction(message.id, emoji),
      onRetry: (msg) => _retryMessage(msg),
      onReplyTap: (replyToId, chatId) => _handleReplyTap(
        replyToId,
        chatId,
        fromMessageId: message.id,
      ),
      onFileTap: (url, name, type) => _openFile(url, name, type),
      onMediaTap: _isSelectionMode
          ? null
          : (msg, {localFilePath}) => _openChatMediaViewer(
                msg,
                localFilePath: localFilePath,
              ),
      formatTime: _formatTime,
      hasProtectedContent: _hasProtectedContent,
      translation: effectiveTranslation,
      isAutoTranslation: effectiveTranslation != null &&
          !_translationsByMsgId.containsKey(message.id),
      isAutoTranslating: !_translationsByMsgId.containsKey(message.id) &&
          !_translateController.showOriginal &&
          _translateController.autoTranslateEnabled &&
          _translateController.isMessageInFlight(message.id),
      isTranslating: _translatingMsgIds.contains(message.id),
      onHideTranslation: () {
        if (_translationsByMsgId.containsKey(message.id)) {
          setState(() => _translationsByMsgId.remove(message.id));
        } else if (autoTranslation != null) {
          _translateController.toggleShowOriginal();
        }
      },
      searchHighlightQuery:
          _searchController.isActive ? _searchController.query : null,
      transcriptText: _transcripts[message.id],
      transcriptLanguage: _transcriptLanguages[message.id],
      isTranscribing: _transcribingIds.contains(message.id),
      onTranscribeTap:
          canTranscribe ? () => _handleTranscribeMessage(message) : null,
      onRetranscribeLanguage: canTranscribe
          ? (lang) => _handleTranscribeMessage(message, forceLanguage: lang)
          : null,
      onConsumeViewOnce: () => _handleConsumeViewOnce(message),
      onStopLiveLocation: () => _stopLiveLocation(message.id),
      onOpenContactUser: _openUserProfileById,
      onSavedTagTap: _selectSavedTagFilter,
      onInsertInlineQuery: _insertInlineQueryText,
      onCommandTap: (cmd) {
        if (_isBot) {
          _sendMessage(cleanText: cmd);
        } else {
          _textController.text = cmd;
          _inputFocusNode.requestFocus();
        }
      },
      onHashtagTap: (tag) {
        unawaited(_openHashtagSearchSheet(tag));
      },
      onEffectTap: message.effectId != null && message.effectId!.isNotEmpty
          ? () => GlassToastService().show(
                context,
                'Эффект сообщения',
              )
          : null,
    );

    if (_isSystemChat &&
        message.inlineKeyboard.isEmpty &&
        _isLoginSecurityAlert(message)) {
      messageWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          messageWidget,
          _buildLoginAlertDevicesButton(context),
        ],
      );
    }

    // Wrap with SwipeToReplyWrapper
    messageWidget = SwipeToReplyWrapper(
      onReply: () => _startReply(message),
      enabled: !_isSelectionMode && !_isReadOnlySystemChat,
      child: messageWidget,
    );

    // Wrap incoming unread messages with VisibleMessageDetector
    if (!isMe && !message.isRead) {
      messageWidget = VisibleMessageDetector(
        scopeId: _detectorScopeId,
        retryToken: _readRetryToken,
        enabled: _canActivelyRead,
        messageId: message.id,
        onVisibilityStateChanged: (isVisible) =>
            _onMessageVisibilityObserved(message.id, isVisible),
        onMessageSeen: () => _onMessageVisible(message.id),
        visibilityThreshold: 0.3,
        visibleDuration: const Duration(milliseconds: 150),
        child: messageWidget,
      );
    }

    // Wrap messages with unread reactions so viewing/scrolling past them clears the heart badge
    if (_unreadReactionMessageIds.contains(message.id)) {
      messageWidget = VisibleMessageDetector(
        keyPrefix: 'reaction_visibility_',
        scopeId: _detectorScopeId,
        retryToken: _reactionReadRetryToken,
        enabled: _canActivelyRead,
        messageId: message.id,
        onMessageSeen: () => _onReactionMessageVisible(message.id),
        visibilityThreshold: 0.3,
        visibleDuration: const Duration(milliseconds: 300),
        child: messageWidget,
      );
    }

    final platform = Theme.of(context).platform;
    final bool isDesktop = platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.macOS;

    // Context menu & selection triggers
    messageWidget = Listener(
      onPointerDown: (event) =>
          _handleRowPointerDown(event, index, message, isMe, key),
      behavior: HitTestBehavior.translucent,
      child: ScopedDoubleTapReactionDetector(
        targetKey: key,
        enabled: !_isSelectionMode,
        onDoubleTapDown: (details) =>
            _lastDoubleTapGlobalPosition = details.globalPosition,
        onDoubleTap: () => _handleDoubleTapReaction(message),
        child: GestureDetector(
          onTap: _isSelectionMode
              ? () => _toggleMessageSelection(message)
              : (isDesktop
                  ? null
                  : () {
                      _showContextMenu(message, isMe, key, enableBlur: true);
                    }),
          onLongPress: isDesktop
              ? null
              : () {
                  _enterSelectionMode(message);
                },
          onSecondaryTapUp: (details) {
            if (_isSelectionMode) {
              _toggleMessageSelection(message);
              return;
            }
            final insideBubble = MessageBubble.isGlobalPointInsideBubble(
              key.currentContext,
              details.globalPosition,
            );
            _showContextMenu(
              message,
              isMe,
              key,
              forceOpen: true,
              enableBlur: insideBubble,
            );
          },
          behavior: HitTestBehavior.opaque,
          child: messageWidget,
        ),
      ),
    );

    messageWidget = ValueListenableBuilder<String?>(
      valueListenable: MessageContextMenuService().activeBlurMessageId,
      builder: (context, activeBlurId, child) {
        final isSeparatedForBlur = activeBlurId != null &&
            (activeBlurId == message.id ||
                (hasLocalId && activeBlurId == message.localId));
        return Visibility(
          visible: !isSeparatedForBlur,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: child!,
        );
      },
      child: messageWidget,
    );

    // Add date separator if needed
    final prevItem =
        index < _feedItems.length - 1 ? _feedItems[index + 1] : null;
    final (currentDt, currentDate) = _resolveDates(message.createdAt);
    final prevDate = prevItem != null ? _resolveDates(prevItem.createdAt).$2 : null;

    final items = <Widget>[];
    if (currentDate != prevDate) {
      final sepKey = _dateSeparatorKeyFor(currentDate, message);
      items.add(
        RepaintBoundary(
          child: InlineChatDateHeader(
            key: sepKey,
            day: currentDate,
            scrollListenable: _scrollController,
            stickySlotKey: _stickyDateSlotKey,
            stickyStateListenable: _stickyDateStateNotifier,
            onNeedsSync: _scheduleStickyDateUpdate,
            child: DateSeparator(
              key: ValueKey<DateTime>(currentDate),
              dateLabel: _formatDateLabel(currentDt),
              onTap: () => _openCalendarForDate(currentDt),
            ),
          ),
        ),
      );
    }

    // Place UnreadSeparator below DateSeparator (Theaver layout: Date pill -> Unread banner -> First unread message)
    if (_showUnreadDivider && index == _firstUnreadFeedIndex) {
      items.add(UnreadSeparator(key: _unreadSeparatorKey));
    }

    final isNewMessage = index == 0 &&
        (message.sendStatus == 0 ||
            (DateTime.tryParse(message.createdAt)
                    ?.toLocal()
                    .isAfter(DateTime.now().subtract(const Duration(seconds: 2))) ??
                false));
    items.add(
      TheavMessageEntrance(
        key: ValueKey('entrance_${message.localId ?? message.id}'),
        animate: isNewMessage,
        isMe: isMe,
        child: messageWidget,
      ),
    );

    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
    );
  }

  List<List<Map<String, dynamic>>> get _activeReplyKeyboard {
    if (!_isBot) return const [];
    for (final msg in _messages) {
      if (msg.senderId != _currentUserId && msg.replyKeyboard.isNotEmpty) {
        return msg.replyKeyboard;
      }
      if (msg.senderId != _currentUserId &&
          msg.replyMarkup?['remove_keyboard'] == true) {
        return const [];
      }
    }
    return const [];
  }

  bool get _activeReplyKeyboardOneTime {
    if (!_isBot) return false;
    for (final msg in _messages) {
      if (msg.senderId != _currentUserId && msg.replyKeyboard.isNotEmpty) {
        return msg.oneTimeReplyKeyboard;
      }
      if (msg.senderId != _currentUserId &&
          msg.replyMarkup?['remove_keyboard'] == true) {
        return false;
      }
    }
    return false;
  }

  void _onPendingInlinePrefillChanged() {
    if (!mounted) return;
    final prefill = DeepLinkService.consumeInlinePrefill(widget.chatId);
    if (prefill != null && prefill.isNotEmpty) {
      _insertInlineQueryText(prefill);
    }
  }

  void _insertInlineQueryText(String text) {
    if (_isBotCommandsOpen) {
      setState(() => _isBotCommandsOpen = false);
    }
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _inputFocusNode.requestFocus();
    _inlineQueryController.onTextChanged(
      text,
      chatId: widget.chatId,
      chatType: _chatType,
    );
  }

  Future<void> _handleInlinePopupHeaderButtonTap(
    BuildContext ctx,
    BotInlineResultsButton btn,
  ) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final inlineUsername =
        (_inlineQueryController.activeBotUsername ?? '').trim();
    final respBotId = (_inlineQueryController.response?.botId ?? '').trim();
    BotInfo? botMeta;
    for (final b in _inlineDirectoryBots) {
      if ((respBotId.isNotEmpty && b.userId == respBotId) ||
          (inlineUsername.isNotEmpty &&
              (b.username ?? '').toLowerCase() ==
                  inlineUsername.toLowerCase())) {
        botMeta = b;
        break;
      }
    }
    if (botMeta == null && respBotId.isNotEmpty) {
      botMeta = BotService.getCachedBotInfo(respBotId);
    }
    if (botMeta == null && inlineUsername.isNotEmpty) {
      botMeta = await BotService.resolveBotByUsername(inlineUsername);
    }
    if (!ctx.mounted || _isStaleChatSession(targetChatId, epoch)) return;

    final effectiveBotId = respBotId.isNotEmpty
        ? respBotId
        : (botMeta?.userId.isNotEmpty == true ? botMeta!.userId : inlineUsername);
    final effectiveUsername = (botMeta?.username?.isNotEmpty == true)
        ? botMeta!.username!
        : inlineUsername;

    if (btn.webAppUrl != null && btn.webAppUrl!.isNotEmpty) {
      if (effectiveBotId.isEmpty) return;
      await openMiniAppSheet(
        ctx,
        botId: effectiveBotId,
        botName: botMeta?.displayName,
        botUsername: effectiveUsername.isNotEmpty ? effectiveUsername : null,
        isVerified: botMeta?.isVerified,
        url: btn.webAppUrl,
        chatId: targetChatId,
        mode: 'inline',
        buttonText: btn.text,
        onSwitchInlineQuery: _insertInlineQueryText,
      );
      return;
    }

    if (btn.startParameter != null) {
      final startCmd = btn.startParameter!.isNotEmpty
          ? '/start ${btn.startParameter}'
          : '/start';
      final isSameBotDm = _isBot &&
          ((effectiveBotId.isNotEmpty && effectiveBotId == _otherUserId) ||
              (effectiveUsername.isNotEmpty &&
                  effectiveUsername.toLowerCase() ==
                      (_otherUsername ?? '').toLowerCase()));
      if (isSameBotDm) {
        if (_isStaleChatSession(targetChatId, epoch)) return;
        _inlineQueryController.clear();
        _textController.clear();
        await _sendMessage(cleanText: startCmd);
        return;
      }

      final targetBotUserId = (botMeta != null && botMeta.userId.isNotEmpty)
          ? botMeta.userId
          : (int.tryParse(respBotId) != null ? respBotId : '');
      if (targetBotUserId.isEmpty) return;

      final res = await ChatService.createChat(
        chatType: 'private',
        participantIds: [targetBotUserId],
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (res['success'] == true) {
        final chat = res['chat'];
        final botChatId = chat is Chat
            ? chat.id
            : (res['chat_id']?.toString() ?? '');
        if (botChatId.isNotEmpty) {
          await ChatService.sendMessage(
            chatId: botChatId,
            content: startCmd,
          );
          if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
          _inlineQueryController.clear();
          _textController.clear();
          final botTitle = (botMeta?.displayName.isNotEmpty == true)
              ? botMeta!.displayName
              : (effectiveUsername.isNotEmpty ? '@$effectiveUsername' : 'Бот');
          if (TilingLayoutController.instance.isWorkspaceMounted) {
            TilingLayoutController.instance.openChatInActiveTile(
              chatId: botChatId,
              chatType: 'private',
              chatName: botTitle,
              avatarUrl: botMeta?.avatarUrl,
              otherUserId: targetBotUserId,
            );
          } else {
            await Navigator.of(context).push(
              SwipeBackPageRoute(
                builder: (_) => PrivateChatScreen(
                  chatId: botChatId,
                  otherUserId: targetBotUserId,
                  otherUserName: botTitle,
                  otherUserAvatar: botMeta?.avatarUrl,
                ),
              ),
            );
          }
        }
      } else {
        GlassToastService().showError(
          context,
          res['message']?.toString() ?? 'Не удалось открыть чат с ботом',
        );
      }
    }
  }

  Future<void> _openBotMiniApp({
    String? url,
    String? appShortName,
    String mode = 'menu',
    String buttonText = '',
  }) async {
    final targetBot = (_otherUserId != null && _otherUserId!.isNotEmpty)
        ? _otherUserId!
        : ((widget.otherUserId != null && widget.otherUserId!.isNotEmpty)
            ? widget.otherUserId!
            : (_otherUsername ?? ''));
    if (targetBot.isEmpty) return;
    await openMiniAppSheet(
      context,
      botId: targetBot,
      botName: _chatName,
      botUsername: _otherUsername,
      isVerified: _isVerified,
      url: url,
      appShortName: appShortName,
      chatId: widget.chatId,
      mode: mode,
      buttonText: buttonText,
      onSwitchInlineQuery: _insertInlineQueryText,
    );
  }

  void _startSlowmodeCountdown(int seconds) {
    if (seconds <= 0) return;
    _slowmodeTimer?.cancel();
    if (mounted) {
      setState(() => _slowmodeRemainingSeconds = seconds);
    }
    _slowmodeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_slowmodeRemainingSeconds <= 1) {
        timer.cancel();
        setState(() => _slowmodeRemainingSeconds = 0);
      } else {
        setState(() => _slowmodeRemainingSeconds--);
      }
    });
  }

  Future<void> _togglePinMessage(Message message) async {
    if (_isReadOnlySystemChat) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final isCurrentlyPinned =
        _pinnedMessages.any((p) => p.id == message.id) ||
            _pinnedMessage?.id == message.id;
    if (!isCurrentlyPinned && _isEphemeralMessage(message)) return;
    final prevPinnedMessages = List<Message>.from(_pinnedMessages);
    final prevPinnedMessage = _pinnedMessage;
    final prevPinnedIndex = _currentPinnedIndex;

    if (isCurrentlyPinned) {
      setState(() {
        _pinnedMessages.removeWhere((p) => p.id == message.id);
        if (_pinnedMessages.isEmpty) {
          _pinnedMessage = null;
          _currentPinnedIndex = 0;
        } else {
          _currentPinnedIndex =
              _currentPinnedIndex.clamp(0, _pinnedMessages.length - 1);
          _pinnedMessage = _pinnedMessages[_currentPinnedIndex];
        }
      });
      final res = await ChatService.unpinMessage(
        chatId: targetChatId,
        messageId: message.id,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (res['success'] == true) {
        ChatInstantCache.instance
            .putPinnedMessages(targetChatId, _pinnedMessages);
        GlassToastService().show(
          context,
          'Сообщение откреплено',
          iconWidget: iconoir.PinSlash(
            width: 20,
            height: 20,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        );
      } else {
        setState(() {
          _pinnedMessages = prevPinnedMessages;
          _pinnedMessage = prevPinnedMessage;
          _currentPinnedIndex = prevPinnedIndex;
        });
        GlassToastService().showError(
          context,
          res['message']?.toString() ?? 'Не удалось открепить сообщение',
        );
      }
    } else {
      bool onlyForMe = false;
      if (_chatType != 'saved') {
        final pinChoice = await showPinOptionsSheet(
          context,
          isPrivateChat: true,
          peerName: _resolvedPeerTitle,
        );
        if (_isStaleChatSession(targetChatId, epoch) || pinChoice == null) {
          return;
        }
        onlyForMe = pinChoice.onlyForMe;
      }
      setState(() {
        _pinnedMessages.removeWhere((p) => p.id == message.id);
        _pinnedMessages.insert(0, message);
        _currentPinnedIndex = 0;
        _pinnedMessage = message;
      });
      final res = await ChatService.pinMessage(
        chatId: targetChatId,
        messageId: message.id,
        onlyForMe: onlyForMe,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (res['success'] == true) {
        ChatInstantCache.instance
            .putPinnedMessages(targetChatId, _pinnedMessages);
        GlassToastService().show(
          context,
          'Сообщение закреплено',
          iconWidget: iconoir.Pin(
            width: 20,
            height: 20,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        );
      } else {
        setState(() {
          _pinnedMessages = prevPinnedMessages;
          _pinnedMessage = prevPinnedMessage;
          _currentPinnedIndex = prevPinnedIndex;
        });
        GlassToastService().showError(
          context,
          res['message']?.toString() ?? 'Не удалось закрепить сообщение',
        );
      }
    }
  }

  Future<void> _forwardMessagesToPickedChat(List<String> messageIds) async {
    if (messageIds.isEmpty) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    if (_hasProtectedContent) {
      GlassToastService().show(
        context,
        'Копирование и пересылка запрещены в этом чате',
      );
      return;
    }
    final eligibleIds = messageIds.where((id) {
      final msg = _messages.where((m) => m.id == id).firstOrNull;
      return msg == null || !_isEphemeralMessage(msg);
    }).toList();
    if (eligibleIds.isEmpty) {
      GlassToastService().show(
        context,
        'Пересылка одноразовых и исчезающих сообщений запрещена',
      );
      return;
    }
    await ForwardChatPickerSheet.show(
      context,
      fromChatId: targetChatId,
      messageIds: eligibleIds,
      onStageInCurrentChat: ({required hideSender, required hideCaption}) {
        if (_isStaleChatSession(targetChatId, epoch)) return;
        final stagedMsgs = _messages
            .where((m) => eligibleIds.contains(m.id))
            .toList()
            .reversed
            .toList();
        if (stagedMsgs.isEmpty) return;
        setState(() {
          _stagedForward = StagedForwardPayload(
            fromChatId: targetChatId,
            messages: stagedMsgs,
            hideSender: hideSender,
            hideCaption: hideCaption,
          );
        });
      },
      onForwarded: (forwardedToChatId) {
        if (!_isStaleChatSession(targetChatId, epoch) &&
            forwardedToChatId == targetChatId) {
          _triggerSilentSync();
        }
      },
    );
  }

  Future<void> _openStagedForwardOptions() async {
    final staged = _stagedForward;
    if (staged == null) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final res = await showForwardOptionsSheet(
      context: context,
      payload: staged,
    );
    if (!mounted || res == null || _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    if (res.cancelForward) {
      setState(() => _stagedForward = null);
      return;
    }
    final updated = staged.copyWith(
      hideSender: res.hideSender,
      hideCaption: res.hideCaption,
    );
    if (res.changeRecipient) {
      final target = await ForwardChatPickerSheet.pickTargetChat(
        context,
        fromChatId: updated.fromChatId,
        messageCount: updated.messages.length,
      );
      if (!mounted ||
          target == null ||
          _isStaleChatSession(targetChatId, epoch)) {
        return;
      }
      if (target.chatId == targetChatId) {
        setState(() => _stagedForward = updated);
        return;
      }
      final fwdRes = await ChatService.forwardMessages(
        toChatId: target.chatId,
        fromChatId: updated.fromChatId,
        messageIds: updated.messages.map((m) => m.id).toList(),
        hideSender: updated.hideSender,
        hideCaption: updated.hideCaption,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (fwdRes['success'] == true) {
        setState(() => _stagedForward = null);
        GlassToastService().show(
          context,
          'Переслано в «${target.chatType == 'saved' ? 'Избранное' : target.name}»',
        );
      } else {
        GlassToastService().showError(
          context,
          fwdRes['message']?.toString() ?? 'Ошибка пересылки',
        );
      }
      return;
    }
    setState(() => _stagedForward = updated);
  }

  Future<void> _openScheduledMessages() async {
    await Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => ScheduledMessagesScreen(
          chatId: widget.chatId,
          chatTitle: _resolvedPeerTitle.isNotEmpty
              ? _resolvedPeerTitle
              : _chatName,
        ),
      ),
    );
    if (mounted) unawaited(_loadScheduledCount());
  }

  bool get _canSendWhenOnline =>
      !_isBot &&
      !_isReadOnlySystemChat &&
      _chatType != 'saved' &&
      (_isOtherUserOnline || _otherUserLastSeen != null);

  Future<void> _handleSendLongPress() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final parsedText = _textController.cleanText.trimRight();
    if (parsedText.trim().isEmpty && _attachedFiles.isEmpty) return;
    final choice = await showSendOptionsPopup(
      context: context,
      isPrivateChat: _chatType != 'saved',
      isPeerOnline: _isOtherUserOnline,
      canSendWhenOnline: _canSendWhenOnline,
      showEffectOption: true,
      isSavedChat: _chatType == 'saved',
    );
    if (!mounted || _isStaleChatSession(targetChatId, epoch) || choice == null) {
      return;
    }
    if (choice == SendOptionChoice.sendSilent) {
      await _sendMessage(isSilent: true);
      return;
    }
    if (choice == SendOptionChoice.sendWithEffect) {
      final effectId = await showMessageEffectPickerSheet(context);
      if (!_isStaleChatSession(targetChatId, epoch) &&
          effectId != null &&
          effectId.isNotEmpty) {
        await _sendMessage(effectId: effectId);
      }
      return;
    }
    DateTime? scheduleAt;
    bool sendWhenOnline = false;
    if (choice == SendOptionChoice.schedule) {
      scheduleAt = _chatType == 'saved'
          ? await showSavedReminderSheet(context: context)
          : await showTheavScheduleSheet(context: context);
      if (!mounted ||
          _isStaleChatSession(targetChatId, epoch) ||
          scheduleAt == null) {
        return;
      }
    } else if (choice == SendOptionChoice.sendWhenOnline) {
      sendWhenOnline = true;
    }

    final entities = List<MessageEntity>.from(_textController.entities);
    final replyToId = _replyToMessage?.id;
    final replyIsQuote = _isQuote;
    final replyQuoteText = _quoteText;
    final replyQuoteOffset = _quoteOffset;
    final replyQuoteLength = _quoteLength;
    final filesToSchedule = List<File>.from(_attachedFiles);
    bool deliveredImmediately = false;
    if (filesToSchedule.isNotEmpty) {
      setState(() => _isUploading = true);
      try {
        bool captionSent = false;
        for (final file in filesToSchedule) {
          final isVideo = _isVideoFile(file.path);
          final isImg = _isImageFile(file.path);
          final uploadResult = await _fileService.uploadFileChunked(
            file,
            compressImage: isImg,
          );
          final msgType = isVideo
              ? 'video'
              : (isImg ? 'image' : _getMessageTypeFromMimeType(uploadResult.mimeType));
          final res = await ChatService.createScheduledMessage(
            chatId: targetChatId,
            content: !captionSent ? parsedText : '',
            messageType: msgType,
            scheduleAt: scheduleAt,
            sendWhenOnline: sendWhenOnline,
            fileUrl: uploadResult.url,
            fileName: uploadResult.fileName,
            mediaPayload: uploadResult.toMediaPayload(),
            replyToMessageId: !captionSent ? replyToId : null,
            isQuote: !captionSent && replyIsQuote,
            quoteText: !captionSent ? replyQuoteText : null,
            quoteOffset: !captionSent ? replyQuoteOffset : 0,
            quoteLength: !captionSent ? replyQuoteLength : 0,
            entities: !captionSent && entities.isNotEmpty ? entities : null,
          );
          if (res['success'] != true) {
            if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
              GlassToastService().showError(
                context,
                res['message']?.toString() ?? 'Не удалось запланировать сообщение',
              );
            }
            return;
          }
          captionSent = true;
          if (!_isStaleChatSession(targetChatId, epoch)) {
            setState(() {
              final removeIdx = _attachedFiles.indexOf(file);
              if (removeIdx != -1) {
                _attachedFiles.removeAt(removeIdx);
                if (removeIdx < _attachedFileNames.length) {
                  _attachedFileNames.removeAt(removeIdx);
                }
              }
            });
          }
          if (res['delivered_immediately'] == true) {
            deliveredImmediately = true;
          }
        }
      } catch (e) {
        debugPrint('Error scheduling attached media: $e');
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          GlassToastService().showError(
            context,
            'Не удалось запланировать сообщение',
          );
        }
        return;
      } finally {
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() => _isUploading = false);
        }
      }
    } else {
      try {
        final res = await ChatService.createScheduledMessage(
          chatId: targetChatId,
          content: parsedText,
          scheduleAt: scheduleAt,
          sendWhenOnline: sendWhenOnline,
          replyToMessageId: replyToId,
          isQuote: replyIsQuote,
          quoteText: replyQuoteText,
          quoteOffset: replyQuoteOffset,
          quoteLength: replyQuoteLength,
          entities: entities.isNotEmpty ? entities : null,
        );
        if (res['success'] != true) {
          if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
            GlassToastService().showError(
              context,
              res['message']?.toString() ?? 'Не удалось запланировать сообщение',
            );
          }
          return;
        }
        if (res['delivered_immediately'] == true) {
          deliveredImmediately = true;
        }
      } catch (e) {
        debugPrint('Error scheduling text message: $e');
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          GlassToastService().showError(
            context,
            'Не удалось запланировать сообщение',
          );
        }
        return;
      }
    }
    if (_isSameAccountSession) {
      DraftService().clearLocalDraftOnSend(targetChatId, sentText: parsedText);
    }
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    _suppressDraftSave = true;
    try {
      if (_replyToMessage != null) {
        setState(() {
          _replyToMessage = null;
          _pendingDraftReplyId = null;
          _isQuote = false;
          _quoteText = null;
          _quoteOffset = 0;
          _quoteLength = 0;
          _replyToChatId = null;
          _replyToChatName = null;
        });
      }
      _lastControllerDraftText = '';
      _lastControllerDraftEntities = const [];
      _lastSyncedRemoteDraftText = null;
      _textController.clear();
    } finally {
      _suppressDraftSave = false;
    }
    unawaited(_loadScheduledCount());
    GlassToastService().show(
      context,
      deliveredImmediately
          ? 'Собеседник уже в сети — сообщение отправлено'
          : (sendWhenOnline
              ? 'Будет отправлено, когда собеседник появится в сети'
              : 'Сообщение запланировано'),
    );
  }

  Widget _buildMessageInput() {
    if (_isReadOnlySystemChat) {
      return _buildReadOnlySystemBottomBar(context);
    }
    if (_isPeerDeleted) {
      return _buildDisabledPeerBottomBar(
        context,
        icon: iconoir.UserXmark(
          width: 18,
          height: 18,
          color: context.theav.subtext,
        ),
        label: 'Аккаунт удалён',
      );
    }
    if (_isBlockedByMe) {
      return _buildBlockedByMeBottomBar(context);
    }
    if (!_canSendMessages) {
      return _buildDisabledPeerBottomBar(
        context,
        icon: iconoir.Lock(
          width: 18,
          height: 18,
          color: context.theav.subtext,
        ),
        label: 'Пользователь ограничил отправку сообщений',
      );
    }

    final commands = _botInfo?.commands ?? const <BotCommand>[];
    final replyKb = _activeReplyKeyboard;
    final hasReplyKb = replyKb.isNotEmpty;
    final appUrl = _botInfo?.effectiveWebAppUrl;
    final isMenuWebApp = _botInfo?.menuButton.isWebApp ?? false;

    if (_isBot && _messages.isEmpty && !_isLoading) {
      return BotStartBar(
        isLoading: _isSending,
        onStartPressed: () {
          _textController.text = '/start';
          _sendMessage(cleanText: '/start');
        },
        onOpenMainApp: appUrl != null
            ? () => _openBotMiniApp(
                  url: appUrl,
                  mode: isMenuWebApp ? 'menu' : 'main',
                )
            : null,
        openAppLabel: (isMenuWebApp && _botInfo!.menuButton.text.isNotEmpty)
            ? _botInfo!.menuButton.text
            : null,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListenableBuilder(
          listenable: _inlineQueryController,
          builder: (ctx, _) {
            if (!_inlineQueryController.isActive) {
              return const SizedBox.shrink();
            }
            return InlineResultsPopup(
              botUsername: _inlineQueryController.activeBotUsername ?? '',
              query: _inlineQueryController.query,
              response: _inlineQueryController.response,
              isLoading: _inlineQueryController.isLoading,
              isLoadingMore: _inlineQueryController.isLoadingMore,
              onClose: _inlineQueryController.clear,
              onLoadMore: () => _inlineQueryController.loadMore(
                chatId: widget.chatId,
                chatType: _chatType,
              ),
              onTapHeaderButton: (btn) =>
                  _handleInlinePopupHeaderButtonTap(ctx, btn),
              onSelectResult: (item) async {
                final targetChatId = widget.chatId;
                final epoch = _chatSessionEpoch;
                final replyId = _replyToMessage?.id;
                final sentInlineText = _textController.cleanText;
                final ok = await _inlineQueryController.sendSelectedResult(
                  chatId: targetChatId,
                  result: item,
                  replyToMessageId: replyId,
                );
                if (ok) {
                  if (_isSameAccountSession) {
                    DraftService().clearLocalDraftOnSend(
                      targetChatId,
                      sentText: sentInlineText,
                    );
                  }
                  if (_isStaleChatSession(targetChatId, epoch)) return;
                  _suppressDraftSave = true;
                  try {
                    if (_replyToMessage != null && mounted) {
                      setState(() {
                        _replyToMessage = null;
                        _pendingDraftReplyId = null;
                        _isQuote = false;
                        _quoteText = null;
                        _quoteOffset = 0;
                        _quoteLength = 0;
                        _replyToChatId = null;
                        _replyToChatName = null;
                      });
                    }
                    _lastControllerDraftText = '';
                    _lastControllerDraftEntities = const [];
                    _lastSyncedRemoteDraftText = null;
                    _textController.clear();
                    _inlineQueryController.clear();
                  } finally {
                    _suppressDraftSave = false;
                  }
                } else if (ctx.mounted &&
                    !_isStaleChatSession(targetChatId, epoch)) {
                  GlassToastService().show(
                    ctx,
                    'Не удалось отправить результат',
                  );
                }
              },
            );
          },
        ),
        if (_activeMentionQuery != null && !_inlineQueryController.isActive)
          MentionAndBotPopup(
            query: _activeMentionQuery!,
            isAtMessageStart: _mentionIsAtStart,
            participants: [
              if (_otherUserId != null &&
                  _otherUserId!.isNotEmpty &&
                  _otherUsername != null &&
                  _otherUsername!.isNotEmpty)
                MentionCandidate(
                  id: _otherUserId!,
                  username: _otherUsername!,
                  displayName: _resolvedPeerTitle.isNotEmpty
                      ? _resolvedPeerTitle
                      : _chatName,
                  avatarUrl: _resolvedPeerAvatar,
                  isBot: _isBot,
                  supportsInlineQueries: _botInfo?.supportsInlineQueries ?? false,
                  inlinePlaceholder: _botInfo?.inlinePlaceholder,
                ),
            ],
            inlineBots: _inlineDirectoryBots,
            onSelectMention: (cand) => _applyMentionSelection(cand.username),
            onSelectInlineBot: (bot) {
              if (bot.username != null && bot.username!.isNotEmpty) {
                _applyMentionSelection(bot.username!);
              }
            },
            onClose: () => setState(() => _activeMentionQuery = null),
          ),
        if (_isBot && commands.isNotEmpty)
          BotCommandsPopup(
            isOpen: _isBotCommandsOpen,
            commands: commands,
            filterQuery: _textController.text,
            onClose: () => setState(() => _isBotCommandsOpen = false),
            onSelectCommand: (cmd) {
              setState(() => _isBotCommandsOpen = false);
              _textController.text = cmd.normalizedCommand;
              _sendMessage(cleanText: cmd.normalizedCommand);
            },
          ),
        ChatInputBar(
          controller: _textController,
          focusNode: _inputFocusNode,
          isEditing: _isEditing,
          allowEmptySend: _isEditing && _editingHasMedia,
          onCancelEditing: _cancelEditing,
          onEditLastMessage: _editLastOwnMessage,
          isEmojiPanelOpen: _showEmojiPanel && !_isKeyboardRising,
          onTapInputWhenEmojiOpen: _onEmojiToggle,
          replyToMessage: _replyToMessage,
          isQuote: _isQuote,
          quoteText: _quoteText,
          quoteOffset: _quoteOffset,
          quoteLength: _quoteLength,
          onCancelReply: _cancelReply,
          onTapReply: _replyToMessage != null
              ? () => _scrollToMessage(_replyToMessage!.id)
              : null,
          attachedFiles: _attachedFiles,
          attachedFileNames: _attachedFileNames,
          onRemoveAttachment: _removeAttachedFile,
          isUploading: _isUploading,
          uploadProgress: _uploadProgress,
          uploadProgressNotifier: _uploadProgressNotifier,
          onChanged: _onInputTextChanged,
          forwardPreviewBanner: _stagedForward != null
              ? ForwardPreviewBar(
                  payload: _stagedForward!,
                  onTapOptions: _openStagedForwardOptions,
                  onCancel: () => setState(() => _stagedForward = null),
                )
              : null,
          scheduledCount: _scheduledCount,
          onOpenScheduled: _openScheduledMessages,
          onSendLongPress: _handleSendLongPress,
          onSend: _sendMessage,
          onSendDetailed: (cleanText, entities, linkPreviewOptions, invertMedia) {
            return _sendMessage(
              cleanText: cleanText,
              entities: entities,
              linkPreviewOptions: linkPreviewOptions,
              invertMedia: invertMedia,
            );
          },
          onAttach: _showAttachmentPicker,
          onEmoji: _onEmojiToggle,
          onStartVideoRecord: _onStartVideoRecord,
          onVideoRecordMove: _onVideoRecordMove,
          onVideoRecordEnd: _onVideoRecordEnd,
          onVideoRecordCancel: _onVideoRecordCancel,
          onStartVoiceRecord: _onStartVoiceRecord,
          onVoiceRecordMove: _onVoiceRecordMove,
          onVoiceRecordEnd: _onVoiceRecordEnd,
          onVoiceRecordCancel: _onVoiceRecordCancel,
          currentUserId: _currentUserId,
          isSending: _isSending,
          showBotCommandsButton: _isBot && commands.isNotEmpty,
          isBotCommandsOpen: _isBotCommandsOpen,
          onToggleBotCommands: () {
            setState(() => _isBotCommandsOpen = !_isBotCommandsOpen);
          },
          botMenuWebAppLabel: (_isBot && appUrl != null && appUrl.isNotEmpty)
              ? ((isMenuWebApp && _botInfo!.menuButton.text.isNotEmpty)
                  ? _botInfo!.menuButton.text
                  : 'Приложение')
              : null,
          onOpenBotMenuWebApp: (_isBot && appUrl != null && appUrl.isNotEmpty)
              ? () => _openBotMiniApp(
                    url: appUrl,
                    mode: isMenuWebApp ? 'menu' : 'main',
                    buttonText: _botInfo?.menuButton.text ?? '',
                  )
              : null,
          hasReplyKeyboard: hasReplyKb,
          isReplyKeyboardOpen: _isReplyKeyboardOpen,
          onToggleReplyKeyboard: () {
            setState(() => _isReplyKeyboardOpen = !_isReplyKeyboardOpen);
          },
          slowmodeRemainingSeconds: _slowmodeRemainingSeconds,
          recordingController: _recordingController,
        ),
        if (hasReplyKb)
          ReplyKeyboardPanel(
            isOpen: _isReplyKeyboardOpen,
            rows: replyKb,
            onButtonPressed: (btnText) {
              if (_activeReplyKeyboardOneTime) {
                setState(() => _isReplyKeyboardOpen = false);
              }
              _textController.text = btnText;
              _sendMessage(cleanText: btnText);
            },
            onButtonAction: (btn) {
              if (_activeReplyKeyboardOneTime) {
                setState(() => _isReplyKeyboardOpen = false);
              }
              final wa = btn['web_app'];
              final waMap = wa is Map ? wa : null;
              final waUrl = waMap != null
                  ? waMap['url']?.toString()
                  : (wa is String ? wa : null);
              if (waUrl != null && waUrl.isNotEmpty) {
                final explicitBotId =
                    (waMap?['bot_id'] ?? btn['bot_id'])?.toString().trim();
                final btnLabel = (btn['text'] ?? '').toString();
                if (explicitBotId != null && explicitBotId.isNotEmpty) {
                  openMiniAppSheet(
                    context,
                    botId: explicitBotId,
                    botUsername: (waMap?['bot_username'] ?? btn['bot_username'])
                        ?.toString(),
                    url: waUrl,
                    chatId: widget.chatId,
                    mode: 'keyboard',
                    buttonText: btnLabel,
                    onSwitchInlineQuery: _insertInlineQueryText,
                  );
                } else {
                  _openBotMiniApp(
                    url: waUrl,
                    mode: 'keyboard',
                    buttonText: btnLabel,
                  );
                }
              } else if (btn['request_location'] == true) {
                _sendLocation();
              } else if (btn['request_contact'] == true) {
                _sendOwnContact();
              } else if (btn['request_poll'] != null) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PollCreateScreen(chatId: widget.chatId),
                  ),
                );
              }
            },
          ),
      ],
    );
  }

  bool _isVideoPointerDown = false;
  int _videoStartPressGen = 0;
  Offset? _pendingVideoDragOffset;
  bool _isVoicePointerDown = false;
  int _voiceStartPressGen = 0;
  Offset? _pendingVoiceDragOffset;

  Future<void> _onStartVideoRecord() async {
    if (_isComposerBlockedByPeerState) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final int pressGen = ++_videoStartPressGen;
    _isVideoPointerDown = true;
    _pendingVideoDragOffset = null;
    _dismissKeyboardAndEmoji();
    final hasPerms = await _videoRecorderService.hasPermissions();
    if (!mounted ||
        pressGen != _videoStartPressGen ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    if (!hasPerms) {
      _isVideoPointerDown = false;
      _pendingVideoDragOffset = null;
      final permanentlyDenied =
          await _videoRecorderService.isPermanentlyDenied();
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (permanentlyDenied) {
        GlassToastService().show(
          context,
          context.l10n.translate('chat_video_note_permission_denied'),
          actionLabel: context.l10n.translate('settings_title'),
          onAction: () => openAppSettings(),
        );
        return;
      }

      final granted = await _videoRecorderService.requestPermissions();
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (!granted) {
        GlassToastService().show(
          context,
          context.l10n.translate('chat_video_note_permission_denied'),
          actionLabel: context.l10n.translate('settings_title'),
          onAction: () => openAppSettings(),
        );
        return;
      }

      GlassToastService().show(
        context,
        context.l10n.translate('chat_video_note_hold_hint'),
        duration: const Duration(seconds: 3),
      );
      return;
    }

    if (!_isVideoPointerDown ||
        pressGen != _videoStartPressGen ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    final ok = await _videoRecorderService.startRecording();
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) {
      if (ok) {
        unawaited(_videoRecorderService.cancelRecording());
      }
      return;
    }
    if (pressGen != _videoStartPressGen) {
      if (ok) {
        unawaited(_videoRecorderService.cancelRecording());
      }
      return;
    }
    if (!_isVideoPointerDown) {
      if (ok) {
        await _videoRecorderService.cancelRecording();
      }
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      _onVideoRecordingTooShort();
      return;
    }
    if (ok) {
      final Offset? pendingOffset = _pendingVideoDragOffset;
      _pendingVideoDragOffset = null;
      _recordingController.beginVideoHolding();
      if (pendingOffset != null) {
        _recordingController.updateDragOffset(pendingOffset);
      }
      if (_recordingController.isVideoActive &&
          !_recordingController.isCancelling &&
          !_recordingController.isSending) {
        _startRecordingActionBroadcast('record_round');
      }
    } else {
      _isVideoPointerDown = false;
      _pendingVideoDragOffset = null;
      final isPermDenied =
          _videoRecorderService.errorMessage == 'permission_denied';
      GlassToastService().show(
        context,
        isPermDenied
            ? context.l10n.translate('chat_video_note_permission_denied')
            : (_videoRecorderService.errorMessage ??
                context.l10n.translate('chat_video_note_permission_denied')),
        actionLabel: context.l10n.translate('settings_title'),
        onAction: () => openAppSettings(),
      );
    }
  }

  void _onVideoRecordMove(Offset offset) {
    if (!_recordingController.isVideoActive) {
      if (_isVideoPointerDown) {
        _pendingVideoDragOffset = offset;
      }
      return;
    }
    _recordingController.updateDragOffset(offset);
  }

  void _onVideoRecordEnd() {
    _isVideoPointerDown = false;
    _pendingVideoDragOffset = null;
    if (!_recordingController.isVideoActive) return;
    _recordingController.handlePointerUp();
  }

  void _onVideoRecordCancel() {
    _isVideoPointerDown = false;
    _pendingVideoDragOffset = null;
    if (!_recordingController.isVideoActive ||
        _recordingController.isLocked ||
        _recordingController.isPreview) {
      return;
    }
    unawaited(_recordingController.cancel());
  }

  void _onVideoRecordingTooShort() {
    if (_recordingController.isVoiceActive) return;
    _stopRecordingActionBroadcast();
    if (!mounted) return;
    HapticFeedback.selectionClick();
    GlassToastService().show(
      context,
      context.l10n.translate('chat_video_note_too_short'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _onStartVoiceRecord() async {
    if (_isComposerBlockedByPeerState) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final int pressGen = ++_voiceStartPressGen;
    _isVoicePointerDown = true;
    _pendingVoiceDragOffset = null;
    _dismissKeyboardAndEmoji();
    final hasPerm = await _voiceRecorderService.hasPermission();
    if (!mounted ||
        pressGen != _voiceStartPressGen ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    if (!hasPerm) {
      _isVoicePointerDown = false;
      _pendingVoiceDragOffset = null;
      final isPermanentlyDenied =
          await _voiceRecorderService.isPermanentlyDenied();
      if (!mounted ||
          pressGen != _voiceStartPressGen ||
          _isStaleChatSession(targetChatId, epoch)) {
        return;
      }
      if (isPermanentlyDenied) {
        GlassToastService().show(
          context,
          context.l10n.translate('chat_voice_permission_denied'),
          actionLabel: context.l10n.translate('settings_title'),
          onAction: () => openAppSettings(),
        );
        return;
      }
      final granted = await _voiceRecorderService.requestPermissions();
      if (!mounted ||
          pressGen != _voiceStartPressGen ||
          _isStaleChatSession(targetChatId, epoch) ||
          !granted) {
        return;
      }
      GlassToastService().show(
        context,
        context.l10n.translate('chat_video_note_hold_hint'),
        duration: const Duration(seconds: 3),
      );
      return;
    }

    if (!_isVoicePointerDown ||
        pressGen != _voiceStartPressGen ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    VoicePlaybackService().stopVoice();
    VideoNotePlaybackService().stopActivePlayback();

    final started = await _voiceRecorderService.startRecording();
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) {
      if (started) {
        unawaited(_voiceRecorderService.cancelRecording());
      }
      return;
    }
    if (pressGen != _voiceStartPressGen) {
      if (started) {
        unawaited(_voiceRecorderService.cancelRecording());
      }
      return;
    }
    if (!_isVoicePointerDown) {
      if (started) {
        await _voiceRecorderService.cancelRecording();
      }
      return;
    }
    if (started) {
      final Offset? pendingOffset = _pendingVoiceDragOffset;
      _pendingVoiceDragOffset = null;
      _recordingController.beginVoiceHolding();
      if (pendingOffset != null) {
        _recordingController.updateDragOffset(pendingOffset);
      }
      if (_recordingController.isVoiceActive &&
          !_recordingController.isCancelling &&
          !_recordingController.isSending) {
        _startRecordingActionBroadcast('record_voice');
      }
    } else {
      _isVoicePointerDown = false;
      _pendingVoiceDragOffset = null;
    }
  }

  void _onVoiceRecordMove(Offset offset) {
    if (!_recordingController.isVoiceActive) {
      if (_isVoicePointerDown) {
        _pendingVoiceDragOffset = offset;
      }
      return;
    }
    _recordingController.updateDragOffset(offset);
  }

  void _onVoiceRecordEnd() {
    _isVoicePointerDown = false;
    _pendingVoiceDragOffset = null;
    if (!_recordingController.isVoiceActive) return;
    _recordingController.handlePointerUp();
  }

  void _onVoiceRecordCancel() {
    _isVoicePointerDown = false;
    _pendingVoiceDragOffset = null;
    if (!_recordingController.isVoiceActive ||
        _recordingController.isLocked ||
        _recordingController.isPreview) {
      return;
    }
    unawaited(_recordingController.cancel());
  }

  Future<void> _sendVoiceMessage(VoiceRecordResult result) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final file = result.file;
    if (!kIsWeb && (!await file.exists() || await file.length() == 0)) {
      debugPrint('Voice file is empty or does not exist');
      return;
    }
    if (_isStaleChatSession(targetChatId, epoch)) return;

    final replyTo = _replyToMessage;
    final replyIsQuote = _isQuote;
    final replyQuoteText = _quoteText;
    final replyQuoteOffset = _quoteOffset;
    final replyQuoteLength = _quoteLength;
    final replyChatId = _replyToChatId;
    final replyChatName = _replyToChatName;
    if (_isDetachedHistoryWindow && _detachedLatestBackup.isNotEmpty) {
      setState(() {
        _messages
          ..clear()
          ..addAll(_detachedLatestBackup);
        _sortMessagesDescending(_messages);
        _hasMoreMessages = _detachedBackupHasMoreOlder;
        _isDetachedHistoryWindow = false;
        _hasMoreNewerMessages = false;
        _detachedLatestBackup = [];
        _clearUnreadDividerState();
        _updateFeedItems();
      });
    } else if (_showUnreadDivider && mounted) {
      setState(() {
        _clearUnreadDividerState();
        _updateFeedItems();
      });
    }
    _cancelReply();

    try {
      await MediaSendCoordinator.instance.enqueueVoiceNote(
        chatId: targetChatId,
        audioFile: file,
        durationSeconds: result.duration.inSeconds,
        waveform: result.waveform,
        replyToMessageId: replyTo?.id,
        isQuote: replyIsQuote,
        quoteText: replyQuoteText,
        quoteOffset: replyQuoteOffset,
        quoteLength: replyQuoteLength,
        replyToSenderId: replyTo?.senderId,
        replyToSenderName: replyTo?.senderName,
        replyToContent: replyTo?.content,
        replyToMessageType: replyTo?.messageType ?? 'text',
        replyToChatId: replyChatId,
        replyToChatName: replyChatName,
        senderId: _currentUserId,
        liveTranscript: result.liveTranscript,
        liveLanguage: result.liveLanguage,
      );
    } catch (e) {
      debugPrint('Voice message send error: $e');
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(
          context,
          context.l10n.translate('chat_upload_error'),
        );
      }
    }
  }

  Future<void> _sendRoundVideoMessage(File file) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final recordedDurationSec = math.max(1, _videoRecorderService.elapsed.inSeconds);
    if (!kIsWeb && (!await file.exists() || await file.length() == 0)) {
      debugPrint('Video file is empty or does not exist');
      return;
    }
    if (_isStaleChatSession(targetChatId, epoch)) return;

    final replyTo = _replyToMessage;
    final replyIsQuote = _isQuote;
    final replyQuoteText = _quoteText;
    final replyQuoteOffset = _quoteOffset;
    final replyQuoteLength = _quoteLength;
    final replyChatId = _replyToChatId;
    final replyChatName = _replyToChatName;
    if (_isDetachedHistoryWindow && _detachedLatestBackup.isNotEmpty) {
      setState(() {
        _messages
          ..clear()
          ..addAll(_detachedLatestBackup);
        _sortMessagesDescending(_messages);
        _hasMoreMessages = _detachedBackupHasMoreOlder;
        _isDetachedHistoryWindow = false;
        _hasMoreNewerMessages = false;
        _detachedLatestBackup = [];
        _clearUnreadDividerState();
        _updateFeedItems();
      });
    } else if (_showUnreadDivider && mounted) {
      setState(() {
        _clearUnreadDividerState();
        _updateFeedItems();
      });
    }
    _cancelReply();

    try {
      await MediaSendCoordinator.instance.enqueueRoundVideoNote(
        chatId: targetChatId,
        videoFile: file,
        durationSeconds: recordedDurationSec,
        replyToMessageId: replyTo?.id,
        isQuote: replyIsQuote,
        quoteText: replyQuoteText,
        quoteOffset: replyQuoteOffset,
        quoteLength: replyQuoteLength,
        replyToSenderId: replyTo?.senderId,
        replyToSenderName: replyTo?.senderName,
        replyToContent: replyTo?.content,
        replyToMessageType: replyTo?.messageType ?? 'text',
        replyToChatId: replyChatId,
        replyToChatName: replyChatName,
        senderId: _currentUserId,
      );
    } catch (e) {
      debugPrint('[PrivateChatScreen] Error sending round video message: $e');
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(
          context,
          context.l10n.translate('chat_upload_error'),
        );
      }
    }
  }


  /// Navigate to user profile screen
  void _viewUserProfile() {
    final resolvedPeerName = _resolvedPeerTitle;
    final resolvedPeerAvatar = _resolvedPeerAvatar;
    final heroTag = _stableHeroTag;
    if (_isReadOnlySystemChat) {
      final systemTitle = PrivateChatScreen.resolveSystemChatTitle(
        context,
        resolvedPeerName,
      );
      Navigator.push(
        context,
        SwipeBackPageRoute(
          builder: (_) => ProfileScreen(
            entityType: ProfileEntityType.system,
            initialName: systemTitle,
            initialAvatarUrl: resolvedPeerAvatar,
            chatId: widget.chatId,
            heroTag: heroTag,
            onSearchInChat: _searchMessages,
            onJumpToMessageId: _scrollToMessage,
          ),
        ),
      );
      return;
    }
    final isSavedChat = _isSavedChat ||
        _otherUserId == null ||
        _otherUserId!.isEmpty;
    final displayName = (isSavedChat ||
            resolvedPeerName == 'chat_saved_messages' ||
            resolvedPeerName == 'chat_saved')
        ? context.l10n.translate('chat_saved_messages')
        : resolvedPeerName;
    Navigator.push(
      context,
      SwipeBackPageRoute(
        builder: (_) => UserProfileScreen(
          userId: isSavedChat ? '' : _otherUserId!,
          initialName: isSavedChat ? null : displayName,
          initialAvatarUrl: resolvedPeerAvatar,
          isOnline: isSavedChat ? null : _isOtherUserOnline,
          lastSeen: isSavedChat ? null : _otherUserLastSeen,
          lastSeenStatus: isSavedChat ? null : _otherUserLastSeenStatus,
          chatId: widget.chatId,
          heroTag: heroTag,
          onVoiceCall: _canCallPeer ? _startVoiceCall : null,
          onVideoCall: _canCallPeer ? _startVideoCall : null,
          onSearchInChat: _searchMessages,
          onJumpToMessageId: _scrollToMessage,
        ),
      ),
    );
  }

  /// Open search screen for this chat
  void _searchMessages() {
    ChatActionsHelper.openSearch(
      context: context,
      chatId: widget.chatId,
      chatName: _resolvedPeerTitle.isNotEmpty
          ? _resolvedPeerTitle
          : _chatName,
      onMessageSelected: (msgId) => _scrollToMessage(msgId),
    );
  }

  void _resetStateForClearedHistory() {
    if (!mounted) return;
    _markReadTimer?.cancel();
    _pendingMarkRead.clear();
    _forceFlushReadAfterCurrent = false;
    _pendingMarkReactionsRead.clear();
    _markReactionsReadTimer?.cancel();
    _forceFlushReactionsReadAfterCurrent = false;
    setState(() {
      _messages.clear();
      _isDetachedHistoryWindow = false;
      _hasMoreNewerMessages = false;
      _detachedLatestBackup = [];
      _pinnedMessages.clear();
      _pinnedMessage = null;
      _unreadCount = 0;
      _unreadReactionsCount = 0;
      _unreadReactionMessageIds.clear();
      _clearUnreadDividerState();
      _updateFeedItems();
    });
  }

  /// Show confirmation dialog for clearing chat history
  void _showClearHistoryDialog() {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    ChatActionsHelper.showClearHistoryDialog(
      context: context,
      chatId: targetChatId,
      onHistoryCleared: () {
        if (_isStaleChatSession(targetChatId, epoch)) return;
        _resetStateForClearedHistory();
        _resolvePendingDraftReply(serverLoaded: true);
      },
    );
  }

  /// Toggle mute notifications for this chat
  bool _isMuted = false;

  Future<void> _toggleMuteNotifications() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final prevMuted = _isMuted;
    final nextMuted = !prevMuted;
    setState(() {
      _isMuted = nextMuted;
    });

    try {
      await NotificationSettingsProvider.instance.setMuteState(
        targetChatId,
        nextMuted ? MuteState.muted : MuteState.notMuted,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      GlassToastService().show(
        context,
        nextMuted
            ? context.trOr('chat_notifications_muted', 'Уведомления отключены')
            : context.trOr('chat_notifications_enabled', 'Уведомления включены'),
      );
    } catch (_) {
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      setState(() => _isMuted = prevMuted);
      GlassToastService().showError(
        context,
        context.trOr(
          'chat_notifications_toggle_error',
          'Не удалось обновить уведомления',
        ),
      );
    }
  }

  /// Start a video call with the other user
  void _startVideoCall() {
    if (!_canCallPeer || widget.chatId.isEmpty) {
      GlassToastService().show(context, 'Звонок недоступен в этом чате');
      return;
    }
    final peerId = _otherUserId ?? widget.otherUserId;
    final resolvedName = ContactsService.resolveName(
      peerId,
      _chatName.isNotEmpty ? _chatName : (widget.otherUserName ?? ''),
    );
    final resolvedAvatar = ContactsService.resolveAvatarUrl(
      peerId,
      _chatAvatar ?? widget.otherUserAvatar,
    );
    Navigator.of(context, rootNavigator: true).pushNamed(
      '/video-call',
      arguments: {
        'chatId': widget.chatId,
        'userId': peerId,
        'userName': resolvedName,
        'avatarUrl': resolvedAvatar,
        'isVideo': true,
      },
    );
  }

  /// Start a voice call with the other user
  void _startVoiceCall() {
    if (!_canCallPeer || widget.chatId.isEmpty) {
      GlassToastService().show(context, 'Звонок недоступен в этом чате');
      return;
    }
    final peerId = _otherUserId ?? widget.otherUserId;
    final resolvedName = ContactsService.resolveName(
      peerId,
      _chatName.isNotEmpty ? _chatName : (widget.otherUserName ?? ''),
    );
    final resolvedAvatar = ContactsService.resolveAvatarUrl(
      peerId,
      _chatAvatar ?? widget.otherUserAvatar,
    );
    Navigator.of(context, rootNavigator: true).pushNamed(
      '/voice-call',
      arguments: {
        'chatId': widget.chatId,
        'userId': peerId,
        'userName': resolvedName,
        'avatarUrl': resolvedAvatar,
        'isVideo': false,
      },
    );
  }

  List<Map<String, dynamic>> _buildMiniAppShortcuts() {
    final shortcuts = <Map<String, dynamic>>[];
    if (_isBot && _botInfo != null && _botInfo!.hasAnyWebApp) {
      final bot = _botInfo!;
      final targetBot = (_otherUserId != null && _otherUserId!.isNotEmpty)
          ? _otherUserId!
          : ((widget.otherUserId != null && widget.otherUserId!.isNotEmpty)
              ? widget.otherUserId!
              : (_otherUsername ?? bot.userId));
      final title = bot.menuButton.text.isNotEmpty
          ? bot.menuButton.text
          : (_chatName.isNotEmpty ? _chatName : 'Mini App');
      shortcuts.add({
        'bot_id': targetBot,
        'bot_username': _otherUsername ?? bot.username ?? '',
        'bot_name': _chatName.isNotEmpty ? _chatName : bot.displayName,
        'title': title,
        'avatar_url': _chatAvatar ?? bot.avatarUrl ?? '',
        'url': bot.effectiveWebAppUrl ??
            (bot.webApps.isNotEmpty ? bot.webApps.first.url : ''),
        if (bot.webApps.isNotEmpty)
          'app_short_name': bot.webApps.first.shortName
        else if (bot.shortName.isNotEmpty)
          'app_short_name': bot.shortName,
        'is_verified': _isVerified || bot.isVerified,
        'mode': 'attach',
      });
    }
    return shortcuts;
  }

  /// Show attachment picker bottom sheet
  void _showAttachmentPicker() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _dismissKeyboardAndEmoji();
    final result = await AttachmentPickerBottomSheet.show(
      context,
      allowPoll: true,
      miniAppShortcuts: _buildMiniAppShortcuts(),
    );
    if (result == null ||
        !mounted ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    if (result.files != null && result.files!.isNotEmpty) {
      if (result.sendImmediately) {
        await _sendMessage(
          asDocument: result.asDocument,
          overrideFiles: result.files!,
        );
      } else {
        await _openMediaSendScreen(
          result.files!,
          initialAsDocument: result.asDocument,
        );
      }
      return;
    }

    switch (result.action) {
      case AttachmentPickerAction.camera:
        _takePhoto();
        break;
      case AttachmentPickerAction.gallery:
        _pickMedia('media');
        break;
      case AttachmentPickerAction.file:
        _pickDocument();
        break;
      case AttachmentPickerAction.location:
        _sendLocation();
        break;
      case AttachmentPickerAction.contact:
        _sendContact();
        break;
      case AttachmentPickerAction.music:
        _pickAudio();
        break;
      case AttachmentPickerAction.poll:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PollCreateScreen(chatId: targetChatId),
          ),
        );
        break;
      case AttachmentPickerAction.miniApp:
        final shortcut = result.miniAppShortcut;
        if (shortcut != null) {
          final bid = (shortcut['bot_id'] ?? '').toString().trim();
          final buser = (shortcut['bot_username'] ?? '').toString().trim();
          final targetBotId = bid.isNotEmpty ? bid : buser;
          if (targetBotId.isNotEmpty) {
            await openMiniAppSheet(
              context,
              botId: targetBotId,
              botName: shortcut['bot_name']?.toString(),
              botUsername: buser.isNotEmpty ? buser : null,
              isVerified: shortcut['is_verified'] == true,
              url: shortcut['url']?.toString(),
              appShortName: shortcut['app_short_name']?.toString(),
              chatId: targetChatId,
              mode: (shortcut['mode'] ?? 'attach').toString(),
              buttonText: (shortcut['title'] ?? '').toString(),
              onSwitchInlineQuery: _insertInlineQueryText,
            );
          }
        }
        break;
      case null:
        break;
    }
  }

  Future<void> _pickAudio() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: true,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      if (result != null && result.files.isNotEmpty) {
        final picked = <File>[];
        for (final file in result.files) {
          if (file.path != null) {
            picked.add(File(file.path!));
          }
        }
        if (picked.isNotEmpty &&
            mounted &&
            !_isStaleChatSession(targetChatId, epoch)) {
          await _openMediaSendScreen(picked, initialAsDocument: false);
        }
      }
    } catch (e) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(context, 'Failed to pick audio: $e');
      }
    }
  }

  Future<void> _openMediaSendScreen(
    List<File> files, {
    bool initialAsDocument = false,
  }) async {
    if (files.isEmpty) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final result = await Navigator.push<MediaSendResult>(
      context,
      MaterialPageRoute(
        builder: (context) => MediaSendScreen(
          initialFiles: files,
          initialAsDocument: initialAsDocument,
          isPrivateChat: _chatType != 'saved',
          isPeerOnline: _isOtherUserOnline,
          canSendWhenOnline: _canSendWhenOnline,
        ),
      ),
    );

    if (result == null ||
        result.files.isEmpty ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    if (result.scheduleAt != null || result.sendWhenOnline) {
      final replyToId = _replyToMessage?.id;
      final replyIsQuote = _isQuote;
      final replyQuoteText = _quoteText;
      final replyQuoteOffset = _quoteOffset;
      final replyQuoteLength = _quoteLength;
      setState(() => _isUploading = true);
      try {
        bool deliveredImmediately = false;
        final uploaded =
            <({File file, UploadResult upload, String msgType, String caption})>[];
        for (int i = 0; i < result.files.length; i++) {
          final file = result.files[i];
          final isVideo = _isVideoFile(file.path);
          final isAudio = LocalMediaInspector.isAudioExtension(file.path);
          final preliminaryType = result.asDocument
              ? 'file'
              : (isVideo
                  ? 'video'
                  : (_isImageFile(file.path)
                      ? 'image'
                      : (isAudio ? 'audio' : 'file')));
          final uploadResult = await _fileService.uploadFileChunked(
            file,
            compressImage: false,
            asDocument: result.asDocument || preliminaryType == 'file',
            mediaKind: preliminaryType,
          );
          final msgType = result.asDocument
              ? 'file'
              : (isVideo
                  ? 'video'
                  : (_isImageFile(file.path)
                      ? 'image'
                      : (isAudio
                          ? 'audio'
                          : _getMessageTypeFromMimeType(uploadResult.mimeType))));
          final caption = result.captionsByPath[file.path] ??
              (i == 0 ? (result.caption ?? '') : '');
          uploaded.add((
            file: file,
            upload: uploadResult,
            msgType: msgType,
            caption: caption,
          ));
        }

        final batches = MediaSendCoordinator.batchHomogeneousItems(
          uploaded,
          (entry) => albumKindForMessageType(entry.msgType),
          groupItems: result.groupItems,
        );

        for (int bIdx = 0; bIdx < batches.length; bIdx++) {
          final batch = batches[bIdx];
          final Map<String, dynamic> res;
          if (batch.length >= 2) {
            final albumItems = batch
                .map((e) => <String, dynamic>{
                      'file_url': e.upload.url,
                      'file_name': e.upload.fileName,
                      'file_size': e.upload.size,
                      if (e.upload.width > 0) 'width': e.upload.width,
                      if (e.upload.height > 0) 'height': e.upload.height,
                      if (e.upload.duration > 0) 'duration': e.upload.duration,
                      'message_type': e.msgType,
                      if (e.caption.isNotEmpty) 'content': e.caption,
                      'media_payload': e.upload.toMediaPayload(),
                    })
                .toList();
            res = await ChatService.createScheduledAlbum(
              chatId: targetChatId,
              items: albumItems,
              groupedId:
                  'sched_album_${DateTime.now().microsecondsSinceEpoch}_$bIdx',
              caption: bIdx == 0 ? result.caption : null,
              scheduleAt: result.scheduleAt,
              sendWhenOnline: result.sendWhenOnline,
              replyToMessageId: bIdx == 0 ? replyToId : null,
              hasMediaSpoiler: result.hasMediaSpoiler,
              isSilent: result.isSilent,
            );
          } else {
            final single = batch.first;
            res = await ChatService.createScheduledMessage(
              chatId: targetChatId,
              content: single.caption,
              messageType: single.msgType,
              scheduleAt: result.scheduleAt,
              sendWhenOnline: result.sendWhenOnline,
              fileUrl: single.upload.url,
              fileName: single.upload.fileName,
              fileSize: single.upload.size,
              width: single.upload.width > 0 ? single.upload.width : null,
              height: single.upload.height > 0 ? single.upload.height : null,
              duration: single.upload.duration,
              replyToMessageId: bIdx == 0 ? replyToId : null,
              isQuote: bIdx == 0 && replyIsQuote,
              quoteText: bIdx == 0 ? replyQuoteText : null,
              quoteOffset: bIdx == 0 ? replyQuoteOffset : 0,
              quoteLength: bIdx == 0 ? replyQuoteLength : 0,
              hasMediaSpoiler: result.hasMediaSpoiler,
              isSilent: result.isSilent,
              mediaPayload: single.upload.toMediaPayload(),
            );
          }
          if (res['success'] != true) {
            if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
              GlassToastService().showError(
                context,
                res['message']?.toString() ?? 'Не удалось запланировать медиа',
              );
            }
            return;
          }
          if (res['delivered_immediately'] == true) {
            deliveredImmediately = true;
          }
        }
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          if (_replyToMessage != null) {
            setState(() {
              _replyToMessage = null;
              _pendingDraftReplyId = null;
              _isQuote = false;
              _quoteText = null;
              _quoteOffset = 0;
              _quoteLength = 0;
              _replyToChatId = null;
              _replyToChatName = null;
            });
          }
          unawaited(_loadScheduledCount());
          GlassToastService().show(
            context,
            deliveredImmediately
                ? 'Собеседник уже в сети — медиа отправлено'
                : (result.sendWhenOnline
                    ? 'Будет отправлено при входе в сеть'
                    : 'Медиа запланировано'),
          );
        }
      } catch (e) {
        debugPrint('Error scheduling media from MediaSendScreen: $e');
        if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
          GlassToastService().showError(
            context,
            'Не удалось запланировать медиа',
          );
        }
      } finally {
        if (!_isStaleChatSession(targetChatId, epoch)) {
          setState(() => _isUploading = false);
        }
      }
      return;
    }

    await _sendMessage(
      cleanText: result.caption ?? '',
      entities: const [],
      isSilent: result.isSilent,
      hasMediaSpoiler: result.hasMediaSpoiler,
      compressImages: false,
      asDocument: result.asDocument,
      groupItems: result.groupItems,
      isViewOnce: result.isViewOnce,
      ttlSeconds: result.ttlSeconds,
      preserveComposerDraft: true,
      overrideFiles: result.files,
      captionsByPath: result.captionsByPath,
    );
  }

  /// Pick and send media (image or video)
  Future<void> _pickMedia(String type) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      if (type == 'video') {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.video,
          allowMultiple: true,
        );
        if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
        if (result != null && result.files.isNotEmpty) {
          final List<File> picked = [];
          for (final file in result.files) {
            if (file.path != null) {
              picked.add(File(file.path!));
            }
          }
          if (picked.isNotEmpty) {
            await _openMediaSendScreen(picked);
          }
        }
      } else {
        List<XFile> pickedMedia = [];
        try {
          pickedMedia = await _imagePicker.pickMultipleMedia(
            maxWidth: 1920,
            maxHeight: 1920,
            imageQuality: 95,
          );
        } catch (_) {
          if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
          pickedMedia = await _imagePicker.pickMultiImage(
            maxWidth: 1920,
            maxHeight: 1920,
            imageQuality: 95,
          );
        }
        if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
        if (pickedMedia.isNotEmpty) {
          final picked = pickedMedia.map((x) => File(x.path)).toList();
          await _openMediaSendScreen(picked);
        }
      }
    } catch (e) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(context, 'Failed to pick $type: $e');
      }
    }
  }

  /// Take photo with camera
  Future<void> _takePhoto() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 95,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;

      if (photo != null) {
        await _openMediaSendScreen([File(photo.path)]);
      }
    } catch (e) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(context, 'Failed to take photo: $e');
      }
    }
  }

  /// Pick and send documents (always enforced as `asDocument: true`).
  Future<void> _pickDocument() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.any,
      );
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;

      if (result != null && result.files.isNotEmpty) {
        final picked = <File>[];
        for (final file in result.files) {
          if (file.path != null) {
            picked.add(File(file.path!));
          }
        }
        if (picked.isNotEmpty &&
            mounted &&
            !_isStaleChatSession(targetChatId, epoch)) {
          await _openMediaSendScreen(picked, initialAsDocument: true);
        }
      }
    } catch (e) {
      if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
        GlassToastService().show(context, 'Failed to pick document: $e');
      }
    }
  }

  /// Remove attached file
  void _removeAttachedFile(int index) {
    setState(() {
      _attachedFiles.removeAt(index);
      _attachedFileNames.removeAt(index);
    });
  }

  /// Clear all attached files
  void _clearAttachedFiles() {
    setState(() {
      _attachedFiles.clear();
      _attachedFileNames.clear();
    });
  }

  /// Send current / live / venue location via OpenStreetMap picker sheet
  Future<void> _sendLocation() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final picked = await showLocationPickerSheet(context);
    if (!mounted ||
        picked == null ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    final res = await ChatService.sendMessage(
      chatId: targetChatId,
      content: '',
      messageType: picked.messageType,
      latitude: picked.latitude,
      longitude: picked.longitude,
      livePeriod: picked.livePeriod,
      heading: picked.heading,
      horizontalAccuracy: picked.horizontalAccuracy,
      placeName: picked.placeName,
      address: picked.address,
    );
    if (res['success'] == true && res['message'] is Message) {
      final sent = res['message'] as Message;
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _clearUnreadDividerState();
          if (!_messages.any((m) => m.id == sent.id)) {
            _messages.insert(0, sent);
          }
          _updateFeedItems();
        });
        _scrollToBottom();
      }
      if (_isSameAccountSession) {
        await AppDatabase().saveMessage(
          _messageToCompanion(sent, chatIdOverride: targetChatId),
        );
      }
      if (!_isStaleChatSession(targetChatId, epoch) &&
          picked.messageType == 'live_location' &&
          (picked.livePeriod ?? 0) > 0) {
        _startLiveLocationUpdater(sent.id, picked.livePeriod ?? 900);
      }
    } else if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось отправить геопозицию',
      );
    }
  }

  void _startLiveLocationUpdater(String messageId, int livePeriodSeconds) {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    _liveLocationTimer?.cancel();
    _activeLiveLocationMessageId = messageId;
    _liveLocationExpiresAt = DateTime.now()
        .toUtc()
        .add(Duration(seconds: livePeriodSeconds));
    _liveLocationTimer =
        Timer.periodic(const Duration(seconds: 30), (timer) async {
      final targetId = _activeLiveLocationMessageId;
      final expiresAt = _liveLocationExpiresAt;
      if (_isStaleChatSession(targetChatId, epoch) ||
          targetId == null ||
          expiresAt == null) {
        timer.cancel();
        if (_liveLocationTimer == timer) {
          _liveLocationTimer = null;
        }
        return;
      }
      if (DateTime.now().toUtc().isAfter(expiresAt)) {
        timer.cancel();
        if (_liveLocationTimer == timer) {
          _liveLocationTimer = null;
        }
        _activeLiveLocationMessageId = null;
        return;
      }
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
        if (_isStaleChatSession(targetChatId, epoch) ||
            _activeLiveLocationMessageId != targetId) {
          timer.cancel();
          return;
        }
        await DmParityService.updateLiveLocation(
          targetChatId,
          targetId,
          latitude: pos.latitude,
          longitude: pos.longitude,
          heading: pos.heading >= 0 && pos.heading <= 360
              ? pos.heading.round()
              : null,
          horizontalAccuracy: pos.accuracy > 0 ? pos.accuracy : null,
        );
      } catch (_) {}
    });
  }

  Future<void> _stopLiveLocation(String messageId) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    if (_activeLiveLocationMessageId == messageId) {
      _liveLocationTimer?.cancel();
      _liveLocationTimer = null;
      _activeLiveLocationMessageId = null;
      _liveLocationExpiresAt = null;
    }
    final res = await DmParityService.updateLiveLocation(
      targetChatId,
      messageId,
      stop: true,
    );
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    if (res['success'] == true) {
      final rawPayload = res['media_payload'];
      setState(() {
        final idx = _messages.indexWhere((m) => m.id == messageId);
        if (idx != -1) {
          final current = _messages[idx];
          final nextPayload = rawPayload is Map
              ? Map<String, dynamic>.from(rawPayload)
              : {
                  ...?current.mediaPayload,
                  'is_live_active': false,
                };
          _messages[idx] = current.copyWith(mediaPayload: nextPayload);
          _updateFeedItems();
        }
      });
      GlassToastService().show(context, 'Трансляция геопозиции остановлена');
    } else {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось остановить трансляцию',
      );
    }
  }

  /// Share the current authenticated user's own contact (for ReplyKeyboard `request_contact`)
  Future<void> _sendOwnContact() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    var acc = AccountManager().currentAccount;
    String phone = acc?.phone?.trim() ?? '';
    String firstName = acc?.name?.trim() ?? '';
    String lastName = acc?.surname?.trim() ?? '';
    String displayName = acc?.displayName?.trim() ?? '';
    String username = acc?.username?.trim() ?? '';
    String avatarUrl = acc?.avatarUrl?.trim() ?? '';
    String userId = acc?.userId ?? _currentUserId ?? '';

    if (phone.isEmpty || (firstName.isEmpty && displayName.isEmpty)) {
      final profileRes = await AuthService.getCurrentUser();
      if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
      acc = AccountManager().currentAccount;
      final u = profileRes['user'] is Map
          ? Map<String, dynamic>.from(profileRes['user'] as Map)
          : const <String, dynamic>{};
      if (phone.isEmpty) {
        phone = (acc?.phone ?? u['phone'] ?? '').toString().trim();
      }
      if (firstName.isEmpty) {
        firstName = (acc?.name ?? u['name'] ?? '').toString().trim();
      }
      if (lastName.isEmpty) {
        lastName = (acc?.surname ?? u['surname'] ?? '').toString().trim();
      }
      if (displayName.isEmpty) {
        displayName =
            (acc?.displayName ?? u['display_name'] ?? '').toString().trim();
      }
      if (username.isEmpty) {
        username = (acc?.username ?? u['username'] ?? '').toString().trim();
      }
      if (avatarUrl.isEmpty) {
        avatarUrl =
            (acc?.avatarUrl ?? u['avatar_url'] ?? '').toString().trim();
      }
      if (userId.isEmpty) {
        userId = (acc?.userId ?? u['id'] ?? '').toString().trim();
      }
    }

    if (firstName.isEmpty && displayName.isNotEmpty) {
      final parts = displayName.split(RegExp(r'\s+'));
      firstName = parts.first;
      if (lastName.isEmpty && parts.length > 1) {
        lastName = parts.sublist(1).join(' ');
      }
    }
    if (firstName.isEmpty) {
      firstName = username.isNotEmpty ? username : 'Пользователь';
    }

    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    final confirmed = await showTheavDialog<bool>(
          context: context,
          title: 'Поделиться контактом',
          message: phone.isNotEmpty
              ? 'Отправить ваш номер телефона ($phone) в этот чат?'
              : 'Отправить ваш профиль контакта в этот чат?',
          actions: const [
            TheavDialogAction<bool>(label: 'Отмена', result: false),
            TheavDialogAction<bool>(
              label: 'Поделиться',
              result: true,
              isPrimary: true,
            ),
          ],
        ) ??
        false;
    if (!confirmed || !mounted || _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    final fullName = '$firstName $lastName'.trim();
    final contactPayload = <String, dynamic>{
      if (userId.isNotEmpty) 'user_id': userId,
      'first_name': firstName,
      if (lastName.isNotEmpty) 'last_name': lastName,
      if (displayName.isNotEmpty) 'display_name': displayName,
      if (phone.isNotEmpty) 'phone_number': phone,
      if (username.isNotEmpty) 'username': username,
      if (avatarUrl.isNotEmpty) 'avatar_url': avatarUrl,
    };

    final res = await ChatService.sendMessage(
      chatId: targetChatId,
      content: fullName.isNotEmpty
          ? fullName
          : (phone.isNotEmpty ? phone : 'Контакт'),
      messageType: 'contact',
      contact: contactPayload,
    );
    if (res['success'] == true && res['message'] is Message) {
      final sent = res['message'] as Message;
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _clearUnreadDividerState();
          if (!_messages.any((m) => m.id == sent.id)) {
            _messages.insert(0, sent);
          }
          _updateFeedItems();
        });
        _scrollToBottom();
      }
      if (_isSameAccountSession) {
        await AppDatabase().saveMessage(
          _messageToCompanion(sent, chatIdOverride: targetChatId),
        );
      }
    } else if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось отправить контакт',
      );
    }
  }

  /// Send a contact card from ContactsService picker
  Future<void> _sendContact() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final picked = await showContactPickerSheet(context);
    if (!mounted ||
        picked == null ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    final res = await ChatService.sendMessage(
      chatId: targetChatId,
      content: picked.displayName,
      messageType: 'contact',
      contact: picked.toPayload(),
    );
    if (res['success'] == true && res['message'] is Message) {
      final sent = res['message'] as Message;
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _clearUnreadDividerState();
          if (!_messages.any((m) => m.id == sent.id)) {
            _messages.insert(0, sent);
          }
          _updateFeedItems();
        });
        _scrollToBottom();
      }
      if (_isSameAccountSession) {
        await AppDatabase().saveMessage(
          _messageToCompanion(sent, chatIdOverride: targetChatId),
        );
      }
    } else if (mounted && !_isStaleChatSession(targetChatId, epoch)) {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось отправить контакт',
      );
    }
  }

  /// Open file when tapped
  void _openFile(String fileUrl, String fileName, String messageType) {
    if (messageType == 'image') {
      FullscreenPhotoViewer.open(
        context,
        fileUrl,
        hasProtectedContent: _hasProtectedContent,
      );
      return;
    }
    if (_hasProtectedContent) {
      GlassToastService().show(
        context,
        'Сохранение и пересылка запрещены в этом чате',
      );
      return;
    }
    showTheavModalSheet<void>(
      context: context,
      title: fileName,
      showCloseButton: true,
      builder: (sheetCtx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        children: [
          TheavListRow(
            leading: const iconoir.OpenNewWindow(width: 20, height: 20),
            title: context.l10n.translate('chat_open_file'),
            onTap: () {
              Navigator.pop(sheetCtx);
              _downloadAndOpenFile(fileUrl, fileName);
            },
          ),
          TheavListRow(
            leading: const iconoir.Download(width: 20, height: 20),
            title: context.l10n.translate('chat_download'),
            onTap: () {
              Navigator.pop(sheetCtx);
              _downloadFile(fileUrl, fileName);
            },
          ),
          TheavListRow(
            leading: const iconoir.ShareAndroid(width: 20, height: 20),
            title: context.l10n.translate('share'),
            onTap: () async {
              Navigator.pop(sheetCtx);
              await SharePlus.instance.share(
                ShareParams(text: fileUrl, subject: fileName),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Download and open file
  Future<void> _downloadAndOpenFile(String fileUrl, String fileName) async {
    try {
      if (kIsWeb) {
        // On web, use url_launcher to open the file in a new tab
        final uri = Uri.parse(fileUrl);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, webOnlyWindowName: '_blank');
        } else {
          if (mounted) {
            GlassToastService().show(context, 'Не удалось открыть файл');
          }
        }
      } else {
        // On mobile/desktop, download and open
        final filePath = await _fileService.downloadToDownloads(
          fileUrl,
          fileName,
        );
        if (mounted) {
          GlassToastService().show(context, 'Файл скачан: $filePath');
          // Open the file
          await _fileService.openFile(filePath);
        }
      }
    } catch (e) {
      if (mounted) {
        GlassToastService().show(context, 'Ошибка при открытии файла: $e');
      }
    }
  }

  /// Download file only
  Future<void> _downloadFile(String fileUrl, String fileName) async {
    try {
      if (kIsWeb) {
        final uri = Uri.parse(AppConfig.resolveMediaUrl(fileUrl) ?? fileUrl);
        await launchUrl(uri, webOnlyWindowName: '_blank');
        return;
      }
      final filePath = await _fileService.downloadToDownloads(
        fileUrl,
        fileName,
      );
      if (mounted) {
        GlassToastService().show(context, 'Файл скачан: $filePath');
      }
    } catch (e) {
      if (mounted) {
        GlassToastService().show(context, 'Ошибка при скачивании файла: $e');
      }
    }
  }

  @override
  void dispose() {
    _screenshotSub?.cancel();
    _wsService.unsubscribe(WebSocketEventType.userBlocked, _onGlobalBlockEvent);
    _wsService.unsubscribe(
      WebSocketEventType.userUnblocked,
      _onGlobalBlockEvent,
    );
    _wsService.unsubscribe(
      WebSocketEventType.userProfileUpdated,
      _onPeerProfileUpdated,
    );
    unawaited(ScreenProtectionService.instance.release(_screenProtectionKey));
    NotificationSettingsProvider.instance
        .removeListener(_onNotificationSettingsChanged);
    _boundPrivacyProvider?.removeListener(_onPrivacyProviderChanged);
    _boundPrivacyProvider = null;
    PrivateChatScreen._pendingCrossChatReplyRevision
        .removeListener(_consumePendingCrossChatReply);
    PresenceStore.instance.removeListener(_onPresenceStoreChanged);
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    WidgetsBinding.instance.removeObserver(this);
    DeepLinkService.pendingInlinePrefill.removeListener(
      _onPendingInlinePrefillChanged,
    );
    TilingLayoutController.instance.removeListener(_onTilingLayoutChanged);
    HardwareKeyboard.instance.removeHandler(_handleGlobalDesktopKeyEvent);
    _entrySettleTimer?.cancel();
    _syncDebounceTimer?.cancel();

    final sameAccount = _isSameAccountSession;
    // Stop typing / recording indicator if active
    if (sameAccount) {
      _stopMyTyping();
      _stopRecordingActionBroadcast();
    } else {
      _typingKeepAliveTimer?.cancel();
      _typingKeepAliveTimer = null;
      _amITyping = false;
      _recordingActionTimer?.cancel();
      _recordingActionTimer = null;
    }

    // Persist latest messages snapshot first, then sweep & flush any visible
    // unread messages so the ACK handler can update ChatInstantCache with isRead=true.
    _markReadTimer?.cancel();
    _markReactionsReadTimer?.cancel();
    if (sameAccount) {
      if (!_isDetachedHistoryWindow && _messages.isNotEmpty) {
        ChatInstantCache.instance.putMessages(widget.chatId, _messages);
      }
      _flushVisibleUnreadOnExitOrPause();
      unawaited(_flushMarkReactionsRead(force: true));
      if (!_isEditing) {
        DraftService().flushDraft(_draftKey);
      }
    }
    _draftRemoteSub?.cancel();

    _textController.dispose();
    _inlineQueryController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    _inlineSearchController.dispose();
    _inlineSearchFocusNode.dispose();
    _searchController.removeListener(_onModularControllerChanged);
    _outboxController.removeListener(_onModularControllerChanged);
    _translateController.removeListener(_onModularControllerChanged);
    SettingsService()
        .translateEntireChatsNotifier
        .removeListener(_onTranslationSettingsChanged);
    SettingsService()
        .doNotTranslateLanguagesNotifier
        .removeListener(_onTranslationSettingsChanged);
    SettingsService()
        .showTranslateButtonNotifier
        .removeListener(_onTranslationSettingsChanged);
    _searchController.dispose();
    _outboxController.dispose();
    _translateController.dispose();
    _emojiPanelController.dispose();
    _transitionTimer?.cancel();
    _stickyDateStateNotifier.dispose();
    _showScrollDownFabNotifier.dispose();
    _uploadProgressNotifier.dispose();
    _mediaSendSub?.cancel();
    _chatSubscription?.cancel();
    _typingTimer?.cancel();
    _watchingEmojiTimer?.cancel();
    _highlightTimer?.cancel();
    _slowmodeTimer?.cancel();
    _liveLocationTimer?.cancel();

    if (_registeredTileId != null) {
      TilingLayoutController.instance.unregisterTileBackHandler(
        _registeredTileId!,
        _handleTileBack,
      );
      TilingLayoutController.instance.unregisterTileJumpToMessageHandler(
        _registeredTileId!,
        _handleTileJumpToMessage,
      );
    }
    StickerService.instance.unregisterInputTarget(_stickerInputTarget);

    // Clear the open chat indicator in the provider
    try {
      _setChatActiveInNotifications(false);
    } catch (_) {}

    try {
      _recordingController.removeListener(_onRecordingControllerChanged);
      _recordingController.dispose();
    } catch (_) {}
    try {
      _videoRecorderService.dispose();
    } catch (_) {}
    try {
      _voiceRecorderService.dispose();
    } catch (_) {}

    MediaPlaybackCoordinator.instance.unregisterChat(widget.chatId);
    ProximityAudioService.instance.unregisterOpenChat(widget.chatId);

    super.dispose();
  }

  Future<bool> _onRaiseToListenFirstUnplayed() async {
    if (!mounted ||
        !_isSameAccountSession ||
        !_isAppResumed ||
        !_isTileVisible ||
        ModalRoute.of(context)?.isCurrent == false ||
        _isVoiceRecording ||
        _isVideoRecording) {
      return false;
    }
    // Find the chronologically oldest unlistened incoming voice message
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (_isEphemeralMessage(m)) continue;
      if (!m.isOwn &&
          m.senderId != _currentUserId &&
          m.messageType == 'voice' &&
          !m.isListened) {
        final rawUrl = m.fileUrl ?? '';
        final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
        if (resolvedUrl.isEmpty) continue;

        final canResolveSender = ContactsService.shouldResolveUserIdentity(
          m.senderId,
          senderChatId: m.senderChatId,
          isAnonymousAdmin: m.isFromAnonymousAdmin,
          isMirroredChannelPost: m.isMirroredChannelPost,
          isBot: _isBot && m.senderId == _otherUserId,
        );
        final trackSenderName = canResolveSender
            ? ContactsService.resolvePeerName(m.senderId, m.senderName)
            : m.senderName;
        final trackChatTitle = _resolvedPeerTitle.isNotEmpty
            ? _resolvedPeerTitle
            : widget.otherUserName;

        final track = PlaybackTrack(
          messageId: m.id,
          chatId: widget.chatId,
          chatType: 'private',
          mediaType: 'voice',
          mediaUrl: resolvedUrl,
          senderId: canResolveSender ? m.senderId : null,
          senderName: trackSenderName,
          chatTitle: trackChatTitle,
          duration: m.duration != null && m.duration! > 0
              ? Duration(seconds: m.duration!)
              : null,
          waveform: m.waveform,
        );
        final remainingQueue = _buildPlaylistFrom(m.id);
        await MediaPlaybackCoordinator.instance.startPlayback(
          track: track,
          remainingQueue: remainingQueue,
          isIncomingUnplayed: true,
        );
        return true;
      }
    }
    return false;
  }

  List<PlaybackTrack> _buildPlaylistFrom(String startMessageId) {
    final List<PlaybackTrack> playlist = [];
    final startIndex = _messages.indexWhere(
        (m) => m.id == startMessageId || m.localId == startMessageId);
    if (startIndex >= 0) {
      final trackChatTitle = _resolvedPeerTitle.isNotEmpty
          ? _resolvedPeerTitle
          : widget.otherUserName;
      for (int i = startIndex - 1; i >= 0; i--) {
        final m = _messages[i];
        if (_isEphemeralMessage(m)) continue;
        final rawUrl = m.fileUrl ?? '';
        final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
        if (resolvedUrl.isEmpty) continue;

        final canResolveSender = ContactsService.shouldResolveUserIdentity(
          m.senderId,
          senderChatId: m.senderChatId,
          isAnonymousAdmin: m.isFromAnonymousAdmin,
          isMirroredChannelPost: m.isMirroredChannelPost,
          isBot: _isBot && m.senderId == _otherUserId,
        );
        final trackSenderName = canResolveSender
            ? ContactsService.resolvePeerName(m.senderId, m.senderName)
            : m.senderName;

        if (m.messageType == 'voice') {
          playlist.add(PlaybackTrack(
            messageId: m.id,
            chatId: widget.chatId,
            chatType: 'private',
            mediaType: 'voice',
            mediaUrl: resolvedUrl,
            senderId: canResolveSender ? m.senderId : null,
            senderName: trackSenderName,
            chatTitle: trackChatTitle,
            duration: m.duration != null && m.duration! > 0 ? Duration(seconds: m.duration!) : null,
            waveform: m.waveform,
          ));
        } else if (m.messageType == 'audio' || m.messageType == 'music') {
          final durSec = m.duration ?? m.mediaDuration;
          playlist.add(PlaybackTrack(
            messageId: m.id,
            chatId: widget.chatId,
            chatType: 'private',
            mediaType: 'audio',
            mediaUrl: resolvedUrl,
            senderId: canResolveSender ? m.senderId : null,
            senderName: trackSenderName,
            chatTitle: trackChatTitle,
            title: m.mediaTitle ?? m.fileName,
            artist: m.mediaArtist,
            coverUrl: m.thumbUrl,
            duration: durSec != null && durSec > 0 ? Duration(seconds: durSec) : null,
          ));
        } else if (m.isRound || (m.messageType == 'video' && m.isRound)) {
          playlist.add(PlaybackTrack(
            messageId: m.id,
            chatId: widget.chatId,
            chatType: 'private',
            mediaType: 'video_note',
            mediaUrl: resolvedUrl,
            senderId: canResolveSender ? m.senderId : null,
            senderName: trackSenderName,
            chatTitle: trackChatTitle,
            duration: m.duration != null && m.duration! > 0 ? Duration(seconds: m.duration!) : null,
          ));
        }
      }
    }
    return playlist;
  }

  void _playNextMediaNote(String currentMessageId) {
    if (!mounted) return;
    final playlist = _buildPlaylistFrom(currentMessageId);
    if (playlist.isNotEmpty) {
      final nextTrack = playlist.removeAt(0);
      MediaPlaybackCoordinator.instance.startPlayback(
        track: nextTrack,
        remainingQueue: playlist,
      );
      return;
    }
    MediaPlaybackCoordinator.instance.stopAll();
  }

  bool _inputHeightCheckScheduled = false;
  bool _hasMeasuredInputOnce = false;
  String? _lastMeasuredInputSignature;

  String _computeInputSignature() =>
      '${_textController.text.length}|${_replyToMessage != null}|$_isEditing|'
      '${_attachedFiles.length}|${_stagedForward != null}|$_activeMentionQuery|'
      '$_isBotCommandsOpen|$_isReplyKeyboardOpen|${_slowmodeRemainingSeconds > 0}|'
      '${_inlineQueryController.isActive}|$_isPeerDeleted|$_isBlockedByMe|$_canSendMessages';

  void _updateInputHeight() {
    final currentSig = _computeInputSignature();
    if (_hasMeasuredInputOnce && _lastMeasuredInputSignature == currentSig) {
      return;
    }
    if (_inputHeightCheckScheduled) return;
    _inputHeightCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inputHeightCheckScheduled = false;
      if (!mounted || !_isSameAccountSession) return;
      final RenderBox? renderBox =
          _inputKey.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null && renderBox.hasSize) {
        final newHeight = renderBox.size.height;
        if (newHeight > 0) {
          _hasMeasuredInputOnce = true;
          _lastMeasuredInputSignature = _computeInputSignature();
          if ((newHeight - _inputHeight).abs() > 0.5) {
            ChatInstantCache.instance.setInputHeight(widget.chatId, newHeight);
            setState(() {
              _inputHeight = newHeight;
            });
          }
        }
      }
    });
  }

  ParsedMessageReactions _currentReactionSnapshot(String messageId) {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    final msg = idx != -1 ? _messages[idx] : null;
    return ParsedMessageReactions(
      counts: Map<String, int>.from(
        _messageReactions[messageId] ?? msg?.reactions ?? const {},
      ),
      myReactions: Set<String>.from(
        _myReactions[messageId] ?? msg?.myReactions ?? const {},
      ),
      users: {
        for (final e
            in (_messageReactionUsers[messageId] ?? msg?.reactionUsers ?? const {})
                .entries)
          e.key: List<ReactionUser>.from(e.value),
      },
      customMeta: Map<String, ReactionCustomMeta>.from(
        _messageReactionCustomMeta[messageId] ?? msg?.reactionCustomMeta ?? const {},
      ),
    );
  }

  void _applyReactionSnapshot(
    String messageId,
    ParsedMessageReactions snap, {
    bool persistToDb = true,
    bool updateUi = true,
  }) {
    if (updateUi && mounted && _isSameAccountSession) {
      final resolvedUsers = <String, List<ReactionUser>>{
        for (final e in snap.users.entries)
          e.key: e.value.map((u) => u.withResolvedContact()).toList(),
      };
      setState(() {
        if (snap.counts.isEmpty) {
          _messageReactions.remove(messageId);
        } else {
          _messageReactions[messageId] = Map<String, int>.from(snap.counts);
        }
        if (snap.myReactions.isEmpty) {
          _myReactions.remove(messageId);
        } else {
          _myReactions[messageId] = Set<String>.from(snap.myReactions);
        }
        if (resolvedUsers.isEmpty) {
          _messageReactionUsers.remove(messageId);
        } else {
          _messageReactionUsers[messageId] = resolvedUsers;
        }
        if (snap.customMeta.isEmpty) {
          _messageReactionCustomMeta.remove(messageId);
        } else {
          _messageReactionCustomMeta[messageId] =
              Map<String, ReactionCustomMeta>.from(snap.customMeta);
        }

        final idx = _messages.indexWhere((m) => m.id == messageId);
        if (idx != -1) {
          _messages[idx] = _messages[idx].copyWith(
            reactions: Map<String, int>.from(snap.counts),
            myReactions: Set<String>.from(snap.myReactions),
            reactionUsers: resolvedUsers,
            reactionCustomMeta:
                Map<String, ReactionCustomMeta>.from(snap.customMeta),
          );
          _updateFeedItems();
        }
      });
    }
    if (persistToDb && _isSameAccountSession) {
      try {
        AppDatabase().updateMessageReactionsJson(messageId, snap.toDriftJson());
      } catch (e) {
        debugPrint('PrivateChatScreen: error saving reactions to DB: $e');
      }
    }
  }

  ReactionUser? _selfReactionUser() {
    final uid = _currentUserId;
    if (uid == null || uid.isEmpty) return null;
    final me = ProfileInstantCache.instance.getSelfSnapshotSync();
    final name = [me?.name ?? '', me?.surname ?? '']
        .where((s) => s.trim().isNotEmpty)
        .join(' ')
        .trim();
    return ReactionUser(
      userId: uid,
      displayName: name.isNotEmpty
          ? name
          : ((me?.username ?? '').trim().isNotEmpty ? me!.username : 'Вы'),
      avatarUrl: me?.avatarUrl,
    );
  }

  void _handleDoubleTapReaction(Message message) {
    if (_isReadOnlySystemChat ||
        message.sendStatus != 1 ||
        message.id.isEmpty ||
        message.id.startsWith('local_') ||
        message.messageType == 'system') {
      return;
    }
    final emoji = SettingsService().quickReaction;
    final snap = _currentReactionSnapshot(message.id);
    if (!snap.myReactions.contains(emoji)) {
      HapticUtils.tap();
      ReactionRecentsService.instance.recordReaction(emoji);
      if (_lastDoubleTapGlobalPosition != null) {
        ReactionAnimationBus.recordOrigin(
          messageId: message.id,
          emoji: emoji,
          globalOrigin: _lastDoubleTapGlobalPosition!,
        );
      }
    } else {
      HapticUtils.selection();
    }
    _toggleReaction(message.id, emoji);
  }

  /// Toggle reaction on a message — optimistic FIFO update + API reconciliation with rollback
  void _toggleReaction(String messageId, String emoji) {
    if (messageId.isEmpty || messageId.startsWith('local_')) return;
    final previousSnap = _currentReactionSnapshot(messageId);
    final int maxPerUser = _chatType == 'saved' ? 11 : 3;
    final optimistic = previousSnap.applyOptimisticToggle(
      emoji,
      maxPerUser: maxPerUser,
      selfUser: _selfReactionUser(),
    );
    _applyReactionSnapshot(messageId, optimistic);
    _sendReactionToggle(messageId, emoji, previousSnap);
  }

  Future<void> _sendReactionToggle(
    String messageId,
    String emoji,
    ParsedMessageReactions previousSnap,
  ) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    try {
      final res = await ChatService.toggleReaction(
        chatId: targetChatId,
        messageId: messageId,
        emoji: emoji,
      );
      final isStale = _isStaleChatSession(targetChatId, epoch);
      if (res['success'] == true) {
        if (res['reactions'] is List) {
          final serverSnap = ParsedMessageReactions.parse(res['reactions']);
          _applyReactionSnapshot(
            messageId,
            serverSnap,
            updateUi: !isStale,
          );
        }
      } else {
        debugPrint(
            'PrivateChatScreen: toggleReaction returned success=false for msg=$messageId: ${res['message']}');
        _applyReactionSnapshot(
          messageId,
          previousSnap,
          updateUi: !isStale,
        );
      }
    } catch (e) {
      debugPrint('PrivateChatScreen: toggleReaction exception: $e');
      final isStale = _isStaleChatSession(targetChatId, epoch);
      _applyReactionSnapshot(
        messageId,
        previousSnap,
        updateUi: !isStale,
      );
    }
  }

  /// Extract date-only from DateTime
  DateTime _dateOnly(DateTime dt) => DateTimeUtils.startOfDay(dt);

  static final Map<String, (DateTime, DateTime)> _dateCache = {};

  (DateTime, DateTime) _resolveDates(String createdAt) {
    var cached = _dateCache[createdAt];
    if (cached != null) return cached;
    final dt = DateTimeUtils.parseUtcDateTime(createdAt) ?? DateTime.now();
    final startOfDay = _dateOnly(dt);
    cached = (dt, startOfDay);
    if (_dateCache.length > 500) _dateCache.clear();
    _dateCache[createdAt] = cached;
    return cached;
  }

  /// Format date label for date separator
  String _formatDateLabel(DateTime dt) =>
      DateTimeUtils.formatDateSeparator(dt, context: context);

  List<String> _resolveSelectionIdsForMessage(Message message) {
    final gId = message.groupedId;
    if (gId != null && gId.isNotEmpty) {
      final ids = _messages
          .where((m) => m.groupedId == gId && m.id.isNotEmpty)
          .map((m) => m.id)
          .toList();
      if (ids.isNotEmpty) return ids;
    }
    return [message.id];
  }

  void _enterSelectionMode(Message message) {
    _dismissKeyboardAndEmoji();
    HapticUtils.selection();
    final ids = _resolveSelectionIdsForMessage(message);
    setState(() {
      _selectedMessageIds.addAll(ids);
    });
  }

  void _toggleSingleItemSelection(Message message) {
    HapticUtils.selection();
    setState(() {
      if (_selectedMessageIds.contains(message.id)) {
        _selectedMessageIds.remove(message.id);
      } else {
        _selectedMessageIds.add(message.id);
      }
    });
  }

  void _toggleMessageSelection(Message message) {
    HapticUtils.selection();
    final ids = _resolveSelectionIdsForMessage(message);
    setState(() {
      final anySelected = ids.any((id) => _selectedMessageIds.contains(id));
      if (anySelected) {
        _selectedMessageIds.removeAll(ids);
      } else {
        _selectedMessageIds.addAll(ids);
      }
    });
  }

  void _clearSelection() {
    if (_selectedMessageIds.isEmpty) return;
    setState(() {
      _selectedMessageIds.clear();
      _isLmbDraggingMessages = false;
      _dragSelectStartIndex = null;
      _dragSelectBaselineIds.clear();
    });
  }

  void _copySelectedMessages() {
    if (_selectedMessageIds.isEmpty) return;
    if (_hasProtectedContent) {
      GlassToastService().show(
        context,
        'Копирование и пересылка запрещены в этом чате',
      );
      return;
    }
    final selectedMsgs = _messages
        .where((m) => _selectedMessageIds.contains(m.id))
        .toList();
    final hasEphemeral = selectedMsgs.any(_isEphemeralMessage);
    final selected = selectedMsgs
        .where((m) => !_isEphemeralMessage(m) && m.content.trim().isNotEmpty)
        .toList()
        .reversed
        .map((m) => m.content.trim())
        .toList();
    if (selected.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: selected.join('\n\n')));
      GlassToastService().show(
        context,
        context.l10n.translate('copied_to_clipboard'),
        icon: Icons.check,
      );
    } else if (hasEphemeral) {
      GlassToastService().show(
        context,
        'Копирование одноразовых и исчезающих сообщений запрещено',
      );
    }
    _clearSelection();
  }

  void _forwardSelectedMessages() {
    if (_selectedMessageIds.isEmpty) return;
    final selectedMsgs = _messages
        .where((m) => _selectedMessageIds.contains(m.id))
        .toList();
    final eligibleIds = selectedMsgs
        .where((m) => !_isEphemeralMessage(m))
        .map((m) => m.id)
        .toList();
    _clearSelection();
    if (eligibleIds.isEmpty) {
      GlassToastService().show(
        context,
        'Пересылка одноразовых и исчезающих сообщений запрещена',
      );
      return;
    }
    _forwardMessagesToPickedChat(eligibleIds);
  }

  void _deleteSelectedMessages() {
    if (_selectedMessageIds.isEmpty) return;
    final toDelete = _messages
        .where((m) => _selectedMessageIds.contains(m.id))
        .toList();
    _clearSelection();
    if (toDelete.isEmpty) return;
    _deleteMessagesWithSheet(toDelete);
  }

  void _handleChatPointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _touchDownPos = event.position;
      _touchDownTime = event.timeStamp;
      _lastTouchPos = event.position;
      _lastTouchTime = event.timeStamp;
      _touchVelocityY = 0.0;
      _dismissedOnCurrentTouch = false;
    }
  }

  void _handleRowPointerDown(
    PointerDownEvent event,
    int feedIndex,
    Message message,
    bool isMe,
    GlobalKey key,
  ) {
    if (event.kind == PointerDeviceKind.touch) {
      _touchDownInsideBubble = MessageBubble.isGlobalPointInsideBubble(
        key.currentContext,
        event.position,
      );
      return;
    }
    if (event.kind != PointerDeviceKind.mouse ||
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _lmbDownGlobalPos = event.position;
    _lmbDownFeedIndex = feedIndex;
    _lmbDownMessage = message;
    _lmbDownKey = key;
    _lmbDownIsMe = isMe;
    _lmbDownInsideBubble = MessageBubble.isGlobalPointInsideBubble(
      key.currentContext,
      event.position,
    );
    _lmbDownInsideText = MessageBubble.isGlobalPointInsideSelectableText(
      key.currentContext,
      event.position,
    );
    _isLmbDraggingMessages = false;
    _isLmbDirectTextSelecting = false;
  }

  int? _findFeedIndexAtGlobalPosition(Offset globalPos) {
    int? closestIndex;
    double closestDist = double.infinity;
    for (int i = 0; i < _feedItems.length; i++) {
      final item = _feedItems[i];
      final key = _messageKeys[item.id];
      final box = key?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final top = topLeft.dy;
      final bottom = top + box.size.height;
      if (globalPos.dy >= top && globalPos.dy <= bottom) {
        return i;
      }
      final dist = globalPos.dy < top ? (top - globalPos.dy) : (globalPos.dy - bottom);
      if (dist < closestDist) {
        closestDist = dist;
        closestIndex = i;
      }
    }
    return closestIndex;
  }

  Iterable<String> _feedItemAllIds(int index) {
    final item = _feedItems[index];
    if (item is FeedAlbumItem) {
      return item.album.items.map((ai) => ai.id);
    } else if (item is FeedSingleItem) {
      return [item.message.id];
    }
    return [item.id];
  }

  void _handleChatPointerMove(PointerMoveEvent event) {
    if (event.kind == PointerDeviceKind.touch &&
        !kIsWeb && (Platform.isAndroid || Platform.isIOS) &&
        !_dismissedOnCurrentTouch &&
        _touchDownPos != null &&
        _lastTouchPos != null &&
        _lastTouchTime != null) {
      final dtMicros = (event.timeStamp - _lastTouchTime!).inMicroseconds;
      final dy = event.position.dy - _lastTouchPos!.dy;
      _lastTouchPos = event.position;
      _lastTouchTime = event.timeStamp;

      if (dtMicros > 500 && dtMicros < 200000) {
        final instantVy = (dy.abs() * 1000000.0) / dtMicros;
        _touchVelocityY = _touchVelocityY * 0.35 + instantVy * 0.65;
      }

      final totalDy = (event.position.dy - _touchDownPos!.dy).abs();
      final totalDx = (event.position.dx - _touchDownPos!.dx).abs();
      final hasScrollableContent = _scrollController.hasClients &&
          _scrollController.position.maxScrollExtent > 0;

      if (hasScrollableContent &&
          totalDy > 42.0 &&
          totalDy > totalDx * 1.8 &&
          _touchVelocityY > 1250.0) {
        _dismissedOnCurrentTouch = true;
        _dismissKeyboardAndEmoji();
      }
      return;
    }

    if (_lmbDownGlobalPos == null) return;
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      _resetLmbDragState();
      return;
    }

    final dist = (event.position - _lmbDownGlobalPos!).distance;

    // 1. Direct text selection with blur when LMB drag starts on message text
    if (_lmbDownInsideText && !_isSelectionMode) {
      if (dist > 4.0) {
        if (!_isLmbDirectTextSelecting &&
            _lmbDownMessage != null &&
            _lmbDownKey != null) {
          _isLmbDirectTextSelecting = true;
          _showContextMenu(
            _lmbDownMessage!,
            _lmbDownIsMe,
            _lmbDownKey!,
            forceOpen: true,
            enableBlur: true,
            initialDragStartGlobalPosition: _lmbDownGlobalPos,
            initialDragCurrentGlobalPosition: event.position,
          );
        } else if (_isLmbDirectTextSelecting) {
          MessageContextMenuService().updateExternalDragSelection(event.position);
        }
      }
      return;
    }

    // 2. Consecutive message drag-selection when LMB drag starts beside the bubble (or in selection mode)
    if ((!_lmbDownInsideBubble || _isSelectionMode) &&
        _lmbDownFeedIndex != null &&
        _lmbDownMessage != null) {
      if (dist > 6.0) {
        if (!_isLmbDraggingMessages) {
          _isLmbDraggingMessages = true;
          _dragSelectStartIndex = _lmbDownFeedIndex;
          _dragSelectBaselineIds = Set<String>.from(_selectedMessageIds);
          _dragSelectTargetState =
              !_dragSelectBaselineIds.contains(_lmbDownMessage!.id);
          HapticUtils.selection();
        }
        final currentIndex =
            _findFeedIndexAtGlobalPosition(event.position) ?? _lmbDownFeedIndex!;
        final startIdx = math.min(_dragSelectStartIndex!, currentIndex);
        final endIdx = math.max(_dragSelectStartIndex!, currentIndex);

        final updated = Set<String>.from(_dragSelectBaselineIds);
        for (int i = startIdx; i <= endIdx; i++) {
          if (i >= 0 && i < _feedItems.length) {
            final msgIds = _feedItemAllIds(i);
            if (_dragSelectTargetState) {
              updated.addAll(msgIds);
            } else {
              updated.removeAll(msgIds);
            }
          }
        }
        if (updated.length != _selectedMessageIds.length ||
            !updated.containsAll(_selectedMessageIds)) {
          HapticUtils.selection();
          setState(() {
            _selectedMessageIds
              ..clear()
              ..addAll(updated);
          });
        }
      }
    }
  }

  void _handleChatPointerUp(PointerUpEvent event) {
    if (event.kind == PointerDeviceKind.touch &&
        !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      if (_touchDownPos != null &&
          !_dismissedOnCurrentTouch &&
          !_touchDownInsideBubble) {
        final dist = (event.position - _touchDownPos!).distance;
        final dtMs = _touchDownTime != null
            ? (event.timeStamp - _touchDownTime!).inMilliseconds
            : 0;
        if (dist < 10.0 && dtMs < 350) {
          _dismissKeyboardAndEmoji();
        }
      }
      _touchDownPos = null;
      _touchDownInsideBubble = false;
      return;
    }

    if (event.kind == PointerDeviceKind.mouse &&
        _showEmojiPanel &&
        !_isLmbDirectTextSelecting &&
        !_isLmbDraggingMessages) {
      if (_lmbDownGlobalPos == null ||
          (event.position - _lmbDownGlobalPos!).distance < 6.0) {
        _closeEmojiPanel();
      }
    }

    if (_isLmbDirectTextSelecting) {
      _isLmbDirectTextSelecting = false;
      MessageContextMenuService().endExternalDragSelection();
    }
    _resetLmbDragState();
  }

  void _handleChatPointerCancel(PointerCancelEvent event) {
    _touchDownPos = null;
    _touchDownInsideBubble = false;
    if (_isLmbDirectTextSelecting) {
      _isLmbDirectTextSelecting = false;
      MessageContextMenuService().endExternalDragSelection();
    }
    _resetLmbDragState();
  }

  void _resetLmbDragState() {
    _lmbDownGlobalPos = null;
    _lmbDownFeedIndex = null;
    _lmbDownMessage = null;
    _lmbDownKey = null;
    _isLmbDraggingMessages = false;
    _dragSelectStartIndex = null;
  }

  /// Show enhanced context menu on single tap or right-click
  void _showContextMenu(
    Message message,
    bool isMe,
    GlobalKey key, {
    bool forceOpen = false,
    bool enableBlur = true,
    Offset? initialDragStartGlobalPosition,
    Offset? initialDragCurrentGlobalPosition,
  }) {
    debugPrint('DEBUG: _showContextMenu called for message ${message.id}');
    _dismissKeyboardAndEmoji();

    final bool isVideoNote = message.isRound || (message.messageType == 'video' && message.isRound);
    final bool isVoiceNote = message.messageType == 'voice';
    final bool isPoll = message.messageType == 'poll';
    final bool isEphemeral = _isEphemeralMessage(message);
    final bool blockShareOrCopy = _hasProtectedContent || isEphemeral;
    const Set<String> editableMessageTypes = {
      'text',
      'image',
      'video',
      'file',
      'document',
      'audio',
      'gif',
    };
    final bool canEditMessage = !_isComposerBlockedByPeerState &&
        isMe &&
        !isVideoNote &&
        !isVoiceNote &&
        !isPoll &&
        !isEphemeral &&
        editableMessageTypes.contains(message.messageType);

    MessageContextMenuService().show(
      context: context,
      message: message,
      messageKey: key,
      isMe: isMe,
      currentUserId: _currentUserId,
      canManagePoll: isMe,
      enableBlur: enableBlur,
      hasProtectedContent: blockShareOrCopy,
      initialDragStartGlobalPosition: initialDragStartGlobalPosition,
      initialDragCurrentGlobalPosition: initialDragCurrentGlobalPosition,
      onPollUpdated: (updatedPoll) {
        if (!mounted) return;
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == message.id);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(mediaPayload: updatedPoll);
            _updateFeedItems();
          }
        });
      },
      onReply: _isComposerBlockedByPeerState ? null : () => _startReply(message),
      onQuote: (_isComposerBlockedByPeerState ||
              isVideoNote ||
              isVoiceNote ||
              isPoll ||
              isEphemeral)
          ? null
          : () => _startQuote(message, message.content, 0, message.content.length),
      onQuotePartial: (_isComposerBlockedByPeerState ||
              isVideoNote ||
              isVoiceNote ||
              isPoll ||
              isEphemeral)
          ? null
          : (selectedText, offset, length) =>
              _startQuote(message, selectedText, offset, length),
      onPin: (_isReadOnlySystemChat || isEphemeral)
          ? null
          : () => _togglePinMessage(message),
      isPinned: _pinnedMessages.any((p) => p.id == message.id) ||
          _pinnedMessage?.id == message.id,
      onForward: blockShareOrCopy
          ? null
          : () => _forwardMessagesToPickedChat(
                _resolveSelectionIdsForMessage(message),
              ),
      onEdit: canEditMessage
          ? () => _enterEditMode(
                message,
                hasMedia:
                    message.fileUrl != null && message.fileUrl!.isNotEmpty,
              )
          : null,
      onSelect: () => _enterSelectionMode(message),
      onTranslate: !isEphemeral &&
              message.content.trim().isNotEmpty &&
              (SettingsService().showTranslateButton ||
                  _translationsByMsgId.containsKey(message.id))
          ? () => unawaited(_toggleTranslateMessage(message))
          : null,
      isTranslated: _translationsByMsgId.containsKey(message.id),
      onReport: (!isMe && _chatType != 'saved' && !_isSystemChat)
          ? () => unawaited(
                showAbuseReportSheet(
                  context,
                  chatId: widget.chatId,
                  targetUserId: _otherUserId,
                  messageIds: [message.id],
                ),
              )
          : null,
      onTagMessage: _chatType == 'saved'
          ? () => unawaited(_openSavedTagPicker(message))
          : null,
      onReplyInAnotherChat: !blockShareOrCopy
          ? () => unawaited(_replyInAnotherChat(message))
          : null,
      onDelete: (msg) => _confirmDeleteMessage(msg),
      onReaction: (msgId, emoji) => _toggleReaction(msgId, emoji),
      selectedEmojis: _myReactions[message.id] ?? message.myReactions,
      canReact: !_isReadOnlySystemChat,
      messageReactions: _messageReactions[message.id] ?? message.reactions,
      reactionUsers: _messageReactionUsers[message.id] ?? message.reactionUsers,
      reactionCustomMeta:
          _messageReactionCustomMeta[message.id] ?? message.reactionCustomMeta,
      onOpenReactionUser: _openUserProfileById,
    );
  }

  Future<void> _loadChatAppearance() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final cfg = await DmParityService.getChatAppearance(targetChatId);
    if (_isStaleChatSession(targetChatId, epoch)) return;
    final nextCfg = (cfg == null || cfg.isEmpty) ? null : cfg;
    if (nextCfg != null) {
      ChatInstantCache.instance.putAppearance(targetChatId, nextCfg);
    } else {
      unawaited(ChatInstantCache.instance.clearAppearance(targetChatId));
    }
    if (_chatAppearance?.themeId == nextCfg?.themeId &&
        _chatAppearance?.wallpaperUrl == nextCfg?.wallpaperUrl &&
        _chatAppearance?.accentColorId == nextCfg?.accentColorId) {
      return;
    }
    setState(() {
      _chatAppearance = nextCfg;
    });
  }

  Future<void> _openAutoDeleteSheet() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final sec = await showAutoDeleteTimerSheet(
      context,
      currentSeconds: _autoDeleteSeconds,
    );
    if (!mounted || sec == null || _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    final res = await DmParityService.setChatAutoDelete(targetChatId, sec);
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    if (res['success'] == true) {
      setState(() => _autoDeleteSeconds = sec);
      GlassToastService().show(
        context,
        sec == 0 ? 'Автоудаление отключено' : 'Автоудаление обновлено',
      );
    } else {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось обновить автоудаление',
      );
    }
  }

  Future<void> _openChatAppearanceSheet() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final isSavedChat = _chatType == 'saved';
    final res = await showChatAppearanceSheet(
      context,
      chatId: targetChatId,
      current: _chatAppearance,
      canApplyForBoth: !isSavedChat && !_isSystemChat,
    );
    if (res == null || !res.changed) return;
    if (!_isSameAccountSession) return;
    final nextCfg =
        (res.appearance == null || res.appearance!.isEmpty) ? null : res.appearance;
    if (nextCfg != null) {
      ChatInstantCache.instance.putAppearance(targetChatId, nextCfg);
    } else {
      unawaited(ChatInstantCache.instance.clearAppearance(targetChatId));
    }
    if (_isStaleChatSession(targetChatId, epoch)) return;
    setState(() {
      _chatAppearance = nextCfg;
    });
  }

  Future<void> _openChatAbuseReportSheet() async {
    await showAbuseReportSheet(
      context,
      chatId: widget.chatId,
      targetUserId: _otherUserId,
    );
  }

  Future<Map<String, dynamic>> _handleConsumeViewOnce(Message message) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final res = await DmParityService.consumeViewOnce(targetChatId, message.id);
    final isBurned = res['is_burned'] == true;
    final viewedAt = res['viewed_at']?.toString();
    final expiresAt = res['expires_at']?.toString();
    final viewUrl = (res['view_url']?.toString() ?? '').trim();
    if (isBurned || viewedAt != null || (res['success'] == true && viewUrl.isNotEmpty)) {
      if ((isBurned || viewedAt != null) && _isSameAccountSession) {
        unawaited(
          AppDatabase().markMessageBurned(
            message.id,
            isBurned: isBurned,
            viewedAt: viewedAt,
            expiresAt: expiresAt,
          ),
        );
      }
      if (_isStaleChatSession(targetChatId, epoch)) return res;
      final backupIdx =
          _detachedLatestBackup.indexWhere((m) => m.id == message.id);
      if (backupIdx != -1) {
        _detachedLatestBackup[backupIdx] = isBurned
            ? _burnMessagePayload(
                _detachedLatestBackup[backupIdx],
                viewedAt: viewedAt,
                expiresAt: expiresAt,
              )
            : _detachedLatestBackup[backupIdx].copyWith(
                viewedAt: viewedAt ?? _detachedLatestBackup[backupIdx].viewedAt,
                expiresAt:
                    expiresAt ?? _detachedLatestBackup[backupIdx].expiresAt,
                fileUrl: viewUrl.isNotEmpty
                    ? viewUrl
                    : _detachedLatestBackup[backupIdx].fileUrl,
              );
      }
      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == message.id);
          if (idx != -1) {
            _messages[idx] = isBurned
                ? _burnMessagePayload(
                    _messages[idx],
                    viewedAt: viewedAt,
                    expiresAt: expiresAt,
                  )
                : _messages[idx].copyWith(
                    isBurned: _messages[idx].isBurned,
                    viewedAt: viewedAt ?? _messages[idx].viewedAt,
                    expiresAt: expiresAt ?? _messages[idx].expiresAt,
                    fileUrl: viewUrl.isNotEmpty
                        ? viewUrl
                        : _messages[idx].fileUrl,
                  );
            _updateFeedItems();
          }
        });
      }
      final latestSnapshot =
          _isDetachedHistoryWindow && _detachedLatestBackup.isNotEmpty
              ? _detachedLatestBackup
              : _messages;
      if (latestSnapshot.isNotEmpty) {
        ChatInstantCache.instance.putMessages(targetChatId, latestSnapshot);
      }
    }
    return res;
  }

  Future<void> _toggleTranslateMessage(Message message) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    if (_translationsByMsgId.containsKey(message.id)) {
      setState(() => _translationsByMsgId.remove(message.id));
      return;
    }
    if (_translatingMsgIds.contains(message.id)) return;
    setState(() => _translatingMsgIds.add(message.id));
    final localeCode = Localizations.localeOf(context).languageCode;
    final targetLang = localeCode.isNotEmpty ? localeCode : 'ru';
    final res = await DmParityService.translateMessage(
      chatId: targetChatId,
      messageId: message.id,
      targetLang: targetLang,
    );
    if (!mounted || _isStaleChatSession(targetChatId, epoch)) return;
    setState(() {
      _translatingMsgIds.remove(message.id);
      if (res['success'] == true && res['translation'] is TranslationResult) {
        _translationsByMsgId[message.id] =
            res['translation'] as TranslationResult;
      }
    });
    if (res['success'] != true && mounted) {
      GlassToastService().showError(
        context,
        res['message']?.toString() ?? 'Не удалось перевести сообщение',
      );
    }
  }

  Future<void> _openSavedTagPicker(Message message) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    const presetTags = ['❤️', '🔥', '⭐', '💼', '📌', '💡', '✅', '🎯'];
    final allTags = <String>{
      ...presetTags,
      ..._savedTags.map((t) => t.tag),
      ...message.savedTags,
    }.toList();
    final palette = context.theav;
    await showTheavModalSheet<void>(
      context: context,
      title: 'Теги сообщения',
      showCloseButton: true,
      builder: (ctx) {
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final tag in allTags)
              GestureDetector(
                onTap: () async {
                  if (_isStaleChatSession(targetChatId, epoch)) {
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    return;
                  }
                  final hasTag = message.savedTags.contains(tag);
                  final res = hasTag
                      ? await DmParityService.removeSavedMessageTag(
                          message.id,
                          tag,
                        )
                      : await DmParityService.toggleSavedMessageTag(
                          message.id,
                          tag,
                        );
                  if (res['success'] == true) {
                    final nextTags =
                        (res['saved_tags'] as List<String>?) ?? const [];
                    if (_isSameAccountSession) {
                      unawaited(
                        AppDatabase()
                            .updateMessageSavedTags(message.id, nextTags),
                      );
                    }
                    if (_isStaleChatSession(targetChatId, epoch)) {
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      return;
                    }
                    setState(() {
                      final idx =
                          _messages.indexWhere((m) => m.id == message.id);
                      if (idx != -1) {
                        _messages[idx] =
                            _messages[idx].copyWith(savedTags: nextTags);
                        _updateFeedItems();
                      }
                    });
                    unawaited(_loadSavedTags());
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  } else if (mounted &&
                      !_isStaleChatSession(targetChatId, epoch)) {
                    GlassToastService().showError(
                      context,
                      res['message']?.toString() ?? 'Не удалось обновить тег',
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: message.savedTags.contains(tag)
                        ? palette.primary.withValues(alpha: 0.2)
                        : palette.onSurface.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: message.savedTags.contains(tag)
                          ? palette.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(tag, style: const TextStyle(fontSize: 20)),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSavedFilterBar() {
    final palette = context.theav;
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          if (_selectedSavedPeerKey != null &&
              _selectedSavedPeerKey!.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () {
                  setState(() {
                    _selectedSavedPeerKey = null;
                    _selectedSavedPeerName = null;
                  });
                  unawaited(_loadMessages());
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: palette.primary.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.primary),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        () {
                          final key = _selectedSavedPeerKey!;
                          for (final p in _savedPeers) {
                            if (p.savedPeerKey == key &&
                                p.peerType == 'user' &&
                                ContactsService.shouldResolveUserIdentity(
                                  p.peerId,
                                )) {
                              final resolved = ContactsService.resolvePeerName(
                                p.peerId,
                                p.title,
                              );
                              if (resolved.isNotEmpty) return resolved;
                            }
                          }
                          return _selectedSavedPeerName ?? key;
                        }(),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: palette.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          for (final t in _savedTags) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () => unawaited(_selectSavedTagFilter(t.tag)),
                onLongPress: () async {
                  final targetChatId = widget.chatId;
                  final epoch = _chatSessionEpoch;
                  final nextLabel = await showSavedTagLabelSheet(
                    context,
                    tag: t.tag,
                    currentLabel: t.label,
                  );
                  if (nextLabel != null &&
                      mounted &&
                      !_isStaleChatSession(targetChatId, epoch)) {
                    final ok = await DmParityService.setSavedTagLabel(
                      t.tag,
                      nextLabel,
                    );
                    if (!mounted || _isStaleChatSession(targetChatId, epoch)) {
                      return;
                    }
                    if (ok) {
                      unawaited(_loadSavedTags());
                    } else {
                      GlassToastService().showError(
                        context,
                        'Не удалось сохранить название тега',
                      );
                    }
                  }
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _selectedSavedTag == t.tag
                        ? palette.primary.withValues(alpha: 0.24)
                        : palette.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _selectedSavedTag == t.tag
                          ? palette.primary
                          : palette.divider,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(t.tag, style: const TextStyle(fontSize: 14)),
                      if (t.label.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Text(
                          t.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _selectedSavedTag == t.tag
                                ? palette.primary
                                : palette.onSurface,
                          ),
                        ),
                      ],
                      if (t.count > 0) ...[
                        const SizedBox(width: 4),
                        Text(
                          '${t.count}',
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.subtext,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSavedPeersList(double topPad, double bottomPad) {
    final palette = context.theav;
    if (_savedPeers.isEmpty) {
      return Center(
        key: const ValueKey('saved_peers_empty'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconoir.ViewGrid(
              width: 44,
              height: 44,
              color: palette.subtext,
            ),
            const SizedBox(height: 10),
            Text(
              'Нет чатов в Избранном',
              style: TextStyle(color: palette.subtext, fontSize: 15),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      key: const ValueKey('saved_peers_list'),
      padding: EdgeInsets.fromLTRB(12, topPad, 12, bottomPad),
      itemCount: _savedPeers.length,
      separatorBuilder: (_, __) => Divider(height: 1, color: palette.divider),
      itemBuilder: (ctx, i) {
        final peer = _savedPeers[i];
        final bool canResolvePeer = peer.peerType == 'user' &&
            ContactsService.shouldResolveUserIdentity(peer.peerId);
        final String peerTitle = canResolvePeer
            ? ContactsService.resolvePeerName(peer.peerId, peer.title)
            : peer.title;
        final String peerAvatar = canResolvePeer
            ? (ContactsService.resolvePeerAvatarUrl(
                  peer.peerId,
                  peer.avatarUrl,
                ) ??
                peer.avatarUrl)
            : peer.avatarUrl;
        final validPeerAvatar = getValidAvatarUrl(peerAvatar);
        final avatarProvider = validPeerAvatar != null
            ? avatarImageProvider(validPeerAvatar)
            : null;
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          leading: CircleAvatar(
            radius: 22,
            backgroundColor: palette.primary.withValues(alpha: 0.16),
            backgroundImage: avatarProvider,
            onBackgroundImageError: avatarProvider != null ? (_, __) {} : null,
            child: avatarProvider == null
                ? Text(
                    peerTitle.trim().isNotEmpty
                        ? Characters(peerTitle.trim()).first.toUpperCase()
                        : '?',
                    style: TextStyle(
                      color: palette.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          title: Text(
            peerTitle.isNotEmpty ? peerTitle : peer.savedPeerKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            peer.lastMessagePreview.isNotEmpty
                ? peer.lastMessagePreview
                : '${peer.messageCount} сообщ.',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.subtext, fontSize: 12.5),
          ),
          trailing: Text(
            '${peer.messageCount}',
            style: TextStyle(
              color: palette.primary,
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
            ),
          ),
          onTap: () {
            setState(() {
              _selectedSavedPeerKey = peer.savedPeerKey;
              _selectedSavedPeerName = peerTitle;
              _isSavedPeersMode = false;
            });
            unawaited(_loadMessages());
          },
        );
      },
    );
  }

  Future<void> _loadSavedTags() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final tags = await DmParityService.getSavedTags();
    if (_isStaleChatSession(targetChatId, epoch)) return;
    setState(() => _savedTags = tags);
  }

  Future<void> _selectSavedTagFilter(String tag) async {
    final next = _selectedSavedTag == tag ? null : tag;
    setState(() {
      _selectedSavedTag = next;
      _isSavedPeersMode = false;
    });
    await _loadMessages();
  }

  Future<void> _toggleSavedPeersMode() async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final entering = !_isSavedPeersMode;
    setState(() {
      _isSavedPeersMode = entering;
    });
    if (entering) {
      final peers = await DmParityService.getSavedPeers();
      if (_isStaleChatSession(targetChatId, epoch)) return;
      setState(() => _savedPeers = peers);
    }
  }

  Future<void> _replyInAnotherChat(Message message) async {
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final sourceChatType = _chatType;
    final sourceIsSaved = _isSavedChat || sourceChatType == 'saved';
    final sourceIsSystem = _isSystemChat || sourceChatType == 'system';
    final sourcePeerTitle = _resolvedPeerTitle;
    final replyChatTitle = sourceIsSaved
        ? context.l10n.translate('chat_saved_messages')
        : (sourceIsSystem
            ? PrivateChatScreen.resolveSystemChatTitle(
                context,
                sourcePeerTitle,
              )
            : (sourcePeerTitle.isNotEmpty ? sourcePeerTitle : 'Чат'));
    final target = await ForwardChatPickerSheet.pickTargetChat(
      context,
      fromChatId: targetChatId,
      messageCount: 1,
    );
    if (!mounted ||
        target == null ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }
    if (target.chatId == targetChatId) {
      _startReply(message);
      return;
    }
    if (target.chatType == 'private' || target.chatType == 'saved') {
      final targetTitle =
          target.chatType == 'saved' ? 'Избранное' : target.name;
      if (TilingLayoutController.instance.isWorkspaceMounted) {
        PrivateChatScreen._pendingCrossChatReplies[target.chatId] =
            _PendingCrossChatReply(
          message: message,
          fromChatId: targetChatId,
          fromChatName: replyChatTitle,
          ownerUserId: PrivateChatScreen._resolveActiveCrossChatOwnerUserId(),
        );
        TilingLayoutController.instance.openChatInActiveTile(
          chatId: target.chatId,
          chatType: target.chatType,
          chatName: targetTitle,
          avatarUrl: target.avatarUrl,
          otherUserId: target.otherUserId,
        );
        PrivateChatScreen._pendingCrossChatReplyRevision.value++;
        return;
      }
      await Navigator.of(context).push(
        SwipeBackPageRoute(
          builder: (_) => PrivateChatScreen(
            chatId: target.chatId,
            otherUserName: targetTitle,
            otherUserAvatar: target.avatarUrl,
            otherUserId: target.otherUserId,
            initialChatType: target.chatType,
            initialReplyMessage: message,
            initialReplyChatId: targetChatId,
            initialReplyChatName: replyChatTitle,
          ),
        ),
      );
    } else {
      GlassToastService().show(
        context,
        'Ответ в другой чат пока поддержан только для личных чатов',
      );
    }
  }

  void _openUserProfileById(String userId) {
    if (userId.isEmpty) return;
    Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => UserProfileScreen(userId: userId),
      ),
    );
  }

  void _confirmDeleteMessage(Message message) {
    final ids = _resolveSelectionIdsForMessage(message).toSet();
    final targets = _messages.where((m) => ids.contains(m.id)).toList();
    _deleteMessagesWithSheet(targets.isNotEmpty ? targets : [message]);
  }

  Future<void> _deleteMessagesWithSheet(List<Message> targets) async {
    if (targets.isEmpty) return;
    final targetChatId = widget.chatId;
    final epoch = _chatSessionEpoch;
    final unsentMessages = targets
        .where((m) => m.sendStatus != 1 || m.id.startsWith('local_'))
        .toList();
    final serverMessages = targets
        .where((m) => m.sendStatus == 1 && !m.id.startsWith('local_'))
        .toList();

    final bool isSaved = _chatType == 'saved';
    final bool isSingleParty = isSaved || _isReadOnlySystemChat;
    final res = await showTheavDeleteMessagesSheet(
      context: context,
      messageCount: targets.length,
      chatType: isSaved ? 'saved' : (_isSystemChat ? 'system' : 'private'),
      peerName: _resolvedPeerTitle,
      isSavedMessages: isSingleParty,
      canRevoke: !isSingleParty && serverMessages.isNotEmpty,
      defaultRevoke: !isSingleParty && serverMessages.isNotEmpty,
    );
    if (res == null ||
        !res.confirmed ||
        !mounted ||
        _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    if (unsentMessages.isNotEmpty) {
      final unsentIds = <String>{};
      for (final m in unsentMessages) {
        final lid = m.localId ?? m.id;
        unsentIds.add(m.id);
        unsentIds.add(lid);
        await MediaSendCoordinator.instance.cancelUpload(lid);
        if (!_isSameAccountSession) return;
        await AppDatabase().deleteMessage(lid);
        if (!_isSameAccountSession) return;
        if (m.id != lid) {
          await AppDatabase().deleteMessage(m.id);
          if (!_isSameAccountSession) return;
        }
      }
      if (!_isSameAccountSession) return;
      ChatInstantCache.instance.removeMessages(targetChatId, unsentIds);
      if (!_isStaleChatSession(targetChatId, epoch)) {
        setState(() {
          _messages.removeWhere((m) =>
              unsentIds.contains(m.id) ||
              (m.localId != null && unsentIds.contains(m.localId)));
          _selectedMessageIds.removeAll(unsentIds);
          _updateFeedItems();
        });
      }
    }

    if (serverMessages.isEmpty || _isStaleChatSession(targetChatId, epoch)) {
      return;
    }

    final ids = serverMessages.map((m) => m.id).toList();
    final idSet = ids.toSet();
    final serverBackup = List<Message>.from(
      _messages.where((m) => idSet.contains(m.id)),
    );
    final prevFirstUnreadId = _firstUnreadMessageId;
    final prevShowUnreadDivider = _showUnreadDivider;
    final removedUnreadReactions = _unreadReactionMessageIds
        .where(idSet.contains)
        .toList();
    setState(() {
      _messages.removeWhere((m) => idSet.contains(m.id));
      _selectedMessageIds.removeAll(idSet);
      _pendingMarkRead.removeAll(idSet);
      _pendingMarkReactionsRead.removeAll(idSet);
      _unreadReactionMessageIds.removeAll(idSet);
      _advanceFirstUnreadAnchorIfNeeded(idSet);
      _updateFeedItems();
    });

    final apiRes = await ChatService.deleteMessagesBatch(
      chatId: targetChatId,
      messageIds: ids,
      revoke: isSingleParty ? true : res.revoke,
    );
    if (apiRes['success'] != true &&
        mounted &&
        !_isStaleChatSession(targetChatId, epoch)) {
      setState(() {
        for (final restored in serverBackup) {
          if (!_messages.any((m) => m.id == restored.id)) {
            _messages.add(restored);
          }
        }
        _sortMessagesDescending(_messages);
        _unreadReactionMessageIds.addAll(removedUnreadReactions);
        if (prevShowUnreadDivider && prevFirstUnreadId != null) {
          _firstUnreadMessageId = prevFirstUnreadId;
          _showUnreadDivider = true;
        }
        _readRetryToken++;
        _reactionReadRetryToken++;
        _updateFeedItems();
      });
      GlassToastService().showError(
        context,
        apiRes['message']?.toString() ?? 'Не удалось удалить сообщения',
      );
    }
  }
}

class _HashtagSearchSheetBody extends StatefulWidget {
  final String chatId;
  final String initialQuery;

  const _HashtagSearchSheetBody({
    required this.chatId,
    required this.initialQuery,
  });

  @override
  State<_HashtagSearchSheetBody> createState() =>
      _HashtagSearchSheetBodyState();
}

class _HashtagSearchSheetBodyState extends State<_HashtagSearchSheetBody> {
  late final TextEditingController _controller;
  Timer? _debounce;
  List<SearchResultMessage> _results = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _controller.addListener(_onQueryChanged);
    unawaited(_runSearch(widget.initialQuery));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.removeListener(_onQueryChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    final q = _controller.text.trim();
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 220), () => _runSearch(q));
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    if (mounted) setState(() => _loading = true);
    try {
      final local = await SearchService.searchLocal(
        query: q,
        type: 'messages',
        chatId: widget.chatId,
      );
      if (mounted && _controller.text.trim() == q && local.messages.isNotEmpty) {
        setState(() => _results = local.messages);
      }
      final remote = await SearchService.search(
        query: q,
        type: 'messages',
        chatId: widget.chatId,
      );
      if (!mounted || _controller.text.trim() != q) return;
      final merged = <String, SearchResultMessage>{};
      for (final m in remote.messages) {
        merged[m.id] = m;
      }
      for (final m in local.messages) {
        merged.putIfAbsent(m.id, () => m);
      }
      setState(() {
        _results = merged.values.toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted && _controller.text.trim() == q) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return SizedBox(
      height: 360,
      child: Column(
        children: [
          TextField(
            controller: _controller,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Поиск по хештегу в чате...',
              prefixIcon: const Icon(Icons.tag_rounded, size: 19),
              suffixIcon: _controller.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () => _controller.clear(),
                    )
                  : null,
              filled: true,
              fillColor: palette.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.divider, width: 0.5),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.divider, width: 0.5),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _loading && _results.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _results.isEmpty
                    ? Center(
                        child: Text(
                          'Совпадений не найдено',
                          style: TextStyle(color: palette.subtext),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _results.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: palette.divider),
                        itemBuilder: (ctx, i) {
                          final m = _results[i];
                          final senderUid =
                              m.senderId.isNotEmpty ? m.senderId : m.userId;
                          final senderTitle = m.senderName.isNotEmpty
                              ? ContactsService.resolveName(
                                  senderUid,
                                  m.senderName,
                                )
                              : 'Сообщение';
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            title: Text(
                              senderTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.onSurface,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              m.content,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.subtext,
                                fontSize: 13,
                              ),
                            ),
                            trailing: Text(
                              DateTimeUtils.formatTimeHHmm(
                                m.createdAt.toIso8601String(),
                              ),
                              style: TextStyle(
                                color: palette.subtext,
                                fontSize: 11.5,
                              ),
                            ),
                            onTap: () => Navigator.of(context).pop(m.id),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
