import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:video_player/video_player.dart';
import 'package:visibility_detector/visibility_detector.dart';
import '../../config/app_config.dart';
import '../../models/theav_theme.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_send_coordinator.dart';
import '../../services/on_device_stt_model_manager.dart';
import '../../services/on_device_stt_models.dart';
import '../../services/settings_service.dart';
import '../../services/video_note_playback_service.dart';
import '../../services/media_playback_coordinator.dart';
import '../chat/bubble_shimmer_widgets.dart';
import '../chat/recording/voice_live_transcript_stack.dart';
import '../theme/viewport_gradient_box.dart';
import 'blurred_media_placeholder.dart';
import 'bubble_tail_painter.dart';
import 'message_status_widget.dart';
import 'theav_upload_progress.dart';
import '../tiling/tile_viewport_scope.dart';

/// Static LRU pool for caching active video note controllers to avoid re-initialization
/// and loading spinners when scrolling back and forth.
class VideoNoteControllerPool {
  static final Map<String, VideoPlayerController> _pool = {};
  static final List<String> _order = [];
  static final Map<String, Set<VoidCallback>> _evictionCallbacks = {};
  static const int _maxControllers = 4;

  static String _normKey(String url) =>
      MediaCacheManager.instance.canonicalCacheKey(url);

  static void rekey(
    String oldUrl,
    String newUrl,
    VideoPlayerController controller,
  ) {
    final oldKey = _normKey(oldUrl);
    final newKey = _normKey(newUrl);
    if (oldKey.isEmpty || newKey.isEmpty || oldKey == newKey) return;
    _pool.remove(oldKey);
    _order.remove(oldKey);
    final cbs = _evictionCallbacks.remove(oldKey);
    if (cbs != null && cbs.isNotEmpty) {
      _evictionCallbacks
          .putIfAbsent(newKey, () => <VoidCallback>{})
          .addAll(cbs);
    }
    _pool[newKey] = controller;
    _order.remove(newKey);
    _order.add(newKey);
  }

  static void registerEvictionCallback(String url, VoidCallback cb) {
    final key = _normKey(url);
    _evictionCallbacks.putIfAbsent(key, () => <VoidCallback>{}).add(cb);
  }

  static void unregisterEvictionCallback(String url, VoidCallback cb) {
    final key = _normKey(url);
    final set = _evictionCallbacks[key];
    if (set != null) {
      set.remove(cb);
      if (set.isEmpty) {
        _evictionCallbacks.remove(key);
      }
    }
  }

  static VideoPlayerController? get(String url) {
    final key = _normKey(url);
    final ctrl = _pool[key];
    if (ctrl != null) {
      _order.remove(key);
      _order.add(key);
    }
    return ctrl;
  }

  static void put(String url, VideoPlayerController controller) {
    final key = _normKey(url);
    if (_pool.containsKey(key)) {
      _order.remove(key);
      _order.add(key);
      if (_pool[key] == controller) return;
    }
    final rawActiveUrl = VideoNotePlaybackService().activeVideoUrl;
    final activeUrl = rawActiveUrl != null ? _normKey(rawActiveUrl) : null;
    final activeCtrl = VideoNotePlaybackService().activeController;

    while (_order.length >= _maxControllers) {
      int evictIndex = -1;
      for (int i = 0; i < _order.length; i++) {
        final candUrl = _order[i];
        final candCtrl = _pool[candUrl];
        if (candUrl != activeUrl && candCtrl != activeCtrl) {
          evictIndex = i;
          break;
        }
      }
      if (evictIndex == -1) {
        break;
      }
      final oldest = _order.removeAt(evictIndex);
      final oldCtrl = _pool.remove(oldest);
      final callbacks = _evictionCallbacks[oldest]?.toList();
      if (callbacks != null) {
        for (final cb in callbacks) {
          try {
            cb();
          } catch (_) {}
        }
      }
      if (oldCtrl != null) {
        try {
          oldCtrl.pause();
        } catch (_) {}
        WidgetsBinding.instance.addPostFrameCallback((_) {
          try {
            oldCtrl.dispose();
          } catch (_) {}
        });
      }
    }
    _pool[key] = controller;
    _order.add(key);
  }
}

/// Круглое видеосообщение («кружочек») в фирменном стиле.
/// - Автовоспроизведение без звука (mute, loop) при появлении в чате.
/// - Тап → воспроизведение со звуком с начала, плавное увеличение размера.
/// - Повторный тап во время звука → пауза / продолжение.
/// - Плавный (60 FPS) круговой индикатор прогресса (progress ring) по контуру.
/// - При завершении воспроизведения автоматически переходит к следующему кружку.
/// - При уходе из поля зрения появляется плавающее окно (PiP) в углу экрана.
/// - Отсутствие мерцания и повторной анимации загрузки при скролле (KeepAlive + Cache Pool).
class VideoMessageWidget extends StatefulWidget {
  final String videoUrl;
  final String? messageId;
  final String? localId;
  final double size;
  final String? senderAvatarUrl;
  final Duration? duration;
  final String? thumbUrl;
  final String? thumbBase64;
  final int? fileSize;
  final bool isMe;
  final bool isHighlighted;
  final bool isRead;
  final int sendStatus;
  final String? timeText;
  final String? senderName;
  final VoidCallback? onCancelUpload;
  final VoidCallback? onRetry;
  final String? chatId;
  final String? chatType;
  final String? chatTitle;
  final String? transcriptText;
  final String? transcriptLanguage;
  final bool isTranscribing;
  final VoidCallback? onTranscribeTap;
  final Future<void> Function(String langCode)? onRetranscribeLanguage;

  const VideoMessageWidget({
    Key? key,
    required this.videoUrl,
    this.messageId,
    this.localId,
    this.size = 230.0,
    this.senderAvatarUrl,
    this.duration,
    this.thumbUrl,
    this.thumbBase64,
    this.fileSize,
    this.isMe = false,
    this.isHighlighted = false,
    this.isRead = false,
    this.sendStatus = 1,
    this.timeText,
    this.senderName,
    this.onCancelUpload,
    this.onRetry,
    this.chatId,
    this.chatType,
    this.chatTitle,
    this.transcriptText,
    this.transcriptLanguage,
    this.isTranscribing = false,
    this.onTranscribeTap,
    this.onRetranscribeLanguage,
  }) : super(key: key);

  @override
  State<VideoMessageWidget> createState() => _VideoMessageWidgetState();

