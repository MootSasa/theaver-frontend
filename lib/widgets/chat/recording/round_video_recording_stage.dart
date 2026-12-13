import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart' show CameraController, CameraValue;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:video_player/video_player.dart';

import '../../../services/video_note_recorder_service.dart';
import '../../tiling/static_tile_cache_boundary.dart';
import '../../tiling/tile_viewport_scope.dart';
import '../message_context_menu.dart';
import 'chat_media_recording_controller.dart';
import 'chat_recording_bar_content.dart';

/// Quarter turns to counteract `camera_android_camerax`'s pre-applied
/// `CameraPreview` rotation subtraction for [orientation] even when capture
/// orientation is locked to portrait.
@visibleForTesting
int resolveAndroidCameraPreviewQuarterTurns(DeviceOrientation orientation) {
  return switch (orientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeRight => 1,
    DeviceOrientation.portraitDown => 2,
    DeviceOrientation.landscapeLeft => 3,
  };
}

/// Resolves logical preview dimensions matching the upright preview orientation
/// on mobile (where sensor `previewSize` is typically landscape).
@visibleForTesting
Size resolveCameraPreviewDimensions({
  required Size? previewSize,
  required double fallbackDiameter,
  required bool isMobile,
  required bool isLandscapePreview,
}) {
  final double rawW = (previewSize != null && previewSize.width > 0)
      ? previewSize.width
      : fallbackDiameter;
  final double rawH = (previewSize != null && previewSize.height > 0)
      ? previewSize.height
      : fallbackDiameter;
  final bool shouldSwap = isMobile &&
      ((!isLandscapePreview && rawW > rawH) ||
          (isLandscapePreview && rawH > rawW));
  return shouldSwap ? Size(rawH, rawW) : Size(rawW, rawH);
}

