import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:path/path.dart' as p;

import '../../config/app_config.dart';
import '../../models/theav_theme.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_playback_coordinator.dart';
import '../../services/media_send_coordinator.dart';
import '../../services/voice_playback_service.dart';
import 'message_status_widget.dart';
import 'theav_upload_progress.dart';

/// Telegram-style music/audio track widget with optional embedded cover art,
/// artist/title metadata, live playback progress + seekbar, and upload/download status.
///
/// Works both as a standalone single audio bubble and as a compact stacked row
/// inside [GroupedAudioBubble].
class AudioMessageWidget extends StatefulWidget {
  final String messageId;
  final String? localId;
  final String audioUrl;
  final String? fileName;
  final String? title;
  final String? artist;
  final String? albumName;
  final String? thumbUrl;
  final String? thumbBase64;
  final String? codec;
  final int? bitrate;
  final Duration? duration;
  final int? fileSize;
  final bool isMe;
  final bool isRead;
  final int sendStatus;
  final String? timeText;
  final String? chatId;
  final String? chatType;
  final String? chatTitle;
  final String? senderId;
  final String? senderName;
  final bool isCompactRow;
  final VoidCallback? onPlayTap;
  final VoidCallback? onCancelUpload;
  final VoidCallback? onRetry;

  const AudioMessageWidget({
    super.key,
    required this.messageId,
    this.localId,
    required this.audioUrl,
    this.fileName,
    this.title,
    this.artist,
    this.albumName,
    this.thumbUrl,
    this.thumbBase64,
    this.codec,
    this.bitrate,
    this.duration,
    this.fileSize,
    required this.isMe,
    this.isRead = false,
    this.sendStatus = 1,
    this.timeText,
    this.chatId,
    this.chatType,
    this.chatTitle,
    this.senderId,
    this.senderName,
    this.isCompactRow = false,
    this.onPlayTap,
    this.onCancelUpload,
    this.onRetry,
  });

  @override
  State<AudioMessageWidget> createState() => _AudioMessageWidgetState();
}

class _AudioMessageWidgetState extends State<AudioMessageWidget> {
  final VoicePlaybackService _playback = VoicePlaybackService();
  Uint8List? _decodedThumbBytes;
  double? _dragFraction;

  bool get _isUploadingOrFailed => widget.sendStatus != 1;

  bool get _isThisTrackActive {
    final activeId = _playback.activeMessageId;
    if (activeId == null || activeId.isEmpty) return false;
    return activeId == widget.messageId ||
        (widget.localId != null &&
            widget.localId!.isNotEmpty &&
            activeId == widget.localId);
  }

  @override
  void initState() {
    super.initState();
    _playback.addListener(_onPlaybackChanged);
    _decodeBase64Thumb();
  }

