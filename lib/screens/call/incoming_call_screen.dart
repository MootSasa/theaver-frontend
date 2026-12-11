import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/call_models.dart';
import '../../services/call_state_provider.dart';
import '../../services/contacts_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/image_utils.dart';
import 'group_call_screen.dart';
import 'video_call_screen.dart';
import 'voice_call_screen.dart';

/// Mounts [IncomingCallScreen] full-screen above `AppLockGate` ONLY when the
/// user explicitly taps the body of the OS incoming-call notification
/// (`open_call`) or Android wakes a locked screen via `fullScreenIntent`.
///
/// While browsing the app normally, incoming calls are announced strictly via
/// the native OS call notification — never via a floating in-app card.
class IncomingCallScreenHost extends StatelessWidget {
  final VoidCallback onCallAccepted;

  const IncomingCallScreenHost({
    super.key,
    required this.onCallAccepted,
  });

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final incoming = callProvider.incomingCall;
    if (!callProvider.showIncomingCallScreen ||
        !callProvider.hasIncomingCall ||
        incoming == null) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: IncomingCallScreen(
        call: incoming,
        onCallAccepted: onCallAccepted,
      ),
    );
  }
}

/// Full-screen incoming call screen (Telegram/WhatsApp style) shown on lock
/// screen wakeup or when tapping the body of the OS call notification.
class IncomingCallScreen extends StatefulWidget {
  final CallSession call;
  final VoidCallback onCallAccepted;

