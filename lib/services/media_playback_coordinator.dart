import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import '../config/app_config.dart';
import '../screens/chat/channel_screen.dart';
import '../screens/chat/group_chat_screen.dart';
import '../screens/chat/private_chat_screen.dart';
import '../widgets/message/video_message_widget.dart';
import '../utils/swipe_back_route.dart';
import 'chat_service.dart';
import 'database/app_database.dart';
import 'deep_link_service.dart';
import 'media_cache_manager.dart';
import 'tiling_layout_controller.dart';
import 'video_note_playback_service.dart';
import 'video_pip_service.dart';
import 'voice_playback_service.dart';

/// Single unified track item for voice messages, music/audio tracks, and video notes («кружочки»).
class PlaybackTrack {
  final String messageId;
  final String chatId;
  final String chatType; // 'private', 'group', 'channel'
  final String mediaType; // 'voice', 'audio', 'video_note'
  final String mediaUrl;
  final String? senderId;
  final String? senderName;
  final String? chatTitle;
  final String? title;
  final String? artist;
  final String? coverUrl;
  final Duration? duration;
  final List<int>? waveform;
  final bool isMe;

  const PlaybackTrack({
    required this.messageId,
    required this.chatId,
    required this.chatType,
    required this.mediaType,
    required this.mediaUrl,
    this.senderId,
    this.senderName,
    this.chatTitle,
    this.title,
    this.artist,
    this.coverUrl,
    this.duration,
    this.waveform,
    this.isMe = false,
  });

  bool get isVoice => mediaType == 'voice';
  bool get isAudio => mediaType == 'audio';
  bool get isVideoNote => mediaType == 'video_note';
}

/// Callbacks registered by a mounted chat screen instance for a specific [chatId].
class ChatPlaybackCallbacks {
  final void Function(String messageId) onScrollToMessage;
  final void Function(String currentMessageId) onPlayNext;
  final List<PlaybackTrack> Function(String startMessageId) onBuildPlaylist;
  final void Function(String messageId, String listenedAt)? onMessageListenedLocally;

  const ChatPlaybackCallbacks({
    required this.onScrollToMessage,
    required this.onPlayNext,
    required this.onBuildPlaylist,
    this.onMessageListenedLocally,
  });

  void Function(String messageId) get onScrollToMessageRequested =>
      onScrollToMessage;
  void Function(String currentMessageId) get onPlayNextRequested => onPlayNext;
  List<PlaybackTrack> Function(String startMessageId)
      get onBuildPlaylistRequested => onBuildPlaylist;
}

/// Central coordinator managing continuous cross-media autoplay,
/// persistent background queues, out-of-chat playback, and global navigation.
class MediaPlaybackCoordinator with ChangeNotifier {
  static final MediaPlaybackCoordinator _instance = MediaPlaybackCoordinator._internal();
  factory MediaPlaybackCoordinator() => _instance;
  static MediaPlaybackCoordinator get instance => _instance;

  static const String _kSpeedPrefKey = 'media_playback_speed';

  PlaybackTrack? _activeTrack;
  List<PlaybackTrack> _queue = [];
  double _playbackSpeed = 1.0;
  int _playbackSession = 0;

  // Per-chat registered callbacks supporting 2+ simultaneously mounted chat tiles
  final Map<String, ChatPlaybackCallbacks> _chatCallbacks = {};
  final Set<String> _foregroundChatIds = {};

  // Legacy single-chat fields kept for backward compatibility
  void Function(String messageId)? onScrollToMessageRequested;
  void Function(String currentMessageId)? onPlayNextRequested;
  List<PlaybackTrack> Function(String startMessageId)? onBuildPlaylistRequested;

  String? get currentForegroundChatId =>
      _foregroundChatIds.isNotEmpty ? _foregroundChatIds.last : null;
  set currentForegroundChatId(String? value) {
    if (value != null && value.isNotEmpty) {
      _foregroundChatIds.remove(value);
      _foregroundChatIds.add(value);
    } else if (!TilingLayoutController.instance.isWorkspaceMounted) {
      _foregroundChatIds.clear();
    }
  }

  /// Registers callbacks for a specific mounted chat screen instance.
  void registerChat(
    String chatId,
    ChatPlaybackCallbacks callbacks,
  ) {
    _foregroundChatIds.remove(chatId);
    _foregroundChatIds.add(chatId);
    _chatCallbacks[chatId] = callbacks;
    onScrollToMessageRequested = callbacks.onScrollToMessage;
    onPlayNextRequested = callbacks.onPlayNext;
    onBuildPlaylistRequested = callbacks.onBuildPlaylist;
  }