  /// Returns whether [file] starts with a recognized MP4/MOV/3GP (ISO-BMFF) or
  /// WebM/Matroska container header. Used to distinguish corrupted/HTML error
  /// responses on disk from valid cached video files when a device decoder fails.
  @visibleForTesting
  static Future<bool> hasValidVideoContainerHeader(File file) async {
    try {
      if (!await file.exists()) return false;
      final raf = await file.open(mode: FileMode.read);
      try {
        final bytes = await raf.read(12);
        if (bytes.length < 12) return false;
        // WebM / Matroska EBML header: 1A 45 DF A3
        if (bytes[0] == 0x1A &&
            bytes[1] == 0x45 &&
            bytes[2] == 0xDF &&
            bytes[3] == 0xA3) {
          return true;
        }
        // ISO-BMFF box type at bytes 4..7 (MP4 / MOV / M4V / 3GP)
        final box = String.fromCharCodes(bytes.sublist(4, 8));
        return box == 'ftyp' ||
            box == 'moov' ||
            box == 'mdat' ||
            box == 'wide' ||
            box == 'free' ||
            box == 'skip' ||
            box == 'pnot' ||
            box == 'moof';
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }
}

class _VideoMessageWidgetState extends State<VideoMessageWidget>
    with AutomaticKeepAliveClientMixin {
  VideoPlayerController? _controller;
  int _initSession = 0;
  bool _hasError = false;
  bool _isPlayingWithSound = false;
  bool get _isPausedWithSound =>
      _isPlayingWithSound && !(_controller?.value.isPlaying ?? false);
  double _prevProgress = 0.0;
  final VideoNotePlaybackService _playbackService = VideoNotePlaybackService();

  bool _isCached = false;
  bool _isDownloading = false;
  bool _isInitializing = false;
  double _downloadProgress = 0.0;
  ValueNotifier<double>? _progressNotifier;

  bool _isScrubbing = false;
  double _scrubProgress = 0.0;
  bool _wasPlayingBeforeScrub = false;
  DateTime _lastSeekThrottle = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isInView = false;
  bool _playWithSoundOnReady = false;
  int _localInitFailureCount = 0;
  bool _transcriptExpanded = true;
  bool _isLangMenuOpening = false;
  bool _isLangMenuOpen = false;

  @override
  bool get wantKeepAlive => true;

  void _onControllerEvicted() {
    if (_controller == null) return;
    _controller?.removeListener(_onVideoUpdate);
    _controller = null;
    _isPlayingWithSound = false;
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _isCached = kIsWeb ||
        MediaCacheManager.instance.getCachedFileSync(widget.videoUrl) != null;
    VideoNoteControllerPool.registerEvictionCallback(widget.videoUrl, _onControllerEvicted);
    _playbackService.addListener(_onPlaybackServiceUpdate);
    _initializeVideoPlayer();
  }

  @override
  void didUpdateWidget(VideoMessageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId) {
      _transcriptExpanded = true;
    } else if ((oldWidget.transcriptText == null ||
            oldWidget.transcriptText!.isEmpty) &&
        widget.transcriptText != null &&
        widget.transcriptText!.isNotEmpty) {
      _transcriptExpanded = true;
    }
    if (oldWidget.videoUrl != widget.videoUrl) {
      final bool wasUploading =
          oldWidget.sendStatus != 1 && widget.sendStatus == 1;
      if (wasUploading &&
          _controller != null &&
          _controller!.value.isInitialized) {
        VideoNoteControllerPool.unregisterEvictionCallback(
          oldWidget.videoUrl,
          _onControllerEvicted,
        );
        VideoNoteControllerPool.rekey(
          oldWidget.videoUrl,
          widget.videoUrl,
          _controller!,
        );
        VideoNoteControllerPool.registerEvictionCallback(
          widget.videoUrl,
          _onControllerEvicted,
        );
        _isCached = true;
        _isDownloading = false;
        return;
      }
      VideoNoteControllerPool.unregisterEvictionCallback(oldWidget.videoUrl, _onControllerEvicted);
      VideoNoteControllerPool.registerEvictionCallback(widget.videoUrl, _onControllerEvicted);
      _initSession++;
      _detachProgressListener();
      _controller?.removeListener(_onVideoUpdate);
      _controller = null;
      _hasError = false;
      _isPlayingWithSound = false;
      _isScrubbing = false;
      _scrubProgress = 0.0;
      _prevProgress = 0.0;
      _isCached = kIsWeb ||
          MediaCacheManager.instance.getCachedFileSync(widget.videoUrl) != null;
      _isDownloading = false;
      _isInitializing = false;
      _playWithSoundOnReady = false;
      _localInitFailureCount = 0;
      _initializeVideoPlayer();
    }
  }

  void _onPlaybackServiceUpdate() {
    if (!mounted || widget.messageId == null) return;
    final activeId = _playbackService.activeMessageId;
    final isThisActive = activeId == widget.messageId;
    
    if (isThisActive) {
      final activeCtrl = _playbackService.activeController;
      if (activeCtrl != null && _controller != activeCtrl) {
        _controller?.removeListener(_onVideoUpdate);
        _controller = activeCtrl;
        _controller!.addListener(_onVideoUpdate);
        _isCached = true;
        _isPlayingWithSound = true;
        if (_isDownloading) _cancelDownload();
      }
    }

    if (isThisActive) {
      if (!_isPlayingWithSound && _controller != null && _controller!.value.isInitialized) {
        final bool isAlreadyPlayingWithSound = (_playbackService.activeController == _controller) &&
            (_controller!.value.volume > 0 || _controller!.value.isPlaying);
        if (isAlreadyPlayingWithSound) {
          _isPlayingWithSound = true;
          setState(() {});
        } else {
          _startSoundPlayback(restart: false);
        }
      } else {
        setState(() {});
      }
    } else {
      if (_isPlayingWithSound) {
        _revertToMutedLoop();
      } else if (_playbackService.hasActiveVideo) {
        if (_controller != null && _controller!.value.isPlaying) {
          _controller!.pause();
        }
      } else if (_isInView &&
          _controller != null &&
          _controller!.value.isInitialized &&
          !_controller!.value.isPlaying &&
          !_hasError) {
        _controller!.play();
      }
    }
  }

  void _detachProgressListener() {
    _progressNotifier?.removeListener(_onDownloadProgress);
    _progressNotifier = null;
  }

  void _onDownloadProgress() {
    if (!mounted || _progressNotifier == null) return;
    setState(() {
      _downloadProgress = _progressNotifier!.value;
    });
  }

  Future<void> _initializeVideoPlayer() async {
    final currentSession = ++_initSession;
    _isInitializing = true;
    try {
      await _initializeVideoPlayerBody(currentSession);
    } finally {
      if (currentSession == _initSession) {
        _isInitializing = false;
      }
    }
  }

  Future<void> _initializeVideoPlayerBody(int currentSession) async {
    if (widget.videoUrl.isEmpty) {
      if (mounted && currentSession == _initSession) {
        setState(() => _hasError = true);
      }
      return;
    }

    // 1. Check Controller Pool for instantaneous zero-delay restore
    final cached = VideoNoteControllerPool.get(widget.videoUrl);
    if (cached != null) {
      _controller = cached;
      _controller!.addListener(_onVideoUpdate);
      _isCached = true;
      final isCurrentlyActive = (widget.messageId != null && _playbackService.activeMessageId == widget.messageId) ||
          _playbackService.activeController == cached;
      if (isCurrentlyActive) {
        _isPlayingWithSound = true;
      }
      if (mounted) {
        setState(() {
          _hasError = false;
        });
      }
      if (_controller!.value.isInitialized && !_controller!.value.isPlaying) {
        if (isCurrentlyActive || !_playbackService.hasActiveVideo) {
          _controller!.play();
        }
      }
      return;
    }

    final url = AppConfig.resolveMediaUrl(widget.videoUrl) ?? widget.videoUrl;
    final uri = Uri.tryParse(url);
    final isNetwork = uri != null && (uri.scheme == 'http' || uri.scheme == 'https' || uri.scheme == 'blob');

    if (kIsWeb) {
      if (uri != null) {
        _isCached = true;
        await _initControllerFromNetwork(uri, currentSession);
      } else if (mounted && currentSession == _initSession) {
        setState(() => _hasError = true);
      }
      return;
    }

    if (!isNetwork) {
      final filePath = url.startsWith('file://') ? Uri.parse(url).toFilePath() : url;
      final file = File(filePath);
      if (!await file.exists()) {
        debugPrint('[VideoMessageWidget] File does not exist: $filePath');
        final baseName = p.basename(filePath);
        try {
          final cacheDir = await MediaCacheManager.instance.getMediaCacheDirectory();
          final candidate = File(p.join(cacheDir.path, baseName));
          if (await candidate.exists()) {
            _isCached = true;
            await _initControllerFromFile(candidate, currentSession);
            return;
          }
        } catch (_) {}

        if (mounted && currentSession == _initSession) {
          setState(() => _hasError = true);
        }
        return;
      }
      _isCached = true;
      await _initControllerFromFile(file, currentSession);
      return;
    }

    // Check disk cache
    final cachedDiskFile = await MediaCacheManager.instance.getCachedFile(widget.videoUrl);
    if (cachedDiskFile != null && await cachedDiskFile.exists()) {
      _isCached = true;
      await _initControllerFromFile(cachedDiskFile, currentSession);
      return;
    }

    _isCached = false;

    // Check if in-flight download exists (deduplicated inside MediaCacheManager.downloadFile)
    if (MediaCacheManager.instance.isDownloading(widget.videoUrl)) {
      await _startDownload(currentSession);
      return;
    }

    // Check auto-download policy
    final autoDownload = !MediaCacheManager.instance.wasCancelledByUser(widget.videoUrl) &&
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: widget.fileSize,
          chatType: widget.chatType,
        );

    if (autoDownload) {
      _startDownload(currentSession);
    } else {
      if (mounted && currentSession == _initSession) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  Future<void> _startDownload([int? session]) async {
    final currentSession = session ?? _initSession;
    if (kIsWeb) {
      final url = AppConfig.resolveMediaUrl(widget.videoUrl) ?? widget.videoUrl;
      final uri = Uri.tryParse(url);
      if (uri != null) {
        _isCached = true;
        await _initControllerFromNetwork(uri, currentSession);
      }
      return;
    }
    if (_isDownloading) return;
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
    });

    _detachProgressListener();
    _progressNotifier = MediaCacheManager.instance.getProgressNotifier(widget.videoUrl);
    _progressNotifier?.addListener(_onDownloadProgress);

    final file = await MediaCacheManager.instance.downloadFile(widget.videoUrl);
    if (!mounted || currentSession != _initSession) return;

    _detachProgressListener();
    if (file != null && await file.exists()) {
      setState(() {
        _isDownloading = false;
        _isCached = true;
      });
      await _initControllerFromFile(file, currentSession);
    } else {
      final wasCancelled =
          MediaCacheManager.instance.wasCancelledByUser(widget.videoUrl);
      _playWithSoundOnReady = false;
      setState(() {
        _isDownloading = false;
        _isCached = false;
        _hasError = !wasCancelled;
      });
    }
  }

