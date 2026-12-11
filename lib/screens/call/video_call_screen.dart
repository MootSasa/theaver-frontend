import 'dart:io' show Platform;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import '../../models/call_models.dart';
import '../../services/call_state_provider.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../utils/image_utils.dart';
import '../../widgets/call/call_fullscreen_video_modal.dart';
import '../../widgets/call/desktop_source_picker_modal.dart';
import '../../widgets/call/stream_quality_sheet.dart';
import '../../widgets/whiteboard/interactive_whiteboard.dart';

/// 1-on-1 Video Call & High-FPS Screen Share Screen with Liquid Glass & Material Matte
/// controls, draggable local camera preview, and Minimize to Top Banner + PiP.
class VideoCallScreen extends StatefulWidget {
  final String callId;
  final bool isCaller;
  final String? chatId;
  final String? peerUserId;
  final String? peerName;
  final String? peerAvatarUrl;
  final bool autoEnableVideo;

  const VideoCallScreen({
    super.key,
    required this.callId,
    required this.isCaller,
    this.chatId,
    this.peerUserId,
    this.peerName,
    this.peerAvatarUrl,
    this.autoEnableVideo = true,
  });

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends State<VideoCallScreen> {
  Offset _localPreviewOffset = const Offset(16, 92);
  bool _hadActiveCall = false;
  bool _isLeavingCall = false;
  bool _showControls = true;
  bool _showingTransferDialog = false;
  String? _activeConflictCallId;
  Route<dynamic>? _callRoute;
  CallStateProvider? _callProvider;

  String get _targetChatId {
    final cid = widget.chatId?.trim();
    return (cid != null && cid.isNotEmpty) ? cid : widget.callId.trim();
  }

  bool _activeMatchesTarget(CallStateProvider provider) {
    final call = provider.activeCall;
    final target = _targetChatId;
    if (call == null || target.isEmpty) return false;
    return call.chatId == target || call.id == target;
  }

  void _showDeviceTransferDialog(
    BuildContext context,
    CallStateProvider callProvider,
  ) {
    if (_showingTransferDialog) return;
    final conflictId = callProvider.conflictCallId;
    if (conflictId == null) return;
    _showingTransferDialog = true;
    _hadActiveCall = false;
    _activeConflictCallId = conflictId;

    var handled = false;
    void cancelTransfer(BuildContext dialogContext) {
      if (handled) return;
      handled = true;
      callProvider.clearConflictCall();
      _showingTransferDialog = false;
      _isLeavingCall = true;
      if (dialogContext.mounted) {
        Navigator.of(dialogContext).pop();
      }
      if (mounted) Navigator.of(context).maybePop();
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            cancelTransfer(ctx);
          }
        },
        child: AlertDialog(
          backgroundColor: const Color(0xFF181D2A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.devices_rounded, color: Color(0xFF00E676), size: 24),
              SizedBox(width: 10),
              Text('Активный звонок', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: const Text(
            'Вы уже находитесь в этом звонке с другого устройства.\n\nПеревести звонок на это устройство?',
            style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => cancelTransfer(ctx),
              child: const Text('Отмена', style: TextStyle(color: Colors.white60)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00E676)),
              onPressed: () async {
                if (handled) return;
                handled = true;
                Navigator.of(ctx).pop();
                _showingTransferDialog = false;
                final transferred = await callProvider.transferCallToThisDevice(
                  conflictId,
                  chatId: widget.chatId,
                  chatTitle: widget.peerName ?? 'Видеозвонок',
                  isVideo: true,
                );
                if (!transferred && mounted && context.mounted) {
                  GlassToastService().showError(
                    context,
                    callProvider.consumeLastCallError() ??
                        'Не удалось перенести звонок',
                  );
                  if (!_isLeavingCall) {
                    _isLeavingCall = true;
                    Navigator.of(context).maybePop();
                  }
                }
              },
              child: const Text('Перевести', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    ).then((_) => _showingTransferDialog = false);
  }

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final provider = context.read<CallStateProvider>();
      final targetChatId = _targetChatId;
      final activeMatchesTarget = _activeMatchesTarget(provider);
      if (!provider.hasActiveCall || activeMatchesTarget) {
        provider.setMinimized(false);
      }
      if (provider.conflictCallId != null) {
        if (widget.callId.isNotEmpty &&
            widget.callId == provider.conflictCallId) {
          _activeConflictCallId = provider.conflictCallId;
          return;
        }
        provider.clearConflictCall();
      }
      if ((!provider.hasActiveCall || !activeMatchesTarget) &&
          provider.conflictCallId == null) {
        final session = await provider.startOrJoinCall(
          chatId: targetChatId,
          chatTitle: widget.peerName ?? 'Видеозвонок',
          callType: 'video',
          isVideo: true,
        );
        if (!mounted) {
          if (!provider.hasActiveCall && provider.conflictCallId != null) {
            provider.clearConflictCall();
          }
          return;
        }
        if (session == null && !_activeMatchesTarget(provider)) {
          if (provider.conflictCallId != null) {
            _activeConflictCallId = provider.conflictCallId;
            return;
          }
          GlassToastService().showError(
            context,
            provider.consumeLastCallError() ?? 'Не удалось начать видеозвонок',
          );
          if (!_isLeavingCall) {
            _isLeavingCall = true;
            Navigator.of(context).maybePop();
          }
        }
      } else if (activeMatchesTarget &&
          widget.autoEnableVideo &&
          !provider.isVideoOn &&
          !provider.isTogglingVideo) {
        provider.toggleVideo();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<CallStateProvider>();
    _callProvider = provider;
    final route = ModalRoute.of(context);
    if (route != null &&
        route != _callRoute &&
        (!provider.hasActiveCall || _activeMatchesTarget(provider))) {
      if (_callRoute != null) {
        provider.unregisterActiveCallRoute(_callRoute);
      }
      _callRoute = route;
      provider.registerActiveCallRoute(route);
    }
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final provider = _callProvider;
    if (provider != null &&
        !provider.hasActiveCall &&
        provider.conflictCallId != null &&
        (widget.callId.isEmpty ||
            provider.conflictCallId == widget.callId ||
            provider.conflictCallId == _activeConflictCallId)) {
      provider.clearConflictCall();
    }
    if (_callRoute != null) {
      provider?.unregisterActiveCallRoute(_callRoute);
    }
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    super.dispose();
  }

  String? _resolvePeerUserId(CallStateProvider callProvider) {
    final explicit = widget.peerUserId?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final myId = callProvider.currentUserId;
    final call =
        _activeMatchesTarget(callProvider) ? callProvider.activeCall : null;
    if (call != null) {
      for (final p in call.participants) {
        if (p.userId.isNotEmpty && p.userId != 'local' && p.userId != myId) {
          return p.userId;
        }
      }
      if (call.chatId.isNotEmpty) {
        final cached =
            ChatInstantCache.instance.getSync(call.chatId)?.chat?.otherUserId;
        if (cached != null && cached.isNotEmpty) return cached;
      }
    }
    final wCid = widget.chatId?.trim();
    if (wCid != null && wCid.isNotEmpty) {
      final cached = ChatInstantCache.instance.getSync(wCid)?.chat?.otherUserId;
      if (cached != null && cached.isNotEmpty) return cached;
    }
    return null;
  }

  String _resolvePeerTitle(CallStateProvider callProvider, String? peerUserId) {
    final activeCall =
        _activeMatchesTarget(callProvider) ? callProvider.activeCall : null;
    final raw = widget.peerName ?? activeCall?.title ?? 'Видеозвонок';
    if (!ContactsService.shouldResolveUserIdentity(peerUserId)) return raw;
    return ContactsService.resolvePeerName(peerUserId, raw);
  }

  String? _resolvePeerAvatar(
    CallStateProvider callProvider,
    String? peerUserId,
  ) {
    final activeCall =
        _activeMatchesTarget(callProvider) ? callProvider.activeCall : null;
    final remoteAvatar = activeCall?.participants
        .where((p) => p.userId == peerUserId)
        .firstOrNull
        ?.avatarUrl;
    final raw = widget.peerAvatarUrl ?? remoteAvatar;
    if (!ContactsService.shouldResolveUserIdentity(peerUserId)) return raw;
    return ContactsService.resolvePeerAvatarUrl(peerUserId, raw);
  }

  void _minimizeCall(CallStateProvider provider) {
    HapticFeedback.lightImpact();
    if (_activeMatchesTarget(provider)) {
      provider.setMinimized(true);
    }
    Navigator.of(context).maybePop();
  }

  Future<void> _endCall(CallStateProvider provider) async {
    if (_isLeavingCall) return;
    _isLeavingCall = true;
    _hadActiveCall = false;
    HapticFeedback.mediumImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    if (!provider.hasActiveCall || _activeMatchesTarget(provider)) {
      provider.leaveCall();
    }
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _onTapScreenShare(CallStateProvider provider) async {
    if (provider.isScreenSharing) {
      final updated = await StreamQualitySheet.show(
        context,
        initialConfig: provider.streamConfig,
        isUpdatingActiveStream: true,
        onStopStream: () => provider.stopScreenShare(),
      );
      if (updated != null) {
        await provider.updateScreenShareQuality(updated);
      }
      return;
    }
    StreamConfig? config;
    if (kIsWeb ||
        (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux)) {
      config = await StreamQualitySheet.show(
        context,
        initialConfig: provider.streamConfig,
      );
    } else {
      config = await DesktopSourcePickerModal.show(
        context,
        initialConfig: provider.streamConfig,
      );
    }
    if (config != null) {
      await provider.startScreenShare(config);
    }
  }

  void _openMainStageFullscreen(
    CallStateProvider callProvider,
    String peerTitle, {
    String? peerUserId,
  }) {
    final hasScreenShare =
        callProvider.hasScreenShareStream || callProvider.isScreenSharing;
    final hasRemoteVideo = callProvider.hasRemoteVideoStream;
    final hasLocalVideo =
        callProvider.hasLocalVideoStream && callProvider.isVideoOn;
    if (!hasScreenShare && !hasRemoteVideo && !hasLocalVideo) return;

    final stream = callProvider.focusedStream;
    final openAsScreenShare = callProvider.hasScreenShareStream ||
        (callProvider.isScreenSharing && !hasRemoteVideo);
    final streamerTitle = stream != null
        ? ContactsService.resolvePeerName(
            stream.streamerId,
            stream.streamerName,
          )
        : peerTitle;
    CallFullscreenVideoModal.show(
      context,
      title: openAsScreenShare
          ? (callProvider.isSelfScreenShare
              ? 'Ваша трансляция экрана'
              : 'Трансляция $streamerTitle')
          : (hasRemoteVideo ? peerTitle : 'Вы'),
      subtitle: callProvider.formattedDuration,
      participantUserId: openAsScreenShare
          ? (callProvider.isSelfScreenShare ? null : stream?.streamerId)
          : (hasRemoteVideo ? peerUserId : 'local'),
      isScreenShare: openAsScreenShare,
      mirror: !openAsScreenShare && !hasRemoteVideo && hasLocalVideo && callProvider.isFrontCamera,
      fallbackRenderer: openAsScreenShare
          ? callProvider.screenShareRenderer
          : (hasRemoteVideo
              ? callProvider.remoteRenderer
              : callProvider.localRenderer),
    );
  }

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final matchesTarget = _activeMatchesTarget(callProvider);
    if (!callProvider.hasActiveCall &&
        callProvider.conflictCallId != null &&
        !_showingTransferDialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && callProvider.conflictCallId != null) {
          _showDeviceTransferDialog(context, callProvider);
        }
      });
    }
    if (matchesTarget) {
      _hadActiveCall = true;
    } else if (_hadActiveCall &&
        !_isLeavingCall &&
        callProvider.conflictCallId == null &&
        !_showingTransferDialog) {
      _hadActiveCall = false;
      _isLeavingCall = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final err = callProvider.consumeLastCallError();
        if (err != null) {
          GlassToastService().showError(context, err);
        }
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
    final primaryColor = Theme.of(context).colorScheme.primary;
    final resolvedPeerUserId = _resolvePeerUserId(callProvider);
    final peerTitle = _resolvePeerTitle(callProvider, resolvedPeerUserId);

    if (callProvider.hasActiveCall && !matchesTarget) {
      return Scaffold(
        backgroundColor: const Color(0xFF0A0D14),
        body: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.2),
                  radius: 1.0,
                  colors: [
                    primaryColor.withValues(alpha: 0.22),
                    const Color(0xFF0A0D14),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Row(
                      children: [
                        _buildTopCircleBtn(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Назад',
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.phone_in_talk_rounded,
                    size: 48,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    peerTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      'Вы уже находитесь в другом звонке',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                  const Spacer(),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final glassProvider = context.watch<LiquidGlassProvider>();
    final useGlass = glassProvider.enabled;
    final isFullGlass = glassProvider.isFull;
    final peerAvatarUrl = _resolvePeerAvatar(callProvider, resolvedPeerUserId);
    final stream = callProvider.focusedStream;

    final hasScreenShare = callProvider.hasScreenShareStream;
    final hasRemoteVideo = callProvider.hasRemoteVideoStream;
    final hasLocalVideo = callProvider.hasLocalVideoStream;
    final hasAnyStageVideo = hasScreenShare ||
        hasRemoteVideo ||
        (hasLocalVideo && callProvider.isVideoOn) ||
        callProvider.isScreenSharing;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_isLeavingCall && _activeMatchesTarget(callProvider)) {
          callProvider.setMinimized(true);
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0D14),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Main Stage: Screen Share > Remote Video > Local Video > Placeholder
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (hasAnyStageVideo) {
                    setState(() => _showControls = !_showControls);
                  }
                },
                child: hasScreenShare
                    ? InteractiveViewer(
                        minScale: 1.0,
                        maxScale: 4.0,
                        child: RTCVideoView(
                          callProvider.screenShareRenderer,
                          objectFit: RTCVideoViewObjectFit
                              .RTCVideoViewObjectFitContain,
                        ),
                      )
                    : hasRemoteVideo
                        ? InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 3.5,
                            child: RotatedBox(
                              quarterTurns: callProvider
                                      .getParticipantRotation('remote') ~/
                                  90,
                              child: RTCVideoView(
                                callProvider.remoteRenderer,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitCover,
                              ),
                            ),
                          )
                        : hasLocalVideo && callProvider.isVideoOn
                            ? RotatedBox(
                                quarterTurns: callProvider
                                        .getParticipantRotation('local') ~/
                                    90,
                                child: RTCVideoView(
                                  callProvider.localRenderer,
                                  mirror: callProvider.isFrontCamera,
                                  objectFit: RTCVideoViewObjectFit
                                      .RTCVideoViewObjectFitCover,
                                ),
                              )
                            : Container(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    center: const Alignment(0, -0.2),
                                    radius: 1.0,
                                    colors: [
                                      primaryColor.withValues(alpha: 0.25),
                                      const Color(0xFF0A0D14),
                                    ],
                                  ),
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Builder(
                                        builder: (_) {
                                          final ImageProvider? peerAvatarProvider =
                                              avatarImageProvider(
                                            peerAvatarUrl,
                                            maxDecodeDimension: 360,
                                          );
                                          return CircleAvatar(
                                            radius: 48,
                                            backgroundColor: primaryColor
                                                .withValues(alpha: 0.25),
                                            backgroundImage: peerAvatarProvider,
                                            onBackgroundImageError:
                                                peerAvatarProvider != null
                                                    ? (_, __) {}
                                                    : null,
                                            child: peerAvatarProvider == null
                                                ? Text(
                                                    peerTitle.trim().isNotEmpty
                                                        ? Characters(
                                                            peerTitle.trim(),
                                                          ).first.toUpperCase()
                                                        : '?',
                                                    style: const TextStyle(
                                                      fontSize: 36,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : null,
                                          );
                                        },
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        peerTitle,
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        callProvider.formattedDuration,
                                        style: TextStyle(
                                          fontSize: 15,
                                          color: Colors.white
                                              .withValues(alpha: 0.7),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
              ),
            ),

            // Draggable Local Camera Self-View when remote video or screen share is on main stage
            if (hasLocalVideo &&
                callProvider.isVideoOn &&
                (hasRemoteVideo || hasScreenShare))
              Builder(
                builder: (context) {
                  final screenSize = MediaQuery.sizeOf(context);
                  final padding = MediaQuery.paddingOf(context);
                  final double maxRight = (screenSize.width - 112.0 - 12.0)
                      .clamp(12.0, double.infinity);
                  final double minTop = padding.top + 64.0;
                  final double maxTop =
                      (screenSize.height - 156.0 - padding.bottom - 104.0)
                          .clamp(minTop, double.infinity);
                  final double clampedRight =
                      _localPreviewOffset.dx.clamp(12.0, maxRight);
                  final double clampedTop =
                      _localPreviewOffset.dy.clamp(minTop, maxTop);
                  return Positioned(
                    right: clampedRight,
                    top: clampedTop,
                    child: GestureDetector(
                      onPanUpdate: (d) {
                        setState(() {
                          _localPreviewOffset = Offset(
                            (_localPreviewOffset.dx - d.delta.dx)
                                .clamp(12.0, maxRight),
                            (_localPreviewOffset.dy + d.delta.dy)
                                .clamp(minTop, maxTop),
                          );
                        });
                      },
                      onTap: () {
                        CallFullscreenVideoModal.show(
                          context,
                          title: 'Ваша камера',
                          subtitle: callProvider.formattedDuration,
                          participantUserId: 'local',
                          mirror: callProvider.isFrontCamera,
                          fallbackRenderer: callProvider.localRenderer,
                        );
                      },
                      child: Container(
                        width: 112,
                        height: 156,
                        padding: const EdgeInsets.all(1.2),
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16.5),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              RotatedBox(
                                quarterTurns: callProvider
                                        .getParticipantRotation('local') ~/
                                    90,
                                child: RTCVideoView(
                                  callProvider.localRenderer,
                                  mirror: callProvider.isFrontCamera,
                                  objectFit: RTCVideoViewObjectFit
                                      .RTCVideoViewObjectFitCover,
                                ),
                              ),
                              Positioned(
                                right: 6,
                                top: 6,
                                child: GestureDetector(
                                  onTap: () => callProvider.switchCamera(),
                                  child: Container(
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.black.withValues(alpha: 0.55),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.cameraswitch_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),

            // Top Header & Bottom Dock
            if (_showControls || !hasAnyStageVideo)
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: [
                          _buildTopCircleBtn(
                            icon: Icons.keyboard_arrow_down_rounded,
                            tooltip: 'Свернуть в окно (PiP)',
                            onTap: () => _minimizeCall(callProvider),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          peerTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                        Text(
                                          callProvider.formattedDuration,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.white
                                                .withValues(alpha: 0.72),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (stream != null)
                                    GestureDetector(
                                      onTap: () async {
                                        if (callProvider.isSelfScreenShare) {
                                          await _onTapScreenShare(callProvider);
                                          return;
                                        }
                                        final q =
                                            await ViewerQualitySelectorSheet.show(
                                          context,
                                          currentQuality:
                                              callProvider.viewerQuality,
                                          stream: stream,
                                        );
                                        if (q != null) {
                                          callProvider.setViewerQuality(q);
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          gradient: const LinearGradient(
                                            colors: [
                                              Color(0xFFFF8F00),
                                              Color(0xFFFF5722),
                                            ],
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          stream.qualityBadge,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (hasAnyStageVideo) ...[
                            const SizedBox(width: 8),
                            _buildTopCircleBtn(
                              icon: Icons.open_in_full_rounded,
                              tooltip: 'На весь экран',
                              onTap: () => _openMainStageFullscreen(
                                callProvider,
                                peerTitle,
                                peerUserId: resolvedPeerUserId,
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          _buildTopCircleBtn(
                            icon: Icons.rotate_90_degrees_cw_rounded,
                            tooltip: 'Повернуть видео на 90°',
                            onTap: () {
                              HapticFeedback.selectionClick();
                              callProvider.rotateParticipant(
                                hasRemoteVideo ? 'remote' : 'local',
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                          _buildTopCircleBtn(
                            icon: Icons.cameraswitch_rounded,
                            tooltip: 'Сменить камеру',
                            onTap: () => callProvider.switchCamera(),
                          ),
                        ],
                      ),
                    ),
                  if (callProvider.isWhiteboardOpen)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(22),
                          child: InteractiveWhiteboard(
                            roomId: callProvider.activeCall?.id ?? widget.callId,
                            chatId: callProvider.activeCall?.chatId ?? widget.chatId,
                            title: 'Доска • $peerTitle',
                            embeddedInCall: true,
                            onClose: () => callProvider.setWhiteboardOpen(false),
                          ),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (callProvider.isScreenSharing)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor:
                                  Colors.black.withValues(alpha: 0.65),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () {
                              CallFullscreenVideoModal.show(
                                context,
                                title: 'Ваша трансляция экрана',
                                subtitle: callProvider.formattedDuration,
                                isScreenShare: true,
                                fallbackRenderer:
                                    callProvider.screenShareRenderer,
                              );
                            },
                            icon: const Icon(
                              Icons.screen_share_rounded,
                              size: 17,
                            ),
                            label: Text(
                              'Экран (${callProvider.streamConfig.badgeLabel})',
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor:
                                  Colors.redAccent.withValues(alpha: 0.28),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => callProvider.stopScreenShare(),
                            icon: const Icon(
                              Icons.stop_screen_share_rounded,
                              size: 17,
                            ),
                            label: const Text('Стоп'),
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    child: SizedBox(
                      height: 74,
                      width: double.infinity,
                      child: useGlass
                          ? LiquidGlassLens(
                              style: glassProvider.createStyle(
                                context: context,
                                cornerRadius: 37,
                                color: Colors.black.withValues(alpha: 0.35),
                                refractionIndex: isFullGlass ? 1.12 : 1.05,
                                refractionWidth: 24.0,
                              ),
                              child: _buildBottomControls(
                                callProvider,
                                primaryColor,
                              ),
                            )
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(37),
                              child: BackdropFilter.grouped(
                                filter:
                                    ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                                child: Container(
                                  height: 74,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF141822)
                                        .withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(37),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.14),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: _buildBottomControls(
                                    callProvider,
                                    primaryColor,
                                  ),
                                ),
                              ),
                            ),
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

  Widget _buildTopCircleBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 0.8,
            ),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }

  Widget _buildBottomControls(
    CallStateProvider callProvider,
    Color primaryColor,
  ) {
    final controls = <Widget>[
      _buildDockIcon(
        icon: callProvider.isMuted
            ? Icons.mic_off_rounded
            : Icons.mic_rounded,
        label: callProvider.isMuted ? 'Вкл. микр.' : 'Микрофон',
        danger: callProvider.isMuted,
        active: !callProvider.isMuted,
        onTap: () => callProvider.toggleMute(),
      ),
      _buildDockIcon(
        icon: callProvider.isVideoOn
            ? Icons.videocam_rounded
            : Icons.videocam_off_rounded,
        label: 'Камера',
        active: callProvider.isVideoOn,
        onTap: () => callProvider.toggleVideo(),
      ),
      if (callProvider.isVideoOn)
        _buildDockIcon(
          icon: Icons.flip_camera_ios_rounded,
          label: 'Перевернуть',
          active: true,
          accentColor: primaryColor,
          onTap: () => callProvider.switchCamera(),
        ),
      if (callProvider.isScreenSharing) ...[
        _buildDockIcon(
          icon: Icons.stop_screen_share_rounded,
          label: 'Стоп экран',
          danger: true,
          active: true,
          onTap: () {
            HapticFeedback.mediumImpact();
            callProvider.stopScreenShare();
          },
        ),
        _buildDockIcon(
          icon: Icons.tune_rounded,
          label: callProvider.streamConfig.badgeLabel,
          active: true,
          accentColor: primaryColor,
          onTap: () => _onTapScreenShare(callProvider),
        ),
      ] else
        _buildDockIcon(
          icon: Icons.screen_share_rounded,
          label: 'Go Live',
          active: false,
          accentColor: primaryColor,
          onTap: () => _onTapScreenShare(callProvider),
        ),
      _buildDockIcon(
        icon: Icons.draw_rounded,
        label: 'Доска',
        active: callProvider.isWhiteboardOpen,
        accentColor: const Color(0xFFAA00FF),
        onTap: () => callProvider.toggleWhiteboard(),
      ),
      _buildDockIcon(
        icon: callProvider.isSpeakerOn
            ? Icons.volume_up_rounded
            : Icons.hearing_rounded,
        label: 'Динамик',
        active: callProvider.isSpeakerOn,
        onTap: () => callProvider.toggleSpeaker(),
      ),
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _endCall(callProvider),
        child: Container(
          width: 50,
          height: 50,
          decoration: const BoxDecoration(
            color: Colors.redAccent,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.call_end_rounded,
            color: Colors.white,
            size: 24,
          ),
        ),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: (constraints.maxWidth - 20).clamp(0.0, double.infinity),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (int i = 0; i < controls.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  controls[i],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDockIcon({
    required IconData icon,
    required String label,
    bool active = false,
    bool danger = false,
    Color? accentColor,
    required VoidCallback onTap,
  }) {
    final bg = danger
        ? Colors.redAccent.withValues(alpha: 0.24)
        : (active
            ? (accentColor ?? Colors.white).withValues(alpha: 0.22)
            : Colors.white.withValues(alpha: 0.08));
    final fg = danger ? Colors.redAccent : Colors.white;

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, color: fg, size: 21),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: Colors.white.withValues(alpha: 0.82),
            ),
          ),
        ],
      ),
    );
  }
}