  /// Unregisters callbacks when a chat screen is disposed.
  void unregisterChat(String chatId) {
    _foregroundChatIds.remove(chatId);
    _chatCallbacks.remove(chatId);
    if (_chatCallbacks.isNotEmpty) {
      final last = _chatCallbacks.values.last;
      onScrollToMessageRequested = last.onScrollToMessageRequested;
      onPlayNextRequested = last.onPlayNextRequested;
      onBuildPlaylistRequested = last.onBuildPlaylistRequested;
    } else {
      onScrollToMessageRequested = null;
      onPlayNextRequested = null;
      onBuildPlaylistRequested = null;
    }
  }

  bool isChatInForeground(String chatId) {
    return _foregroundChatIds.contains(chatId) ||
        _chatCallbacks.containsKey(chatId) ||
        TilingLayoutController.instance.isChatOpenInAnyTile(chatId);
  }

  MediaPlaybackCoordinator._internal() {
    _loadSavedSpeed();
    _bindServiceListeners();
  }

  PlaybackTrack? get activeTrack => _activeTrack;
  List<PlaybackTrack> get queue => List.unmodifiable(_queue);
  double get playbackSpeed => _playbackSpeed;
  bool get hasActiveMedia => _activeTrack != null;
  bool get isVoice => _activeTrack?.isVoice ?? false;
  bool get isAudio => _activeTrack?.isAudio ?? false;
  bool get isVideoNote => _activeTrack?.isVideoNote ?? false;