  void _cancelDownload() {
    _playWithSoundOnReady = false;
    MediaCacheManager.instance.cancelDownload(widget.videoUrl);
    _detachProgressListener();
    if (mounted) {
      setState(() {
        _isDownloading = false;
      });
    }
  }

  Future<void> _initControllerFromNetwork(Uri uri, int session) async {
    VideoPlayerController? controller;
    try {
      final target =
          await MediaCacheManager.instance.resolveStreamableVideoTarget(
        widget.videoUrl,
      );
      if (!mounted || session != _initSession) return;
      controller = target != null
          ? VideoPlayerController.networkUrl(
              target.uri,
              httpHeaders: target.headers,
            )
          : VideoPlayerController.networkUrl(uri);
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(0.0);

      if (!mounted || session != _initSession) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      _controller!.addListener(_onVideoUpdate);
      VideoNoteControllerPool.put(widget.videoUrl, controller);

      final isCurrentlyActive = (widget.messageId != null && _playbackService.activeMessageId == widget.messageId) ||
          _playbackService.activeController == controller;
      if (isCurrentlyActive) {
        _isPlayingWithSound = true;
        await controller.setLooping(false);
        await controller.setVolume(1.0);
      }

      final shouldStartSound = _playWithSoundOnReady && !isCurrentlyActive;
      _playWithSoundOnReady = false;

      setState(() {
        _hasError = false;
      });
      if (shouldStartSound) {
        _startCoordinatorOrLocalPlayback();
      } else if (isCurrentlyActive || !_playbackService.hasActiveVideo) {
        _controller!.play();
      }
    } catch (e) {
      debugPrint('[VideoMessageWidget] Network controller init failed: $e');
      _playWithSoundOnReady = false;
      if (controller != null && !identical(_controller, controller)) {
        try {
          await controller.dispose();
        } catch (_) {}
      }
      if (mounted && session == _initSession) {
        setState(() => _hasError = true);
      }
    }
  }

