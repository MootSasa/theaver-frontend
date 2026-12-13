import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import '../../config/app_config.dart';
import '../../models/theav_theme.dart';
import '../../services/voice_playback_service.dart';
import '../../services/media_playback_coordinator.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_send_coordinator.dart';
import '../../services/on_device_stt_model_manager.dart';
import '../../services/on_device_stt_models.dart';
import '../../services/settings_service.dart';
import '../chat/bubble_shimmer_widgets.dart';
import '../chat/recording/voice_live_transcript_stack.dart';
import 'message_status_widget.dart';
import 'theav_upload_progress.dart';

/// Full Theaver voice message player widget inside message bubbles.
/// Features:
/// - Play/Pause button with smooth progress.
/// - Multi-bar interactive waveform scrubber with seek-on-drag/tap.
/// - Dynamic duration countdown during playback.
/// - 1X / 1.5X / 2X playback speed pill button.
/// - Unplayed message dot for incoming voice notes.
/// - Send time & delivery status checkmarks.
class VoiceMessageWidget extends StatefulWidget {
  final String messageId;
  final String? localId;
  final String audioUrl;
  final Duration? duration;
  final List<int>? waveform;
  final bool isMe;
  final bool isRead;
  final bool isListened;
  final int sendStatus;
  final String? timeText;
  final String? senderName;
  final int? fileSize;
  final VoidCallback? onCancelUpload;
  final VoidCallback? onRetry;
  final String? chatId;
  final String? chatType;
  final String? chatTitle;
  final String? title;
  final String? transcriptText;
  final String? transcriptLanguage;
  final bool isTranscribing;
  final VoidCallback? onTranscribeTap;
  final Future<void> Function(String langCode)? onRetranscribeLanguage;

  const VoiceMessageWidget({
    Key? key,
    required this.messageId,
    this.localId,
    required this.audioUrl,
    this.duration,
    this.waveform,
    this.isMe = false,
    this.isRead = false,
    this.isListened = false,
    this.sendStatus = 1,
    this.timeText,
    this.senderName,
    this.fileSize,
    this.onCancelUpload,
    this.onRetry,
    this.chatId,
    this.chatType,
    this.chatTitle,
    this.title,
    this.transcriptText,
    this.transcriptLanguage,
    this.isTranscribing = false,
    this.onTranscribeTap,
    this.onRetranscribeLanguage,
  }) : super(key: key);

  @override
  State<VoiceMessageWidget> createState() => _VoiceMessageWidgetState();
}

class _VoiceMessageWidgetState extends State<VoiceMessageWidget> {
  final VoicePlaybackService _playbackService = VoicePlaybackService();
  bool _hasBeenPlayedLocally = false;
  bool _isCached = false;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  ValueNotifier<double>? _progressNotifier;
  bool _wasActive = false;
  bool _transcriptExpanded = true;
  bool _isLangMenuOpening = false;
  bool _isLangMenuOpen = false;

  @override
  void initState() {
    super.initState();
    _wasActive = _playbackService.activeMessageId == widget.messageId;
    _playbackService.addListener(_onPlaybackUpdate);
    _syncCacheImmediate();
    _checkCacheStatus();
  }