  Future<void> _loadSavedSpeed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_kSpeedPrefKey);
      if (saved != null && saved > 0) {
        _playbackSpeed = saved;
        VoicePlaybackService().setPlaybackSpeed(_playbackSpeed);
        VideoNotePlaybackService().setPlaybackSpeed(_playbackSpeed);
        notifyListeners();
      }
    } catch (_) {}
  }

  void _bindServiceListeners() {
    // When a voice note finishes, auto-advance via coordinator
    VoicePlaybackService().onPlayNextRequested = (finishedId) {
      onTrackCompleted(finishedId);
    };

    // When a video note finishes, auto-advance via coordinator
    VideoNotePlaybackService().onPlayNextRequested = (finishedId) {
      onTrackCompleted(finishedId);
    };
  }

  /// Sets global playback speed (1.0X, 1.5X, 2.0X) across all media notes and persists it.
  Future<void> cyclePlaybackSpeed() async {
    if (_playbackSpeed == 1.0) {
      _playbackSpeed = 1.5;
    } else if (_playbackSpeed == 1.5) {
      _playbackSpeed = 2.0;
    } else {
      _playbackSpeed = 1.0;
    }
    notifyListeners();

    VoicePlaybackService().setPlaybackSpeed(_playbackSpeed);
    VideoNotePlaybackService().setPlaybackSpeed(_playbackSpeed);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_kSpeedPrefKey, _playbackSpeed);
    } catch (_) {}
  }

  void _markTrackListened(
    PlaybackTrack track,
    ChatPlaybackCallbacks? chatCb, {
    required bool isIncomingUnplayed,
  }) {
    if (!track.isAudio &&
        (!track.isMe || isIncomingUnplayed) &&
        track.chatId.isNotEmpty &&
        track.messageId.isNotEmpty &&
        !track.messageId.startsWith('local_') &&
        track.chatType != 'channel') {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      chatCb?.onMessageListenedLocally?.call(track.messageId, nowIso);
      unawaited(
        AppDatabase().updateMessageReadAndListened(
          track.messageId,
          listenedAt: nowIso,
          isListened: true,
        ),
      );
      unawaited(
        ChatService.markMessageListened(
          chatId: track.chatId,
          messageId: track.messageId,
        ),
      );
    }
  }

  /// Begins playing a track and registers the remaining playlist for continuous playback.
  Future<void> startPlayback({
    required PlaybackTrack track,
    List<PlaybackTrack>? remainingQueue,
    bool isIncomingUnplayed = false,
  }) async {
    final int session = ++_playbackSession;
    _activeTrack = track;
    final chatCb = _chatCallbacks[track.chatId];
    if (remainingQueue != null) {
      _queue = List.from(remainingQueue);
    } else if (chatCb != null) {
      _queue = chatCb.onBuildPlaylistRequested(track.messageId);
    } else if (onBuildPlaylistRequested != null) {
      _queue = onBuildPlaylistRequested!(track.messageId);
    }
    notifyListeners();

    final resolvedUrl = AppConfig.resolveMediaUrl(track.mediaUrl) ?? track.mediaUrl;

    if (track.isVoice || track.isAudio) {
      _markTrackListened(
        track,
        chatCb,
        isIncomingUnplayed: isIncomingUnplayed,
      );
      // 1. Voice or music/audio playback
      VideoNotePlaybackService().stopActivePlayback();
      await VoicePlaybackService().playVoice(
        messageId: track.messageId,
        audioUrl: resolvedUrl,
        senderId: track.senderId,
        senderName: track.isAudio
            ? (track.title?.isNotEmpty == true ? track.title : track.senderName)
            : track.senderName,
        initialDuration: track.duration,
        chatId: track.chatId,
        chatType: track.chatType,
        chatTitle: track.isAudio
            ? (track.artist?.isNotEmpty == true ? track.artist : track.chatTitle)
            : track.chatTitle,
      );
    } else {
      // 2. Video note playback
      await VoicePlaybackService().stopVoice();
      if (session != _playbackSession) return;
      final bool inForeground = isChatInForeground(track.chatId);
      final bool inView = inForeground && VideoNotePlaybackService().isMessageInView(track.messageId);

      final cached = VideoNoteControllerPool.get(resolvedUrl);
      if (cached != null && cached.value.isInitialized) {
        _markTrackListened(
          track,
          chatCb,
          isIncomingUnplayed: isIncomingUnplayed,
        );
        cached.seekTo(Duration.zero);
        cached.setLooping(false);
        cached.setVolume(1.0);
        cached.setPlaybackSpeed(_playbackSpeed);
        cached.play();

        VideoNotePlaybackService().setActivePlayback(
          messageId: track.messageId,
          videoUrl: resolvedUrl,
          controller: cached,
          senderId: track.senderId,
          senderName: track.senderName,
          chatId: track.chatId,
          chatType: track.chatType,
          chatTitle: track.chatTitle,
          initialInView: inView,
        );
      } else {
        final uri = Uri.tryParse(resolvedUrl);
        final isNetwork = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
        File? cachedDisk;
        if (isNetwork) {
          try {
            cachedDisk = await MediaCacheManager.instance.getCachedFile(resolvedUrl);
          } catch (_) {}
          if (session != _playbackSession) return;
        }

        Future<void> safeDispose(VideoPlayerController? ctrl) async {
          if (ctrl == null) return;
          try {
            await ctrl.dispose().timeout(const Duration(milliseconds: 500));
          } catch (_) {}
        }

        Future<VideoPlayerController?> tryInitNetwork() async {
          if (!isNetwork) return null;
          final target = await MediaCacheManager.instance
              .resolveStreamableVideoTarget(resolvedUrl);
          if (session != _playbackSession) return null;
          final netCtrl = target != null
              ? VideoPlayerController.networkUrl(
                  target.uri,
                  httpHeaders: target.headers,
                )
              : VideoPlayerController.networkUrl(uri);
          try {
            await netCtrl.initialize().timeout(const Duration(seconds: 10));
            if (session != _playbackSession) {
              await safeDispose(netCtrl);
              return null;
            }
            return netCtrl;
          } catch (e) {
            debugPrint('[MediaPlaybackCoordinator] Video note network init error: $e');
            await safeDispose(netCtrl);
            return null;
          }
        }

        VideoPlayerController? readyCtrl;
        bool failedCachedDisk = false;

        if (cachedDisk != null && await cachedDisk.exists()) {
          final fileCtrl = VideoPlayerController.file(cachedDisk);
          try {
            await fileCtrl.initialize().timeout(const Duration(seconds: 10));
            if (session != _playbackSession) {
              await safeDispose(fileCtrl);
              return;
            }
            readyCtrl = fileCtrl;
          } catch (e) {
            failedCachedDisk = true;
            debugPrint('[MediaPlaybackCoordinator] Video note file init error: $e');
            await safeDispose(fileCtrl);
          }
        }

        if (readyCtrl == null && isNetwork && session == _playbackSession) {
          readyCtrl = await tryInitNetwork();
          if (readyCtrl != null && failedCachedDisk) {
            // Network stream succeeded while local disk copy failed -> local file was corrupt.
            unawaited(MediaCacheManager.instance.evict(resolvedUrl));
          }
        } else if (readyCtrl == null && !isNetwork && session == _playbackSession) {
          final localCtrl = VideoPlayerController.file(File(
            resolvedUrl.startsWith('file://')
                ? Uri.parse(resolvedUrl).toFilePath()
                : resolvedUrl,
          ));
          try {
            await localCtrl.initialize().timeout(const Duration(seconds: 10));
            if (session != _playbackSession) {
              await safeDispose(localCtrl);
              return;
            }
            readyCtrl = localCtrl;
          } catch (e) {
            debugPrint('[MediaPlaybackCoordinator] Video note local init error: $e');
            await safeDispose(localCtrl);
          }
        }

        if (session != _playbackSession) {
          await safeDispose(readyCtrl);
          return;
        }

        if (readyCtrl == null) {
          // Do not silently call onTrackCompleted() and cascade-skip to the next message
          // on decoder/init failure; cleanly reset active playback state instead.
          if (_activeTrack?.messageId == track.messageId) {
            _activeTrack = null;
            _queue.clear();
            VideoNotePlaybackService().stopActivePlayback(track.messageId);
            notifyListeners();
          }
          return;
        }

        _markTrackListened(
          track,
          chatCb,
          isIncomingUnplayed: isIncomingUnplayed,
        );
        readyCtrl.setLooping(false);
        readyCtrl.setVolume(1.0);
        readyCtrl.setPlaybackSpeed(_playbackSpeed);
        readyCtrl.play();

        VideoNoteControllerPool.put(resolvedUrl, readyCtrl);
        VideoNotePlaybackService().setActivePlayback(
          messageId: track.messageId,
          videoUrl: resolvedUrl,
          controller: readyCtrl,
          senderId: track.senderId,
          senderName: track.senderName,
          chatId: track.chatId,
          chatType: track.chatType,
          chatTitle: track.chatTitle,
          initialInView: inView,
        );
      }
    }
  }

  /// Automatically triggered when either a voice message or video note finishes.
  Future<void> onTrackCompleted(String finishedMessageId) async {
    if (_activeTrack == null || _activeTrack!.messageId != finishedMessageId) {
      return;
    }

    final activeChatCb = _chatCallbacks[_activeTrack!.chatId];

    if (_queue.isNotEmpty) {
      final nextTrack = _queue.removeAt(0);
      debugPrint('[MediaPlaybackCoordinator] Advancing to next track: ${nextTrack.messageId} (${nextTrack.mediaType})');
      await startPlayback(track: nextTrack);
    } else if (activeChatCb != null) {
      debugPrint('[MediaPlaybackCoordinator] Queue empty, requesting next from chat ${_activeTrack!.chatId}...');
      activeChatCb.onPlayNextRequested(finishedMessageId);
    } else if (onPlayNextRequested != null) {
      debugPrint('[MediaPlaybackCoordinator] Queue empty, requesting next from active chat...');
      onPlayNextRequested!(finishedMessageId);
    } else {
      debugPrint('[MediaPlaybackCoordinator] End of playback queue reached.');
      await stopAll();
    }
  }

  /// Toggles play / pause on the active media note.
  Future<void> togglePlayPause() async {
    if (_activeTrack == null) return;
    if (_activeTrack!.isVoice || _activeTrack!.isAudio) {
      await VoicePlaybackService().togglePlayPause();
    } else {
      await VideoNotePlaybackService().togglePlayPause();
    }
  }

  /// Stops all media notes and clears active session and queue.
  Future<void> stopAll({bool stopVideoPip = true}) async {
    _playbackSession++;
    _activeTrack = null;
    _queue.clear();
    await VoicePlaybackService().stopVoice();
    VideoNotePlaybackService().stopActivePlayback();
    if (stopVideoPip) {
      await VideoPipService.instance.pause();
    }
    notifyListeners();
  }

  /// Navigates to the originating chat and scrolls to the message.
  void navigateToActiveChat() {
    final track = _activeTrack;
    if (track == null) return;

    // 1. If chat is mounted in any tile, scroll to message directly in that tile
    final chatCb = _chatCallbacks[track.chatId];
    if (chatCb != null) {
      chatCb.onScrollToMessageRequested(track.messageId);
      return;
    }
    if (currentForegroundChatId == track.chatId && onScrollToMessageRequested != null) {
      onScrollToMessageRequested!(track.messageId);
      return;
    }

    // 2. If tiling workspace is mounted, open/focus the chat in the active tile
    if (TilingLayoutController.instance.isWorkspaceMounted) {
      TilingLayoutController.instance.openChatInActiveTile(
        chatId: track.chatId,
        chatType: track.chatType,
        chatName: track.chatTitle ?? '',
        initialMessageId: track.messageId,
      );
      return;
    }

    // 3. Otherwise navigate to the target chat screen via root navigatorKey
    final nav = DeepLinkService().navigatorKey.currentState;
    if (nav == null) return;

    if (track.chatType == 'private') {
      nav.push(
        SwipeBackPageRoute(
          builder: (_) => PrivateChatScreen(
            chatId: track.chatId,
            otherUserName: track.chatTitle,
            initialMessageId: track.messageId,
          ),
        ),
      );
    } else if (track.chatType == 'group') {
      nav.push(
        SwipeBackPageRoute(
          builder: (_) => GroupChatScreen(
            chatId: track.chatId,
            groupName: track.chatTitle,
            initialMessageId: track.messageId,
          ),
        ),
      );
    } else if (track.chatType == 'channel') {
      nav.push(
        SwipeBackPageRoute(
          builder: (_) => ChannelScreen(
            channelId: track.chatId,
            channelName: track.chatTitle,
            highlightMessageId: track.messageId,
          ),
        ),
      );
    }
  }
}