/// Builds an upright [CameraController] preview wrapped in [FittedBox.cover],
/// adding Android `deviceOrientation` compensation even when capture orientation
/// is locked to portrait.
Widget buildOrientedCameraPreview({
  required CameraController controller,
  required double fallbackDiameter,
  required bool isFrontCamera,
  required Key androidRotationKey,
}) {
  return ValueListenableBuilder<CameraValue>(
    key: ObjectKey(controller),
    valueListenable: controller,
    builder: (context, camValue, _) {
      if (!camValue.isInitialized) {
        return const SizedBox.shrink();
      }
      final bool isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final bool isMobile = isAndroid ||
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
      final bool isLandscapePreview =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      final Size dims = resolveCameraPreviewDimensions(
        previewSize: camValue.previewSize,
        fallbackDiameter: fallbackDiameter,
        isMobile: isMobile,
        isLandscapePreview: isLandscapePreview,
      );
      final double mirrorScaleX =
          (!isMobile && isFrontCamera) ? -1.0 : 1.0;

      Widget cameraView = controller.buildPreview();
      if (isAndroid) {
        cameraView = RotatedBox(
          key: androidRotationKey,
          quarterTurns: resolveAndroidCameraPreviewQuarterTurns(
            camValue.deviceOrientation,
          ),
          child: cameraView,
        );
      }

      return FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: dims.width,
          height: dims.height,
          child: Transform.scale(
            scaleX: mirrorScaleX,
            child: cameraView,
          ),
        ),
      );
    },
  );
}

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
  late final AnimationController _flipBlurController;
  late final Ticker _zoomTicker;

  final GlobalKey _cameraPreviewBoundaryKey = GlobalKey();
  VoidCallback? _releaseBackdropIsolation;
  double _baseZoom = 1.0;
  int _lastFlipCounter = 0;
  int _flipSeq = 0;
  int _flipCaptureGen = 0;
  ui.Image? _flipFrozenFrame;
  Timer? _flipUnblurDelayTimer;
  bool _flipPeakReached = false;
  bool _flipPendingUnblur = false;

  int _lastZoomNonce = 0;
  double _zoomAnimStart = 1.0;
  double _zoomAnimTarget = 1.0;
  Duration _zoomAnimStartElapsed = Duration.zero;
  Duration _zoomLastTickElapsed = Duration.zero;
  Duration _zoomAnimDuration = const Duration(milliseconds: 220);
  bool _zoomTickerArmed = false;
  bool _deferredZoomSnapScheduled = false;

  bool _startedTrashAnim = false;

  @override
  void initState() {
    super.initState();
    _lastFlipCounter = widget.controller.cameraFlipCounter;
    _lastZoomNonce = widget.controller.zoomAnimationNonce;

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

    _flipBlurController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
    );

    _zoomTicker = createTicker(_onZoomTick);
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

  void _clearFlipFrozenFrame({bool immediate = false}) {
    final prev = _flipFrozenFrame;
    _flipFrozenFrame = null;
    if (prev == null) return;
    if (immediate) {
      prev.dispose();
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        prev.dispose();
      });
    }
  }

  void _captureFlipFrozenFrame() {
    final int capGen = ++_flipCaptureGen;
    final boundary = _cameraPreviewBoundaryKey.currentContext
        ?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.debugNeedsPaint) {
      return;
    }
    try {
      boundary.toImage(pixelRatio: 0.45).then((image) {
        if (!mounted ||
            capGen != _flipCaptureGen ||
            (!widget.controller.isFlippingCamera &&
                _flipBlurController.value <= 0.001)) {
          image.dispose();
          return;
        }
        final prev = _flipFrozenFrame;
        _flipFrozenFrame = image;
        if (prev != null) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            prev.dispose();
          });
        }
        setState(() {});
      }).catchError((_) {});
    } catch (_) {}
  }

  void _maybeStartFlipUnblur() {
    if (!mounted ||
        widget.controller.isFlippingCamera ||
        !_flipPeakReached ||
        _flipPendingUnblur ||
        _flipBlurController.value <= 0.001) {
      return;
    }
    final int seq = _flipSeq;
    _flipPendingUnblur = true;
    _flipUnblurDelayTimer?.cancel();
    _flipUnblurDelayTimer = Timer(const Duration(milliseconds: 55), () {
      if (!mounted || seq != _flipSeq || widget.controller.isFlippingCamera) {
        return;
      }
      _flipBlurController
          .animateTo(
        0.0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      )
          .then((_) {
        if (!mounted || seq != _flipSeq) return;
        if (_flipBlurController.value <= 0.001) {
          _flipPendingUnblur = false;
          _flipPeakReached = false;
          _clearFlipFrozenFrame();
        }
      }).catchError((_) {});
    });
  }

  void _onZoomTick(Duration elapsed) {
    final c = widget.controller;
    if (!mounted ||
        !c.isVideoActive ||
        c.isPreview ||
        c.isSending ||
        c.isCancelling ||
        c.isFlippingCamera) {
      _zoomTicker.stop();
      _zoomTickerArmed = false;
      return;
    }
    if (!_zoomTickerArmed) {
      _zoomTickerArmed = true;
      _zoomAnimStartElapsed = elapsed;
      _zoomLastTickElapsed = elapsed;
      return;
    }
    if (c.isZoomTrackingGesture) {
      final double dt =
          ((elapsed - _zoomLastTickElapsed).inMicroseconds / 1000000.0)
              .clamp(0.0, 0.1);
      _zoomLastTickElapsed = elapsed;
      final double alpha = 1.0 - math.pow(1.0 - 0.34, dt * 60.0);
      final double next = c.videoZoom + (c.targetVideoZoom - c.videoZoom) * alpha;
      if ((c.targetVideoZoom - next).abs() < 0.002) {
        c.setVideoZoom(c.targetVideoZoom, updateTarget: false);
        _zoomTicker.stop();
        _zoomTickerArmed = false;
      } else {
        c.setVideoZoom(next, updateTarget: false);
      }
      return;
    }
    _zoomLastTickElapsed = elapsed;
    final double t = ((elapsed - _zoomAnimStartElapsed).inMicroseconds /
            _zoomAnimDuration.inMicroseconds)
        .clamp(0.0, 1.0);
    final double curved = Curves.easeOutCubic.transform(t);
    final double next = _zoomAnimStart + (_zoomAnimTarget - _zoomAnimStart) * curved;
    c.setVideoZoom(next, updateTarget: false);
    if (t >= 1.0) {
      _zoomTicker.stop();
      _zoomTickerArmed = false;
    }
  }

  void _syncAnimations() {
    if (!mounted) return;
    final c = widget.controller;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;

    if (reduced || !tickerEnabled) {
      if (c.cameraFlipCounter != _lastFlipCounter ||
          _flipBlurController.isAnimating ||
          _flipBlurController.value > 0.001 ||
          _flipPendingUnblur ||
          _flipPeakReached ||
          _flipUnblurDelayTimer != null ||
          _flipFrozenFrame != null) {
        _lastFlipCounter = c.cameraFlipCounter;
        _flipSeq++;
        _flipCaptureGen++;
        _flipUnblurDelayTimer?.cancel();
        _flipUnblurDelayTimer = null;
        _flipPendingUnblur = false;
        _flipPeakReached = false;
        _flipBlurController.stop();
        _flipBlurController.value = 0.0;
        _clearFlipFrozenFrame();
      }
    } else {
      if (c.cameraFlipCounter != _lastFlipCounter) {
        _lastFlipCounter = c.cameraFlipCounter;
        _flipSeq++;
        final int seq = _flipSeq;
        _flipUnblurDelayTimer?.cancel();
        _flipUnblurDelayTimer = null;
        _flipPendingUnblur = false;
        final activeCam = c.videoRecorder.cameraController;
        final bool usesSeamlessTextureReuse = activeCam != null &&
            activeCam.value.isInitialized &&
            activeCam.value.isRecordingVideo &&
            VideoNoteRecorderService.supportsSeamlessRecordingFlip();
        if (!usesSeamlessTextureReuse) {
          _captureFlipFrozenFrame();
        } else {
          _clearFlipFrozenFrame();
        }
        _flipPeakReached = false;
        _flipBlurController
            .animateTo(
          1.0,
          duration: const Duration(milliseconds: 145),
          curve: Curves.easeOutCubic,
        )
            .then((_) {
          if (!mounted || seq != _flipSeq) return;
          _flipPeakReached = true;
          _maybeStartFlipUnblur();
        }).catchError((_) {});
      }
      if (!c.isFlippingCamera) {
        _maybeStartFlipUnblur();
      }
    }

    final bool shouldAnimateZoom = c.isVideoActive &&
        !c.isPreview &&
        !c.isSending &&
        !c.isCancelling &&
        !c.isFlippingCamera;
    final bool zoomChanged = shouldAnimateZoom &&
        (c.zoomAnimationNonce != _lastZoomNonce ||
            ((c.videoZoom - c.targetVideoZoom).abs() > 0.002 &&
                !_zoomTicker.isActive));
    if (zoomChanged) {
      _lastZoomNonce = c.zoomAnimationNonce;
      if (reduced || !tickerEnabled) {
        _zoomTicker.stop();
        _zoomTickerArmed = false;
        if ((c.videoZoom - c.targetVideoZoom).abs() > 0.002) {
          if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
            c.setVideoZoom(c.targetVideoZoom, updateTarget: false);
          } else if (!_deferredZoomSnapScheduled) {
            _deferredZoomSnapScheduled = true;
            scheduleMicrotask(() {
              _deferredZoomSnapScheduled = false;
              if (mounted) {
                widget.controller.setVideoZoom(
                  widget.controller.targetVideoZoom,
                  updateTarget: false,
                );
              }
            });
          }
        }
      } else {
        _zoomAnimStart = c.videoZoom;
        _zoomAnimTarget = c.targetVideoZoom;
        _zoomAnimDuration = c.isZoomTrackingGesture
            ? const Duration(milliseconds: 140)
            : const Duration(milliseconds: 220);
        if (!_zoomTicker.isActive) {
          _zoomTickerArmed = false;
          _zoomTicker.start();
        } else if (_zoomTickerArmed && !c.isZoomTrackingGesture) {
          _zoomAnimStartElapsed = _zoomLastTickElapsed;
        }
      }
    } else if (!shouldAnimateZoom && _zoomTicker.isActive) {
      _zoomTicker.stop();
      _zoomTickerArmed = false;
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
        tickerEnabled &&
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
    _flipUnblurDelayTimer?.cancel();
    _flipUnblurDelayTimer = null;
    _flipCaptureGen++;
    _zoomTicker.dispose();
    _releaseBackdropIsolation?.call();
    _releaseBackdropIsolation = null;
    _fadeController.dispose();
    _pulseController.dispose();
    _trashController.dispose();
    _flipBlurController.dispose();
    super.dispose();
    _clearFlipFrozenFrame(immediate: true);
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
          child: !c.isPreview && !c.isSending && !c.isCancelling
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
    final camCtrl = videoRecorder.cameraController;
    final double previewScale =
        videoRecorder.isHardwareZoomActive ? 1.0 : c.videoZoom;
    final Widget previewContent =
        camCtrl != null && camCtrl.value.isInitialized
            ? buildOrientedCameraPreview(
                controller: camCtrl,
                fallbackDiameter: diameter,
                isFrontCamera: videoRecorder.isFrontCamera,
                androidRotationKey: const ValueKey<String>(
                  'video_stage_android_rotation',
                ),
              )
            : (videoRecorder.renderer != null && videoRecorder.isInitialized
                ? FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: diameter,
                      height: diameter,
                      child: RTCVideoView(
                        videoRecorder.renderer!,
                        mirror: videoRecorder.isFrontCamera,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                      ),
                    ),
                  )
                : ((c.isFlippingCamera || _flipBlurController.value > 0.001)
                    ? (_flipFrozenFrame != null
                        ? RawImage(
                            image: _flipFrozenFrame,
                            fit: BoxFit.cover,
                            width: diameter,
                            height: diameter,
                          )
                        : const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                colors: [
                                  Color(0xFF232730),
                                  Color(0xFF101318),
                                ],
                              ),
                            ),
                          ))
                    : Container(
                        color: Colors.black87,
                        child: const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white70,
                          ),
                        ),
                      )));

    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = -event.scrollDelta.dy * 0.002;
          c.animateVideoZoomTo(c.targetVideoZoom + delta,
              gestureTracking: false);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) {
          _baseZoom = c.targetVideoZoom;
        },
        onScaleUpdate: (details) {
          if (details.pointerCount >= 2) {
            c.animateVideoZoomTo(_baseZoom * details.scale,
                gestureTracking: true);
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
                animation: _flipBlurController,
                builder: (context, child) {
                  final double blurT = _flipBlurController.value;
                  if (blurT <= 0.001) {
                    return child!;
                  }
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Transform.scale(
                        scale: 1.0 + 0.04 * blurT,
                        child: ImageFiltered(
                          key: const ValueKey<String>('video_stage_flip_blur'),
                          imageFilter: ui.ImageFilter.blur(
                            sigmaX: blurT * 24.0,
                            sigmaY: blurT * 24.0,
                            tileMode: TileMode.mirror,
                          ),
                          child: child,
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Colors.white.withValues(alpha: 0.06 * blurT),
                          ),
                        ),
                      ),
                    ],
                  );
                },
                child: RepaintBoundary(
                  key: _cameraPreviewBoundaryKey,
                  child: previewContent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