  Future<void> _initControllerFromFile(File file, int session) async {
    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.file(file);
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(0.0);

      if (!mounted || session != _initSession) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      _controller!.addListener(_onVideoUpdate);
      VideoNoteControllerPool.put(widget.videoUrl, controller);

      final isCurrentlyActive = (widget.messageId != null && _playbackService.activeMessageId == widget.messageId) ||
          _playbackService.activeController == controller;
      if (isCurrentlyActive) {
        _isPlayingWithSound = true;
        await controller.setLooping(false);
        await controller.setVolume(1.0);
      }

      final shouldStartSound = _playWithSoundOnReady && !isCurrentlyActive;
      _playWithSoundOnReady = false;
      _localInitFailureCount = 0;

      setState(() {
        _hasError = false;
      });
      if (shouldStartSound) {
        _startCoordinatorOrLocalPlayback();
      } else if (isCurrentlyActive || !_playbackService.hasActiveVideo) {
        _controller!.play();
      }
    } catch (e) {
      debugPrint('[VideoMessageWidget] Controller init failed: $e');
      _playWithSoundOnReady = false;
      _localInitFailureCount++;
      if (controller != null && !identical(_controller, controller)) {
        try {
          await controller.dispose();
        } catch (_) {}
      }
      // Only evict and delete the cached file if it is missing/corrupted (e.g. truncated
      // or HTML/JSON error body). Preserve valid video container files so a transient or
      // device-level decoder error does not wipe the cache and force repeated re-downloads.
      final hasValidHeader =
          await VideoMessageWidget.hasValidVideoContainerHeader(file);
      if (!hasValidHeader) {
        try {
          await MediaCacheManager.instance.evict(widget.videoUrl);
        } catch (_) {}
        try {
          if (await file.exists()) {
            final cacheDir = await MediaCacheManager.instance.getMediaCacheDirectory();
            if (file.path.startsWith(cacheDir.path)) {
              await file.delete();
            }
          }
        } catch (_) {}
      }

      if (mounted && session == _initSession) {
        setState(() {
          if (!hasValidHeader) {
            _isCached = false;
          }
          _hasError = true;
        });
      }
    }
  }

  void _onVideoUpdate() {
    if (!mounted) return;
    if (!_isPlayingWithSound) return;
    if (_isScrubbing) return;

    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      final position = controller.value.position;
      final duration = controller.value.duration;

      final bool isCompleted = (duration.inMilliseconds > 0) &&
          (position >= duration || (!controller.value.isPlaying && position >= duration - const Duration(milliseconds: 150)));
      if (isCompleted) {
        _revertToMutedLoop();
        return;
      }
    }

    setState(() {});
  }

  Future<void> _startSoundPlayback({bool restart = true}) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (restart) {
      await ctrl.pause();
      await ctrl.seekTo(Duration.zero);
      _prevProgress = 0.0;
    }
    await ctrl.setLooping(false);
    await ctrl.setVolume(1.0);
    await ctrl.play();
    if (mounted) {
      setState(() {
        _isPlayingWithSound = true;
      });
    }
  }

  void _revertToMutedLoop() {
    _isScrubbing = false;
    _scrubProgress = 0.0;
    if (_controller == null || !_controller!.value.isInitialized) return;
    _controller?.seekTo(Duration.zero);
    _controller?.setLooping(true);
    _controller?.setVolume(0.0);
    if (!_controller!.value.isPlaying) {
      if (!_playbackService.hasActiveVideo) {
        _controller?.play();
      }
    }
    setState(() {
      _isPlayingWithSound = false;
      _prevProgress = 0.0;
    });
  }

  double _calculateProgressFromOffset(Offset pos, Offset center) {
    final dx = pos.dx - center.dx;
    final dy = pos.dy - center.dy;
    final angle = math.atan2(dy, dx);
    var normalized = angle + math.pi / 2;
    while (normalized < 0) {
      normalized += 2 * math.pi;
    }
    while (normalized >= 2 * math.pi) {
      normalized -= 2 * math.pi;
    }
    return (normalized / (2 * math.pi)).clamp(0.0, 1.0);
  }

  bool _isSeeking = false;
  Duration? _pendingSeek;

  void _performSeek(Duration target) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (_isSeeking) {
      _pendingSeek = target;
      return;
    }
    _isSeeking = true;
    try {
      await ctrl.seekTo(target);
    } catch (_) {
    } finally {
      _isSeeking = false;
      if (_pendingSeek != null) {
        final next = _pendingSeek!;
        _pendingSeek = null;
        _performSeek(next);
      }
    }
  }

  void _onScrubStart(Offset localPos, Offset center) {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final duration = ctrl.value.duration;
    if (duration.inMilliseconds <= 0) return;

    _wasPlayingBeforeScrub = ctrl.value.isPlaying;
    if (_wasPlayingBeforeScrub) {
      ctrl.pause();
    }
    _isScrubbing = true;
    _scrubProgress = _calculateProgressFromOffset(localPos, center);
    HapticFeedback.selectionClick();

    final targetDuration = duration * _scrubProgress;
    _performSeek(targetDuration);
    setState(() {});
  }

  void _onScrubUpdate(Offset localPos, Offset center) {
    final ctrl = _controller;
    if (!_isScrubbing || ctrl == null || !ctrl.value.isInitialized) return;
    final duration = ctrl.value.duration;
    if (duration.inMilliseconds <= 0) return;

    _scrubProgress = _calculateProgressFromOffset(localPos, center);

    final now = DateTime.now();
    if (now.difference(_lastSeekThrottle).inMilliseconds > 40) {
      _lastSeekThrottle = now;
      final targetDuration = duration * _scrubProgress;
      _performSeek(targetDuration);
    }
    setState(() {});
  }

  void _onScrubEnd() {
    if (!_isScrubbing) return;
    final ctrl = _controller;
    if (ctrl != null && ctrl.value.isInitialized) {
      final duration = ctrl.value.duration;
      final targetDuration = duration * _scrubProgress;
      _performSeek(targetDuration);
      if (_wasPlayingBeforeScrub) {
        ctrl.play();
      }
    }
    setState(() {
      _isScrubbing = false;
    });
  }

  @override
  void dispose() {
    _initSession++;
    _isInitializing = false;
    _playWithSoundOnReady = false;
    VideoNoteControllerPool.unregisterEvictionCallback(widget.videoUrl, _onControllerEvicted);
    _playbackService.removeListener(_onPlaybackServiceUpdate);
    if (widget.messageId != null) {
      _playbackService.setInView(widget.messageId!, false);
    }
    _controller?.removeListener(_onVideoUpdate);
    // Note: Controller is preserved in VideoNoteControllerPool for instant scroll restore
    _controller = null;
    super.dispose();
  }

  Future<void> _retryDownloadOrInit() async {
    _playWithSoundOnReady = false;
    setState(() {
      _hasError = false;
    });
    final resolvedUrl =
        AppConfig.resolveMediaUrl(widget.videoUrl) ?? widget.videoUrl;
    final uri = Uri.tryParse(resolvedUrl);
    final isNetwork = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (isNetwork && !kIsWeb) {
      // On the first retry tap, re-try initializing from an existing valid-header
      // cached file to recover from transient decoder contention without wasting
      // bandwidth. If that already failed too (>= 2 failures), evict & re-download
      // in case the cached file was truncated mid-stream.
      final cachedFile =
          await MediaCacheManager.instance.getCachedFile(widget.videoUrl);
      if (!mounted) return;
      if (_localInitFailureCount < 2 &&
          cachedFile != null &&
          await VideoMessageWidget.hasValidVideoContainerHeader(cachedFile)) {
        _isCached = true;
        final retrySession = ++_initSession;
        _isInitializing = true;
        try {
          await _initControllerFromFile(cachedFile, retrySession);
        } finally {
          if (retrySession == _initSession) {
            _isInitializing = false;
          }
        }
        return;
      }
      _localInitFailureCount = 0;
      try {
        await MediaCacheManager.instance.evict(widget.videoUrl);
      } catch (_) {}
      if (!mounted) return;
      await _startDownload();
    } else {
      await _initializeVideoPlayer();
    }
  }

  void _startCoordinatorOrLocalPlayback() {
    if (widget.messageId != null) {
      MediaPlaybackCoordinator.instance.startPlayback(
        track: PlaybackTrack(
          messageId: widget.messageId!,
          chatId: widget.chatId ?? '',
          chatType: widget.chatType ?? 'private',
          mediaType: 'video_note',
          mediaUrl: widget.videoUrl,
          senderName: widget.isMe ? null : widget.senderName,
          chatTitle: widget.chatTitle ?? (widget.isMe ? null : widget.senderName),
          duration: widget.duration,
          isMe: widget.isMe,
        ),
      );
    } else if (!_isPlayingWithSound && _isCached && _controller != null) {
      _startSoundPlayback(restart: true);
    }
  }

  void _handleTap() {
    if (_hasError) {
      _retryDownloadOrInit();
      return;
    }

    if (_isPlayingWithSound) {
      _playbackService.togglePlayPause();
      return;
    }

    if (_controller != null && _controller!.value.isInitialized) {
      VideoNoteControllerPool.put(widget.videoUrl, _controller!);
      _startCoordinatorOrLocalPlayback();
      return;
    }

    if (!kIsWeb && !_isCached) {
      // Avoid launching both MediaCacheManager.downloadFile and a parallel
      // presigned ExoPlayer network stream at the same time. Download once,
      // initialize locally, and start sound playback as soon as ready.
      _playWithSoundOnReady = true;
      if (!_isDownloading) {
        _startDownload();
      }
      return;
    }

    _startCoordinatorOrLocalPlayback();
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(1, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _buildDurationPill(String durationText) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.15),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _isPlayingWithSound ? Icons.volume_up_rounded : Icons.play_arrow_rounded,
            size: 13,
            color: Colors.white.withValues(alpha: 0.85),
          ),
          const SizedBox(width: 3),
          Text(
            durationText,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimePill(BuildContext context) {
    final hasTime = widget.timeText != null && widget.timeText!.isNotEmpty;
    if (!hasTime && !widget.isMe) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.15),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasTime)
            Text(
              widget.timeText!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          if (widget.isMe) ...[
            if (hasTime) const SizedBox(width: 4),
            SizedBox(
              width: 15,
              height: 15,
              child: Center(
                child: widget.sendStatus == 0
                    ? const TheavPendingClockIcon(color: Colors.white70)
                    : widget.sendStatus == 2
                        ? GestureDetector(
                            onTap: widget.onRetry,
                            child: const iconoir.WarningCircle(
                              width: 13,
                              height: 13,
                              color: Colors.redAccent,
                            ),
                          )
                        : MessageStatusWidget(
                            isRead: widget.isRead,
                            isOutgoing: widget.isMe,
                            colorOverride: Colors.white,
                          ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final screenWidth = TileViewportScope.widthOf(context);
    // Passive size is slightly smaller (~188px), expands to ~260px on active sound playback
    final double passiveDiameter = math.min(192.0, screenWidth * 0.52);
    final double activeDiameter = math.min(265.0, screenWidth * 0.74);
    final double effectiveDiameter = _isPlayingWithSound ? activeDiameter : passiveDiameter;

    final isInitialized = _controller != null && _controller!.value.isInitialized;
    final duration = _controller?.value.duration ?? widget.duration ?? Duration.zero;
    final position = _controller?.value.position ?? Duration.zero;

    final double displayProgress;
    if (_isScrubbing) {
      displayProgress = _scrubProgress;
    } else if (duration.inMilliseconds > 0 && isInitialized) {
      displayProgress = (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    } else {
      displayProgress = 0.0;
    }

    final animatedBeginProgress = (displayProgress < _prevProgress) ? 0.0 : _prevProgress;
    _prevProgress = displayProgress;

    final String durationText;
    if (_isScrubbing && duration.inMilliseconds > 0) {
      durationText = _formatDuration(duration * _scrubProgress);
    } else if (_isPlayingWithSound && isInitialized) {
      durationText = _formatDuration(duration - position);
    } else if (duration.inSeconds > 0) {
      durationText = _formatDuration(duration);
    } else if (widget.duration != null && widget.duration!.inSeconds > 0) {
      durationText = _formatDuration(widget.duration!);
    } else {
      durationText = '0:00';
    }

    final bool isFloatingActive = _playbackService.isFloating &&
        widget.messageId != null &&
        _playbackService.activeMessageId == widget.messageId;

    final double targetPauseInset =
        (_isScrubbing ? !_wasPlayingBeforeScrub : _isPausedWithSound) ? 12.0 : 0.0;

    return VisibilityDetector(
      key: Key('vnote_${widget.localId ?? widget.messageId ?? widget.videoUrl}'),
      onVisibilityChanged: (info) {
        final inView = info.visibleFraction >= 0.15;
        _isInView = inView;
        if (widget.messageId != null) {
          _playbackService.setInView(widget.messageId!, inView);
        }
        if (inView &&
            _controller == null &&
            _isCached &&
            !_isDownloading &&
            !_isInitializing &&
            !_hasError) {
          _initializeVideoPlayer();
          return;
        }
        // Pause muted background video decoding when scrolled off-screen
        // to prevent multiple concurrent hardware decoders from degrading scroll performance.
        // Active playback videos (with sound or in floating PiP) must NEVER be paused by visibility detector.
        final bool isActiveVideo = (widget.messageId != null && _playbackService.activeMessageId == widget.messageId) ||
            (_controller != null && _playbackService.activeController == _controller) ||
            (_playbackService.activeVideoUrl != null && _playbackService.activeVideoUrl == widget.videoUrl) ||
            (widget.messageId != null && MediaPlaybackCoordinator.instance.activeTrack?.messageId == widget.messageId) ||
            _isPlayingWithSound;

        if (!isActiveVideo && _controller != null && _controller!.value.isInitialized) {
          if (!inView || _playbackService.hasActiveVideo) {
            if (_controller!.value.isPlaying) {
              _controller!.pause();
            }
          } else if (inView && !_controller!.value.isPlaying && !_hasError) {
            if (!_playbackService.hasActiveVideo) {
              _controller!.play();
            }
          }
        }
      },
      child: RepaintBoundary(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: widget.isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: _handleTap,
              child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  width: effectiveDiameter,
                  height: effectiveDiameter,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 1. Circular Video / Placeholder / Error (No spinning loader!)
                      ClipOval(
                        child: SizedBox(
                          width: effectiveDiameter,
                          height: effectiveDiameter,
                          child: _hasError
                              ? Container(
                                  color: Colors.black87,
                                  child: Center(
                                    child: IconButton(
                                      icon: const Icon(Icons.refresh, color: Colors.white70, size: 36),
                                      onPressed: _retryDownloadOrInit,
                                    ),
                                  ),
                                )
                              : !isInitialized
                                  ? _buildPlaceholder(effectiveDiameter)
                                   : isFloatingActive
                                       ? Container(
                                           color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                           child: const Center(
                                             child: Icon(
                                               Icons.picture_in_picture_alt_rounded,
                                               color: Colors.white54,
                                               size: 38,
                                             ),
                                           ),
                                         )
                                       : Builder(
                                           builder: (context) {
                                             final double rawW = _controller!.value.size.width > 0
                                                 ? _controller!.value.size.width
                                                 : effectiveDiameter;
                                             final double rawH = _controller!.value.size.height > 0
                                                 ? _controller!.value.size.height
                                                 : effectiveDiameter;
                                             final int rot = _controller!.value.rotationCorrection.abs();
                                             final bool swapDims = (rot % 180 != 0) && rawW > rawH;
                                             final double boxW = swapDims ? rawH : rawW;
                                             final double boxH = swapDims ? rawW : rawH;
                                             return FittedBox(
                                               fit: BoxFit.cover,
                                               child: SizedBox(
                                                 width: boxW,
                                                 height: boxH,
                                                 child: VideoPlayer(_controller!),
                                               ),
                                             );
                                           },
                                         ),
                        ),
                      ),

                      // Outgoing upload progress overlay (circular ring + cancel/retry)
                      if (widget.sendStatus != 1 &&
                          (widget.localId ?? widget.messageId ?? '').isNotEmpty)
                        ValueListenableBuilder<OutgoingUploadProgress>(
                          valueListenable: MediaSendCoordinator.instance.progressFor(
                            widget.localId ?? widget.messageId!,
                            chatId: widget.chatId,
                            totalBytes: widget.fileSize,
                            sendStatus: widget.sendStatus,
                          ),
                          builder: (context, progress, _) {
                            final effId = widget.localId ?? widget.messageId!;
                            return TheavRadialUploadIndicator(
                              progress: progress,
                              size: 50,
                              onCancel: widget.onCancelUpload ??
                                  () => MediaSendCoordinator.instance
                                      .cancelUpload(effId),
                              onRetry: widget.onRetry ??
                                  () => MediaSendCoordinator.instance
                                      .retryMessage(effId),
                            );
                          },
                        )
                      // Downloading / Buffering Overlay
                      else if (!_isCached && isInitialized && !_isScrubbing)
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: (_isDownloading && _downloadProgress > 0.05)
                                ? SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: CircularProgressIndicator(
                                      value: _downloadProgress,
                                      strokeWidth: 2.5,
                                      valueColor:
                                          const AlwaysStoppedAnimation<Color>(
                                        Colors.white,
                                      ),
                                    ),
                                  )
                                : const TheavShimmerPulse(
                                    active: true,
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      size: 26,
                                      color: Colors.white,
                                    ),
                                  ),
                          ),
                        ),

                      // 2. Play / Pause Overlay Icon when paused with sound
                      if (_isPlayingWithSound && _isPausedWithSound && !_isScrubbing)
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: Icon(Icons.play_arrow, color: Colors.white, size: 28),
                          ),
                        ),

                      // 2.1 Scrubbing Seek Indicator Pill Tooltip
                      if (_isScrubbing && duration.inMilliseconds > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.75),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.25),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.fast_forward_rounded, color: Colors.white, size: 14),
                              const SizedBox(width: 4),
                              Text(
                                '${_formatDuration(duration * _scrubProgress)} / ${_formatDuration(duration)}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),

                      // 3. Smooth Circular Progress Ring around edge with interactive ring scrubbing
                      if (_isPlayingWithSound && isInitialized)
                        Positioned.fill(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: targetPauseInset),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            builder: (context, animatedInset, _) {
                              return _RingHitTestTarget(
                                innerRadius: (effectiveDiameter / 2) - 34.0 - animatedInset,
                                outerRadius: (effectiveDiameter / 2) + 24.0 - animatedInset,
                                child: RawGestureDetector(
                                  gestures: <Type, GestureRecognizerFactory>{
                                    EagerGestureRecognizer:
                                        GestureRecognizerFactoryWithHandlers<
                                            EagerGestureRecognizer>(
                                      () => EagerGestureRecognizer(),
                                      (EagerGestureRecognizer instance) {},
                                    ),
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: (event) {
                                      _onScrubStart(
                                        event.localPosition,
                                        Offset(effectiveDiameter / 2, effectiveDiameter / 2),
                                      );
                                    },
                                    onPointerMove: (event) {
                                      _onScrubUpdate(
                                        event.localPosition,
                                        Offset(effectiveDiameter / 2, effectiveDiameter / 2),
                                      );
                                    },
                                    onPointerUp: (_) => _onScrubEnd(),
                                    onPointerCancel: (_) => _onScrubEnd(),
                                    child: _isScrubbing
                                        ? CustomPaint(
                                            painter: _CircularProgressPainter(
                                              progress: _scrubProgress,
                                              color: Colors.white,
                                              strokeWidth: 3.2,
                                              isScrubbing: true,
                                              inset: animatedInset,
                                            ),
                                          )
                                        : TweenAnimationBuilder<double>(
                                            tween: Tween<double>(
                                                begin: animatedBeginProgress,
                                                end: displayProgress),
                                            duration: const Duration(milliseconds: 250),
                                            curve: Curves.linear,
                                            builder: (context, smoothProgress, _) {
                                              return CustomPaint(
                                                painter: _CircularProgressPainter(
                                                  progress: smoothProgress,
                                                  color: Colors.white,
                                                  strokeWidth: 3.2,
                                                  isScrubbing: false,
                                                  inset: animatedInset,
                                                ),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),

                      // 4. Subtle Outer Border
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.2),
                                width: 1.2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 5.0),
            AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              width: effectiveDiameter,
              padding: const EdgeInsets.symmetric(horizontal: 4.0),
              child: SizedBox(
                height: 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _buildDurationPill(durationText),
                    () {
                      final bool reduced =
                          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
                      final Widget slotChild = (widget.onTranscribeTap != null &&
                              widget.videoUrl.trim().isNotEmpty &&
                              widget.sendStatus == 1)
                          ? KeyedSubtree(
                              key: const ValueKey<String>(
                                'video_transcribe_slot_visible',
                              ),
                              child: _buildTranscribePill(context),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey<String>(
                                'video_transcribe_slot_hidden',
                              ),
                            );
                      if (reduced) return slotChild;
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: Tween<double>(begin: 0.76, end: 1.0)
                              .animate(anim),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: slotChild,
                      );
                    }(),
                    _buildTimePill(context),
                  ],
                ),
              ),
            ),
            _VideoTranscriptBubbleReveal(
              key: const ValueKey<String>('video_transcript_reveal'),
              visible: widget.isTranscribing ||
                  (widget.transcriptText != null &&
                      widget.transcriptText!.isNotEmpty &&
                      _transcriptExpanded),
              isMe: widget.isMe,
              child: (widget.isTranscribing ||
                      (widget.transcriptText != null &&
                          widget.transcriptText!.isNotEmpty &&
                          _transcriptExpanded))
                  ? _buildTranscriptCard(context, effectiveDiameter)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTranscribePill(BuildContext context) {
    final bool hasTranscript =
        widget.transcriptText != null && widget.transcriptText!.isNotEmpty;
    final bool isTranscriptOpen = hasTranscript && _transcriptExpanded;
    return MetaData(
      metaData: kNoDoubleTapReactionMeta,
      behavior: HitTestBehavior.translucent,
      child: Semantics(
        button: true,
        toggled: isTranscriptOpen,
        label: isTranscriptOpen ? 'Скрыть расшифровку' : 'Расшифровать',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const ValueKey<String>('video_transcribe_toggle'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              if (hasTranscript) {
                setState(() => _transcriptExpanded = !_transcriptExpanded);
              } else if (!widget.isTranscribing) {
                widget.onTranscribeTap?.call();
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.15),
                  width: 0.8,
                ),
              ),
              child: TheavTranscribePillContent(
                isExpanded: isTranscriptOpen,
                isTranscribing: widget.isTranscribing,
                foregroundColor: Colors.white,
                fontSize: 11,
                iconSize: 14,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTranscriptCard(BuildContext context, double diameter) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final double bubbleRadius = themeExt?.bubbleRadius ?? 16.0;
    final BubbleSurfaceStyle surfaceStyle = BubbleSurfaceStyle.resolve(
      theme: theme,
      themeExt: themeExt,
      isMe: widget.isMe,
      isHighlighted: widget.isHighlighted,
    );
    final Color fgColor = widget.isMe
        ? (themeExt?.palette.chatBubbleOutgoingText ??
            theme.colorScheme.onPrimary)
        : (themeExt?.palette.chatBubbleIncomingText ??
            theme.colorScheme.onSecondaryContainer);
    final crossfade = TheavBubbleMotion.crossfadeDuration(context);

    final Widget inner = widget.isTranscribing
        ? Padding(
            key: const ValueKey<String>('video_transcript_skeleton'),
            padding: const EdgeInsets.symmetric(vertical: 2.0),
            child: TheavBubbleTextSkeleton(
              tintColor: fgColor,
              lineCount: 2,
              semanticLabel: 'Расшифровка...',
            ),
          )
        : Column(
            key: ValueKey<String>(
              'video_transcript_${widget.transcriptText.hashCode}_${widget.transcriptLanguage ?? ''}',
            ),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.transcriptText!,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.32,
                  color: fgColor,
                ),
              ),
              if (widget.onRetranscribeLanguage != null) ...[
                const SizedBox(height: 6),
                Builder(
                  builder: (ctx) {
                    final normLang =
                        normalizeSttLangCode(widget.transcriptLanguage ?? '');
                    final isRu = Localizations.localeOf(ctx)
                        .languageCode
                        .toLowerCase()
                        .startsWith('ru');
                    final chipLabel = normLang.isNotEmpty
                        ? normLang.toUpperCase()
                        : (isRu ? 'ЯЗЫК' : 'LANG');
                    final Color chipSurfaceColor =
                        fgColor.withValues(alpha: 0.14);
                    final Color chipBorderColor =
                        fgColor.withValues(alpha: 0.18);
                    const double chipRadius = 11.0;

                    Widget buildChipContent(String label) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                                color: fgColor.withValues(alpha: 0.88),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 13,
                              color: fgColor.withValues(alpha: 0.80),
                            ),
                          ],
                        ),
                      );
                    }

                    return MetaData(
                      metaData: kNoDoubleTapReactionMeta,
                      behavior: HitTestBehavior.translucent,
                      child: Semantics(
                        button: true,
                        label: isRu
                            ? 'Сменить язык расшифровки ($chipLabel)'
                            : 'Change transcription language ($chipLabel)',
                        child: Visibility(
                          visible: !_isLangMenuOpen,
                          maintainSize: true,
                          maintainAnimation: true,
                          maintainState: true,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              key: const ValueKey<String>(
                                'video_transcript_lang_chip',
                              ),
                              behavior: HitTestBehavior.opaque,
                              onTap: () async {
                                if (_isLangMenuOpening || _isLangMenuOpen) {
                                  return;
                                }
                                _isLangMenuOpening = true;
                                HapticFeedback.selectionClick();
                                setState(() => _isLangMenuOpen = true);
                                final settings = SettingsService();
                                final uiLocale =
                                    Localizations.localeOf(ctx).languageCode;
                                String displayLabel = chipLabel;
                                bool handledEarly = false;
                                Future<void> triggerRetranscribe(
                                    String code) async {
                                  if (handledEarly ||
                                      code.isEmpty ||
                                      !mounted) {
                                    return;
                                  }
                                  handledEarly = true;
                                  await widget.onRetranscribeLanguage
                                      ?.call(code);
                                }
                                String? chosen;
                                try {
                                  chosen = await showSttLanguagePickerSheet(
                                    ctx,
                                    currentLangCode: normLang,
                                    installedPackIds: OnDeviceSttModelManager
                                        .instance
                                        .installedPackIds,
                                    preferredLangs: settings
                                        .effectiveDoNotTranslateLanguages(
                                            uiLocale)
                                        .toList(),
                                    isOnDeviceMode:
                                        settings.isOnDeviceSttEnabled,
                                    startSurfaceColor: chipSurfaceColor,
                                    startBorderColor: chipBorderColor,
                                    startCornerRadius: chipRadius,
                                    collapsedBuilder: (_) => Center(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: buildChipContent(displayLabel),
                                      ),
                                    ),
                                    onWillClose: (selected) {
                                      if (selected != null &&
                                          selected.isNotEmpty) {
                                        displayLabel = selected.toUpperCase();
                                        triggerRetranscribe(selected);
                                      }
                                    },
                                  );
                                } finally {
                                  _isLangMenuOpening = false;
                                  if (mounted) {
                                    setState(() => _isLangMenuOpen = false);
                                  }
                                }
                                if (chosen != null &&
                                    chosen.isNotEmpty &&
                                    mounted) {
                                  await triggerRetranscribe(chosen);
                                }
                              },
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: chipSurfaceColor,
                                  borderRadius:
                                      BorderRadius.circular(chipRadius),
                                  border: Border.all(
                                    color: chipBorderColor,
                                    width: 0.6,
                                  ),
                                ),
                                child: buildChipContent(chipLabel),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          );

    return Container(
      margin: const EdgeInsets.only(top: 6.0),
      constraints: BoxConstraints(maxWidth: math.max(diameter, 220.0)),
      child: ViewportGradientBox(
        key: const ValueKey<String>('video_transcript_bubble_surface'),
        borderRadius: BorderRadius.circular(bubbleRadius),
        gradientColors:
            surfaceStyle.hasGradient ? surfaceStyle.gradientColors : null,
        solidColor: surfaceStyle.backgroundColor,
        overlayTintColor: surfaceStyle.hasGradient
            ? surfaceStyle.selectionOverlayTint
            : null,
        hasTail: false,
        isMe: widget.isMe,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(bubbleRadius),
          child: TheavBubbleAnimatedSize(
            alignment: widget.isMe ? Alignment.topRight : Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: crossfade == Duration.zero
                  ? inner
                  : AnimatedSwitcher(
                      duration: crossfade,
                      switchInCurve: TheavBubbleMotion.crossfadeCurve,
                      switchOutCurve: TheavBubbleMotion.crossfadeCurve,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.topLeft,
                        children: [
                          ...previousChildren,
                          if (currentChild != null) currentChild,
                        ],
                      ),
                      child: inner,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholder(double diameter) {
    final resolvedThumbUrl = widget.thumbUrl != null && widget.thumbUrl!.isNotEmpty
        ? (AppConfig.resolveMediaUrl(widget.thumbUrl!) ?? widget.thumbUrl!)
        : null;

    return Stack(
      alignment: Alignment.center,
      children: [
        ClipOval(
          child: SizedBox(
            width: diameter,
            height: diameter,
            child: Stack(
              fit: StackFit.expand,
              children: [
                BlurredMediaPlaceholder(
                  thumbBase64: widget.thumbBase64,
                  fit: BoxFit.cover,
                ),
                if ((widget.thumbBase64 == null || widget.thumbBase64!.isEmpty) &&
                    resolvedThumbUrl != null &&
                    resolvedThumbUrl.isNotEmpty)
                  if (_isCached)
                    RemoteVideoThumbnailImage(
                      thumbUrl: resolvedThumbUrl,
                      fit: BoxFit.cover,
                      width: diameter,
                      height: diameter,
                    )
                  else
                    ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: 8,
                        sigmaY: 8,
                        tileMode: TileMode.clamp,
                      ),
                      child: Transform.scale(
                        scale: 1.12,
                        child: RemoteVideoThumbnailImage(
                          thumbUrl: resolvedThumbUrl,
                          fit: BoxFit.cover,
                          width: diameter,
                          height: diameter,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),

        // Dark dimming overlay
        Container(
          width: diameter,
          height: diameter,
          color: Colors.black.withValues(alpha: 0.25),
        ),

        // Center Action Button (Download / Progress / Initializing)
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.3),
              width: 1.5,
            ),
          ),
          child: Center(
            child: _isDownloading
                ? (_downloadProgress > 0.05
                    ? Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            width: 32,
                            height: 32,
                            child: CircularProgressIndicator(
                              value: _downloadProgress,
                              strokeWidth: 2.5,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                Colors.white,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                        ],
                      )
                    : const TheavShimmerPulse(
                        active: true,
                        child: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: Colors.white,
                        ),
                      ))
                : !_isCached
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.arrow_downward_rounded,
                            size: 22,
                            color: Colors.white,
                          ),
                          if (widget.fileSize != null && widget.fileSize! > 0)
                            Text(
                              MediaCacheManager.formatBytes(widget.fileSize!),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      )
                    : const TheavShimmerPulse(
                        active: true,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 26,
                          color: Colors.white70,
                        ),
                      ),
          ),
        ),
      ],
    );
  }
}

