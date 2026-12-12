import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:just_audio/just_audio.dart';
import 'package:photo_view/photo_view.dart';

import '../../config/app_config.dart';
import '../../services/auth_service.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/chat_service.dart';
import '../../services/database/app_database.dart';
import '../../services/dm_parity_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/screen_protection_service.dart';
import 'inline_video_player.dart';

/// Renders sealed, active-countdown, or burned state for view-once and TTL media.
class ViewOnceMediaWidget extends StatefulWidget {
  final Message message;
  final bool isMe;
  final bool isSavedChat;
  final Color textColor;
  final Color subtextColor;
  final Color accentColor;
  final Future<Map<String, dynamic>> Function()? onConsumeViewOnce;

  const ViewOnceMediaWidget({
    super.key,
    required this.message,
    required this.isMe,
    this.isSavedChat = false,
    required this.textColor,
    required this.subtextColor,
    required this.accentColor,
    this.onConsumeViewOnce,
  });

  @override
  State<ViewOnceMediaWidget> createState() => _ViewOnceMediaWidgetState();
}

class _ViewOnceMediaWidgetState extends State<ViewOnceMediaWidget> {
  bool _opening = false;
  Timer? _countdownTimer;
  int _remainingSeconds = 0;

  @override
  void initState() {
    super.initState();
    _syncExpiryTimer();
  }

