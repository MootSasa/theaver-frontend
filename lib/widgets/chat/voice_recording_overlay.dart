import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:just_audio/just_audio.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/voice_note_recorder_service.dart';

/// Full-featured Theaver overlay for recording voice messages.
/// Supports:
/// - Pulsing recording dot & live timer.
/// - Real-time animated amplitude waveform bars.
/// - Slide to cancel (swipe left) with trash animation.
/// - Swipe up to lock (hands-free mode) with trash, pause/resume, preview, and send actions.
/// - Reply & quote preview chip.
class VoiceRecordingOverlay extends StatefulWidget {
  final VoiceNoteRecorderService recorderService;
  final VoidCallback onCancel;
  final Function(VoiceRecordResult result) onSend;
  final Future<void> Function(String text)? onSendAsText;
  final VoidCallback onTooShort;
  final Offset? buttonPosition;
  final Message? replyToMessage;
  final bool isQuote;
  final String? quoteText;
  final VoidCallback? onCancelReply;

  const VoiceRecordingOverlay({
    Key? key,
    required this.recorderService,
    required this.onCancel,
    required this.onSend,
    this.onSendAsText,
    required this.onTooShort,
    this.buttonPosition,
    this.replyToMessage,
    this.isQuote = false,
    this.quoteText,
    this.onCancelReply,
  }) : super(key: key);

  @override
  State<VoiceRecordingOverlay> createState() => VoiceRecordingOverlayState();
}