class _CircularProgressPainter extends CustomPainter {
  final double progress;
  final Color color;
  final double strokeWidth;
  final bool isScrubbing;
  final double inset;

  _CircularProgressPainter({
    required this.progress,
    required this.color,
    required this.strokeWidth,
    this.isScrubbing = false,
    this.inset = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.max(0.0, (size.width - strokeWidth) / 2 - inset);

    // 1. Subtle background track ring indicating 360-degree duration
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0.0) return;

    // 2. Active elapsed arc (Clockwise starting from 12 o'clock)
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const startAngle = -math.pi / 2; // 12 o'clock
    final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      paint,
    );

    // 3. Scrub knob / thumb handle at current progress angle
    final thumbAngle = startAngle + sweepAngle;
    final thumbCenter = Offset(
      center.dx + radius * math.cos(thumbAngle),
      center.dy + radius * math.sin(thumbAngle),
    );

    final thumbPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(thumbCenter, isScrubbing ? 6.0 : 4.5, thumbPaint);
  }

  @override
  bool shouldRepaint(covariant _CircularProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.isScrubbing != isScrubbing ||
        oldDelegate.inset != inset;
  }
}

/// Hit-test proxy widget that restricts touch events strictly to an annular ring
/// between [innerRadius] and [outerRadius] centered on the widget.
///
/// Touches inside the inner radius (the center of the circle) pass through to
/// underlying widgets (allowing center tap play/pause and vertical drag scrolling).
class _RingHitTestTarget extends SingleChildRenderObjectWidget {
  final double innerRadius;
  final double outerRadius;