  const IncomingCallScreen({
    super.key,
    required this.call,
    required this.onCallAccepted,
  });

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_pulseCtrl.isAnimating) _pulseCtrl.stop();
      _pulseCtrl.value = 0.0;
    } else if (!_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  String _subtitle(BuildContext context, CallSession call) {
    final isEn = AppLocalizations.of(context)
            ?.locale
            .languageCode
            .toLowerCase()
            .startsWith('en') ??
        false;
    final isGroup = call.isGroupOrCommunity;
    if (call.isVideo) {
      if (isGroup) return isEn ? 'Incoming group video call' : 'Групповой видеозвонок';
      return isEn ? 'Incoming video call' : 'Входящий видеозвонок';
    }
    if (isGroup) return isEn ? 'Incoming group call' : 'Групповой звонок';
    return isEn ? 'Incoming voice call' : 'Входящий звонок';
  }

  String _resolveCallerName(CallSession call) {
    final fallback = call.title.isNotEmpty ? call.title : 'Theaver';
    if (call.isGroupOrCommunity) return fallback;
    final peerId = call.initiatorId;
    if (!ContactsService.shouldResolveUserIdentity(peerId)) return fallback;
    final resolved = ContactsService.resolvePeerName(peerId, call.title);
    return resolved.isNotEmpty ? resolved : fallback;
  }

  String? _resolveCallerAvatar(CallSession call) {
    String? raw;
    if (call.initiatorId.isNotEmpty) {
      for (final p in call.participants) {
        if (p.userId == call.initiatorId &&
            p.avatarUrl != null &&
            p.avatarUrl!.isNotEmpty) {
          raw = p.avatarUrl;
          break;
        }
      }
    }
    if (!call.isGroupOrCommunity &&
        ContactsService.shouldResolveUserIdentity(call.initiatorId)) {
      raw = ContactsService.resolvePeerAvatarUrl(call.initiatorId, raw);
    }
    return getValidAvatarUrl(raw);
  }

  Future<void> _accept(
    CallStateProvider callProvider, {
    required bool isVideo,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    HapticFeedback.mediumImpact();

    final call = widget.call;
    final callerName = _resolveCallerName(call);
    final callerAvatar = _resolveCallerAvatar(call);
    final peerUserId = !call.isGroupOrCommunity && call.initiatorId.isNotEmpty
        ? call.initiatorId
        : null;

    // Capture root navigator & context BEFORE awaiting acceptIncomingCall,
    // because acceptIncomingCall clears _incomingCall and unmounts this widget
    // immediately on notifyListeners().
    final nav = DeepLinkService().navigatorKey.currentState ??
        Navigator.maybeOf(context, rootNavigator: true);
    final rootCtx = DeepLinkService().navigatorKey.currentContext ??
        nav?.overlay?.context ??
        nav?.context;

    try {
      final session = await callProvider.acceptIncomingCall(isVideo: isVideo);
      if (session != null) {
        widget.onCallAccepted();
        return;
      }

      if (callProvider.conflictCallId != null) {
        final conflictId = callProvider.conflictCallId!;
        final activeNav = (nav != null && nav.mounted)
            ? nav
            : DeepLinkService().navigatorKey.currentState;
        if (activeNav != null && activeNav.mounted) {
          final isGroupCall =
              call.callType == 'group' ||
              call.callType == 'stage' ||
              call.isGroupOrCommunity;
          activeNav.push(
            MaterialPageRoute(
              builder: (_) => isGroupCall
                  ? GroupCallScreen(
                      callId: conflictId,
                      chatId: call.chatId,
                      communityId: call.communityId,
                      userId: callProvider.currentUserId ?? 'local',
                      title: callerName,
                      isStage: call.callType == 'stage',
                    )
                  : isVideo
                      ? VideoCallScreen(
                          callId: conflictId,
                          chatId: call.chatId,
                          isCaller: false,
                          peerUserId: peerUserId,
                          peerName: callerName,
                          peerAvatarUrl: callerAvatar,
                          autoEnableVideo: true,
                        )
                      : VoiceCallScreen(
                          callId: conflictId,
                          chatId: call.chatId,
                          isCaller: false,
                          peerUserId: peerUserId,
                          peerName: callerName,
                          peerAvatarUrl: callerAvatar,
                        ),
            ),
          );
        } else {
          final err = callProvider.consumeLastCallError() ??
              'Звонок уже активен на другом устройстве';
          callProvider.clearConflictCall();
          final toastCtx = (rootCtx != null && rootCtx.mounted)
              ? rootCtx
              : (DeepLinkService().navigatorKey.currentContext ??
                  (mounted ? context : null));
          if (toastCtx != null && toastCtx.mounted) {
            GlassToastService().showError(toastCtx, err);
          }
        }
        return;
      }

      final err = callProvider.consumeLastCallError();
      if (err != null) {
        final toastCtx = (rootCtx != null && rootCtx.mounted)
            ? rootCtx
            : (DeepLinkService().navigatorKey.currentContext ??
                (mounted ? context : null));
        if (toastCtx != null && toastCtx.mounted) {
          GlassToastService().showError(toastCtx, err);
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decline(CallStateProvider callProvider) async {
    if (_busy) return;
    setState(() => _busy = true);
    HapticFeedback.mediumImpact();
    try {
      await callProvider.declineIncomingCall();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final callProvider = context.read<CallStateProvider>();
    final call = widget.call;
    final callerName = _resolveCallerName(call);
    final avatarUrl = _resolveCallerAvatar(call);
    final initial = callerName.trim().isNotEmpty
        ? callerName.trim().characters.first.toUpperCase()
        : '?';
    final isEn = AppLocalizations.of(context)
            ?.locale
            .languageCode
            .toLowerCase()
            .startsWith('en') ??
        false;

    return Material(
      color: const Color(0xFF0B1117),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0.0, -0.35),
            radius: 1.15,
            colors: [
              Color(0xFF132A23),
              Color(0xFF0E1621),
              Color(0xFF090D12),
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              children: [
                Row(
                  children: [
                    Semantics(
                      label: isEn ? 'Back' : 'Свернуть',
                      button: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: () {
                          HapticFeedback.lightImpact();
                          callProvider.dismissIncomingCallScreen();
                        },
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white70,
                            size: 28,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                  ],
                ),
                const Spacer(flex: 2),
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (context, child) {
                    final scale = 1.0 + 0.16 * _pulseCtrl.value;
                    final alpha = (0.28 - 0.18 * _pulseCtrl.value).clamp(0.06, 0.30);
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        Transform.scale(
                          scale: scale,
                          child: Container(
                            width: 132,
                            height: 132,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF2ECC71).withValues(alpha: alpha),
                            ),
                          ),
                        ),
                        child!,
                      ],
                    );
                  },
                  child: Builder(
                    builder: (_) {
                      final ImageProvider? callerAvatarProvider =
                          avatarImageProvider(
                        avatarUrl,
                        maxDecodeDimension: 360,
                      );
                      return CircleAvatar(
                        radius: 56,
                        backgroundColor: const Color(0xFF1F382E),
                        backgroundImage: callerAvatarProvider,
                        onBackgroundImageError:
                            callerAvatarProvider != null ? (_, __) {} : null,
                        child: callerAvatarProvider == null
                            ? Text(
                                initial,
                                style: const TextStyle(
                                  fontSize: 40,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  decoration: TextDecoration.none,
                                ),
                              )
                            : null,
                      );
                    },
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  callerName,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    decoration: TextDecoration.none,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _subtitle(context, call),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF8BE2A8),
                    decoration: TextDecoration.none,
                  ),
                ),
                const Spacer(flex: 3),
                Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _IncomingCallActionButton(
                        icon: Icons.call_end_rounded,
                        label: isEn ? 'Decline' : 'Отклонить',
                        backgroundColor: const Color(0xFFE74C3C),
                        onTap: () => _decline(callProvider),
                      ),
                      if (call.isVideo)
                        _IncomingCallActionButton(
                          icon: Icons.call_rounded,
                          label: isEn ? 'Audio' : 'Аудио',
                          backgroundColor: const Color(0xFF27AE60),
                          onTap: () => _accept(callProvider, isVideo: false),
                        ),
                      _IncomingCallActionButton(
                        icon: call.isVideo
                            ? Icons.videocam_rounded
                            : Icons.call_rounded,
                        label: call.isVideo
                            ? (isEn ? 'Video' : 'Видео')
                            : (isEn ? 'Accept' : 'Принять'),
                        backgroundColor: const Color(0xFF2ECC71),
                        onTap: () => _accept(callProvider, isVideo: call.isVideo),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IncomingCallActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color backgroundColor;
  final VoidCallback onTap;

  const _IncomingCallActionButton({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(36),
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: backgroundColor,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: backgroundColor.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Icon(
                icon,
                color: Colors.white,
                size: 30,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.white70,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}