  @override
  void didUpdateWidget(VoiceMessageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId) {
      _transcriptExpanded = true;
      _hasBeenPlayedLocally = false;
      _wasActive = _playbackService.activeMessageId == widget.messageId;
    } else if ((oldWidget.transcriptText == null ||
            oldWidget.transcriptText!.isEmpty) &&
        widget.transcriptText != null &&
        widget.transcriptText!.isNotEmpty) {
      _transcriptExpanded = true;
    }
    if (oldWidget.audioUrl != widget.audioUrl ||
        oldWidget.sendStatus != widget.sendStatus) {
      _detachProgressListener();
      _syncCacheImmediate();
      _checkCacheStatus();
    }
  }

  bool get _isRemoteAudioUrl {
    final raw = widget.audioUrl.trim();
    if (raw.isEmpty || AppConfig.isLocalFilePath(raw)) return false;
    return raw.startsWith('http://') ||
        raw.startsWith('https://') ||
        raw.startsWith('/api/') ||
        raw.startsWith('/media/') ||
        raw.startsWith('/uploads/');
  }

  void _syncCacheImmediate() {
    if (widget.audioUrl.isEmpty) return;
    if (kIsWeb || !_isRemoteAudioUrl) {
      _isCached = true;
      _isDownloading = false;
      return;
    }
    final syncFile = MediaCacheManager.instance.getCachedFileSync(
      widget.audioUrl,
    );
    if (syncFile != null) {
      _isCached = true;
      _isDownloading = false;
    }
  }

  @override
  void dispose() {
    _detachProgressListener();
    _playbackService.removeListener(_onPlaybackUpdate);
    super.dispose();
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

  Future<void> _checkCacheStatus() async {
    final checkedUrl = widget.audioUrl;
    if (checkedUrl.isEmpty) return;

    if (kIsWeb || !_isRemoteAudioUrl) {
      if (mounted && widget.audioUrl == checkedUrl) {
        setState(() {
          _isCached = true;
          _isDownloading = false;
        });
      }
      return;
    }

    final cached = await MediaCacheManager.instance.getCachedFile(checkedUrl);
    if (!mounted || widget.audioUrl != checkedUrl) return;
    if (cached != null && await cached.exists()) {
      if (mounted && widget.audioUrl == checkedUrl) {
        setState(() {
          _isCached = true;
          _isDownloading = false;
        });
      }
      return;
    }

    if (MediaCacheManager.instance.isDownloading(checkedUrl)) {
      _progressNotifier = MediaCacheManager.instance.getProgressNotifier(checkedUrl);
      _progressNotifier?.addListener(_onDownloadProgress);
      if (mounted && widget.audioUrl == checkedUrl) {
        setState(() {
          _isCached = false;
          _isDownloading = true;
          _downloadProgress = _progressNotifier?.value ?? 0.0;
        });
      }
      return;
    }

    final autoDownload =
        !MediaCacheManager.instance.wasCancelledByUser(checkedUrl) &&
            MediaCacheManager.instance.shouldAutoDownload(
              messageType: (widget.title != null && widget.title!.isNotEmpty)
                  ? 'audio'
                  : 'voice',
              fileSize: widget.fileSize,
              chatType: widget.chatType,
            );

    if (autoDownload) {
      _startDownload();
    } else {
      if (mounted && widget.audioUrl == checkedUrl) {
        setState(() {
          _isCached = false;
          _isDownloading = false;
        });
      }
    }
  }

  Future<void> _startDownload() async {
    if (_isDownloading) return;
    final startedUrl = widget.audioUrl;
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
    });

    _detachProgressListener();
    _progressNotifier = MediaCacheManager.instance.getProgressNotifier(startedUrl);
    _progressNotifier?.addListener(_onDownloadProgress);

    final file = await MediaCacheManager.instance.downloadFile(startedUrl);
    if (!mounted || widget.audioUrl != startedUrl) return;

    _detachProgressListener();
    setState(() {
      _isDownloading = false;
      _isCached = (file != null);
    });
  }

  void _cancelDownload() {
    MediaCacheManager.instance.cancelDownload(widget.audioUrl);
    _detachProgressListener();
    if (mounted) {
      setState(() {
        _isDownloading = false;
      });
    }
  }

  void _onPlaybackUpdate() {
    if (!mounted) return;
    final isNowActive = _playbackService.activeMessageId == widget.messageId;
    if (isNowActive) {
      _wasActive = true;
      if (!_hasBeenPlayedLocally && _playbackService.isPlaying) {
        _hasBeenPlayedLocally = true;
      }
      setState(() {});
    } else if (_wasActive) {
      _wasActive = false;
      setState(() {});
    }
  }

  bool get _isThisPlaying =>
      _playbackService.activeMessageId == widget.messageId && _playbackService.isPlaying;

  bool get _isThisActive => _playbackService.activeMessageId == widget.messageId;

  Duration get _effectiveDuration {
    if (_isThisActive && _playbackService.duration > Duration.zero) {
      return _playbackService.duration;
    }
    return widget.duration ?? Duration.zero;
  }

  Duration get _effectivePosition {
    if (_isThisActive) {
      return _playbackService.position;
    }
    return Duration.zero;
  }

  double get _effectiveProgress {
    final dur = _effectiveDuration.inMilliseconds;
    if (dur <= 0) return 0.0;
    return (_effectivePosition.inMilliseconds / dur).clamp(0.0, 1.0);
  }

  void _handlePlayPause() {
    if (_isThisPlaying) {
      _playbackService.pauseVoice();
      return;
    } else if (_isThisActive) {
      _playbackService.resumeVoice();
      return;
    }

    if (!_isCached) {
      if (_isDownloading) {
        _cancelDownload();
      } else {
        _startDownload();
      }
      return;
    }

    MediaPlaybackCoordinator.instance.startPlayback(
      track: PlaybackTrack(
        messageId: widget.messageId,
        chatId: widget.chatId ?? '',
        chatType: widget.chatType ?? 'private',
        mediaType: 'voice',
        mediaUrl: widget.audioUrl,
        senderName: widget.senderName,
        chatTitle: widget.chatTitle ?? widget.senderName,
        duration: widget.duration,
        waveform: widget.waveform,
        isMe: widget.isMe,
      ),
    );
  }

  void _handleWaveformTap(double localDx, double totalWidth) {
    if (!_isCached) {
      _startDownload();
      return;
    }
    if (totalWidth <= 0) return;
    final fraction = (localDx / totalWidth).clamp(0.0, 1.0);
    final targetMs = (fraction * _effectiveDuration.inMilliseconds).round();

    if (!_isThisActive) {
      MediaPlaybackCoordinator.instance.startPlayback(
        track: PlaybackTrack(
          messageId: widget.messageId,
          chatId: widget.chatId ?? '',
          chatType: widget.chatType ?? 'private',
          mediaType: 'voice',
          mediaUrl: widget.audioUrl,
          senderName: widget.senderName,
          chatTitle: widget.chatTitle ?? widget.senderName,
          duration: widget.duration,
          waveform: widget.waveform,
          isMe: widget.isMe,
        ),
      ).then((_) {
        _playbackService.seekVoice(Duration(milliseconds: targetMs));
      });
    } else {
      _playbackService.seekVoice(Duration(milliseconds: targetMs));
    }
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(1, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  List<int> _getEffectiveWaveform() {
    if (widget.waveform != null && widget.waveform!.isNotEmpty) {
      return widget.waveform!;
    }
    // Generate deterministic waveform based on messageId
    final hash = widget.messageId.hashCode;
    return List.generate(36, (i) {
      final val = ((math.sin(i * 0.45 + hash) * 12) + 16).round();
      return val.clamp(4, 30);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = themeExt?.palette.primary ?? theme.colorScheme.primary;

    // Outgoing bubble styling vs incoming bubble styling
    final playedColor = widget.isMe
        ? (themeExt?.palette.chatBubbleOutgoingText ?? Colors.white)
        : (themeExt?.palette.voiceWaveformActive ?? primaryColor);
    final unplayedColor = widget.isMe
        ? (themeExt?.palette.chatBubbleOutgoingSubtext ?? Colors.white.withValues(alpha: 0.4))
        : (themeExt?.palette.voiceWaveformInactive ?? (isDark ? Colors.white24 : Colors.black26));

    final btnColor = widget.isMe
        ? (themeExt?.palette.chatBubbleOutgoingText ?? Colors.white)
        : (themeExt?.palette.voicePlayButton ?? primaryColor);

    final duration = _effectiveDuration;
    final position = _effectivePosition;
    final progress = _effectiveProgress;
    final waveform = _getEffectiveWaveform();

    final durationText = _isThisActive && _isThisPlaying
        ? _formatDuration(position)
        : (duration > Duration.zero ? _formatDuration(duration) : '0:00');

    final bool showUnplayedDot =
        !widget.isMe && !widget.isListened && !_hasBeenPlayedLocally && !_isThisActive;

    final bool reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bool isUploading = widget.sendStatus != 1 &&
        (widget.localId ?? widget.messageId).isNotEmpty;
    final bool showTranscribeBtn = widget.onTranscribeTap != null &&
        widget.audioUrl.trim().isNotEmpty &&
        widget.sendStatus == 1;

    Widget maybeSwitch({
      required Widget child,
      required Duration duration,
      double beginScale = 1.0,
    }) {
      if (reduced) return child;
      return AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (c, anim) => beginScale < 1.0
            ? ScaleTransition(
                scale: Tween<double>(begin: beginScale, end: 1.0).animate(anim),
                child: FadeTransition(opacity: anim, child: c),
              )
            : FadeTransition(opacity: anim, child: c),
        child: child,
      );
    }

    return Container(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 1. Play / Pause Button OR inline upload radial indicator
              //    (fixed 44x44 slot with smooth crossfade so upload completion never pops)
              SizedBox(
                width: 44,
                height: 44,
                child: maybeSwitch(
                  duration: const Duration(milliseconds: 180),
                  beginScale: 0.84,
                  child: isUploading
                      ? ValueListenableBuilder<OutgoingUploadProgress>(
                          key: const ValueKey<String>('voice_btn_upload'),
                          valueListenable:
                              MediaSendCoordinator.instance.progressFor(
                            widget.localId ?? widget.messageId,
                            chatId: widget.chatId,
                            totalBytes: widget.fileSize,
                            sendStatus: widget.sendStatus,
                          ),
                          builder: (context, progress, _) {
                            final effId = widget.localId ?? widget.messageId;
                            return TheavRadialUploadIndicator(
                              progress: progress,
                              size: 44,
                              badgeColor: widget.isMe
                                  ? Colors.white.withValues(alpha: 0.22)
                                  : btnColor.withValues(alpha: 0.18),
                              strokeColor:
                                  widget.isMe ? Colors.white : btnColor,
                              onCancel: widget.onCancelUpload ??
                                  () => MediaSendCoordinator.instance
                                      .cancelUpload(effId),
                              onRetry: widget.onRetry ??
                                  () => MediaSendCoordinator.instance
                                      .retryMessage(effId),
                            );
                          },
                        )
                      : MetaData(
                          key: const ValueKey<String>('voice_btn_play'),
                          metaData: kNoDoubleTapReactionMeta,
                          behavior: HitTestBehavior.translucent,
                          child: GestureDetector(
                            onTap: _handlePlayPause,
                            child: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: widget.isMe
                                    ? Colors.white.withValues(alpha: 0.22)
                                    : btnColor.withValues(alpha: 0.15),
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: _buildButtonIcon(btnColor),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),

              // 2. Waveform & Controls
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.title != null && widget.title!.isNotEmpty) ...[
                      Text(
                        widget.title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: widget.isMe
                              ? (themeExt?.palette.chatBubbleOutgoingText ?? Colors.white)
                              : theme.textTheme.bodyMedium?.color,
                        ),
                      ),
                      const SizedBox(height: 3),
                    ],
                    // Waveform Scrubber
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (details) =>
                              _handleWaveformTap(details.localPosition.dx, width),
                          onHorizontalDragUpdate: (details) =>
                              _handleWaveformTap(details.localPosition.dx, width),
                          child: SizedBox(
                            width: width,
                            height: 26,
                            child: CustomPaint(
                              painter: _WaveformScrubberPainter(
                                waveform: waveform,
                                progress: progress,
                                playedColor: playedColor,
                                unplayedColor: unplayedColor,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 4),

                    // Duration, Unplayed Dot, Transcribe, and Speed Button Row.
                    // Fixed 22px height guarantees ZERO vertical bubble jump when
                    // the →A button smoothly fades in after upload finishes.
                    SizedBox(
                      height: 22,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Unplayed Blue Dot
                          if (showUnplayedDot) ...[
                            Container(
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.only(right: 5),
                              decoration: BoxDecoration(
                                color: primaryColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],

                          // Duration text
                          Text(
                            durationText,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: widget.isMe
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : theme.textTheme.bodySmall?.color,
                            ),
                          ),
                          const Spacer(),

                          // Voice-to-Text (→A / collapse v) button — smooth scale+fade
                          // entrance on upload completion with zero bubble resize.
                          maybeSwitch(
                            duration: const Duration(milliseconds: 220),
                            beginScale: 0.76,
                            child: showTranscribeBtn
                                ? Padding(
                                    key: const ValueKey<String>(
                                      'voice_transcribe_slot_visible',
                                    ),
                                    padding: EdgeInsets.only(
                                      right: _isThisActive ? 6 : 0,
                                    ),
                                    child: () {
                                      final bool hasTranscript =
                                          widget.transcriptText != null &&
                                              widget.transcriptText!.isNotEmpty;
                                      final bool isTranscriptOpen =
                                          hasTranscript && _transcriptExpanded;
                                      final fgColor = widget.isMe
                                          ? Colors.white
                                          : primaryColor;
                                      return MetaData(
                                        metaData: kNoDoubleTapReactionMeta,
                                        behavior: HitTestBehavior.translucent,
                                        child: Semantics(
                                          button: true,
                                          toggled: isTranscriptOpen,
                                          label: isTranscriptOpen
                                              ? 'Скрыть расшифровку'
                                              : 'Расшифровать',
                                          child: MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              key: const ValueKey<String>(
                                                'voice_transcribe_toggle',
                                              ),
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () {
                                                HapticFeedback.selectionClick();
                                                if (hasTranscript) {
                                                  setState(
                                                    () => _transcriptExpanded =
                                                        !_transcriptExpanded,
                                                  );
                                                } else if (!widget
                                                    .isTranscribing) {
                                                  widget.onTranscribeTap
                                                      ?.call();
                                                }
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: widget.isMe
                                                      ? Colors.white.withValues(
                                                          alpha: 0.2,
                                                        )
                                                      : (isDark
                                                          ? Colors.white12
                                                          : Colors.black
                                                              .withValues(
                                                              alpha: 0.08,
                                                            )),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child:
                                                    TheavTranscribePillContent(
                                                  isExpanded: isTranscriptOpen,
                                                  isTranscribing:
                                                      widget.isTranscribing,
                                                  foregroundColor: fgColor,
                                                  fontSize: 10.5,
                                                  iconSize: 13.5,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }(),
                                  )
                                : const SizedBox.shrink(
                                    key: ValueKey<String>(
                                      'voice_transcribe_slot_hidden',
                                    ),
                                  ),
                          ),

                          // Playback Speed Toggle Pill (1X / 1.5X / 2X)
                          maybeSwitch(
                            duration: const Duration(milliseconds: 180),
                            beginScale: 0.8,
                            child: _isThisActive
                                ? MetaData(
                                    key: const ValueKey<String>(
                                      'voice_speed_pill_visible',
                                    ),
                                    metaData: kNoDoubleTapReactionMeta,
                                    behavior: HitTestBehavior.translucent,
                                    child: GestureDetector(
                                      onTap:
                                          _playbackService.cyclePlaybackSpeed,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: widget.isMe
                                              ? Colors.white
                                                  .withValues(alpha: 0.2)
                                              : (isDark
                                                  ? Colors.white12
                                                  : Colors.black.withValues(
                                                      alpha: 0.08,
                                                    )),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${_playbackService.playbackSpeed.toString().replaceAll('.0', '')}X',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: widget.isMe
                                                ? Colors.white
                                                : primaryColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(
                                    key: ValueKey<String>(
                                      'voice_speed_pill_hidden',
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Collapsible voice transcription (smoothly morphs skeleton -> transcript)
          TheavBubbleAnimatedSize(
            alignment: Alignment.topLeft,
            child: (widget.isTranscribing ||
                    (widget.transcriptText != null &&
                        widget.transcriptText!.isNotEmpty &&
                        _transcriptExpanded))
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      Divider(
                        height: 1,
                        thickness: 0.6,
                        color: (widget.isMe
                                ? Colors.white
                                : (theme.textTheme.bodyMedium?.color ??
                                    Colors.black))
                            .withValues(alpha: 0.16),
                      ),
                      const SizedBox(height: 6),
                      () {
                        final crossfade =
                            TheavBubbleMotion.crossfadeDuration(context);
                        final Widget inner = widget.isTranscribing
                            ? Padding(
                                key: const ValueKey<String>(
                                  'voice_transcript_skeleton',
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2.0),
                                child: TheavBubbleTextSkeleton(
                                  tintColor: widget.isMe
                                      ? Colors.white
                                      : (themeExt?.palette
                                              .chatBubbleIncomingText ??
                                          theme.textTheme.bodyMedium?.color ??
                                          Colors.black87),
                                  lineCount: 2,
                                  semanticLabel: 'Расшифровка...',
                                ),
                              )
                            : Column(
                                key: ValueKey<String>(
                                  'voice_transcript_${widget.transcriptText.hashCode}_${widget.transcriptLanguage ?? ''}',
                                ),
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.transcriptText!,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      height: 1.32,
                                      color: widget.isMe
                                          ? (themeExt?.palette
                                                  .chatBubbleOutgoingText ??
                                              Colors.white)
                                          : (themeExt?.palette
                                                  .chatBubbleIncomingText ??
                                              theme.textTheme.bodyMedium?.color),
                                    ),
                                  ),
                                  if (widget.onRetranscribeLanguage != null) ...[
                                    const SizedBox(height: 6),
                                    _buildTranscriptLangChip(
                                      context,
                                      fgColor: widget.isMe
                                          ? (themeExt?.palette
                                                  .chatBubbleOutgoingText ??
                                              Colors.white)
                                          : (themeExt?.palette
                                                  .chatBubbleIncomingText ??
                                              theme.textTheme.bodyMedium?.color ??
                                              Colors.black87),
                                    ),
                                  ],
                                ],
                              );
                        if (crossfade == Duration.zero) return inner;
                        return AnimatedSwitcher(
                          duration: crossfade,
                          switchInCurve: TheavBubbleMotion.crossfadeCurve,
                          switchOutCurve: TheavBubbleMotion.crossfadeCurve,
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                            alignment: Alignment.topLeft,
                            children: [
                              ...previousChildren,
                              if (currentChild != null) currentChild,
                            ],
                          ),
                          child: inner,
                        );
                      }(),
                    ],
                  )
                : const SizedBox.shrink(),
          ),

          // Time and Status pill row
          if (widget.timeText != null && widget.timeText!.isNotEmpty)
            Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 2, right: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.timeText!,
                      style: TextStyle(
                        fontSize: 11,
                        color: widget.isMe
                            ? Colors.white.withValues(alpha: 0.7)
                            : (isDark ? Colors.white54 : Colors.black45),
                      ),
                    ),
                    if (widget.isMe) ...[
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: Center(
                          child: maybeSwitch(
                            duration: const Duration(milliseconds: 180),
                            child: widget.sendStatus == 0
                                ? const TheavPendingClockIcon(
                                    key: ValueKey<String>('voice_status_pending'),
                                    color: Colors.white70,
                                  )
                                : widget.sendStatus == 2
                                    ? GestureDetector(
                                        key: const ValueKey<String>(
                                          'voice_status_failed',
                                        ),
                                        onTap: widget.onRetry,
                                        child: const iconoir.WarningCircle(
                                          width: 13,
                                          height: 13,
                                          color: Colors.redAccent,
                                        ),
                                      )
                                    : MessageStatusWidget(
                                        key: ValueKey<String>(
                                          'voice_status_sent_${widget.isRead}',
                                        ),
                                        isRead: widget.isRead,
                                        isOutgoing: widget.isMe,
                                        colorOverride: Colors.white
                                            .withValues(alpha: 0.7),
                                      ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTranscriptLangChip(
    BuildContext context, {
    required Color fgColor,
  }) {
    final normLang = normalizeSttLangCode(widget.transcriptLanguage ?? '');
    final isRu = Localizations.localeOf(context).languageCode.startsWith('ru');
    final chipLabel = normLang.isNotEmpty
        ? normLang.toUpperCase()
        : (isRu ? 'ЯЗЫК' : 'LANG');
    final Color chipSurfaceColor = fgColor.withValues(alpha: 0.14);
    final Color chipBorderColor = fgColor.withValues(alpha: 0.18);
    const double chipRadius = 11.0;

    // Bare chip inner content (no container box) so the single-entity morphing
    // surface itself IS the pill's background from t=0 -> t=1 (zero double box).
    Widget buildChipContent(String label) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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

    return Builder(
      builder: (chipCtx) => MetaData(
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
                key: const ValueKey<String>('voice_transcript_lang_chip'),
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  if (_isLangMenuOpening || _isLangMenuOpen) return;
                  _isLangMenuOpening = true;
                  HapticFeedback.selectionClick();
                  setState(() => _isLangMenuOpen = true);
                  final settings = SettingsService();
                  final uiLocale = Localizations.localeOf(chipCtx).languageCode;
                  String displayLabel = chipLabel;
                  bool handledEarly = false;
                  Future<void> triggerRetranscribe(String code) async {
                    if (handledEarly || code.isEmpty || !mounted) return;
                    handledEarly = true;
                    await widget.onRetranscribeLanguage?.call(code);
                  }
                  String? chosen;
                  try {
                    chosen = await showSttLanguagePickerSheet(
                      chipCtx,
                      currentLangCode: normLang,
                      installedPackIds:
                          OnDeviceSttModelManager.instance.installedPackIds,
                      preferredLangs: settings
                          .effectiveDoNotTranslateLanguages(uiLocale)
                          .toList(),
                      isOnDeviceMode: settings.isOnDeviceSttEnabled,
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
                        if (selected != null && selected.isNotEmpty) {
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
                  if (chosen != null && chosen.isNotEmpty && mounted) {
                    await triggerRetranscribe(chosen);
                  }
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: chipSurfaceColor,
                    borderRadius: BorderRadius.circular(chipRadius),
                    border: Border.all(color: chipBorderColor, width: 0.6),
                  ),
                  child: buildChipContent(chipLabel),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildButtonIcon(Color primaryColor) {
    final color = widget.isMe ? Colors.white : primaryColor;

    if (_isThisActive) {
      final icon = Icon(
        _isThisPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        size: 28,
        color: color,
      );
      if (_isDownloading) {
        if (_downloadProgress > 0.05) {
          return Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  value: _downloadProgress,
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
              icon,
            ],
          );
        }
        return TheavShimmerPulse(active: true, child: icon);
      }
      return icon;
    }

    if (_isDownloading) {
      if (_downloadProgress > 0.05) {
        return Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                value: _downloadProgress,
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
            Icon(
              Icons.close_rounded,
              size: 16,
              color: color,
            ),
          ],
        );
      }
      return TheavShimmerPulse(
        active: true,
        child: Icon(
          Icons.close_rounded,
          size: 20,
          color: color,
        ),
      );
    }

    if (!_isCached) {
      return Icon(
        Icons.arrow_downward_rounded,
        size: 24,
        color: color,
      );
    }

    return Icon(
      _isThisPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      size: 28,
      color: color,
    );
  }
}

class _WaveformScrubberPainter extends CustomPainter {
  final List<int> waveform;
  final double progress;
  final Color playedColor;
  final Color unplayedColor;

  _WaveformScrubberPainter({
    required this.waveform,
    required this.progress,
    required this.playedColor,
    required this.unplayedColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (waveform.isEmpty || size.width <= 0) return;

    final playedPaint = Paint()
      ..color = playedColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;

    final unplayedPaint = Paint()
      ..color = unplayedColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;

    final maxVal = waveform.fold<int>(0, math.max);
    final double normalizer = maxVal > 31 ? maxVal.toDouble() : 31.0;

    // Theaver density: ~3.6px per bar (2.2px bar + ~1.4px spacing)
    const double barStep = 3.6;
    final int barCount = math.max(1, (size.width / barStep).floor());
    final double gap = size.width / barCount;
    final centerY = size.height / 2;
    final progressX = progress * size.width;

    for (int i = 0; i < barCount; i++) {
      final x = (i * gap) + (gap / 2);
      final double sample;
      if (waveform.length == barCount) {
        sample = waveform[i].toDouble();
      } else {
        final double srcPos = (i / (barCount - 1).clamp(1, barCount)) * (waveform.length - 1);
        final int idx0 = srcPos.floor().clamp(0, waveform.length - 1);
        final int idx1 = srcPos.ceil().clamp(0, waveform.length - 1);
        final double t = srcPos - idx0;
        sample = waveform[idx0] * (1.0 - t) + waveform[idx1] * t;
      }

      final heightRatio = (sample / normalizer).clamp(0.12, 1.0);
      final barHeight = math.max(3.0, heightRatio * size.height * 0.95);

      final paint = (x <= progressX) ? playedPaint : unplayedPaint;
      canvas.drawLine(
        Offset(x, centerY - barHeight / 2),
        Offset(x, centerY + barHeight / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformScrubberPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.playedColor != playedColor ||
        oldDelegate.unplayedColor != unplayedColor ||
        oldDelegate.waveform != waveform;
  }
}