  @override
  void didUpdateWidget(covariant AudioMessageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thumbBase64 != widget.thumbBase64) {
      _decodeBase64Thumb();
    }
  }

  @override
  void dispose() {
    _playback.removeListener(_onPlaybackChanged);
    super.dispose();
  }

  void _onPlaybackChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _decodeBase64Thumb() {
    final raw = widget.thumbBase64?.trim() ?? '';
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

  String _resolvedTitle() {
    final t = widget.title?.trim() ?? '';
    if (t.isNotEmpty) return t;
    final fn = widget.fileName?.trim() ?? '';
    if (fn.isNotEmpty) {
      final stem = p.basenameWithoutExtension(fn);
      return stem.isNotEmpty ? stem : fn;
    }
    return 'Аудиозапись';
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _resolvedSubtitle(bool isActive, Duration pos, Duration total) {
    if (isActive && total.inMilliseconds > 0) {
      return '${_formatDuration(pos)} / ${_formatDuration(total)}';
    }
    final parts = <String>[];
    final artist = widget.artist?.trim() ?? '';
    if (artist.isNotEmpty) {
      parts.add(artist);
    }
    final dur = widget.duration;
    if (dur != null && dur.inSeconds > 0) {
      parts.add(_formatDuration(dur));
    }
    final size = widget.fileSize ?? 0;
    if (size > 0) {
      parts.add(MediaCacheManager.formatBytes(size));
    }
    if (parts.isEmpty) {
      final codec = widget.codec?.trim().toUpperCase() ?? '';
      if (codec.isNotEmpty) parts.add(codec);
    }
    return parts.isNotEmpty ? parts.join(' • ') : 'Аудио';
  }

  Future<void> _handlePlayPause() async {
    if (_isUploadingOrFailed) return;
    if (_isThisTrackActive) {
      await _playback.togglePlayPause();
      return;
    }
    if (widget.onPlayTap != null) {
      widget.onPlayTap!();
      return;
    }
    final track = PlaybackTrack(
      messageId: widget.messageId,
      chatId: widget.chatId ?? '',
      chatType: widget.chatType ?? 'private',
      mediaType: 'audio',
      mediaUrl: widget.audioUrl,
      senderId: widget.senderId,
      senderName: widget.senderName,
      chatTitle: widget.chatTitle,
      title: _resolvedTitle(),
      artist: widget.artist,
      coverUrl: widget.thumbUrl,
      duration: widget.duration,
      isMe: widget.isMe,
    );
    await MediaPlaybackCoordinator.instance.startPlayback(track: track);
  }

  Widget _buildLeadingControl(
    BuildContext context,
    bool isActive,
    bool isPlaying,
    Color accentColor,
    Color onAccentColor,
  ) {
    if (_isUploadingOrFailed) {
      final lid = widget.localId;
      if (lid != null && lid.isNotEmpty) {
        return ValueListenableBuilder<OutgoingUploadProgress>(
          valueListenable: MediaSendCoordinator.instance.progressFor(
            lid,
            totalBytes: widget.fileSize ?? 0,
            sendStatus: widget.sendStatus,
          ),
          builder: (context, progress, _) => TheavRadialUploadIndicator(
            progress: progress,
            size: 44,
            onCancel: widget.onCancelUpload ??
                () => MediaSendCoordinator.instance.cancelUpload(lid),
            onRetry: widget.onRetry ??
                () => MediaSendCoordinator.instance.retryMessage(lid),
          ),
        );
      }
      return TheavRadialUploadIndicator(
        progress: OutgoingUploadProgress(
          localId: '',
          chatId: widget.chatId ?? '',
          sentBytes: 0,
          totalBytes: widget.fileSize ?? 0,
          fraction: 0.0,
          phase: widget.sendStatus == 2
              ? OutgoingUploadPhase.failed
              : OutgoingUploadPhase.uploading,
        ),
        size: 44,
        onCancel: widget.onCancelUpload,
        onRetry: widget.onRetry,
      );
    }

    final resolvedThumbUrl = (widget.thumbUrl != null &&
            widget.thumbUrl!.trim().isNotEmpty)
        ? (AppConfig.resolveMediaUrl(widget.thumbUrl!) ?? widget.thumbUrl!)
        : null;
    final hasCover =
        (resolvedThumbUrl != null && resolvedThumbUrl.isNotEmpty) ||
            _decodedThumbBytes != null;

    final Widget iconWidget = isActive && isPlaying
        ? iconoir.Pause(
            width: 20,
            height: 20,
            color: hasCover ? Colors.white : onAccentColor,
          )
        : iconoir.Play(
            width: 20,
            height: 20,
            color: hasCover ? Colors.white : onAccentColor,
          );

    return GestureDetector(
      onTap: _handlePlayPause,
      child: SizedBox(
        width: 44,
        height: 44,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(hasCover ? 10 : 22),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasCover) ...[
                if (_decodedThumbBytes != null)
                  Image.memory(
                    _decodedThumbBytes!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                if (resolvedThumbUrl != null && resolvedThumbUrl.isNotEmpty)
                  RemoteVideoThumbnailImage(
                    thumbUrl: resolvedThumbUrl,
                    cacheWidth: 160,
                  ),
                Container(
                  color: Colors.black.withValues(alpha: 0.42),
                ),
              ] else
                Container(
                  color: accentColor,
                ),
              Center(child: iconWidget),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.extension<TheavThemeExtension>()?.palette;
    final Color onBubble = widget.isMe
        ? (palette?.chatBubbleOutgoingText ?? theme.colorScheme.onPrimary)
        : (palette?.chatBubbleIncomingText ??
            theme.colorScheme.onSecondaryContainer);
    final Color primaryAccent = widget.isMe
        ? onBubble.withValues(alpha: 0.22)
        : (palette?.primary ?? theme.colorScheme.primary);
    final Color onAccent = widget.isMe
        ? onBubble
        : theme.colorScheme.onPrimary;

    final bool isActive = _isThisTrackActive;
    final bool isPlaying = isActive && _playback.isPlaying;
    final Duration totalDur = (isActive && _playback.duration.inMilliseconds > 0)
        ? _playback.duration
        : (widget.duration ?? Duration.zero);
    final Duration currentPos = isActive ? _playback.position : Duration.zero;
    final double rawFraction = (isActive && totalDur.inMilliseconds > 0)
        ? (currentPos.inMilliseconds / totalDur.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final double effectiveFraction = _dragFraction ?? rawFraction;

    final String titleText = _resolvedTitle();
    final String subtitleText = _resolvedSubtitle(isActive, currentPos, totalDur);

    final Widget content = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _buildLeadingControl(
          context,
          isActive,
          isPlaying,
          primaryAccent,
          onAccent,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                titleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: onBubble,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              if (isActive && totalDur.inMilliseconds > 0) ...[
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5.0,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 10.0,
                    ),
                    activeTrackColor: widget.isMe
                        ? onBubble
                        : (palette?.primary ?? theme.colorScheme.primary),
                    inactiveTrackColor: onBubble.withValues(alpha: 0.24),
                    thumbColor: widget.isMe
                        ? onBubble
                        : (palette?.primary ?? theme.colorScheme.primary),
                  ),
                  child: SizedBox(
                    height: 16,
                    child: Slider(
                      value: effectiveFraction,
                      onChanged: (v) {
                        setState(() => _dragFraction = v);
                      },
                      onChangeEnd: (v) {
                        setState(() => _dragFraction = null);
                        final targetMs =
                            (totalDur.inMilliseconds * v).round();
                        unawaited(
                          _playback.seekVoice(
                            Duration(milliseconds: targetMs),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: onBubble.withValues(alpha: 0.72),
                        fontSize: 12,
                        height: 1.2,
                      ),
                    ),
                  ),
                  if (!widget.isCompactRow &&
                      widget.timeText != null &&
                      widget.timeText!.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      widget.timeText!,
                      style: TextStyle(
                        color: onBubble.withValues(alpha: 0.68),
                        fontSize: 11,
                      ),
                    ),
                    if (widget.isMe) ...[
                      const SizedBox(width: 3),
                      MessageStatusWidget(
                        isRead: widget.isRead,
                        isOutgoing: true,
                        colorOverride: onBubble,
                      ),
                    ],
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );

    if (widget.isCompactRow) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handlePlayPause,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: content,
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _handlePlayPause,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 290),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: content,
        ),
      ),
    );
  }
}