  const _RingHitTestTarget({
    required this.innerRadius,
    required this.outerRadius,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderRingHitTest(
      innerRadius: innerRadius,
      outerRadius: outerRadius,
    );
  }

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderRingHitTest renderObject) {
    renderObject
      ..innerRadius = innerRadius
      ..outerRadius = outerRadius;
  }
}

class _RenderRingHitTest extends RenderProxyBox {
  _RenderRingHitTest({
    required double innerRadius,
    required double outerRadius,
    RenderBox? child,
  })  : _innerRadius = innerRadius,
        _outerRadius = outerRadius,
        super(child);

  double _innerRadius;
  double get innerRadius => _innerRadius;
  set innerRadius(double value) {
    if (_innerRadius != value) {
      _innerRadius = value;
    }
  }

  double _outerRadius;
  double get outerRadius => _outerRadius;
  set outerRadius(double value) {
    if (_outerRadius != value) {
      _outerRadius = value;
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final center = Offset(size.width / 2, size.height / 2);
    final dist = (position - center).distance;
    if (dist >= _innerRadius && dist <= _outerRadius) {
      return super.hitTest(result, position: position);
    }
    return false;
  }
}

/// Clip-free, interruptible reveal animation for the standalone transcript
/// bubble beneath a circular video note.
///
/// Unlike `AnimatedSize(clipBehavior: Clip.hardEdge)`, this never guillotines
/// the rounded bubble corners: it smoothly opens vertical layout space via
/// `Align(heightFactor: t)` while blooming the intact bubble downward from the
/// transcribe button (`scale 0.88 -> 1.0`, `translateY -8 -> 0`, `opacity 0 -> 1`),
/// and reverses smoothly on collapse instead of popping away on frame 0.
class _VideoTranscriptBubbleReveal extends StatefulWidget {
  final bool visible;
  final bool isMe;
  final Widget? child;

