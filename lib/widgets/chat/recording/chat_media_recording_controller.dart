import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../../../services/media_playback_coordinator.dart';
import '../../../services/on_device_stt_models.dart';
import '../../../services/video_note_recorder_service.dart';
import '../../../services/voice_note_recorder_service.dart';

/// Media mode currently captured inside the unified chat input bar.
enum ChatRecordingMode {
  none,
  voice,
  video,
}

/// Lifecycle phase of the active recording session inside the input bar.
enum ChatRecordingPhase {
  idle,
  holding,
  locked,
  preview,
  cancelling,
  sending,
}

/// Shared coordinator managing in-place voice & round-video recording,
/// gesture thresholds (swipe-left cancel / swipe-up lock), hands-free
/// preview playback, and lifecycle safety across all chat screens.
class ChatMediaRecordingController extends ChangeNotifier
    with WidgetsBindingObserver {
  ChatMediaRecordingController({
    required this.voiceRecorder,
    required this.videoRecorder,
    this.onSendVoice,
    this.onSendVoiceAsText,
    this.onSendVideo,
    this.onVoiceTooShort,
    this.onVideoTooShort,
    this.onCancelled,
  }) {
    voiceRecorder.addListener(_onRecorderChanged);
    videoRecorder.addListener(_onRecorderChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  static const double kCancelThreshold = -85.0;
  static const double kLockThreshold = -70.0;
  static const int kMinDurationMs = 1000;

  final VoiceNoteRecorderService voiceRecorder;
  final VideoNoteRecorderService videoRecorder;

  final Future<void> Function(VoiceRecordResult result)? onSendVoice;
  final Future<void> Function(String text)? onSendVoiceAsText;
  final Future<void> Function(File file)? onSendVideo;
  final VoidCallback? onVoiceTooShort;
  final VoidCallback? onVideoTooShort;
  final VoidCallback? onCancelled;

  ChatRecordingMode _mode = ChatRecordingMode.none;
  ChatRecordingPhase _phase = ChatRecordingPhase.idle;
  bool _isPressingRecord = false;
  double _dragOffsetX = 0.0;
  double _dragOffsetY = 0.0;
  double _videoZoom = 1.0;
  double _targetVideoZoom = 1.0;
  int _zoomAnimationNonce = 0;
  bool _zoomTrackingGesture = false;
  int _cameraFlipCounter = 0;
  bool _isStoppingToPreview = false;
  bool _pendingSendAfterStop = false;
  bool _isFlippingCamera = false;
  Future<void>? _activeFlipFuture;
  int _sessionGen = 0;
  bool _disposed = false;

  // Voice preview player & trim state
  AudioPlayer? _voicePreviewPlayer;
  StreamSubscription<PlayerState>? _voicePreviewStateSub;
  StreamSubscription<Duration>? _voicePreviewPosSub;
  StreamSubscription<Duration?>? _voicePreviewDurSub;
  bool _isVoicePreviewPlaying = false;
  Duration _voicePreviewPosition = Duration.zero;
  Duration _voicePreviewDuration = Duration.zero;
  double _trimStartFrac = 0.0;
  double _trimEndFrac = 1.0;
  String? _manualTranscriptEdit;

  // Video preview player state
  VideoPlayerController? _previewVideoController;
  bool _isVideoPreviewPlaying = false;
  Duration _videoPreviewPosition = Duration.zero;
  Duration _videoPreviewDuration = Duration.zero;
  DateTime _lastVideoTrimSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _pendingVideoTrimSeekTarget;
  DateTime _lastVideoLoopSeekAt = DateTime.fromMillisecondsSinceEpoch(0);

  ChatRecordingMode get mode => _mode;
  ChatRecordingPhase get phase => _phase;
  bool get isActive => _mode != ChatRecordingMode.none;
  bool get isVoiceActive => _mode == ChatRecordingMode.voice;
  bool get isVideoActive => _mode == ChatRecordingMode.video;
  bool get isHolding => _phase == ChatRecordingPhase.holding;
  bool get isLocked => _phase == ChatRecordingPhase.locked;
  bool get isPreview => _phase == ChatRecordingPhase.preview;
  bool get isCancelling => _phase == ChatRecordingPhase.cancelling;
  bool get isSending => _phase == ChatRecordingPhase.sending;
  bool get isPressingRecord => _isPressingRecord;

  double get dragOffsetX => _dragOffsetX;
  double get dragOffsetY => _dragOffsetY;
  double get videoZoom => _videoZoom;
  double get targetVideoZoom => _targetVideoZoom;
  int get zoomAnimationNonce => _zoomAnimationNonce;
  bool get isZoomTrackingGesture => _zoomTrackingGesture;
  bool get isFlippingCamera => _isFlippingCamera;
  int get cameraFlipCounter => _cameraFlipCounter;
  bool get isStoppingToPreview => _isStoppingToPreview;

  bool get isPaused =>
      isVoiceActive ? voiceRecorder.isPaused : videoRecorder.isPaused;

  Duration get elapsed {
    if (isVoiceActive) {
      if (isPreview && voiceRecorder.previewResult != null) {
        return _voicePreviewDuration > Duration.zero
            ? _voicePreviewDuration
            : voiceRecorder.previewResult!.duration;
      }
      return voiceRecorder.elapsed;
    }
    if (isVideoActive) {
      return videoRecorder.elapsed;
    }
    return Duration.zero;
  }

  bool get isVoicePreviewPlaying => _isVoicePreviewPlaying;
  Duration get voicePreviewPosition => _voicePreviewPosition;
  Duration get voicePreviewDuration => _voicePreviewDuration;
  double get trimStartFrac => _trimStartFrac;
  double get trimEndFrac => _trimEndFrac;
  bool get isTrimmed => _trimStartFrac > 0.005 || _trimEndFrac < 0.995;
  String? get manualTranscriptEdit => _manualTranscriptEdit;
  bool get canResumeFromPreview =>
      isVoiceActive && isPreview && voiceRecorder.canResumeFromPreview;

  String get activeLiveLanguage {
    final live = voiceRecorder.liveTranscriptLanguage;
    if (live.isNotEmpty) return live;
    return normalizeSttLangCode(voiceRecorder.previewResult?.liveLanguage ?? '');
  }

  /// Effective live transcript accounting for real-time word-timestamp trim slicing
  /// and optional manual edits performed in Paused/Preview mode.
  String get effectiveLiveTranscript {
    if (isPreview && _manualTranscriptEdit != null) {
      return _manualTranscriptEdit!.trim();
    }
    final previewRes = voiceRecorder.previewResult;
    final liveFull = voiceRecorder.liveTranscriptText.trim();
    final baseText =
        liveFull.isNotEmpty ? liveFull : (previewRes?.liveTranscript?.trim() ?? '');
    if (!isPreview || !isTrimmed || baseText.isEmpty) {
      return baseText;
    }

    final dur = _voicePreviewDuration > Duration.zero
        ? _voicePreviewDuration
        : (previewRes?.duration ?? Duration.zero);
    final double totalSec = dur.inMilliseconds / 1000.0;
    if (totalSec <= 0) return baseText;

    final double startSec = totalSec * _trimStartFrac;
    final double endSec = totalSec * _trimEndFrac;
    final words = voiceRecorder.liveTimedWords.isNotEmpty
        ? voiceRecorder.liveTimedWords
        : (previewRes?.timedWords ?? const <SttTimedWord>[]);
    if (words.isNotEmpty) {
      return joinSttTimedWords(
        words,
        trimStartSec: startSec,
        trimEndSec: endSec,
      );
    }

    // Proportional word slice fallback when timestamps are unavailable.
    final tokens = baseText
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return baseText;
    final startIdx = (_trimStartFrac * tokens.length).floor().clamp(0, tokens.length);
    final endIdx = (_trimEndFrac * tokens.length).ceil().clamp(startIdx, tokens.length);
    return tokens.sublist(startIdx, endIdx).join(' ').trim();
  }

  VideoPlayerController? get previewVideoController => _previewVideoController;
  bool get isVideoPreviewPlaying => _isVideoPreviewPlaying;
  Duration get videoPreviewPosition => _videoPreviewPosition;
  Duration get videoPreviewDuration => _videoPreviewDuration;

  bool get hasLiveTranscript =>
      isVoiceActive &&
      (voiceRecorder.isLiveTranscriptActive ||
          voiceRecorder.liveTranscriptText.isNotEmpty ||
          (voiceRecorder.previewResult?.liveTranscript?.isNotEmpty ?? false));

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onRecorderChanged() {
    _safeNotify();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive) &&
        isActive &&
        !isSending &&
        !isCancelling &&
        !isPreview) {
      if (_phase == ChatRecordingPhase.holding) {
        lock(silent: true);
      }
      if (isVoiceActive && voiceRecorder.isRecording && !voiceRecorder.isPaused) {
        unawaited(voiceRecorder.pauseRecording());
      } else if (isVideoActive &&
          videoRecorder.isRecording &&
          !videoRecorder.isPaused) {
        unawaited(videoRecorder.pauseRecording());
      }
    }
  }

  /// Provides immediate press acknowledgment on pointer down before long-press
  /// recognizes recording start.
  void setPressingRecord(bool pressing) {
    if (_isPressingRecord == pressing) return;
    _isPressingRecord = pressing;
    if (pressing && !isActive) {
      HapticFeedback.selectionClick();
    }
    _safeNotify();
  }

  void _resetTrimAndEditState() {
    _trimStartFrac = 0.0;
    _trimEndFrac = 1.0;
    _manualTranscriptEdit = null;
    _pendingVideoTrimSeekTarget = null;
  }

  /// Updates the active audio or video trim bounds `[startFrac, endFrac]` in
  /// Paused/Preview mode, immediately updating live sliced transcript text (voice)
  /// or scrubbing the circular preview frame live (video) and clamping playback.
  void updateTrimRange(double startFrac, double endFrac) {
    if (!isActive || !isPreview) return;
    final clampedStart = startFrac.clamp(0.0, 0.99);
    final clampedEnd = endFrac.clamp(clampedStart, 1.0);
    final bool leftChanged = (clampedStart - _trimStartFrac).abs() > 0.0005;
    final bool rightChanged = (clampedEnd - _trimEndFrac).abs() > 0.0005;
    if (!leftChanged && !rightChanged) {
      return;
    }
    _trimStartFrac = clampedStart;
    _trimEndFrac = clampedEnd;
    _manualTranscriptEdit = null;

    if (isVoiceActive) {
      final durMs = _voicePreviewDuration.inMilliseconds;
      if (durMs > 0) {
        final startMs = (durMs * _trimStartFrac).round();
        final endMs = (durMs * _trimEndFrac).round();
        final curMs = _voicePreviewPosition.inMilliseconds;
        if (curMs < startMs || curMs > endMs) {
          final target = Duration(milliseconds: startMs);
          _voicePreviewPosition = target;
          _voicePreviewPlayer?.seek(target);
        }
      }
    } else if (isVideoActive) {
      final durMs = _videoPreviewDuration.inMilliseconds > 0
          ? _videoPreviewDuration.inMilliseconds
          : videoRecorder.elapsed.inMilliseconds;
      if (durMs > 0) {
        final startMs = (durMs * _trimStartFrac).round();
        final endMs = (durMs * _trimEndFrac).round();
        final Duration target;
        if (leftChanged) {
          target = Duration(milliseconds: startMs);
        } else if (rightChanged) {
          target = Duration(milliseconds: endMs);
        } else {
          final curMs = _videoPreviewPosition.inMilliseconds.clamp(startMs, endMs);
          target = Duration(milliseconds: curMs);
        }
        _videoPreviewPosition = target;
        final ctrl = _previewVideoController;
        if (ctrl != null && ctrl.value.isInitialized) {
          if (ctrl.value.isPlaying) {
            _isVideoPreviewPlaying = false;
            unawaited(ctrl.pause());
          }
          final now = DateTime.now();
          if (now.difference(_lastVideoTrimSeekAt).inMilliseconds >= 55) {
            _lastVideoTrimSeekAt = now;
            _pendingVideoTrimSeekTarget = null;
            unawaited(ctrl.seekTo(target));
          } else {
            _pendingVideoTrimSeekTarget = target;
          }
        }
      }
    }
    _safeNotify();
  }

  /// Flushes any throttled live-trim video frame seek once the user lifts their
  /// finger off a trim handle so the circular preview rests on the exact cut frame.
  void flushPendingVideoTrimSeek() {
    final target = _pendingVideoTrimSeekTarget;
    _pendingVideoTrimSeekTarget = null;
    if (target == null) return;
    final ctrl = _previewVideoController;
    if (ctrl != null && ctrl.value.isInitialized) {
      _lastVideoTrimSeekAt = DateTime.now();
      unawaited(ctrl.seekTo(target));
    }
  }

  void setManualTranscriptEdit(String text) {
    if (!isVoiceActive || !isPreview) return;
    _manualTranscriptEdit = text;
    _safeNotify();
  }

  /// Unified Telegram-style Pause = Preview/Edit: pauses capture and enters the
  /// interactive trim/preview bar for both voice and round-video recordings.
  Future<void> pauseToPreview() async {
    if (!isActive ||
        _phase != ChatRecordingPhase.locked ||
        _isStoppingToPreview) {
      return;
    }
    if (isVideoActive) {
      await stopToPreview();
      return;
    }
    if (!isVoiceActive) return;
    final int gen = _sessionGen;
    HapticFeedback.lightImpact();
    _isStoppingToPreview = true;
    _safeNotify();

    final res = await voiceRecorder.pauseToPreview();
    if (_disposed || gen != _sessionGen) return;
    _isStoppingToPreview = false;
    if (res == null) {
      _safeNotify();
      return;
    }
    if (_pendingSendAfterStop) {
      _pendingSendAfterStop = false;
      await _deliverVoiceResult(res);
      return;
    }
    _resetTrimAndEditState();
    _phase = ChatRecordingPhase.preview;
    _safeNotify();
    await _initVoicePreviewPlayer(res, gen);
    if (!_disposed && gen == _sessionGen && _phase == ChatRecordingPhase.preview) {
      _safeNotify();
    }
  }

  /// Resumes recording seamlessly from Paused/Preview back into Locked mode.
  Future<void> resumeFromPreview() async {
    if (!canResumeFromPreview || isSending || isCancelling) return;
    final int gen = _sessionGen;
    HapticFeedback.lightImpact();
    await _disposeVoicePreviewPlayer();
    if (_disposed || gen != _sessionGen) return;
    final resumed = await voiceRecorder.resumeFromPausePreview();
    if (_disposed || gen != _sessionGen) return;
    if (resumed) {
      _resetTrimAndEditState();
      _phase = ChatRecordingPhase.locked;
      _safeNotify();
    }
  }

  /// Switches the live transcription language during Locked or Paused/Preview.
  Future<bool> switchLiveLanguage(String langCode) async {
    if (!isVoiceActive || isSending || isCancelling) return false;
    _manualTranscriptEdit = null;
    final ok = await voiceRecorder.switchLiveLanguage(langCode);
    _safeNotify();
    return ok;
  }

  /// Enters voice recording Hold mode after permissions & recorder start.
  void beginVoiceHolding() {
    _sessionGen++;
    unawaited(_disposePreviewPlayers());
    _resetTrimAndEditState();
    _isPressingRecord = false;
    _mode = ChatRecordingMode.voice;
    _phase = ChatRecordingPhase.holding;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    _isStoppingToPreview = false;
    HapticFeedback.mediumImpact();
    _safeNotify();
  }

  /// Enters round-video recording Hold mode; stage stops external playback.
  void beginVideoHolding() {
    _sessionGen++;
    unawaited(_disposePreviewPlayers());
    _resetTrimAndEditState();
    MediaPlaybackCoordinator.instance.stopAll();
    _isPressingRecord = false;
    _mode = ChatRecordingMode.video;
    _phase = ChatRecordingPhase.holding;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    _videoZoom = 1.0;
    _targetVideoZoom = 1.0;
    _zoomTrackingGesture = false;
    _isStoppingToPreview = false;
    HapticFeedback.mediumImpact();
    _safeNotify();
  }

  /// Attaches an already-started or test recorder straight into Locked/Preview.
  @visibleForTesting
  void debugEnterMode({
    required ChatRecordingMode mode,
    required ChatRecordingPhase phase,
  }) {
    _sessionGen++;
    _isPressingRecord = false;
    _mode = mode;
    _phase = phase;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    _isStoppingToPreview = false;
    if (mode == ChatRecordingMode.voice &&
        phase == ChatRecordingPhase.preview &&
        voiceRecorder.previewResult != null) {
      _voicePreviewDuration = voiceRecorder.previewResult!.duration;
      _voicePreviewPosition = Duration.zero;
    } else if (mode == ChatRecordingMode.video &&
        phase == ChatRecordingPhase.preview) {
      _resetTrimAndEditState();
      _videoPreviewDuration = videoRecorder.elapsed;
      _videoPreviewPosition = Duration.zero;
    }
    _safeNotify();
  }

  /// Updates swipe gesture offset while holding the record button.
  void updateDragOffset(Offset offset) {
    if (!isActive || _phase != ChatRecordingPhase.holding) return;

    final clampedX = offset.dx.clamp(-160.0, 0.0);
    final clampedY = offset.dy.clamp(-120.0, 0.0);
    if ((clampedX - _dragOffsetX).abs() > 0.1 ||
        (clampedY - _dragOffsetY).abs() > 0.1) {
      _dragOffsetX = clampedX;
      _dragOffsetY = clampedY;
      _safeNotify();
    }

    if (_dragOffsetY <= kLockThreshold) {
      lock();
      return;
    }

    if (_dragOffsetX <= kCancelThreshold) {
      unawaited(cancel());
    }
  }

  /// Handles finger release when not locked.
  void handlePointerUp() {
    setPressingRecord(false);
    if (!isActive || _phase != ChatRecordingPhase.holding) return;

    if (_dragOffsetX <= kCancelThreshold) {
      unawaited(cancel());
      return;
    }

    if (elapsed.inMilliseconds < kMinDurationMs) {
      unawaited(_discardTooShort());
      return;
    }

    unawaited(send());
  }

  /// Transitions from Hold to hands-free Locked mode.
  void lock({bool silent = false}) {
    if (!isActive || _phase != ChatRecordingPhase.holding) return;
    if (!silent) {
      HapticFeedback.mediumImpact();
    }
    _phase = ChatRecordingPhase.locked;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    if (isVoiceActive) {
      voiceRecorder.setLocked(true);
    }
    _safeNotify();
  }

  /// Toggles pause/resume in hands-free Locked mode.
  Future<void> togglePause() async {
    if (!isActive || _phase != ChatRecordingPhase.locked || _isFlippingCamera) {
      return;
    }
    HapticFeedback.selectionClick();
    if (isVoiceActive) {
      if (voiceRecorder.isPaused) {
        await voiceRecorder.resumeRecording();
      } else {
        await voiceRecorder.pauseRecording();
      }
    } else if (isVideoActive) {
      if (videoRecorder.isPaused) {
        await videoRecorder.resumeRecording();
      } else {
        await videoRecorder.pauseRecording();
      }
    }
    _safeNotify();
  }

  /// Flips between front and back cameras during video note recording.
  Future<void> flipCamera() async {
    if (!isVideoActive ||
        _phase != ChatRecordingPhase.locked ||
        _isFlippingCamera ||
        _isStoppingToPreview) {
      return;
    }
    final int gen = _sessionGen;
    _isFlippingCamera = true;
    HapticFeedback.selectionClick();
    _cameraFlipCounter++;
    _videoZoom = 1.0;
    _targetVideoZoom = 1.0;
    _zoomTrackingGesture = false;
    _safeNotify();
    final Future<void> flipFuture = videoRecorder.flipCamera();
    _activeFlipFuture = flipFuture;
    try {
      await flipFuture;
    } finally {
      if (identical(_activeFlipFuture, flipFuture)) {
        _activeFlipFuture = null;
        if (!_disposed && gen == _sessionGen) {
          _isFlippingCamera = false;
        }
      }
      if (!_disposed && gen == _sessionGen) {
        _videoZoom = 1.0;
        _targetVideoZoom = 1.0;
        _zoomTrackingGesture = false;
        _safeNotify();
      }
    }
  }

  /// Sets camera zoom level immediately (or updates the current interpolated frame).
  void setVideoZoom(double zoom, {bool updateTarget = true}) {
    if (!isVideoActive ||
        isPreview ||
        isSending ||
        isCancelling ||
        _isFlippingCamera) {
      return;
    }
    final maxZ = videoRecorder.maxSupportedZoom;
    final clamped = zoom.clamp(1.0, maxZ > 1.0 ? maxZ : 1.0);
    bool changed = false;
    if (updateTarget &&
        ((_targetVideoZoom - clamped).abs() > 0.002 || _zoomTrackingGesture)) {
      _targetVideoZoom = clamped;
      _zoomTrackingGesture = false;
      changed = true;
    }
    if ((clamped - _videoZoom).abs() > 0.002) {
      _videoZoom = clamped;
      changed = true;
      unawaited(videoRecorder.setZoom(clamped, notify: false));
    }
    if (changed) {
      _safeNotify();
    }
  }

  /// Requests a smooth animated transition to [zoom].
  void animateVideoZoomTo(double zoom, {bool gestureTracking = false}) {
    if (!isVideoActive ||
        isPreview ||
        isSending ||
        isCancelling ||
        _isFlippingCamera) {
      return;
    }
    final maxZ = videoRecorder.maxSupportedZoom;
    final clamped = zoom.clamp(1.0, maxZ > 1.0 ? maxZ : 1.0);
    _targetVideoZoom = clamped;
    _zoomTrackingGesture = gestureTracking;
    _zoomAnimationNonce++;
    _safeNotify();
  }

  /// Cycles zoom presets within hardware/digital range (e.g. 1.0x -> 2.0x -> 3.0x -> 1.0x).
  void cycleVideoZoom() {
    if (!isVideoActive ||
        isPreview ||
        isSending ||
        isCancelling ||
        _isFlippingCamera) {
      return;
    }
    HapticFeedback.selectionClick();
    final maxZ = videoRecorder.maxSupportedZoom;
    if (maxZ <= 1.05) {
      animateVideoZoomTo(1.0);
      return;
    }
    double nextZoom;
    if (maxZ >= 2.8) {
      if (_targetVideoZoom < 1.8) {
        nextZoom = 2.0;
      } else if (_targetVideoZoom < 2.8) {
        nextZoom = 3.0;
      } else {
        nextZoom = 1.0;
      }
    } else {
      nextZoom = _targetVideoZoom < (maxZ - 0.15) ? maxZ : 1.0;
    }
    animateVideoZoomTo(nextZoom);
  }

  void _deleteFileQuietly(File? file) {
    VideoNoteRecorderService.deleteRecordedFileWithSegments(file);
  }

  /// Stops active capture and prepares inline preview playback.
  Future<void> stopToPreview() async {
    if (!isActive ||
        _phase != ChatRecordingPhase.locked ||
        _isStoppingToPreview) {
      return;
    }
    if (elapsed.inMilliseconds < kMinDurationMs) {
      await _discardTooShort();
      return;
    }

    final int gen = _sessionGen;
    HapticFeedback.selectionClick();
    _isStoppingToPreview = true;
    _safeNotify();

    if (_activeFlipFuture != null) {
      try {
        await _activeFlipFuture;
      } catch (_) {}
      if (_disposed || gen != _sessionGen || !isActive || isCancelling) {
        return;
      }
    }

    if (isVoiceActive) {
      final res = await voiceRecorder.stopForPreview();
      if (_disposed || gen != _sessionGen) {
        _deleteFileQuietly(res?.file);
        return;
      }
      _isStoppingToPreview = false;
      if (res == null) {
        _pendingSendAfterStop = false;
        await _resetToIdle(gen: gen);
        if (!_disposed && gen == _sessionGen) {
          onCancelled?.call();
        }
        return;
      }
      if (_pendingSendAfterStop) {
        _pendingSendAfterStop = false;
        await _deliverVoiceResult(res);
        return;
      }
      _phase = ChatRecordingPhase.preview;
      await _initVoicePreviewPlayer(res, gen);
      if (!_disposed && gen == _sessionGen) {
        _safeNotify();
      }
      return;
    }

    // Video preview
    _videoZoom = 1.0;
    _targetVideoZoom = 1.0;
    _zoomTrackingGesture = false;
    final file = await videoRecorder.stopForPreview();
    if (_disposed || gen != _sessionGen) {
      _deleteFileQuietly(file);
      return;
    }
    _isStoppingToPreview = false;
    if (file == null) {
      _pendingSendAfterStop = false;
      await _resetToIdle(gen: gen);
      if (!_disposed && gen == _sessionGen) {
        onCancelled?.call();
      }
      return;
    }
    if (_pendingSendAfterStop) {
      _pendingSendAfterStop = false;
      await _deliverVideoFile(file);
      return;
    }
    _resetTrimAndEditState();
    _videoPreviewDuration = videoRecorder.elapsed;
    _videoPreviewPosition = Duration.zero;
    _phase = ChatRecordingPhase.preview;
    _safeNotify();
    await _initVideoPreviewPlayer(file, gen);
    if (!_disposed && gen == _sessionGen) {
      _safeNotify();
    }
  }

  Future<void> _initVoicePreviewPlayer(VoiceRecordResult res, int gen) async {
    await _disposeVoicePreviewPlayer();
    if (_disposed || gen != _sessionGen) return;

    final player = AudioPlayer();
    _voicePreviewPlayer = player;
    _voicePreviewDuration = res.duration;
    _voicePreviewPosition = Duration.zero;
    _isVoicePreviewPlaying = false;

    _voicePreviewStateSub = player.playerStateStream.listen((state) {
      if (_disposed || gen != _sessionGen) return;
      final playing =
          state.playing && state.processingState != ProcessingState.completed;
      if (state.processingState == ProcessingState.completed) {
        player.pause();
        player.seek(Duration.zero);
        _isVoicePreviewPlaying = false;
        _voicePreviewPosition = Duration.zero;
        _safeNotify();
      } else if (_isVoicePreviewPlaying != playing) {
        _isVoicePreviewPlaying = playing;
        _safeNotify();
      }
    });

    _voicePreviewPosSub = player.positionStream.listen((pos) {
      if (_disposed || gen != _sessionGen) return;
      _voicePreviewPosition = pos;
      final durMs = _voicePreviewDuration.inMilliseconds;
      if (_isVoicePreviewPlaying && isTrimmed && durMs > 0) {
        final endMs = (durMs * _trimEndFrac).round();
        if (pos.inMilliseconds >= endMs) {
          final startTarget = Duration(milliseconds: (durMs * _trimStartFrac).round());
          unawaited(player.pause());
          unawaited(player.seek(startTarget));
          _isVoicePreviewPlaying = false;
          _voicePreviewPosition = startTarget;
        }
      }
      _safeNotify();
    });

    _voicePreviewDurSub = player.durationStream.listen((dur) {
      if (_disposed || gen != _sessionGen || dur == null || dur <= Duration.zero) {
        return;
      }
      _voicePreviewDuration = dur;
      _safeNotify();
    });

    try {
      if (kIsWeb ||
          res.file.path.startsWith('http') ||
          res.file.path.startsWith('blob:')) {
        await player.setUrl(res.file.path);
      } else {
        await player.setFilePath(res.file.path);
      }
      if (_disposed ||
          gen != _sessionGen ||
          _phase != ChatRecordingPhase.preview ||
          !identical(_voicePreviewPlayer, player)) {
        try {
          unawaited(player.dispose());
        } catch (_) {}
        return;
      }
    } catch (e) {
      debugPrint('[ChatMediaRecordingController] voice preview init error: $e');
    }
  }

  Future<void> _initVideoPreviewPlayer(File file, int gen) async {
    await _disposeVideoPreviewPlayer();
    if (_disposed || gen != _sessionGen) return;

    try {
      final ctrl = kIsWeb
          ? VideoPlayerController.networkUrl(Uri.parse(file.path))
          : VideoPlayerController.file(file);
      await ctrl.initialize();
      if (_disposed || gen != _sessionGen) {
        await ctrl.dispose();
        return;
      }
      _previewVideoController = ctrl;
      ctrl.addListener(_onVideoPreviewControllerChanged);
      await ctrl.setLooping(true);
      await ctrl.setVolume(1.0);
      // Pause cleanly on the opening frame (identical to voice pause-to-preview)
      // so the user can inspect or trim immediately without sudden audio echo.
      await ctrl.seekTo(Duration.zero);
      if (_disposed || gen != _sessionGen || !identical(_previewVideoController, ctrl)) {
        return;
      }
      _syncVideoPreviewSnapshot(ctrl);
    } catch (e) {
      debugPrint('[ChatMediaRecordingController] video preview init error: $e');
    }
  }

  void _onVideoPreviewControllerChanged() {
    final ctrl = _previewVideoController;
    if (_disposed || ctrl == null) return;
    _syncVideoPreviewSnapshot(ctrl);
    final durMs = _videoPreviewDuration.inMilliseconds;
    if (_isVideoPreviewPlaying && isTrimmed && durMs > 0) {
      final startMs = (durMs * _trimStartFrac).round();
      final endMs = (durMs * _trimEndFrac).round();
      final posMs = _videoPreviewPosition.inMilliseconds;
      if (posMs >= endMs - 30) {
        final now = DateTime.now();
        if (now.difference(_lastVideoLoopSeekAt).inMilliseconds >= 150) {
          _lastVideoLoopSeekAt = now;
          final startTarget = Duration(milliseconds: startMs);
          _videoPreviewPosition = startTarget;
          unawaited(ctrl.seekTo(startTarget));
        }
      }
    }
    _safeNotify();
  }

  void _syncVideoPreviewSnapshot(VideoPlayerController ctrl) {
    if (!ctrl.value.isInitialized) return;
    _isVideoPreviewPlaying = ctrl.value.isPlaying;
    if (ctrl.value.duration > Duration.zero) {
      _videoPreviewDuration = ctrl.value.duration;
    }
    if (_pendingVideoTrimSeekTarget == null) {
      _videoPreviewPosition = ctrl.value.position;
    }
  }

  Future<void> toggleVoicePreviewPlayPause() async {
    final player = _voicePreviewPlayer;
    if (player == null) return;
    HapticFeedback.selectionClick();
    if (_isVoicePreviewPlaying) {
      await player.pause();
    } else {
      final durMs = _voicePreviewDuration.inMilliseconds;
      if (durMs > 0 && isTrimmed) {
        final startMs = (durMs * _trimStartFrac).round();
        final endMs = (durMs * _trimEndFrac).round();
        final curMs = _voicePreviewPosition.inMilliseconds;
        if (curMs < startMs || curMs >= endMs - 40) {
          final startTarget = Duration(milliseconds: startMs);
          _voicePreviewPosition = startTarget;
          await player.seek(startTarget);
        }
      }
      await player.play();
    }
  }

  void seekVoicePreview(double fraction) {
    final player = _voicePreviewPlayer;
    if (player == null) return;
    final durMs = _voicePreviewDuration.inMilliseconds;
    if (durMs <= 0) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final target = Duration(milliseconds: (clamped * durMs).round());
    _voicePreviewPosition = target;
    _safeNotify();
    player.seek(target);
  }

  Future<void> toggleVideoPreviewPlayback() async {
    final ctrl = _previewVideoController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    HapticFeedback.selectionClick();
    if (ctrl.value.isPlaying) {
      await ctrl.pause();
    } else {
      final durMs = ctrl.value.duration.inMilliseconds;
      if (durMs > 0 && isTrimmed) {
        final startMs = (durMs * _trimStartFrac).round();
        final endMs = (durMs * _trimEndFrac).round();
        final curMs = _videoPreviewPosition.inMilliseconds;
        if (curMs < startMs || curMs >= endMs - 60) {
          final startTarget = Duration(milliseconds: startMs);
          _videoPreviewPosition = startTarget;
          await ctrl.seekTo(startTarget);
        }
      }
      await ctrl.play();
    }
    _syncVideoPreviewSnapshot(ctrl);
    _safeNotify();
  }

  void seekVideoPreview(double fraction) {
    final ctrl = _previewVideoController;
    final durMs = (ctrl != null && ctrl.value.isInitialized
            ? ctrl.value.duration.inMilliseconds
            : _videoPreviewDuration.inMilliseconds);
    if (durMs <= 0) return;
    final clamped = fraction.clamp(_trimStartFrac, _trimEndFrac);
    final target = Duration(milliseconds: (clamped * durMs).round());
    _videoPreviewPosition = target;
    _pendingVideoTrimSeekTarget = null;
    _safeNotify();
    if (ctrl != null && ctrl.value.isInitialized) {
      unawaited(ctrl.seekTo(target));
    }
  }

  Future<void> _deliverVoiceResult(VoiceRecordResult result) async {
    final double savedTrimStart = _trimStartFrac;
    final double savedTrimEnd = _trimEndFrac;
    final String? savedManualEdit = _manualTranscriptEdit;
    final bool hadTrimOrEdit =
        savedTrimStart > 0.005 || savedTrimEnd < 0.995 || savedManualEdit != null;
    _sessionGen++;
    final int sendGen = _sessionGen;
    _phase = ChatRecordingPhase.sending;
    _safeNotify();
    await _disposePreviewPlayers();
    if (_disposed || sendGen != _sessionGen) {
      _deleteFileQuietly(result.file);
      return;
    }
    var toSend = await voiceRecorder.stopRecording() ?? result;
    if (hadTrimOrEdit && !_disposed && sendGen == _sessionGen) {
      toSend = await voiceRecorder.applyTrimToResult(
        toSend,
        startFrac: savedTrimStart,
        endFrac: savedTrimEnd,
        manualTranscriptOverride: savedManualEdit,
      );
    }
    if (_disposed || sendGen != _sessionGen) {
      _deleteFileQuietly(toSend.file);
      return;
    }
    await _resetToIdle(gen: sendGen);
    if (!_disposed && sendGen == _sessionGen && onSendVoice != null) {
      await onSendVoice!(toSend);
    }
  }

  Future<void> _deliverVideoFile(File file) async {
    final double savedTrimStart = _trimStartFrac;
    final double savedTrimEnd = _trimEndFrac;
    final Duration savedVideoDur = _videoPreviewDuration > Duration.zero
        ? _videoPreviewDuration
        : videoRecorder.elapsed;
    final bool hadVideoTrim = savedTrimStart > 0.005 || savedTrimEnd < 0.995;
    _sessionGen++;
    final int sendGen = _sessionGen;
    _phase = ChatRecordingPhase.sending;
    _safeNotify();
    await _disposePreviewPlayers();
    if (_disposed || sendGen != _sessionGen) {
      _deleteFileQuietly(file);
      return;
    }
    var toSend = await videoRecorder.stopRecording() ?? file;
    if (hadVideoTrim && !_disposed && sendGen == _sessionGen) {
      toSend = await videoRecorder.applyTrimToFile(
        toSend,
        totalDuration: savedVideoDur,
        startFrac: savedTrimStart,
        endFrac: savedTrimEnd,
      );
    }
    if (_disposed || sendGen != _sessionGen) {
      _deleteFileQuietly(toSend);
      return;
    }
    await _resetToIdle(gen: sendGen);
    if (!_disposed && sendGen == _sessionGen && onSendVideo != null) {
      await onSendVideo!(toSend);
    }
  }

  /// Sends the active voice or video recording.
  Future<void> send() async {
    if (!isActive || isSending || isCancelling) return;
    if (_isStoppingToPreview) {
      _pendingSendAfterStop = true;
      _phase = ChatRecordingPhase.sending;
      HapticFeedback.lightImpact();
      _safeNotify();
      return;
    }
    final double savedTrimStart = _trimStartFrac;
    final double savedTrimEnd = _trimEndFrac;
    final Duration savedVideoDur = _videoPreviewDuration > Duration.zero
        ? _videoPreviewDuration
        : videoRecorder.elapsed;
    final String? savedManualEdit = _manualTranscriptEdit;
    final bool hadVideoTrim = savedTrimStart > 0.005 || savedTrimEnd < 0.995;
    final bool hadTrimOrEdit = hadVideoTrim || savedManualEdit != null;
    _sessionGen++;
    final int gen = _sessionGen;
    final currentMode = _mode;
    _phase = ChatRecordingPhase.sending;
    HapticFeedback.lightImpact();
    _safeNotify();

    try {
      if (currentMode == ChatRecordingMode.video && _activeFlipFuture != null) {
        try {
          await _activeFlipFuture;
        } catch (_) {}
        if (_disposed || gen != _sessionGen) return;
      }
      await _disposePreviewPlayers();
      if (_disposed || gen != _sessionGen) return;
      if (currentMode == ChatRecordingMode.voice) {
        var result = await voiceRecorder.stopRecording();
        if (result != null && hadTrimOrEdit && !_disposed && gen == _sessionGen) {
          result = await voiceRecorder.applyTrimToResult(
            result,
            startFrac: savedTrimStart,
            endFrac: savedTrimEnd,
            manualTranscriptOverride: savedManualEdit,
          );
        }
        if (_disposed || gen != _sessionGen) {
          _deleteFileQuietly(result?.file);
          return;
        }
        await _resetToIdle(gen: gen);
        if (!_disposed &&
            gen == _sessionGen &&
            result != null &&
            onSendVoice != null) {
          await onSendVoice!(result);
        }
      } else if (currentMode == ChatRecordingMode.video) {
        var file = await videoRecorder.stopRecording();
        if (file != null && hadVideoTrim && !_disposed && gen == _sessionGen) {
          file = await videoRecorder.applyTrimToFile(
            file,
            totalDuration: savedVideoDur,
            startFrac: savedTrimStart,
            endFrac: savedTrimEnd,
          );
        }
        if (_disposed || gen != _sessionGen) {
          _deleteFileQuietly(file);
          return;
        }
        await _resetToIdle(gen: gen);
        if (!_disposed &&
            gen == _sessionGen &&
            file != null &&
            onSendVideo != null) {
          await onSendVideo!(file);
        }
      } else {
        await _resetToIdle(gen: gen);
      }
    } catch (e) {
      debugPrint('[ChatMediaRecordingController] send error: $e');
      await _resetToIdle(gen: gen);
      if (!_disposed && gen == _sessionGen) {
        onCancelled?.call();
      }
    }
  }

  /// Sends the recognized live voice transcript as a regular text message.
  Future<void> sendTranscriptAsText(String text) async {
    final handler = onSendVoiceAsText;
    final trimmed = text.trim();
    if (!isActive || isSending || isCancelling || handler == null || trimmed.isEmpty) {
      return;
    }
    _sessionGen++;
    _isStoppingToPreview = false;
    _pendingSendAfterStop = false;
    final int gen = _sessionGen;
    _phase = ChatRecordingPhase.sending;
    HapticFeedback.lightImpact();
    _safeNotify();

    await _disposePreviewPlayers();
    if (_disposed || gen != _sessionGen) return;
    await voiceRecorder.cancelRecording();
    if (_disposed || gen != _sessionGen) return;
    await _resetToIdle(gen: gen);
    if (!_disposed && gen == _sessionGen) {
      await handler(trimmed);
    }
  }

  /// Cancels the active recording and cleans up temporary media files.
  Future<void> cancel({bool animateVideoFlyToTrash = false}) async {
    if (!isActive || isCancelling) return;
    if (isSending && !_pendingSendAfterStop) return;
    _sessionGen++;
    _isStoppingToPreview = false;
    _pendingSendAfterStop = false;
    _isFlippingCamera = false;
    final int gen = _sessionGen;
    final currentMode = _mode;
    final Future<void>? pendingFlip =
        currentMode == ChatRecordingMode.video ? _activeFlipFuture : null;
    _activeFlipFuture = null;
    _phase = ChatRecordingPhase.cancelling;
    HapticFeedback.lightImpact();
    _safeNotify();

    await _disposePreviewPlayers();
    if (_disposed || gen != _sessionGen) return;
    if (animateVideoFlyToTrash && currentMode == ChatRecordingMode.video) {
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (_disposed || gen != _sessionGen) return;
    }
    if (pendingFlip != null) {
      try {
        await pendingFlip;
      } catch (_) {}
      if (_disposed || gen != _sessionGen) return;
    }

    if (currentMode == ChatRecordingMode.voice) {
      await voiceRecorder.cancelRecording();
    } else if (currentMode == ChatRecordingMode.video) {
      await videoRecorder.cancelRecording();
    }

    await _resetToIdle(gen: gen);
    if (!_disposed && gen == _sessionGen) {
      onCancelled?.call();
    }
  }

  Future<void> _discardTooShort() async {
    if (!isActive || isCancelling || isSending) return;
    _sessionGen++;
    _isStoppingToPreview = false;
    _pendingSendAfterStop = false;
    _isFlippingCamera = false;
    final int gen = _sessionGen;
    final currentMode = _mode;
    final Future<void>? pendingFlip =
        currentMode == ChatRecordingMode.video ? _activeFlipFuture : null;
    _activeFlipFuture = null;
    _phase = ChatRecordingPhase.cancelling;
    _safeNotify();

    await _disposePreviewPlayers();
    if (_disposed || gen != _sessionGen) return;
    if (pendingFlip != null) {
      try {
        await pendingFlip;
      } catch (_) {}
      if (_disposed || gen != _sessionGen) return;
    }
    if (currentMode == ChatRecordingMode.voice) {
      await voiceRecorder.cancelRecording();
      await _resetToIdle(gen: gen);
      if (!_disposed && gen == _sessionGen) {
        onVoiceTooShort?.call();
      }
    } else if (currentMode == ChatRecordingMode.video) {
      await videoRecorder.cancelRecording();
      await _resetToIdle(gen: gen);
      if (!_disposed && gen == _sessionGen) {
        onVideoTooShort?.call();
      }
    } else {
      await _resetToIdle(gen: gen);
    }
  }

  /// Immediately clears any active recording state (e.g., on chat switch).
  Future<void> resetForChatSwitch() async {
    final int gen = ++_sessionGen;
    final currentMode = _mode;
    final Future<void>? pendingFlip =
        currentMode == ChatRecordingMode.video ? _activeFlipFuture : null;
    _mode = ChatRecordingMode.none;
    _phase = ChatRecordingPhase.idle;
    _resetTrimAndEditState();
    _isPressingRecord = false;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    _videoZoom = 1.0;
    _targetVideoZoom = 1.0;
    _zoomTrackingGesture = false;
    _isStoppingToPreview = false;
    _pendingSendAfterStop = false;
    _isFlippingCamera = false;
    _activeFlipFuture = null;
    _safeNotify();

    await _disposePreviewPlayers();
    if (_disposed || gen != _sessionGen) return;
    if (pendingFlip != null) {
      try {
        await pendingFlip;
      } catch (_) {}
      if (_disposed || gen != _sessionGen) return;
    }
    if (currentMode == ChatRecordingMode.voice) {
      await voiceRecorder.cancelRecording();
    } else if (currentMode == ChatRecordingMode.video) {
      await videoRecorder.cancelRecording();
    }
    await _resetToIdle(gen: gen);
  }

  Future<void> _resetToIdle({int? gen}) async {
    if (_disposed) return;
    if (gen != null && gen != _sessionGen) return;
    _mode = ChatRecordingMode.none;
    _phase = ChatRecordingPhase.idle;
    _resetTrimAndEditState();
    _isPressingRecord = false;
    _dragOffsetX = 0.0;
    _dragOffsetY = 0.0;
    _videoZoom = 1.0;
    _targetVideoZoom = 1.0;
    _zoomTrackingGesture = false;
    _isStoppingToPreview = false;
    _pendingSendAfterStop = false;
    _isFlippingCamera = false;
    _activeFlipFuture = null;
    _safeNotify();
  }

  Future<void> _disposePreviewPlayers() async {
    await _disposeVoicePreviewPlayer();
    await _disposeVideoPreviewPlayer();
  }

  Future<void> _disposeVoicePreviewPlayer() async {
    final s1 = _voicePreviewStateSub;
    _voicePreviewStateSub = null;
    final s2 = _voicePreviewPosSub;
    _voicePreviewPosSub = null;
    final s3 = _voicePreviewDurSub;
    _voicePreviewDurSub = null;
    _isVoicePreviewPlaying = false;
    _voicePreviewPosition = Duration.zero;
    _voicePreviewDuration = Duration.zero;
    final player = _voicePreviewPlayer;
    _voicePreviewPlayer = null;
    if (s1 != null) unawaited(s1.cancel().catchError((_) {}));
    if (s2 != null) unawaited(s2.cancel().catchError((_) {}));
    if (s3 != null) unawaited(s3.cancel().catchError((_) {}));
    if (player != null) {
      try {
        await player.dispose().timeout(const Duration(milliseconds: 150));
      } catch (_) {}
    }
  }

  Future<void> _disposeVideoPreviewPlayer() async {
    final ctrl = _previewVideoController;
    _previewVideoController = null;
    _isVideoPreviewPlaying = false;
    _videoPreviewPosition = Duration.zero;
    _videoPreviewDuration = Duration.zero;
    if (ctrl != null) {
      ctrl.removeListener(_onVideoPreviewControllerChanged);
      try {
        await ctrl.pause();
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGen++;
    WidgetsBinding.instance.removeObserver(this);
    voiceRecorder.removeListener(_onRecorderChanged);
    videoRecorder.removeListener(_onRecorderChanged);

    final voiceSub1 = _voicePreviewStateSub;
    final voiceSub2 = _voicePreviewPosSub;
    final voiceSub3 = _voicePreviewDurSub;
    _voicePreviewStateSub = null;
    _voicePreviewPosSub = null;
    _voicePreviewDurSub = null;
    unawaited(voiceSub1?.cancel());
    unawaited(voiceSub2?.cancel());
    unawaited(voiceSub3?.cancel());

    final vPlayer = _voicePreviewPlayer;
    _voicePreviewPlayer = null;
    if (vPlayer != null) {
      unawaited(vPlayer.dispose());
    }

    final vidCtrl = _previewVideoController;
    _previewVideoController = null;
    if (vidCtrl != null) {
      vidCtrl.removeListener(_onVideoPreviewControllerChanged);
      unawaited(vidCtrl.dispose());
    }

    if (!isSending) {
      if (voiceRecorder.isRecording || voiceRecorder.isPreview) {
        unawaited(voiceRecorder.cancelRecording());
      }
      if (videoRecorder.isRecording ||
          videoRecorder.isInitialized ||
          videoRecorder.isPreview) {
        unawaited(videoRecorder.cancelRecording());
      }
    }

    super.dispose();
  }
}