  @override
  void didUpdateWidget(covariant ViewOnceMediaWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.expiresAt != widget.message.expiresAt ||
        oldWidget.message.viewedAt != widget.message.viewedAt ||
        oldWidget.message.isBurned != widget.message.isBurned) {
      _syncExpiryTimer();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _syncExpiryTimer() {
    _countdownTimer?.cancel();
    final expRaw = widget.message.expiresAt;
    if (expRaw == null || expRaw.isEmpty) {
      _remainingSeconds = 0;
      return;
    }
    final exp = DateTime.tryParse(expRaw);
    if (exp == null) {
      _remainingSeconds = 0;
      return;
    }
    final diff = exp.difference(DateTime.now().toUtc()).inSeconds;
    _remainingSeconds = diff > 0 ? diff : 0;
    if (_remainingSeconds > 0 && mounted) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final left = exp.difference(DateTime.now().toUtc()).inSeconds;
        setState(() {
          _remainingSeconds = left > 0 ? left : 0;
        });
        if (left <= 0) {
          _countdownTimer?.cancel();
        }
      });
    }
  }

  bool get _isBurnedNow {
    final msg = widget.message;
    if (msg.isBurned) return true;
    if (msg.isViewOnce && msg.viewedAt != null && msg.viewedAt!.isNotEmpty) {
      return true;
    }
    if (msg.expiresAt != null && msg.expiresAt!.isNotEmpty) {
      final exp = DateTime.tryParse(msg.expiresAt!);
      if (exp != null && !exp.isAfter(DateTime.now().toUtc())) {
        return true;
      }
    }
    // Backend intentionally seals unconsumed view-once and TTL media
    // (`file_url: ""`) until `POST /consume-view-once` returns `view_url`.
    final bool isUnviewed = msg.viewedAt == null || msg.viewedAt!.isEmpty;
    if ((msg.isViewOnce || msg.ttlSeconds > 0) && isUnviewed) {
      return false;
    }
    // Non-view-once TTL media that has started its countdown (not yet expired)
    // can idempotently re-fetch `view_url` via `onConsumeViewOnce` even if
    // `fileUrl` is empty on the cached/list message.
    if (!msg.isViewOnce && msg.ttlSeconds > 0 && widget.onConsumeViewOnce != null) {
      return false;
    }
    final url = msg.fileUrl?.trim() ?? '';
    return url.isEmpty;
  }

  String _mediaKindLabel() {
    final msgType = widget.message.messageType.toLowerCase();
    if (widget.message.isRound ||
        msgType == 'round' ||
        msgType == 'video_note') {
      return 'Однократное видеосообщение';
    }
    switch (msgType) {
      case 'video':
        return 'Однократное видео';
      case 'voice':
        return 'Однократное голосовое';
      case 'audio':
        return 'Однократное аудио';
      default:
        return 'Однократное фото';
    }
  }

  Future<void> _handleTap() async {
    if (_opening || _isBurnedNow) return;
    final msg = widget.message;
    // Capture the root Navigator and active account epoch BEFORE any await so a
    // parent rebuild/unmount triggered by `message_burned` cannot prevent
    // pushing the viewer, while an account switch/logout aborts cleanly.
    final rootNav = Navigator.of(context, rootNavigator: true);
    final initialEpoch = ChatInstantCache.instance.accountEpoch;
    final initialUserId = AppDatabase.activeUserId;
    final rawUrl = msg.fileUrl?.trim() ?? '';
    final resolvedUrl =
        rawUrl.isNotEmpty ? (AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl) : '';

    final bool isUnviewed = msg.viewedAt == null || msg.viewedAt!.isEmpty;
    if (widget.isMe && !widget.isSavedChat && isUnviewed) {
      GlassToastService().show(
        context,
        msg.isViewOnce
            ? 'Собеседник ещё не открыл это медиа'
            : 'Таймер запустится после открытия получателем',
      );
      return;
    }

    final bool needsConsume = widget.onConsumeViewOnce != null &&
        (isUnviewed ||
            (resolvedUrl.isEmpty && !msg.isViewOnce && msg.ttlSeconds > 0));
    if (!needsConsume && resolvedUrl.isEmpty) {
      GlassToastService().show(context, 'Медиа уже удалено');
      return;
    }

    setState(() => _opening = true);
    try {
      String? activeExpiresAt = msg.expiresAt;
      String effectiveUrl = resolvedUrl;
      if (needsConsume) {
        final res = await widget.onConsumeViewOnce!();
        if (ChatInstantCache.instance.accountEpoch != initialEpoch ||
            AppDatabase.activeUserId != initialUserId) {
          return;
        }
        if (!rootNav.mounted) return;
        final BuildContext toastCtx = mounted ? context : rootNav.context;
        if (res['status_code'] == 410 ||
            (res['success'] != true && res['is_burned'] == true)) {
          if (toastCtx.mounted) {
            GlassToastService().show(toastCtx, 'Срок действия медиа истёк');
          }
          return;
        }
        if (res['success'] != true) {
          final errMsg = res['message']?.toString().trim();
          if (toastCtx.mounted) {
            GlassToastService().showError(
              toastCtx,
              (errMsg != null && errMsg.isNotEmpty)
                  ? errMsg
                  : 'Не удалось открыть медиа',
            );
          }
          return;
        }
        activeExpiresAt = res['expires_at']?.toString() ?? activeExpiresAt;
        final viewUrl = (res['view_url']?.toString() ?? '').trim();
        effectiveUrl = viewUrl.isNotEmpty
            ? (AppConfig.resolveMediaUrl(viewUrl) ?? viewUrl)
            : resolvedUrl;
        if (effectiveUrl.isEmpty) {
          if (toastCtx.mounted) {
            GlassToastService().show(toastCtx, 'Срок действия медиа истёк');
          }
          return;
        }
      }

      if (ChatInstantCache.instance.accountEpoch != initialEpoch ||
          AppDatabase.activeUserId != initialUserId) {
        return;
      }
      if (!rootNav.mounted) return;
      await rootNav.push(
        PageRouteBuilder<void>(
          opaque: false,
          fullscreenDialog: true,
          pageBuilder: (ctx, _, __) => _ViewOnceViewerDialog(
            message: msg,
            mediaUrl: effectiveUrl,
            expiresAtIso: activeExpiresAt,
            initialTtlSeconds: msg.ttlSeconds,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _opening = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final burned = _isBurnedNow;
    final msg = widget.message;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: burned ? null : _handleTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 270),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: widget.textColor.withValues(alpha: burned ? 0.06 : 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.textColor.withValues(alpha: 0.16),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: burned
                    ? widget.subtextColor.withValues(alpha: 0.18)
                    : (widget.isMe
                        ? widget.textColor.withValues(alpha: 0.22)
                        : widget.accentColor.withValues(alpha: 0.18)),
              ),
              alignment: Alignment.center,
              child: burned
                  ? Icon(
                      Icons.local_fire_department_rounded,
                      size: 20,
                      color: widget.subtextColor,
                    )
                  : _opening
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: widget.isMe
                                ? widget.textColor
                                : widget.accentColor,
                          ),
                        )
                      : msg.isViewOnce
                          ? Text(
                              '1',
                              style: TextStyle(
                                color: widget.isMe
                                    ? widget.textColor
                                    : widget.accentColor,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            )
                          : iconoir.Timer(
                              width: 19,
                              height: 19,
                              color: widget.isMe
                                  ? widget.textColor
                                  : widget.accentColor,
                            ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    burned
                        ? 'Медиа исчезло'
                        : (msg.isViewOnce
                            ? _mediaKindLabel()
                            : 'Скроется через ${msg.ttlSeconds} сек'),
                    style: TextStyle(
                      color: burned ? widget.subtextColor : widget.textColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    burned
                        ? 'Просмотр завершён'
                        : (_remainingSeconds > 0
                            ? 'Осталось $_remainingSeconds с'
                            : (msg.isViewOnce
                                ? 'Нажмите для 1 просмотра'
                                : 'Нажмите для просмотра')),
                    style: TextStyle(
                      color: widget.subtextColor,
                      fontSize: 12,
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

/// Self-contained in-memory `StreamAudioSource` for ephemeral view-once/TTL
/// audio playback: streams directly from RAM without touching disk caches or
/// registering with global playback coordinators / OS MediaSession.
// ignore: experimental_member_use
class _InMemoryBytesAudioSource extends StreamAudioSource {
  final Uint8List _bytes;
  final String _contentType;

  _InMemoryBytesAudioSource(this._bytes, this._contentType);

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = (start ?? 0).clamp(0, _bytes.length);
    final e = (end ?? _bytes.length).clamp(s, _bytes.length);
    // ignore: experimental_member_use
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: e - s,
      offset: s,
      stream: Stream<List<int>>.value(_bytes.sublist(s, e)),
      contentType: _contentType,
    );
  }
}

class _ViewOnceViewerDialog extends StatefulWidget {
  final Message message;
  final String mediaUrl;
  final String? expiresAtIso;
  final int initialTtlSeconds;

  const _ViewOnceViewerDialog({
    required this.message,
    required this.mediaUrl,
    this.expiresAtIso,
    this.initialTtlSeconds = 0,
  });

  @override
  State<_ViewOnceViewerDialog> createState() => _ViewOnceViewerDialogState();
}

class _ViewOnceViewerDialogState extends State<_ViewOnceViewerDialog> {
  Timer? _timer;
  int _secondsLeft = 0;
  late final int _totalTimerSeconds;
  late final String _screenProtectionKey =
      'view_once_${widget.message.id}_${identityHashCode(this)}';
  StreamSubscription<void>? _screenshotSub;
  MemoryImage? _memoryImage;
  bool _imageLoading = false;
  String? _imageError;

  // Ephemeral in-memory audio player state (zero disk cache, zero MediaSession)
  AudioPlayer? _ephemeralAudioPlayer;
  StreamSubscription<Duration>? _audioPositionSub;
  StreamSubscription<Duration?>? _audioDurationSub;
  StreamSubscription<PlayerState>? _audioPlayerStateSub;
  bool _audioLoading = false;
  String? _audioError;
  bool _audioPlaying = false;
  Duration _audioPosition = Duration.zero;
  Duration _audioDuration = Duration.zero;

  @override
  void initState() {
    super.initState();
    ScreenProtectionService.instance.acquire(_screenProtectionKey);
    _screenshotSub =
        ScreenProtectionService.instance.onScreenshotTaken.listen((_) {
      unawaited(DmParityService.reportScreenshot(widget.message.chatId));
    });

    final msgType = widget.message.messageType.toLowerCase();
    final isVideo = msgType == 'video' ||
        msgType == 'round' ||
        msgType == 'video_note' ||
        widget.message.isRound;
    final isAudio = msgType == 'voice' || msgType == 'audio';
    if (isAudio) {
      if (widget.message.duration != null && widget.message.duration! > 0) {
        _audioDuration = Duration(seconds: widget.message.duration!);
      }
      unawaited(_loadAndPlayEphemeralAudio());
    } else if (!isVideo) {
      unawaited(_loadImageIntoMemory());
    }

    DateTime? deadline = widget.expiresAtIso != null
        ? DateTime.tryParse(widget.expiresAtIso!)
        : null;
    if (deadline == null &&
        !widget.message.isViewOnce &&
        widget.initialTtlSeconds > 0) {
      deadline = DateTime.now()
          .toUtc()
          .add(Duration(seconds: widget.initialTtlSeconds));
    }
    if (deadline != null) {
      final initialLeft = deadline.difference(DateTime.now().toUtc()).inSeconds;
      _secondsLeft = initialLeft > 0 ? initialLeft : 1;
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final left = deadline!.difference(DateTime.now().toUtc()).inSeconds;
        if (left <= 0) {
          _timer?.cancel();
          _stopAndDisposeEphemeralAudio();
          Navigator.of(context).maybePop();
        } else {
          setState(() => _secondsLeft = left);
        }
      });
    }
    _totalTimerSeconds = _secondsLeft > 0 ? _secondsLeft : 1;
  }

  String _inferAudioContentType(
    String resolvedUrl,
    Map<String, String> headers,
    String msgType,
  ) {
    final headerType = headers['content-type']?.split(';').first.trim().toLowerCase();
    if (headerType != null &&
        headerType.isNotEmpty &&
        headerType.startsWith('audio/')) {
      return headerType;
    }
    final path = (Uri.tryParse(resolvedUrl)?.path ?? resolvedUrl).toLowerCase();
    if (path.endsWith('.ogg') || path.endsWith('.opus')) return 'audio/ogg';
    if (path.endsWith('.m4a') || path.endsWith('.mp4')) return 'audio/mp4';
    if (path.endsWith('.wav')) return 'audio/wav';
    if (path.endsWith('.webm')) return 'audio/webm';
    if (path.endsWith('.aac')) return 'audio/aac';
    if (path.endsWith('.mp3')) return 'audio/mpeg';
    return msgType == 'voice' ? 'audio/ogg' : 'audio/mpeg';
  }

  Future<void> _loadAndPlayEphemeralAudio() async {
    setState(() {
      _audioLoading = true;
      _audioError = null;
    });
    try {
      final resolvedMediaUrl =
          AppConfig.resolveMediaUrl(widget.mediaUrl) ?? widget.mediaUrl;
      final token = await AuthService.getToken();
      if (!mounted) return;
      final resp = await http.get(
        Uri.parse(resolvedMediaUrl),
        headers: AppConfig.authHeadersForUrl(
          resolvedMediaUrl,
          tokenOverride: token,
        ),
      );
      if (!mounted) return;
      if (resp.statusCode < 200 ||
          resp.statusCode >= 300 ||
          resp.bodyBytes.isEmpty) {
        setState(() {
          _audioError = 'Не удалось загрузить аудио';
          _audioLoading = false;
        });
        return;
      }

      final msgType = widget.message.messageType.toLowerCase();
      final contentType =
          _inferAudioContentType(resolvedMediaUrl, resp.headers, msgType);
      final player = AudioPlayer();
      _ephemeralAudioPlayer = player;

      _audioPositionSub = player.positionStream.listen((pos) {
        if (!mounted) return;
        setState(() => _audioPosition = pos);
      });
      _audioDurationSub = player.durationStream.listen((dur) {
        if (!mounted || dur == null) return;
        setState(() => _audioDuration = dur);
      });
      _audioPlayerStateSub = player.playerStateStream.listen((state) {
        if (!mounted) return;
        if (state.processingState == ProcessingState.completed) {
          unawaited(player.pause().catchError((_) {}));
          unawaited(player.seek(Duration.zero).catchError((_) {}));
          setState(() {
            _audioPlaying = false;
            _audioPosition = Duration.zero;
          });
        } else if (state.playing != _audioPlaying) {
          setState(() => _audioPlaying = state.playing);
        }
      });

      final source = _InMemoryBytesAudioSource(resp.bodyBytes, contentType);
      final loadedDuration = await player.setAudioSource(source);
      if (!mounted || _ephemeralAudioPlayer != player) {
        unawaited(player.stop().catchError((_) {}).whenComplete(() {
          unawaited(player.dispose().catchError((_) {}));
        }));
        return;
      }
      setState(() {
        if (loadedDuration != null && loadedDuration > Duration.zero) {
          _audioDuration = loadedDuration;
        }
        _audioLoading = false;
      });
      unawaited(player.play().catchError((_) {}));
    } catch (_) {
      if (!mounted) return;
      _stopAndDisposeEphemeralAudio();
      setState(() {
        _audioError = 'Не удалось воспроизвести аудио';
        _audioLoading = false;
      });
    }
  }

  void _stopAndDisposeEphemeralAudio() {
    _audioPositionSub?.cancel();
    _audioPositionSub = null;
    _audioDurationSub?.cancel();
    _audioDurationSub = null;
    _audioPlayerStateSub?.cancel();
    _audioPlayerStateSub = null;
    final player = _ephemeralAudioPlayer;
    _ephemeralAudioPlayer = null;
    if (player != null) {
      unawaited(
        player.stop().catchError((_) {}).then((_) => player.dispose().catchError((_) {})),
      );
    }
  }

  Future<void> _toggleAudioPlayPause() async {
    final player = _ephemeralAudioPlayer;
    if (player == null) return;
    if (_audioPlaying) {
      await player.pause();
    } else {
      await player.play();
    }
  }

  String _formatAudioDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 359999);
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  Widget _buildEphemeralAudioCard() {
    final totalMs = _audioDuration.inMilliseconds;
    final currentMs = _audioPosition.inMilliseconds.clamp(
      0,
      totalMs > 0 ? totalMs : 0,
    );
    final progress = totalMs > 0 ? (currentMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        constraints: const BoxConstraints(maxWidth: 380),
        decoration: BoxDecoration(
          color: const Color(0xFF1F2430),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white12),
        ),
        child: _audioLoading
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(width: 14),
                  Text(
                    'Загрузка аудио...',
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ],
              )
            : _audioError != null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const iconoir.WarningCircle(
                        width: 22,
                        height: 22,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          _audioError!,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Material(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => unawaited(_toggleAudioPlayPause()),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: _audioPlaying
                                  ? const iconoir.Pause(
                                      width: 22,
                                      height: 22,
                                      color: Colors.white,
                                    )
                                  : const iconoir.Play(
                                      width: 22,
                                      height: 22,
                                      color: Colors.white,
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3.5,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12,
                                ),
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white24,
                                thumbColor: Colors.white,
                              ),
                              child: Slider(
                                value: progress,
                                onChanged: totalMs > 0
                                    ? (val) {
                                        final target = Duration(
                                          milliseconds: (val * totalMs).round(),
                                        );
                                        setState(() => _audioPosition = target);
                                        unawaited(
                                          _ephemeralAudioPlayer
                                              ?.seek(target)
                                              .catchError((_) {}),
                                        );
                                      }
                                    : null,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatAudioDuration(_audioPosition),
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    _formatAudioDuration(_audioDuration),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 12,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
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
      ),
    );
  }

  Future<void> _loadImageIntoMemory() async {
    setState(() {
      _imageLoading = true;
      _imageError = null;
    });
    try {
      final resolvedMediaUrl =
          AppConfig.resolveMediaUrl(widget.mediaUrl) ?? widget.mediaUrl;
      final token = await AuthService.getToken();
      if (!mounted) return;
      final resp = await http.get(
        Uri.parse(resolvedMediaUrl),
        headers: AppConfig.authHeadersForUrl(
          resolvedMediaUrl,
          tokenOverride: token,
        ),
      );
      if (!mounted) return;
      if (resp.statusCode >= 200 &&
          resp.statusCode < 300 &&
          resp.bodyBytes.isNotEmpty) {
        final image = MemoryImage(resp.bodyBytes);
        setState(() {
          _memoryImage = image;
          _imageLoading = false;
        });
      } else {
        setState(() {
          _imageError = 'Не удалось загрузить изображение';
          _imageLoading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _imageError = 'Не удалось загрузить изображение';
        _imageLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _stopAndDisposeEphemeralAudio();
    final memImage = _memoryImage;
    _memoryImage = null;
    if (memImage != null) {
      PaintingBinding.instance.imageCache.evict(memImage);
    }
    _screenshotSub?.cancel();
    unawaited(ScreenProtectionService.instance.release(_screenProtectionKey));
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final msgType = widget.message.messageType.toLowerCase();
    final isVideo = msgType == 'video' ||
        msgType == 'round' ||
        msgType == 'video_note' ||
        widget.message.isRound;
    final isRoundVideo = widget.message.isRound ||
        msgType == 'round' ||
        msgType == 'video_note';
    final isAudio = msgType == 'voice' || msgType == 'audio';
    final resolvedMediaUrl =
        AppConfig.resolveMediaUrl(widget.mediaUrl) ?? widget.mediaUrl;

    Widget body;
    if (isVideo) {
      if (isRoundVideo) {
        final size = MediaQuery.of(context).size;
        final side = math.min(size.width * 0.82, size.height * 0.56);
        body = Center(
          child: SizedBox(
            width: side,
            height: side,
            child: ClipOval(
              child: InlineVideoPlayer(
                url: resolvedMediaUrl,
                autoplay: true,
                ephemeral: true,
              ),
            ),
          ),
        );
      } else {
        body = Center(
          child: SizedBox(
            width: MediaQuery.of(context).size.width,
            height: MediaQuery.of(context).size.height * 0.72,
            child: InlineVideoPlayer(
              url: resolvedMediaUrl,
              autoplay: true,
              ephemeral: true,
            ),
          ),
        );
      }
    } else if (isAudio) {
      body = _buildEphemeralAudioCard();
    } else if (_imageLoading) {
      body = const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    } else if (_memoryImage != null) {
      body = PhotoView(
        imageProvider: _memoryImage!,
        backgroundDecoration: const BoxDecoration(color: Colors.black),
        minScale: PhotoViewComputedScale.contained,
        maxScale: PhotoViewComputedScale.covered * 2.5,
      );
    } else {
      body = Center(
        child: Text(
          _imageError ?? 'Не удалось загрузить изображение',
          style: const TextStyle(color: Colors.white70, fontSize: 15),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: body),
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  if (_secondsLeft > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              end: (_secondsLeft / _totalTimerSeconds)
                                  .clamp(0.0, 1.0),
                            ),
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeOut,
                            builder: (context, progress, _) {
                              return SizedBox(
                                width: 22,
                                height: 22,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    CircularProgressIndicator(
                                      value: progress,
                                      strokeWidth: 2.2,
                                      backgroundColor: Colors.white24,
                                      color: Colors.white,
                                    ),
                                    const iconoir.Timer(
                                      width: 11,
                                      height: 11,
                                      color: Colors.white,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '$_secondsLeft с',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Text(
                        '1 просмотр',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const Spacer(),
                  IconButton(
                    style: IconButton.styleFrom(backgroundColor: Colors.black54),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () {
                      _stopAndDisposeEphemeralAudio();
                      Navigator.of(context).pop();
                    },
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
