import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:video_player/video_player.dart';

import '../../tiling/static_tile_cache_boundary.dart';
import '../../tiling/tile_viewport_scope.dart';
import '../message_context_menu.dart';
import 'chat_media_recording_controller.dart';
import 'chat_recording_bar_content.dart';

/// Dimmed blur backdrop + circular camera viewfinder stage mounted underneath
/// [ChatInputBar] during round-video recording.
///
/// All transport/lock/send controls live in the transformed [ChatInputBar] above
/// this stage; in `Locked` and `Preview` modes, a compact timer badge sits above
/// the circular viewfinder so the 1-row bottom bar fits comfortably.
class RoundVideoRecordingStage extends StatefulWidget {
  const RoundVideoRecordingStage({
    super.key,
    required this.controller,
  });

  final ChatMediaRecordingController controller;

  @override
  State<RoundVideoRecordingStage> createState() =>
      _RoundVideoRecordingStageState();
}

class _RoundVideoRecordingStageState extends State<RoundVideoRecordingStage>
    with TickerProviderStateMixin {
  static const double _kCircleDiameter = 240.0;

  late final AnimationController _fadeController;
  late final AnimationController _pulseController;
  late final AnimationController _trashController;
  late final AnimationController _flipController;

  VoidCallback? _releaseBackdropIsolation;
  double _baseZoom = 1.0;
  int _lastFlipCounter = 0;
  bool _startedTrashAnim = false;

  @override
  void initState() {
    super.initState();
    _lastFlipCounter = widget.controller.cameraFlipCounter;

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..forward();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _trashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );

    _flipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    widget.controller.addListener(_syncAnimations);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _releaseBackdropIsolation ??=
        StaticTileCacheBoundary.acquireLiveBackdropIsolation(context);
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant RoundVideoRecordingStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncAnimations);
      widget.controller.addListener(_syncAnimations);
    }
    _syncAnimations();
  }

  void _syncAnimations() {
    if (!mounted) return;
    final c = widget.controller;
    final reduced = MediaQuery.disableAnimationsOf(context);

    if (c.cameraFlipCounter != _lastFlipCounter) {
      _lastFlipCounter = c.cameraFlipCounter;
      if (!reduced) {
        _flipController.forward(from: 0.0);
      }
    }

    if (c.isCancelling && !_startedTrashAnim) {
      _startedTrashAnim = true;
      if (!reduced) {
        _trashController.forward(from: 0.0);
      } else {
        _trashController.value = 1.0;
      }
    } else if (!c.isCancelling && _startedTrashAnim) {
      _startedTrashAnim = false;
      _trashController.value = 0.0;
    }

    final bool needPulse = !reduced &&
        TickerMode.valuesOf(context).enabled &&
        c.isLocked &&
        !c.isPaused &&
        !c.isPreview;
    if (needPulse && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!needPulse && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 1.0;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncAnimations);
    _releaseBackdropIsolation?.call();
    _releaseBackdropIsolation = null;
    _fadeController.dispose();
    _pulseController.dispose();
    _trashController.dispose();
    _flipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final size = TileViewportScope.sizeOf(context);
        final diameter = math.min(size.width * 0.68, _kCircleDiameter);

        return FadeTransition(
          opacity: _fadeController,
          child: SizedBox.expand(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 1. Soft dimmed backdrop blur under ChatInputBar
                Positioned.fill(
                  child: ClipRect(
                    child: BackdropFilter(
                      filter:
                          MessageContextMenu.buildOpaqueBackdropBlurFilter(16.0),
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.44),
                      ),
                    ),
                  ),
                ),

                // 2. Circular camera viewfinder (or fly-to-trash animation)
                if (!c.isCancelling)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: size.height * 0.18,
                    child: Center(
                      child: Transform.translate(
                        offset: Offset(c.dragOffsetX * 0.4, 0),
                        child: _buildViewfinderColumn(context, c, diameter),
                      ),
                    ),
                  )
                else
                  AnimatedBuilder(
                    animation: _trashController,
                    builder: (context, _) {
                      final progress = _trashController.value;
                      final scale = (1.0 - progress * 0.9).clamp(0.05, 1.0);
                      final dx = -progress * (size.width * 0.35);
                      final dy = progress * 60.0;

                      return PositionedDirectional(
                        bottom: math.max(0.0, size.height * 0.18 + 36.0 - dy),
                        start: (size.width - diameter) / 2 + dx,
                        child: Transform.scale(
                          scale: scale,
                          child: Opacity(
                            opacity: (1.0 - progress).clamp(0.0, 1.0),
                            child: _buildCameraCircle(context, c, diameter),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildViewfinderColumn(
    BuildContext context,
    ChatMediaRecordingController c,
    double diameter,
  ) {
    final bool showTopTimerBadge = c.isLocked || c.isPreview;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTopTimerBadge) ...[
          _buildTopTimerBadge(c),
          const SizedBox(height: 10),
        ],
        Stack(
          key: const ValueKey<String>('video_stage_circle'),
          alignment: Alignment.center,
          children: [
            _buildCameraCircle(context, c, diameter),
            if (c.isSending || c.isStoppingToPreview)
              Container(
                width: diameter,
                height: diameter,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black45,
                ),
                child: const Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
        SizedBox(
          height: 36,
          child: !c.isPreview
              ? Align(
                  alignment: Alignment.bottomCenter,
                  child: _buildZoomBadge(c),
                )
              : null,
        ),
      ],
    );
  }

  Widget _buildTopTimerBadge(ChatMediaRecordingController c) {
    if (c.isPreview) {
      final pos = c.videoPreviewPosition;
      final total = c.videoPreviewDuration > Duration.zero
          ? c.videoPreviewDuration
          : c.elapsed;
      return Container(
        key: const ValueKey<String>('video_stage_top_timer'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              c.isVideoPreviewPlaying
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
              color: const Color(0xFF2EA6FF),
              size: 16,
            ),
            const SizedBox(width: 5),
            Text(
              '${formatRecordingDuration(pos)} / ${formatRecordingDuration(total)}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        return Container(
          key: const ValueKey<String>('video_stage_top_timer'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Opacity(
                opacity: c.isPaused ? 0.4 : (0.4 + _pulseController.value * 0.6),
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(
                    color: Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                formatRecordingDuration(c.elapsed),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildZoomBadge(ChatMediaRecordingController c) {
    final label = '${c.videoZoom.toStringAsFixed(1)}x';
    final isZoomed = (c.videoZoom - 1.0).abs() > 0.05;

    return GestureDetector(
      onTap: c.cycleVideoZoom,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.60),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isZoomed
                ? const Color(0xFF2EA6FF)
                : Colors.white.withValues(alpha: 0.25),
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isZoomed ? const Color(0xFF2EA6FF) : Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildCameraCircle(
    BuildContext context,
    ChatMediaRecordingController c,
    double diameter,
  ) {
    final previewCtrl = c.previewVideoController;
    if (c.isPreview) {
      return GestureDetector(
        onTap: c.toggleVideoPreviewPlayback,
        child: Container(
          width: diameter,
          height: diameter,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.35),
              width: 2.0,
            ),
          ),
          child: ClipOval(
            child: previewCtrl != null && previewCtrl.value.isInitialized
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      Builder(
                        builder: (context) {
                          final rawW = previewCtrl.value.size.width > 0
                              ? previewCtrl.value.size.width
                              : diameter;
                          final rawH = previewCtrl.value.size.height > 0
                              ? previewCtrl.value.size.height
                              : diameter;
                          final rot = previewCtrl.value.rotationCorrection.abs();
                          final bool swapDims = (rot % 180 != 0) && rawW > rawH;
                          return FittedBox(
                            fit: BoxFit.cover,
                            child: SizedBox(
                              width: swapDims ? rawH : rawW,
                              height: swapDims ? rawW : rawH,
                              child: VideoPlayer(previewCtrl),
                            ),
                          );
                        },
                      ),
                      if (!previewCtrl.value.isPlaying)
                        Container(
                          width: 52,
                          height: 52,
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                    ],
                  )
                : Container(
                    color: Colors.black87,
                    child: const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white70,
                      ),
                    ),
                  ),
          ),
        ),
      );
    }

    final videoRecorder = c.videoRecorder;
    final double previewScale =
        videoRecorder.isHardwareZoomActive ? 1.0 : c.videoZoom;
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = -event.scrollDelta.dy * 0.002;
          c.setVideoZoom(c.videoZoom + delta);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) {
          _baseZoom = c.videoZoom;
        },
        onScaleUpdate: (details) {
          if (details.pointerCount >= 2) {
            c.setVideoZoom(_baseZoom * details.scale);
          }
        },
        child: Container(
          width: diameter,
          height: diameter,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.25),
              width: 2.0,
            ),
          ),
          child: ClipOval(
            child: Transform.scale(
              key: const ValueKey<String>('video_stage_digital_zoom'),
              scale: previewScale,
              child: AnimatedBuilder(
                animation: _flipController,
                builder: (context, _) {
                  final angle = _flipController.value * math.pi;
                  final isBack = _flipController.value >= 0.5;
                  return Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.002)
                      ..rotateY(angle + (isBack ? math.pi : 0)),
                    child: videoRecorder.cameraController != null &&
                            videoRecorder.cameraController!.value.isInitialized
                        ? Builder(
                            builder: (context) {
                              final ctrl = videoRecorder.cameraController!;
                              final previewSize = ctrl.value.previewSize;
                              final bool isMobile = !kIsWeb &&
                                  (defaultTargetPlatform ==
                                          TargetPlatform.android ||
                                      defaultTargetPlatform ==
                                          TargetPlatform.iOS);
                              final bool isPortrait =
                                  MediaQuery.orientationOf(context) ==
                                      Orientation.portrait;
                              final double rawW =
                                  (previewSize != null && previewSize.width > 0)
                                      ? previewSize.width
                                      : diameter;
                              final double rawH = (previewSize != null &&
                                      previewSize.height > 0)
                                  ? previewSize.height
                                  : diameter;
                              final double previewW =
                                  (isMobile && isPortrait && rawW > rawH)
                                      ? rawH
                                      : rawW;
                              final double previewH =
                                  (isMobile && isPortrait && rawW > rawH)
                                      ? rawW
                                      : rawH;
                              final double mirrorScaleX =
                                  (!isMobile && videoRecorder.isFrontCamera)
                                      ? -1.0
                                      : 1.0;

                              return FittedBox(
                                fit: BoxFit.cover,
                                child: SizedBox(
                                  width: previewW,
                                  height: previewH,
                                  child: Transform.scale(
                                    scaleX: mirrorScaleX,
                                    child: ctrl.buildPreview(),
                                  ),
                                ),
                              );
                            },
                          )
                        : (videoRecorder.renderer != null &&
                                videoRecorder.isInitialized
                            ? FittedBox(
                                fit: BoxFit.cover,
                                child: SizedBox(
                                  width: diameter,
                                  height: diameter,
                                  child: RTCVideoView(
                                    videoRecorder.renderer!,
                                    mirror: videoRecorder.isFrontCamera,
                                    objectFit: RTCVideoViewObjectFit
                                        .RTCVideoViewObjectFitCover,
                                  ),
                                ),
                              )
                            : Container(
                                color: Colors.black87,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white70,
                                  ),
                                ),
                              )),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