class VoiceRecordingOverlayState extends State<VoiceRecordingOverlay>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _fadeController;
  late AnimationController _pulseController;
  late AnimationController _lockSlideController;

  bool _isLocked = false;
  bool get isLocked => _isLocked;
  bool _isSending = false;
  bool _isCancelling = false;
  double _dragOffsetX = 0.0;
  double _dragOffsetY = 0.0;

  // Preview player state (in locked mode after pressing stop)
  AudioPlayer? _previewPlayer;
  StreamSubscription<PlayerState>? _previewStateSub;
  StreamSubscription<Duration>? _previewPosSub;
  StreamSubscription<Duration?>? _previewDurSub;
  bool _isPreviewPlaying = false;
  Duration _previewPosition = Duration.zero;
  Duration _previewDuration = Duration.zero;
  final ScrollController _transcriptScrollController = ScrollController();
  String _lastScrolledTranscript = '';

  static const double _kCancelThreshold = -85.0;
  static const double _kLockThreshold = -70.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isLocked = widget.recorderService.isLocked;

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..forward();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    _lockSlideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );

    widget.recorderService.addListener(_onRecorderUpdate);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive) &&
        !_isSending &&
        !_isCancelling &&
        widget.recorderService.isRecording) {
      if (!_isLocked) {
        _lockRecording();
      }
      if (!widget.recorderService.isPaused) {
        widget.recorderService.pauseRecording();
      }
    }
  }

  void _onRecorderUpdate() {
    if (!mounted) return;
    final currentText = widget.recorderService.liveTranscriptText;
    if (currentText != _lastScrolledTranscript) {
      _lastScrolledTranscript = currentText;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_transcriptScrollController.hasClients) return;
        _transcriptScrollController.animateTo(
          _transcriptScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      });
    }
    setState(() {});
  }

  Future<void> _disposePreviewPlayer() async {
    await _previewStateSub?.cancel();
    _previewStateSub = null;
    await _previewPosSub?.cancel();
    _previewPosSub = null;
    await _previewDurSub?.cancel();
    _previewDurSub = null;
    final p = _previewPlayer;
    _previewPlayer = null;
    if (p != null) {
      try {
        await p.stop();
        await p.dispose();
      } catch (_) {}
    }
  }

  Future<void> _stopToPreview() async {
    if (_isSending || _isCancelling) return;
    if (widget.recorderService.elapsed.inMilliseconds < 1000) {
      _discardTooShort();
      return;
    }
    HapticFeedback.selectionClick();
    final res = await widget.recorderService.stopForPreview();
    if (!mounted || res == null) return;

    await _disposePreviewPlayer();
    final player = AudioPlayer();
    _previewPlayer = player;
    _previewDuration = res.duration;
    _previewPosition = Duration.zero;
    _isPreviewPlaying = false;

    _previewStateSub = player.playerStateStream.listen((state) {
      if (!mounted) return;
      final playing =
          state.playing && state.processingState != ProcessingState.completed;
      if (state.processingState == ProcessingState.completed) {
        player.pause();
        player.seek(Duration.zero);
        setState(() {
          _isPreviewPlaying = false;
          _previewPosition = Duration.zero;
        });
      } else if (_isPreviewPlaying != playing) {
        setState(() => _isPreviewPlaying = playing);
      }
    });

    _previewPosSub = player.positionStream.listen((pos) {
      if (!mounted) return;
      setState(() => _previewPosition = pos);
    });

    _previewDurSub = player.durationStream.listen((dur) {
      if (!mounted || dur == null || dur <= Duration.zero) return;
      setState(() => _previewDuration = dur);
    });

    try {
      if (kIsWeb ||
          res.file.path.startsWith('http') ||
          res.file.path.startsWith('blob:')) {
        await player.setUrl(res.file.path);
      } else {
        await player.setFilePath(res.file.path);
      }
    } catch (e) {
      debugPrint('[VoiceRecordingOverlay] preview player init error: $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _togglePreviewPlayPause() async {
    final p = _previewPlayer;
    if (p == null) return;
    HapticFeedback.selectionClick();
    if (_isPreviewPlaying) {
      await p.pause();
    } else {
      await p.play();
    }
  }

  void _seekPreview(double localDx, double totalWidth) {
    final p = _previewPlayer;
    if (p == null || totalWidth <= 0) return;
    final durMs = _previewDuration.inMilliseconds;
    if (durMs <= 0) return;
    final fraction = (localDx / totalWidth).clamp(0.0, 1.0);
    final target = Duration(milliseconds: (fraction * durMs).round());
    setState(() => _previewPosition = target);
    p.seek(target);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.recorderService.removeListener(_onRecorderUpdate);
    _disposePreviewPlayer();
    if (!_isSending &&
        (widget.recorderService.isRecording ||
            widget.recorderService.isPreview)) {
      widget.recorderService.cancelRecording();
    }
    _fadeController.dispose();
    _pulseController.dispose();
    _lockSlideController.dispose();
    _transcriptScrollController.dispose();
    super.dispose();
  }

  /// Updates pointer drag offset from parent gesture detector.
  void updatePointerOffset(double dx, double dy) {
    if (_isLocked || _isSending || _isCancelling) return;

    setState(() {
      _dragOffsetX = dx;
      _dragOffsetY = dy;
    });

    // Check lock threshold (swipe up)
    if (_dragOffsetY <= _kLockThreshold && !_isLocked) {
      _lockRecording();
    }

    // Check cancel threshold (swipe left)
    if (_dragOffsetX <= _kCancelThreshold && !_isCancelling) {
      _cancelRecording();
    }
  }

  /// Handles touch release when not locked.
  void handlePointerUp() {
    if (_isLocked || _isSending || _isCancelling) return;

    if (_dragOffsetX <= _kCancelThreshold) {
      _cancelRecording();
      return;
    }

    // Minimum recording duration: 1 second
    if (widget.recorderService.elapsed.inMilliseconds < 1000) {
      _discardTooShort();
      return;
    }

    _sendRecording();
  }

  void _lockRecording() {
    if (_isLocked) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isLocked = true;
      _dragOffsetX = 0.0;
      _dragOffsetY = 0.0;
    });
    widget.recorderService.setLocked(true);
    _lockSlideController.forward();
  }

  Future<void> _sendRecording() async {
    if (_isSending || _isCancelling) return;
    _isSending = true;
    HapticFeedback.lightImpact();

    try {
      await _disposePreviewPlayer();
      final result = await widget.recorderService.stopRecording();
      final isValidFile = result != null &&
          (kIsWeb
              ? result.file.path.isNotEmpty
              : (result.file.existsSync() && await result.file.length() > 0));
      if (isValidFile) {
        widget.onSend(result);
      } else {
        widget.onCancel();
      }
    } catch (e) {
      debugPrint('[VoiceRecordingOverlay] _sendRecording error: $e');
      widget.onCancel();
    }
  }

  Future<void> _cancelRecording() async {
    if (_isCancelling || _isSending) return;
    _isCancelling = true;
    HapticFeedback.heavyImpact();

    await _disposePreviewPlayer();
    await widget.recorderService.cancelRecording();
    if (mounted) {
      widget.onCancel();
    }
  }

  Future<void> _sendTranscriptAsText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _isSending || _isCancelling) return;
    final handler = widget.onSendAsText;
    if (handler == null) return;
    _isSending = true;
    HapticFeedback.lightImpact();

    await _disposePreviewPlayer();
    await widget.recorderService.cancelRecording();
    await handler(trimmed);
  }

  Future<void> _discardTooShort() async {
    if (_isCancelling || _isSending) return;
    _isCancelling = true;

    await widget.recorderService.cancelRecording();
    if (mounted) {
      widget.onTooShort();
      widget.onCancel();
    }
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(1, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primaryColor = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final p = context.theav;
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final useGlass = glassProvider?.enabled ?? false;
    final isFullGlass = glassProvider?.isFull ?? false;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final elapsedText = _formatDuration(widget.recorderService.elapsed);

    final entranceCurve = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOutCubic,
    );
    final lockDismissFactor =
        (1.0 - (_dragOffsetX.abs() / 60.0)).clamp(0.0, 1.0);

    final lockPillContent = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        iconoir.Lock(width: 18, height: 18, color: p.textSecondary),
        const SizedBox(height: 4),
        iconoir.NavArrowUp(width: 16, height: 16, color: p.textSecondary),
      ],
    );

    final innerControls = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey<bool>(_isLocked),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: SizedBox(
            height: 52,
            child: _isLocked
                ? _buildLockedControls(context, primaryColor, elapsedText)
                : _buildHoldControls(context, primaryColor, elapsedText),
          ),
        ),
      ),
    );

    return Stack(
      children: [
        // 1. Transparent touch blocker behind overlay when locked
        if (_isLocked)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {},
            ),
          ),

        // 2. Lock pill (when holding and sliding up) — geometric scale only on outer glass
        if (!_isLocked && lockDismissFactor > 0.02)
          Positioned(
            right: 16,
            bottom:
                74 + bottomPadding + (_dragOffsetY.clamp(-90.0, 0.0) * -0.5),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.7, end: 1.0).animate(entranceCurve),
              child: Transform.scale(
                scale: 0.75 + 0.25 * lockDismissFactor,
                child: useGlass && glassProvider != null
                    ? SizedBox(
                        width: 40,
                        height: 56,
                        child: LiquidGlassLens(
                          style: glassProvider.createStyle(
                            context: context,
                            cornerRadius: 20,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.07)
                                : Colors.white.withValues(alpha: 0.45),
                            refractionIndex: isFullGlass ? 1.12 : 1.05,
                            refractionWidth: 20.0,
                          ),
                          child: Opacity(
                            opacity: lockDismissFactor,
                            child: Center(child: lockPillContent),
                          ),
                        ),
                      )
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: BackdropFilter.grouped(
                          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: Container(
                            width: 40,
                            height: 56,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? p.surfaceElevated.withValues(alpha: 0.88)
                                  : Colors.white.withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: p.borderSubtle,
                                width: 0.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.16),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Opacity(
                              opacity: lockDismissFactor,
                              child: Center(child: lockPillContent),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),

        // 3. Bottom Recording Capsule (geometric slide/scale entrance — no outer fade)
        Positioned(
          left: 10,
          right: 10,
          bottom: 6 + bottomPadding,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.35),
              end: Offset.zero,
            ).animate(entranceCurve),
            child: ScaleTransition(
              scale:
                  Tween<double>(begin: 0.95, end: 1.0).animate(entranceCurve),
              alignment: Alignment.bottomCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Real-time speech-to-text transcript card
                  if (widget.recorderService.isLiveTranscriptActive ||
                      widget.recorderService.liveTranscriptText.isNotEmpty)
                    _buildLiveTranscriptCard(
                      context,
                      isDark,
                      primaryColor,
                      useGlass,
                      isFullGlass,
                      p,
                      glassProvider,
                    ),

                  // Reply/Quote banner if attached
                  if (widget.replyToMessage != null)
                    _buildReplyBanner(
                      context,
                      isDark,
                      primaryColor,
                      useGlass,
                      isFullGlass,
                      p,
                      glassProvider,
                    ),

                  // Main Capsule
                  SizedBox(
                    height: 52,
                    width: double.infinity,
                    child: useGlass && glassProvider != null
                        ? LiquidGlassLens(
                            style: glassProvider.createStyle(
                              context: context,
                              cornerRadius: 26,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.07)
                                  : Colors.white.withValues(alpha: 0.45),
                              refractionIndex: isFullGlass ? 1.12 : 1.05,
                              refractionWidth: 24.0,
                            ),
                            child: innerControls,
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(26),
                            child: BackdropFilter.grouped(
                              filter:
                                  ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                              child: Container(
                                height: 52,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? p.surfaceElevated
                                          .withValues(alpha: 0.88)
                                      : Colors.white.withValues(alpha: 0.90),
                                  borderRadius: BorderRadius.circular(26),
                                  border: Border.all(
                                    color: p.borderSubtle,
                                    width: 0.5,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.12),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: innerControls,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveTranscriptCard(
    BuildContext context,
    bool isDark,
    Color primaryColor,
    bool useGlass,
    bool isFullGlass,
    TheavPalette p,
    LiquidGlassProvider? glassProvider,
  ) {
    final l10n = AppLocalizations.of(context);
    final finalText = widget.recorderService.liveTranscriptFinal.trim();
    final partialText = widget.recorderService.liveTranscriptPartial.trim();
    final combinedText = widget.recorderService.liveTranscriptText.trim();
    final isPreview = widget.recorderService.isPreview;
    final isPaused = widget.recorderService.isPaused;
    final canSendAsText =
        isPreview && widget.onSendAsText != null && combinedText.isNotEmpty;

    final headerLabel = isPreview
        ? (l10n?.trOr('chat_voice_live_stt_ready', 'Расшифровка') ??
            'Расшифровка')
        : (l10n?.trOr('chat_voice_live_stt_listening', 'Живая расшифровка') ??
            'Живая расшифровка');
    final placeholderText =
        l10n?.trOr('chat_voice_live_stt_placeholder', 'Говорите — текст появится здесь...') ??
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
                      animation: _pulseController,
                      builder: (context, _) {
                        final dotAlpha = (isPreview || isPaused)
                            ? 0.55
                            : (0.45 + 0.55 * _pulseController.value);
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
                    onTap: () => _sendTranscriptAsText(combinedText),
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
              controller: _transcriptScrollController,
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
                          if (finalText.isNotEmpty)
                            TextSpan(
                              text: finalText,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.34,
                                color: p.textPrimary,
                              ),
                            ),
                          if (finalText.isNotEmpty && partialText.isNotEmpty)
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

    // Leave clearance on the right for the Lock pill while holding finger down.
    final rightInset = _isLocked ? 0.0 : 52.0;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: 6, right: rightInset),
      child: KeyedSubtree(
        key: const ValueKey<String>('voice_live_transcript_card'),
        child: useGlass && glassProvider != null
            ? LiquidGlassLens(
                style: glassProvider.createStyle(
                  context: context,
                  cornerRadius: 16,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.white.withValues(alpha: 0.44),
                  refractionIndex: isFullGlass ? 1.1 : 1.04,
                  refractionWidth: 20.0,
                ),
                child: cardInner,
              )
            : ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: BackdropFilter.grouped(
                  filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? p.surfaceElevated.withValues(alpha: 0.90)
                          : Colors.white.withValues(alpha: 0.92),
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
              ),
      ),
    );
  }

  Widget _buildReplyBanner(
    BuildContext context,
    bool isDark,
    Color primaryColor,
    bool useGlass,
    bool isFullGlass,
    TheavPalette p,
    LiquidGlassProvider? glassProvider,
  ) {
    final replyMsg = widget.replyToMessage;
    final senderName = replyMsg != null
        ? replyMsg.resolveEffectiveAuthorTitle()
        : 'Сообщение';
    final preview = widget.isQuote && widget.quoteText != null
        ? widget.quoteText!
        : (widget.replyToMessage?.content ?? '');

    final bannerRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 28,
            decoration: BoxDecoration(
              color: primaryColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.reply_rounded, size: 16, color: p.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  senderName,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: primaryColor,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  preview,
                  style: TextStyle(fontSize: 11, color: p.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (widget.onCancelReply != null)
            GestureDetector(
              onTap: widget.onCancelReply,
              child: Icon(Icons.close, size: 16, color: p.textSecondary),
            ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        height: 44,
        width: double.infinity,
        child: useGlass && glassProvider != null
            ? LiquidGlassLens(
                style: glassProvider.createStyle(
                  context: context,
                  cornerRadius: 16,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.white.withValues(alpha: 0.42),
                  refractionIndex: isFullGlass ? 1.1 : 1.04,
                  refractionWidth: 20.0,
                ),
                child: bannerRow,
              )
            : ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: BackdropFilter.grouped(
                  filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: isDark
                          ? p.surfaceElevated.withValues(alpha: 0.86)
                          : Colors.white.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: p.borderSubtle,
                        width: 0.5,
                      ),
                    ),
                    child: bannerRow,
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildHoldControls(BuildContext context, Color primaryColor, String elapsedText) {
    final slideOffset = _dragOffsetX.clamp(-120.0, 0.0);
    final l10n = AppLocalizations.of(context);
    final cancelHint = l10n?.translate('chat_voice_swipe_cancel') ?? 'Slide to cancel';

    return Row(
      children: [
        // 1. Red flashing recording dot
        AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            return Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.4 + 0.6 * _pulseController.value),
                shape: BoxShape.circle,
              ),
            );
          },
        ),
        const SizedBox(width: 8),

        // 2. Timer
        Text(
          elapsedText,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 12),

        // 3. Live animated waveform bars
        Expanded(
          child: Transform.translate(
            offset: Offset(slideOffset * 0.4, 0),
            child: _buildLiveWaveform(primaryColor),
          ),
        ),

        // 4. Slide to cancel hint
        Flexible(
          child: Transform.translate(
            offset: Offset(slideOffset, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const iconoir.NavArrowLeft(width: 18, height: 18, color: Colors.grey),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    cancelHint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),

        // 5. Pulsing microphone icon under finger
        AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            return Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: primaryColor.withValues(alpha: 0.85 + 0.15 * _pulseController.value),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: iconoir.MicrophoneSolid(width: 22, height: 22, color: Colors.white),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildLockedControls(BuildContext context, Color primaryColor, String elapsedText) {
    final isPaused = widget.recorderService.isPaused;
    final isPreview = widget.recorderService.isPreview;
    final previewRes = widget.recorderService.previewResult;

    if (isPreview && previewRes != null) {
      final totalMs = _previewDuration.inMilliseconds;
      final progress = totalMs > 0
          ? (_previewPosition.inMilliseconds / totalMs).clamp(0.0, 1.0)
          : 0.0;
      final timeLabel = _isPreviewPlaying || _previewPosition > Duration.zero
          ? _formatDuration(_previewPosition)
          : _formatDuration(_previewDuration);

      return Row(
        children: [
          // 1. Trash / Discard Button
          IconButton(
            icon: const iconoir.Trash(width: 22, height: 22, color: Colors.redAccent),
            onPressed: _cancelRecording,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),

          // 2. Play / Pause Preview Button
          GestureDetector(
            onTap: _togglePreviewPlayPause,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: primaryColor.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _isPreviewPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 22,
                color: primaryColor,
              ),
            ),
          ),
          const SizedBox(width: 10),

          // 3. Interactive Waveform Scrubber
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) =>
                      _seekPreview(d.localPosition.dx, constraints.maxWidth),
                  onHorizontalDragUpdate: (d) =>
                      _seekPreview(d.localPosition.dx, constraints.maxWidth),
                  child: SizedBox(
                    height: 28,
                    child: CustomPaint(
                      painter: _PreviewWaveformPainter(
                        waveform: previewRes.waveform,
                        progress: progress,
                        activeColor: primaryColor,
                        inactiveColor: primaryColor.withValues(alpha: 0.28),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 10),

          // 4. Preview Timer
          Text(
            timeLabel,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),

          // 5. Send Button
          GestureDetector(
            onTap: _sendRecording,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: primaryColor,
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: iconoir.SendSolid(width: 20, height: 20, color: Colors.white),
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        // 1. Trash / Discard Button
        IconButton(
          icon: const iconoir.Trash(width: 22, height: 22, color: Colors.redAccent),
          onPressed: _cancelRecording,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          tooltip: 'Discard',
        ),
        const SizedBox(width: 4),

        // 2. Timer
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: isPaused ? Colors.grey : Colors.redAccent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              elapsedText,
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(width: 8),

        // 3. Live Waveform
        Expanded(
          child: _buildLiveWaveform(primaryColor),
        ),
        const SizedBox(width: 4),

        // 4. Pause / Resume Recording Button
        IconButton(
          icon: Icon(
            isPaused ? Icons.mic_rounded : Icons.pause_rounded,
            size: 24,
            color: primaryColor,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () {
            if (isPaused) {
              widget.recorderService.resumeRecording();
            } else {
              widget.recorderService.pauseRecording();
            }
          },
        ),

        // 5. Stop to Preview Button
        IconButton(
          icon: Icon(
            Icons.stop_circle_outlined,
            size: 24,
            color: primaryColor,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: _stopToPreview,
          tooltip: 'Preview',
        ),
        const SizedBox(width: 6),

        // 6. Send Button
        GestureDetector(
          onTap: _sendRecording,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: primaryColor,
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: iconoir.SendSolid(width: 20, height: 20, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveWaveform(Color color) {
    final amplitudes = widget.recorderService.liveAmplitudes;
    return SizedBox(
      height: 24,
      child: CustomPaint(
        painter: _LiveWaveformPainter(
          amplitudes: amplitudes,
          color: color.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

class _PreviewWaveformPainter extends CustomPainter {
  final List<int> waveform;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;

  const _PreviewWaveformPainter({
    required this.waveform,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (waveform.isEmpty || size.width <= 0) return;

    final int count = waveform.length;
    final double spacing = size.width / count;
    final double strokeWidth = (spacing * 0.58).clamp(1.8, 3.2);
    final double centerY = size.height / 2;

    final activePaint = Paint()
      ..color = activeColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeWidth;
    final inactivePaint = Paint()
      ..color = inactiveColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeWidth;

    for (int i = 0; i < count; i++) {
      final double x = (i + 0.5) * spacing;
      final double norm = (waveform[i].clamp(2, 31)) / 31.0;
      final double barH = math.max(3.0, norm * size.height * 0.88);
      final bool isPlayed = (i / count) <= progress;
      canvas.drawLine(
        Offset(x, centerY - barH / 2),
        Offset(x, centerY + barH / 2),
        isPlayed ? activePaint : inactivePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewWaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.waveform != waveform ||
        oldDelegate.activeColor != activeColor;
  }
}

class _LiveWaveformPainter extends CustomPainter {
  final List<double> amplitudes;
  final Color color;

  _LiveWaveformPainter({
    required this.amplitudes,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (amplitudes.isEmpty) return;

    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.4;

    const double gap = 3.2;
    final int maxBars = (size.width / gap).floor();
    final visibleAmps = amplitudes.length > maxBars
        ? amplitudes.sublist(amplitudes.length - maxBars)
        : amplitudes;

    double x = size.width - (visibleAmps.length * gap);
    final centerY = size.height / 2;

    for (final amp in visibleAmps) {
      final barHeight = math.max(3.0, amp * size.height * 0.9);
      canvas.drawLine(
        Offset(x, centerY - barHeight / 2),
        Offset(x, centerY + barHeight / 2),
        paint,
      );
      x += gap;
    }
  }

  @override
  bool shouldRepaint(_LiveWaveformPainter oldDelegate) => true;
}
