import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../../l10n/app_localizations.dart';
import '../../../models/theav_theme.dart';
import '../../../services/liquid_glass_provider.dart';
import '../../../services/voice_note_recorder_service.dart';
import '../../../utils/blur_utils.dart';
import '../chat_snow_shelf.dart';
import 'chat_media_recording_controller.dart';
import 'voice_trim_waveform_bar.dart';

/// Height of the single-row recording capsule interior, matching normal input.
const double kUnifiedRecordingBarMinHeight = 50.0;

/// Trailing width reserved for the overlaid record/send action button inside
/// [LiquidGlassInputField].
const double kUnifiedRecordingTrailingSlotWidth = 54.0;

/// Strong UI ease-out curve for crisp, zero-lag transitions.
const Curve _kRecordingEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

/// Gentle damped-spring curve (~3.5% overshoot) for entering floating controls.
const Curve _kRecordingSpringIn = Cubic(0.22, 1.12, 0.36, 1.0);

/// Formats [Duration] as `M:SS`.
String formatRecordingDuration(Duration d) {
  final totalSeconds = d.inSeconds < 0 ? 0 : d.inSeconds;
  final minutes = (totalSeconds ~/ 60).toString();
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// Formats [Duration] as `M:SS,d` (with tenths of a second, Ref 1–3).
String formatRecordingDurationTenths(Duration d) {
  final totalMs = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
  final totalSeconds = totalMs ~/ 1000;
  final minutes = (totalSeconds ~/ 60).toString();
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  final tenths = ((totalMs % 1000) ~/ 100).toString();
  return '$minutes:$seconds,$tenths';
}

/// Strict 1-row interior layout replacing the text input inside
/// [LiquidGlassInputField] during active voice or round-video recording.
class ChatRecordingBarContent extends StatefulWidget {
  const ChatRecordingBarContent({
    super.key,
    required this.controller,
    required this.accentColor,
    required this.iconColor,
    required this.textColor,
    this.minHeight = kUnifiedRecordingBarMinHeight,
  });

  final ChatMediaRecordingController controller;
  final Color accentColor;
  final Color iconColor;
  final Color textColor;
  final double minHeight;

  @override
  State<ChatRecordingBarContent> createState() =>
      _ChatRecordingBarContentState();
}

class _ChatRecordingBarContentState extends State<ChatRecordingBarContent>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulseController;
  bool _appForeground = true;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    widget.controller.addListener(_syncPulseTicker);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncPulseTicker();
  }

  @override
  void didUpdateWidget(covariant ChatRecordingBarContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncPulseTicker);
      widget.controller.addListener(_syncPulseTicker);
    }
    _syncPulseTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appForeground = state == AppLifecycleState.resumed;
    _syncPulseTicker();
  }

  void _syncPulseTicker() {
    if (!mounted) return;
    final c = widget.controller;
    final shouldPulse = !_reducedMotion &&
        _appForeground &&
        TickerMode.valuesOf(context).enabled &&
        c.isActive &&
        !c.isPaused &&
        !c.isPreview &&
        !c.isCancelling &&
        !c.isSending;
    if (shouldPulse && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!shouldPulse && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 1.0;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncPulseTicker);
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final Widget body;
        final String stateKey;
        if (c.isSending || c.isCancelling) {
          stateKey = 'transition';
          body = _buildTransitionRow(context, c);
        } else if (c.isVoiceActive) {
          if (c.isPreview) {
            stateKey = 'voice_preview';
            body = _buildVoicePreviewRow(context, c);
          } else if (c.isLocked) {
            stateKey = c.hasLiveTranscript ? 'voice_locked_live' : 'voice_locked';
            body = _buildVoiceLockedRow(context, c);
          } else {
            stateKey = 'voice_hold';
            body = _buildHoldRow(context, c, isVideo: false);
          }
        } else if (c.isVideoActive) {
          if (c.isPreview) {
            stateKey = 'video_preview';
            body = _buildVideoPreviewRow(context, c);
          } else if (c.isLocked) {
            stateKey = 'video_locked';
            body = _buildVideoLockedRow(context, c);
          } else {
            stateKey = 'video_hold';
            body = _buildHoldRow(context, c, isVideo: true);
          }
        } else {
          stateKey = 'idle';
          body = const SizedBox.shrink();
        }

        final keyedBody = KeyedSubtree(
          key: ValueKey<String>(stateKey),
          child: body,
        );

        return SizedBox(
          height: widget.minHeight,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 10,
              end: kUnifiedRecordingTrailingSlotWidth,
            ),
            child: _reducedMotion
                ? keyedBody
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    reverseDuration: const Duration(milliseconds: 140),
                    switchInCurve: _kRecordingEaseOut,
                    switchOutCurve: _kRecordingEaseOut.flipped,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.0, 0.14),
                          end: Offset.zero,
                        ).animate(anim),
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.96, end: 1.0)
                              .animate(anim),
                          child: child,
                        ),
                      ),
                    ),
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: [
                        ...previousChildren,
                        if (currentChild != null) currentChild,
                      ],
                    ),
                    child: keyedBody,
                  ),
          ),
        );
      },
    );
  }

  Widget _buildRecordingDot({required bool paused}) {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final alpha = (paused || _reducedMotion)
            ? 1.0
            : (0.4 + 0.6 * _pulseController.value);
        return AnimatedContainer(
          duration: _reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: _kRecordingEaseOut,
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: (paused ? Colors.grey : Colors.redAccent)
                .withValues(alpha: alpha),
            shape: BoxShape.circle,
          ),
        );
      },
    );
  }

  Widget _buildIconSwitch({required Widget child}) {
    if (_reducedMotion) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      switchInCurve: _kRecordingEaseOut,
      switchOutCurve: _kRecordingEaseOut.flipped,
      transitionBuilder: (c, anim) => ScaleTransition(
        scale: Tween<double>(begin: 0.84, end: 1.0).animate(anim),
        child: FadeTransition(opacity: anim, child: c),
      ),
      child: child,
    );
  }

  Widget _buildTimerText(
    Duration duration, {
    double fontSize = 14.5,
    bool withTenths = false,
  }) {
    final label = withTenths
        ? formatRecordingDurationTenths(duration)
        : formatRecordingDuration(duration);
    return Semantics(
      liveRegion: true,
      label: formatRecordingDuration(duration),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: withTenths ? 54.0 : 38.0),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: widget.textColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _buildTransitionRow(
    BuildContext context,
    ChatMediaRecordingController c,
  ) {
    final l10n = AppLocalizations.of(context);
    final label = c.isCancelling
        ? (l10n?.trOr('chat_recording_cancelling', 'Отмена...') ?? 'Отмена...')
        : (l10n?.trOr('chat_recording_sending', 'Отправка...') ??
            'Отправка...');
    return Row(
      children: [
        _buildRecordingDot(paused: true),
        const SizedBox(width: 8),
        _buildTimerText(c.elapsed),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              color: widget.iconColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  /// Hold mode (identical crisp 1-row structure for both Voice & Video).
  Widget _buildHoldRow(
    BuildContext context,
    ChatMediaRecordingController c, {
    required bool isVideo,
  }) {
    final l10n = AppLocalizations.of(context);
    final cancelHint = isVideo
        ? (l10n?.translate('chat_video_note_swipe_cancel') ?? 'Slide to cancel')
        : (l10n?.translate('chat_voice_swipe_cancel') ?? 'Slide to cancel');
    final slideOffset = c.dragOffsetX.clamp(-110.0, 0.0);
    final fadeFactor = (1.0 - (slideOffset.abs() / 95.0)).clamp(0.15, 1.0);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final dirSign = isRtl ? -1.0 : 1.0;

    return Row(
      children: [
        const SizedBox(width: 4),
        _buildRecordingDot(paused: false),
        const SizedBox(width: 8),
        _buildTimerText(c.elapsed, fontSize: 15, withTenths: !isVideo),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRect(
            child: Transform.translate(
              offset: Offset(slideOffset * 0.55 * dirSign, 0),
              child: Opacity(
                opacity: fadeFactor,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, _) {
                        final nudge = _reducedMotion
                            ? 0.0
                            : -_pulseController.value * 4.0 * dirSign;
                        return Transform.translate(
                          offset: Offset(nudge, 0),
                          child: iconoir.NavArrowLeft(
                            width: 17,
                            height: 17,
                            color: widget.iconColor.withValues(alpha: 0.78),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        cancelHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: widget.iconColor.withValues(alpha: 0.82),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Voice Locked:
  /// - When live transcript stack is visible (Ref 3): clean `[●] 0:03,7 Отмена` row
  ///   (Pause/Resume pill sits in the upper Liquid Glass toolbar right above Send).
  /// - When live STT is disabled: compact 1-row with Trash, timer, live waveform, and Pause-to-Preview.
  Widget _buildVoiceLockedRow(
    BuildContext context,
    ChatMediaRecordingController c,
  ) {
    final isPaused = c.voiceRecorder.isPaused;
    final l10n = AppLocalizations.of(context);
    final isRu =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith('ru');

    if (c.hasLiveTranscript) {
      final cancelLabel =
          l10n?.trOr('cancel', isRu ? 'Отмена' : 'Cancel') ??
              (isRu ? 'Отмена' : 'Cancel');
      return Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 4),
                _buildRecordingDot(paused: isPaused),
                const SizedBox(width: 8),
                _buildTimerText(c.elapsed, fontSize: 15, withTenths: true),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 84, end: 8),
            child: Align(
              alignment: Alignment.center,
              child: Semantics(
                button: true,
                label: cancelLabel,
                child: GestureDetector(
                  key: const ValueKey<String>('voice_locked_cancel_btn'),
                  onTap: () {
                    ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
                      'chat_input_pill',
                      intensity: 0.65,
                    );
                    c.cancel();
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Text(
                      cancelLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: widget.accentColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        _CompactBarActionButton(
          semanticsLabel: l10n?.translate('chat_voice_discard') ?? 'Удалить',
          onTap: () => c.cancel(),
          size: 32,
          child: const iconoir.Trash(
            width: 20,
            height: 20,
            color: Colors.redAccent,
          ),
        ),
        const SizedBox(width: 6),
        _buildRecordingDot(paused: isPaused),
        const SizedBox(width: 5),
        _buildTimerText(c.elapsed, fontSize: 13.5, withTenths: true),
        const SizedBox(width: 8),
        Expanded(
          child: ExcludeSemantics(
            child: SizedBox(
              height: 24,
              child: CustomPaint(
                painter: _CompactLiveWaveformPainter(
                  amplitudes: c.voiceRecorder.liveAmplitudes,
                  color: widget.accentColor.withValues(alpha: 0.78),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _CompactBarActionButton(
          semanticsLabel: isPaused ? 'Продолжить запись' : 'Пауза и предпросмотр',
          onTap: () => isPaused ? c.togglePause() : c.pauseToPreview(),
          size: 32,
          child: _buildIconSwitch(
            child: Icon(
              isPaused ? Icons.mic_rounded : Icons.pause_rounded,
              key: ValueKey<bool>(isPaused),
              size: 22,
              color: widget.accentColor,
            ),
          ),
        ),
        const SizedBox(width: 2),
      ],
    );
  }

  /// Voice Paused/Preview (Ref 4): Trash + Interactive Trimmable Waveform Bar (`| ... |` + `▶ 0:07` + spoiler particles).
  Widget _buildVoicePreviewRow(
    BuildContext context,
    ChatMediaRecordingController c,
  ) {
    final previewRes = c.voiceRecorder.previewResult;
    final waveform = previewRes?.waveform ?? const <int>[8, 12, 16, 10];
    final dur = c.voicePreviewDuration > Duration.zero
        ? c.voicePreviewDuration
        : (previewRes?.duration ?? Duration.zero);

    return Row(
      children: [
        _CompactBarActionButton(
          semanticsLabel: 'Удалить',
          onTap: () {
            ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
              'chat_input_pill',
              intensity: 0.70,
            );
            c.cancel();
          },
          size: 34,
          child: const iconoir.Trash(
            width: 20,
            height: 20,
            color: Colors.redAccent,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: VoiceTrimWaveformBar(
            waveform: waveform,
            totalDuration: dur,
            playbackPosition: c.voicePreviewPosition,
            isPlaying: c.isVoicePreviewPlaying,
            trimStartFrac: c.trimStartFrac,
            trimEndFrac: c.trimEndFrac,
            accentColor: widget.accentColor,
            textColor: widget.textColor,
            onTogglePlayPause: () {
              ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
                'chat_input_pill',
                intensity: 0.35,
              );
              c.toggleVoicePreviewPlayPause();
            },
            onSeek: c.seekVoicePreview,
            onTrimChanged: (start, end) {
              ChatSnowShelfScope.maybeOf(context)?.notifyWarmth(
                'chat_input_pill',
                amount: 0.22,
              );
              c.updateTrimRange(start, end);
            },
          ),
        ),
        const SizedBox(width: 6),
      ],
    );
  }

  /// Video Locked: Trash + Flip Camera + Pause/Resume + Stop-to-Preview
  /// (timer badge sits cleanly above the circular viewfinder).
  Widget _buildVideoLockedRow(
    BuildContext context,
    ChatMediaRecordingController c,
  ) {
    final isPaused = c.videoRecorder.isPaused;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _CompactBarActionButton(
          semanticsLabel: 'Удалить видео',
          onTap: () => c.cancel(animateVideoFlyToTrash: true),
          size: 36,
          child: const iconoir.Trash(
            width: 21,
            height: 21,
            color: Colors.redAccent,
          ),
        ),
        _CompactBarActionButton(
          semanticsLabel: 'Переключить камеру',
          onTap: () => c.flipCamera(),
          size: 36,
          child: AnimatedRotation(
            key: const ValueKey<String>('video_locked_flip_rotation'),
            turns: _reducedMotion ? 0.0 : c.cameraFlipCounter * 0.5,
            duration: _reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 280),
            curve: _kRecordingEaseOut,
            child: iconoir.Refresh(
              width: 20,
              height: 20,
              color: widget.textColor,
            ),
          ),
        ),
        _CompactBarActionButton(
          semanticsLabel: isPaused ? 'Продолжить видео' : 'Пауза',
          onTap: () => c.togglePause(),
          size: 36,
          child: _buildIconSwitch(
            child: Icon(
              isPaused ? Icons.fiber_manual_record_rounded : Icons.pause_rounded,
              key: ValueKey<bool>(isPaused),
              size: 22,
              color: isPaused ? Colors.redAccent : widget.textColor,
            ),
          ),
        ),
        _CompactBarActionButton(
          semanticsLabel: 'Предпросмотр видео',
          onTap: () => c.stopToPreview(),
          size: 36,
          child: const Icon(
            Icons.stop_circle_outlined,
            size: 22,
            color: Colors.redAccent,
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// Video Preview: Trash + Play/Pause + Interactive Progress Scrubber.
  Widget _buildVideoPreviewRow(
    BuildContext context,
    ChatMediaRecordingController c,
  ) {
    final totalMs = c.videoPreviewDuration.inMilliseconds;
    final progress = totalMs > 0
        ? (c.videoPreviewPosition.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return Row(
      children: [
        _CompactBarActionButton(
          semanticsLabel: 'Удалить видео',
          onTap: () => c.cancel(animateVideoFlyToTrash: false),
          size: 36,
          child: const iconoir.Trash(
            width: 21,
            height: 21,
            color: Colors.redAccent,
          ),
        ),
        const SizedBox(width: 6),
        _CompactBarActionButton(
          semanticsLabel: c.isVideoPreviewPlaying ? 'Пауза' : 'Воспроизвести',
          onTap: c.toggleVideoPreviewPlayback,
          size: 34,
          child: SizedBox(
            width: 34,
            height: 34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: _buildIconSwitch(
                  child: Icon(
                    c.isVideoPreviewPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    key: ValueKey<bool>(c.isVideoPreviewPlaying),
                    size: 21,
                    color: widget.accentColor,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  if (constraints.maxWidth > 0) {
                    c.seekVideoPreview(d.localPosition.dx / constraints.maxWidth);
                  }
                },
                onHorizontalDragUpdate: (d) {
                  if (constraints.maxWidth > 0) {
                    c.seekVideoPreview(d.localPosition.dx / constraints.maxWidth);
                  }
                },
                child: SizedBox(
                  height: 28,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 5,
                        backgroundColor:
                            widget.accentColor.withValues(alpha: 0.22),
                        valueColor:
                            AlwaysStoppedAnimation<Color>(widget.accentColor),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

class _CompactBarActionButton extends StatefulWidget {
  const _CompactBarActionButton({
    required this.semanticsLabel,
    required this.onTap,
    required this.child,
    this.size = 34,
  });

  final String semanticsLabel;
  final VoidCallback onTap;
  final Widget child;
  final double size;

  @override
  State<_CompactBarActionButton> createState() =>
      _CompactBarActionButtonState();
}

class _CompactBarActionButtonState extends State<_CompactBarActionButton> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v && mounted) {
      setState(() => _pressed = v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.semanticsLabel,
      child: GestureDetector(
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: (!reduced && _pressed) ? 0.88 : 1.0,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 100),
          curve: _kRecordingEaseOut,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Center(child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// Spring-driven entrance/exit wrapper for [FloatingRecordLockPill] so the lock
/// capsule lifts smoothly out of the record button on hold and snaps cleanly away
/// on lock/release instead of popping in and out abruptly.
class FloatingRecordLockPillAnimator extends StatefulWidget {
  const FloatingRecordLockPillAnimator({
    super.key,
    required this.visible,
    required this.isLockedExit,
    required this.dismissFactor,
    required this.swipeProgress,
    required this.glassEnabled,
    required this.isLite,
  });

  final bool visible;
  final bool isLockedExit;
  final double dismissFactor;
  final double swipeProgress;
  final bool glassEnabled;
  final bool isLite;

  @override
  State<FloatingRecordLockPillAnimator> createState() =>
      _FloatingRecordLockPillAnimatorState();
}

class _FloatingRecordLockPillAnimatorState
    extends State<FloatingRecordLockPillAnimator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _reducedMotion = false;
  double _lastDismissFactor = 1.0;
  double _lastSwipeProgress = 0.0;
  bool _lockedExit = false;

  @override
  void initState() {
    super.initState();
    _lastDismissFactor = widget.dismissFactor;
    _lastSwipeProgress = widget.swipeProgress;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 140),
      value: widget.visible ? 1.0 : 0.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _anim.value = widget.visible ? 1.0 : 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant FloatingRecordLockPillAnimator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _lastDismissFactor = widget.dismissFactor;
      _lastSwipeProgress = widget.swipeProgress;
    }
    if (widget.visible != oldWidget.visible) {
      if (_reducedMotion) {
        _anim.value = widget.visible ? 1.0 : 0.0;
      } else if (widget.visible) {
        _lockedExit = false;
        _anim.forward();
      } else {
        _lockedExit = widget.isLockedExit;
        _anim.reverse();
      }
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        if (!widget.visible && _anim.isDismissed) {
          return const SizedBox.shrink();
        }
        final double raw = _anim.value.clamp(0.0, 1.0);
        final double dismiss =
            widget.visible ? widget.dismissFactor : _lastDismissFactor;
        final double swipe =
            widget.visible ? widget.swipeProgress : _lastSwipeProgress;
        if (_reducedMotion) {
          return widget.visible
              ? FloatingRecordLockPill(
                  dismissFactor: dismiss,
                  swipeProgress: swipe,
                  glassEnabled: widget.glassEnabled,
                  isLite: widget.isLite,
                )
              : const SizedBox.shrink();
        }
        final bool isReversing = _anim.status == AnimationStatus.reverse;
        final double t = isReversing
            ? _kRecordingEaseOut.flipped.transform(raw)
            : _kRecordingSpringIn.transform(raw);
        final double dy = isReversing
            ? (_lockedExit ? -8.0 : 12.0) * (1.0 - t)
            : 22.0 * (1.0 - t);
        final double scale = (0.78 + 0.22 * t).clamp(0.75, 1.06);
        final double opacity = isReversing
            ? t.clamp(0.0, 1.0)
            : (raw / 0.45).clamp(0.0, 1.0);

        return IgnorePointer(
          child: Transform.translate(
            offset: Offset(0.0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomCenter,
              child: FloatingRecordLockPill(
                dismissFactor: dismiss,
                swipeProgress: swipe,
                revealOpacity: opacity,
                glassEnabled: widget.glassEnabled,
                isLite: widget.isLite,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Floating vertical lock capsule anchored above the record button while holding.
/// Compresses smoothly from a `40×56` capsule (`🔓 ^`, Ref 1) to a `40×40` circle
/// (`🔓`, Ref 2) as [swipeProgress] advances `0.0 → 1.0`.
class FloatingRecordLockPill extends StatelessWidget {
  const FloatingRecordLockPill({
    super.key,
    required this.dismissFactor,
    required this.glassEnabled,
    required this.isLite,
    this.swipeProgress = 0.0,
    this.revealOpacity = 1.0,
  });

  final double dismissFactor;
  final bool glassEnabled;
  final bool isLite;
  final double swipeProgress;
  final double revealOpacity;

  @override
  Widget build(BuildContext context) {
    final p = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final bool useGlass = glassEnabled && glassProvider != null;
    final bool reduced = MediaQuery.disableAnimationsOf(context);

    final double swipe = reduced ? 0.0 : swipeProgress.clamp(0.0, 1.0);
    final double op = revealOpacity.clamp(0.0, 1.0);
    final double pillHeight = ui.lerpDouble(56.0, 40.0, swipe)!;
    final double arrowProgress = (1.0 - (swipe / 0.45)).clamp(0.0, 1.0);
    final double arrowGap = ui.lerpDouble(0.0, 4.0, arrowProgress)!;
    final double arrowSize = ui.lerpDouble(0.0, 15.0, arrowProgress)!;

    final innerContent = Opacity(
      opacity: (dismissFactor * op).clamp(0.0, 1.0),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            iconoir.Lock(width: 18, height: 18, color: p.textSecondary),
            if (arrowSize > 0.05) ...[
              SizedBox(height: arrowGap),
              Opacity(
                opacity: arrowProgress,
                child: iconoir.NavArrowUp(
                  width: arrowSize,
                  height: arrowSize,
                  color: p.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final Widget pill;
    if (useGlass) {
      final baseStyle = glassProvider.createStyle(
        context: context,
        cornerRadius: 20,
        refractionIndex: isLite ? 1.05 : 1.12,
        refractionWidth: 20.0,
        isLiteOverride: isLite,
      );
      pill = SizedBox(
        width: 40,
        height: pillHeight,
        child: LiquidGlassLens(
          opacity: op,
          style: glassProvider.scaleStyleForLensOpacity(baseStyle, op),
          child: innerContent,
        ),
      );
    } else {
      final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
      final baseBg = Theme.of(context).colorScheme.surface;
      final pillBg = BlurUtils.resolveMaterialHudColor(
        baseBg,
        isDark: isDark,
        blurEnabled: blurEnabled,
        darkAlpha: 0.56,
        lightAlpha: 0.68,
      );
      final matPill = ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter.grouped(
          filter: BlurUtils.createMaterialHudBlur(sigma: 14.0),
          child: Container(
            width: 40,
            height: pillHeight,
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: p.borderSubtle,
                width: blurEnabled ? 0.6 : 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: innerContent,
          ),
        ),
      );
      pill = op < 0.999 ? Opacity(opacity: op, child: matPill) : matPill;
    }

    final double baseScale = (0.75 + 0.25 * dismissFactor).clamp(0.75, 1.0);
    final double stretchX = baseScale * (1.0 - swipe * 0.06);
    final double stretchY = baseScale * (1.0 + swipe * 0.10);

    return IgnorePointer(
      child: Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.diagonal3Values(stretchX, stretchY, 1.0),
        child: pill,
      ),
    );
  }
}

/// Real-time STT transcription card shown inside [ChatInputBar]'s upper
/// contextual stack during live voice recording or preview.
class VoiceLiveTranscriptCard extends StatefulWidget {
  const VoiceLiveTranscriptCard({
    super.key,
    required this.recorderService,
    required this.isPreview,
    required this.onSendAsText,
    required this.glassEnabled,
    required this.isLite,
    this.reserveRightForLockPill = false,
  });

  final VoiceNoteRecorderService recorderService;
  final bool isPreview;
  final Future<void> Function(String text)? onSendAsText;
  final bool glassEnabled;
  final bool isLite;
  final bool reserveRightForLockPill;

  @override
  State<VoiceLiveTranscriptCard> createState() =>
      _VoiceLiveTranscriptCardState();
}

class _VoiceLiveTranscriptCardState extends State<VoiceLiveTranscriptCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dotPulse;
  final ScrollController _scrollController = ScrollController();
  String _lastScrolledText = '';

  @override
  void initState() {
    super.initState();
    _dotPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncDotPulse();
  }

  @override
  void didUpdateWidget(covariant VoiceLiveTranscriptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDotPulse();
    final text = widget.recorderService.liveTranscriptText;
    if (text != _lastScrolledText) {
      _lastScrolledText = text;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      });
    }
  }

  void _syncDotPulse() {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final active = !reduced &&
        TickerMode.valuesOf(context).enabled &&
        !widget.isPreview &&
        !widget.recorderService.isPaused;
    if (active && !_dotPulse.isAnimating) {
      _dotPulse.repeat(reverse: true);
    } else if (!active && _dotPulse.isAnimating) {
      _dotPulse.stop();
      _dotPulse.value = 1.0;
    }
  }

  @override
  void dispose() {
    _dotPulse.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primaryColor = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final p = context.theav;
    final l10n = AppLocalizations.of(context);
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final useGlass = widget.glassEnabled && glassProvider != null;

    final finalText = widget.recorderService.liveTranscriptFinal.trim();
    final partialText = widget.recorderService.liveTranscriptPartial.trim();
    final liveText = widget.recorderService.liveTranscriptText.trim();
    final previewTranscript =
        widget.recorderService.previewResult?.liveTranscript?.trim() ?? '';
    final combinedText = liveText.isNotEmpty ? liveText : previewTranscript;
    final displayFinal = finalText.isNotEmpty
        ? finalText
        : (partialText.isEmpty ? previewTranscript : '');
    final isPaused = widget.recorderService.isPaused;
    final canSendAsText =
        widget.isPreview && widget.onSendAsText != null && combinedText.isNotEmpty;

    final headerLabel = widget.isPreview
        ? (l10n?.trOr('chat_voice_live_stt_ready', 'Расшифровка') ??
            'Расшифровка')
        : (l10n?.trOr('chat_voice_live_stt_listening', 'Живая расшифровка') ??
            'Живая расшифровка');
    final placeholderText = l10n?.trOr(
            'chat_voice_live_stt_placeholder',
            'Говорите — текст появится здесь...') ??
        'Говорите — текст появится здесь...';
    final sendAsTextLabel =
        l10n?.trOr('chat_voice_send_as_text', 'Отправить текстом') ??
            'Отправить текстом';

    final cardInner = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _dotPulse,
                      builder: (context, _) {
                        final dotAlpha = (widget.isPreview || isPaused)
                            ? 0.55
                            : (0.45 + 0.55 * _dotPulse.value);
                        return Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: primaryColor.withValues(alpha: dotAlpha),
                            shape: BoxShape.circle,
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        headerLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: primaryColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (canSendAsText)
                  GestureDetector(
                    key: const ValueKey<String>('voice_live_stt_send_text_btn'),
                    onTap: () => widget.onSendAsText!(combinedText),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: primaryColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        sendAsTextLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: primaryColor,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 88),
            child: SingleChildScrollView(
              controller: _scrollController,
              physics: const BouncingScrollPhysics(),
              child: combinedText.isEmpty
                  ? Text(
                      placeholderText,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.32,
                        fontStyle: FontStyle.italic,
                        color: p.textSecondary.withValues(alpha: 0.78),
                      ),
                    )
                  : Text.rich(
                      TextSpan(
                        children: [
                          if (displayFinal.isNotEmpty)
                            TextSpan(
                              text: displayFinal,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.34,
                                color: p.textPrimary,
                              ),
                            ),
                          if (displayFinal.isNotEmpty && partialText.isNotEmpty)
                            const TextSpan(text: ' '),
                          if (partialText.isNotEmpty)
                            TextSpan(
                              text: partialText,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.34,
                                color: p.textSecondary.withValues(alpha: 0.85),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );

    final rightPad = widget.reserveRightForLockPill ? 68.0 : 16.0;
    final bool disableAnim =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final Widget surface;
    if (useGlass) {
      surface = LiquidGlassLens(
        style: glassProvider.createStyle(
          context: context,
          cornerRadius: 16,
          refractionIndex: widget.isLite ? 1.04 : 1.1,
          refractionWidth: 20.0,
          isLiteOverride: widget.isLite,
        ),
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
        child: cardInner,
      );
    } else {
      final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
      final baseBg = Theme.of(context).colorScheme.surface;
      final bg = BlurUtils.resolveMaterialHudColor(
        baseBg,
        isDark: isDark,
        blurEnabled: blurEnabled,
      );
      surface = ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter.grouped(
          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: p.borderSubtle,
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: cardInner,
          ),
        ),
      );
    }

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsetsDirectional.only(start: 16, end: rightPad, bottom: 6),
      child: KeyedSubtree(
        key: const ValueKey<String>('voice_live_transcript_card'),
        child: ChatSnowShelf(
          shelfId: 'voice_live_transcript_pill',
          cornerRadius: 16.0,
          zIndex: 10,
          child: surface,
        ),
      ),
    );
  }
}

class _CompactLiveWaveformPainter extends CustomPainter {
  _CompactLiveWaveformPainter({
    required this.amplitudes,
    required this.color,
  })  : _count = amplitudes.length,
        _lastValue = amplitudes.isNotEmpty ? amplitudes.last : 0.0;

  final List<double> amplitudes;
  final Color color;
  final int _count;
  final double _lastValue;

  final Paint _paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 2.2;

  @override
  void paint(Canvas canvas, Size size) {
    if (amplitudes.isEmpty || size.width <= 0) return;

    _paint.color = color;
    const double gap = 3.2;
    final int maxBars = (size.width / gap).floor();
    if (maxBars <= 0) return;
    final int startIdx =
        amplitudes.length > maxBars ? amplitudes.length - maxBars : 0;
    final int visibleCount = amplitudes.length - startIdx;

    double x = size.width - (visibleCount * gap);
    final double centerY = size.height / 2;

    for (int i = startIdx; i < amplitudes.length; i++) {
      final double barHeight = math.max(3.0, amplitudes[i] * size.height * 0.88);
      canvas.drawLine(
        Offset(x, centerY - barHeight / 2),
        Offset(x, centerY + barHeight / 2),
        _paint,
      );
      x += gap;
    }
  }

  @override
  bool shouldRepaint(covariant _CompactLiveWaveformPainter oldDelegate) {
    return oldDelegate._count != _count ||
        oldDelegate._lastValue != _lastValue ||
        oldDelegate.color != color;
  }
}