  const _VideoTranscriptBubbleReveal({
    super.key,
    required this.visible,
    required this.isMe,
    required this.child,
  });

  @override
  State<_VideoTranscriptBubbleReveal> createState() =>
      _VideoTranscriptBubbleRevealState();
}

class _VideoTranscriptBubbleRevealState
    extends State<_VideoTranscriptBubbleReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  Widget? _cachedChild;
  bool _motionEnabled = true;

  @override
  void initState() {
    super.initState();
    _cachedChild = widget.child;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 210),
      value: widget.visible ? 1.0 : 0.0,
    );
    _anim.addStatusListener(_onStatusChanged);
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
      setState(() => _cachedChild = null);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionEnabled = TheavBubbleMotion.isEnabled(context);
    if (!_motionEnabled) {
      _anim.value = widget.visible ? 1.0 : 0.0;
      if (!widget.visible) {
        _cachedChild = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant _VideoTranscriptBubbleReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child != null) {
      _cachedChild = widget.child;
    }
    if (widget.visible != oldWidget.visible) {
      if (!_motionEnabled) {
        _anim.value = widget.visible ? 1.0 : 0.0;
        if (!widget.visible) {
          _cachedChild = null;
        }
      } else if (widget.visible) {
        _anim.forward();
      } else {
        _anim.reverse();
      }
    }
  }

  @override
  void dispose() {
    _anim.removeStatusListener(_onStatusChanged);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final Widget? effectiveChild = widget.child ?? _cachedChild;
        if (effectiveChild == null || (!widget.visible && _anim.isDismissed)) {
          return const SizedBox.shrink();
        }
        if (!_motionEnabled) {
          return widget.visible ? effectiveChild : const SizedBox.shrink();
        }
        final double raw = _anim.value.clamp(0.0, 1.0);
        if (raw >= 0.999 && widget.visible) {
          return effectiveChild;
        }
        final bool isReversing = _anim.status == AnimationStatus.reverse;
        final double t = isReversing
            ? Curves.easeInOutCubic.transform(raw)
            : Curves.easeOutCubic.transform(raw);
        final double opacity = isReversing
            ? Curves.easeIn.transform((raw / 0.85).clamp(0.0, 1.0))
            : Curves.easeOut.transform((raw / 0.65).clamp(0.0, 1.0));
        final double scale = 0.88 + 0.12 * t;
        final double translateY = -8.0 * (1.0 - t);

        return IgnorePointer(
          ignoring: !widget.visible,
          child: Align(
            alignment: widget.isMe ? Alignment.topRight : Alignment.topLeft,
            heightFactor: t.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0.0, translateY),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topCenter,
                child: Opacity(
                  opacity: opacity,
                  child: effectiveChild,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
