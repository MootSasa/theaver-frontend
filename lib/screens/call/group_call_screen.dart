import 'dart:io' show Platform;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import '../../config/app_config.dart';
import '../../models/call_models.dart';
import '../../services/call_state_provider.dart';
import '../../services/contacts_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../utils/image_utils.dart';
import '../../widgets/call/call_fullscreen_video_modal.dart';
import '../../widgets/call/desktop_source_picker_modal.dart';
import '../../widgets/call/soundboard_sheet.dart';
import '../../widgets/call/stream_quality_sheet.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/whiteboard/interactive_whiteboard.dart';

/// Group Voice/Video Call, Go Live Screen Share Stage, and Community Stage Room Screen.
///
/// Can be pushed full-screen or embedded (`embedded: true`) inside the right pane of
/// `CommunityScreen` on desktop.
class GroupCallScreen extends StatefulWidget {
  final String callId;
  final String userId;
  final String? chatId;
  final String? communityId;
  final String? title;
  final bool isStage;
  final bool embedded;
  final VoidCallback? onLeave;

  const GroupCallScreen({
    super.key,
    required this.callId,
    required this.userId,
    this.chatId,
    this.communityId,
    this.title,
    this.isStage = false,
    this.embedded = false,
    this.onLeave,
  });

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  static const List<String> _quickReactions = ['👍', '❤️', '🔥', '🎉', '👏', '😂'];
  bool _isFocusView = true;
  bool _showingTransferDialog = false;
  String? _activeConflictCallId;
  bool _hadActiveCall = false;
  bool _isLeavingCall = false;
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

  String _resolvedParticipantName(
    CallStateProvider callProvider,
    CallParticipant p,
  ) {
    final isSelf = p.userId == callProvider.currentUserId || p.userId == 'local';
    if (isSelf || !ContactsService.shouldResolveUserIdentity(p.userId)) {
      return p.displayName;
    }
    return ContactsService.resolvePeerName(p.userId, p.displayName);
  }

  String? _resolvedParticipantAvatar(
    CallStateProvider callProvider,
    CallParticipant p,
  ) {
    final isSelf = p.userId == callProvider.currentUserId || p.userId == 'local';
    final raw = (isSelf || !ContactsService.shouldResolveUserIdentity(p.userId))
        ? p.avatarUrl
        : ContactsService.resolvePeerAvatarUrl(p.userId, p.avatarUrl);
    return AppConfig.resolveMediaUrl(raw) ?? raw;
  }

  String _resolvedStreamerName(
    CallStateProvider callProvider,
    CallStream s,
  ) {
    final isMine =
        s.streamerId == callProvider.currentUserId || s.streamerId == 'local';
    if (isMine || !ContactsService.shouldResolveUserIdentity(s.streamerId)) {
      return s.streamerName;
    }
    return ContactsService.resolvePeerName(s.streamerId, s.streamerName);
  }

  void _leaveGroupCall(CallStateProvider callProvider) {
    if (_isLeavingCall) return;
    _isLeavingCall = true;
    _hadActiveCall = false;
    HapticFeedback.mediumImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    if (!callProvider.hasActiveCall || _activeMatchesTarget(callProvider)) {
      callProvider.leaveCall();
    }
    widget.onLeave?.call();
    if (!widget.embedded && mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _showDeviceTransferDialog(BuildContext context, CallStateProvider callProvider) {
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
      widget.onLeave?.call();
      if (!widget.embedded && mounted) {
        Navigator.of(context).maybePop();
      }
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
          backgroundColor: const Color(0xFF171C28),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Звонок на другом устройстве',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          content: const Text(
            'Вы уже подключены к этому звонку с другого устройства. Перевести звонок на это устройство?',
            style: TextStyle(color: Colors.white70, fontSize: 14),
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
                  chatTitle: widget.title,
                  isVideo: false,
                );
                if (!transferred && mounted && context.mounted) {
                  GlassToastService().showError(
                    context,
                    callProvider.consumeLastCallError() ??
                        'Не удалось перенести звонок',
                  );
                  if (!_isLeavingCall) {
                    _isLeavingCall = true;
                    widget.onLeave?.call();
                    if (!widget.embedded) {
                      Navigator.of(context).maybePop();
                    }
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

  Widget _buildStreamFilmstrip(
    BuildContext context,
    CallStateProvider callProvider,
    List<CallStream> streams,
    CallStream? focused,
  ) {
    if (streams.length <= 1) return const SizedBox.shrink();
    return Container(
      height: 44,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: streams.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final s = streams[index];
          final isSelected = focused?.id == s.id;
          final isMine = s.streamerId == callProvider.currentUserId || s.streamerId == 'local';
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              callProvider.setFocusedStream(s);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFF5865F2).withValues(alpha: 0.3)
                    : Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected ? const Color(0xFF5865F2) : Colors.white24,
                  width: isSelected ? 1.5 : 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: Colors.redAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isMine ? 'Ваш экран' : _resolvedStreamerName(callProvider, s),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${s.resolutionHeight}p',
                    style: const TextStyle(fontSize: 10, color: Colors.white60),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGridStreamCard(
    BuildContext context,
    CallStateProvider callProvider,
    CallStream s,
    Color primaryColor,
  ) {
    final isMine = s.streamerId == callProvider.currentUserId || s.streamerId == 'local';
    final renderer = callProvider.rendererForStream(s.streamerId);
    final isRendering = renderer != null &&
        (isMine
            ? (callProvider.previewOwnScreenShare && renderer.srcObject != null)
            : (renderer.srcObject != null && renderer.srcObject!.getVideoTracks().isNotEmpty));

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        callProvider.setFocusedStream(s);
        setState(() => _isFocusView = true);
      },
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF171C28),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: const Color(0xFF5865F2).withValues(alpha: 0.6),
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isRendering)
              RTCVideoView(
                renderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else if (callProvider.screenSharePreviewOverride != null)
              Image(
                image: callProvider.screenSharePreviewOverride!,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
              )
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.screen_share_rounded, size: 36, color: Color(0xFF5865F2)),
                    const SizedBox(height: 6),
                    Text(
                      isMine ? 'Ваш стрим' : _resolvedStreamerName(callProvider, s),
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ],
                ),
              ),
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.redAccent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'LIVE',
                  style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            Positioned(
              bottom: 8,
              left: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isMine ? 'Ваш экран' : _resolvedStreamerName(callProvider, s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
      if (!widget.embedded &&
          (!provider.hasActiveCall || activeMatchesTarget)) {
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
          chatTitle:
              widget.title ?? (widget.isStage ? 'Трибуна' : 'Голосовой чат'),
          callType: widget.isStage ? 'stage' : 'group',
          communityId: widget.communityId,
          isVideo: false,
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
            provider.consumeLastCallError() ??
                'Не удалось подключиться к звонку',
          );
          if (!_isLeavingCall) {
            _isLeavingCall = true;
            widget.onLeave?.call();
            if (!widget.embedded) {
              Navigator.of(context).maybePop();
            }
          }
        }
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<CallStateProvider>();
    _callProvider = provider;
    if (widget.embedded) return;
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
    if (!widget.embedded && _callRoute != null) {
      provider?.unregisterActiveCallRoute(_callRoute);
    }
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    super.dispose();
  }

  Future<void> _onTapGoLive(CallStateProvider provider) async {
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
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    final StreamConfig? config;
    if (isDesktop) {
      config = await DesktopSourcePickerModal.show(
        context,
        initialConfig: provider.streamConfig,
      );
    } else {
      config = await StreamQualitySheet.show(
        context,
        initialConfig: provider.streamConfig,
      );
    }
    if (config != null) {
      await provider.startScreenShare(config);
    }
  }

  void _showParticipantOptions(
    BuildContext context,
    CallStateProvider provider,
    CallParticipant participant,
  ) {
    showTheavModalSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => const SizedBox.shrink(),
      customSheetBuilder: (ctx) {
        int vol = participant.volume;
        return StatefulBuilder(
          builder: (ctx, setModalState) => Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1.0,
            child: TheavSheetSurface(
              cornerRadius: 24.0,
              matteColor: const Color(0xFF161A24),
              glassTintOverride: const Color(0x9E161A24),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragEnd: (d) {
                            if ((d.primaryVelocity ?? 0.0) > 650.0) {
                              Navigator.of(ctx).maybePop();
                            }
                          },
                          child: Container(
                            width: 112,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            alignment: Alignment.center,
                            child: Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                ValueListenableBuilder<int>(
                  valueListenable: ContactsService.revisionNotifier,
                  builder: (_, __, ___) {
                    final resolvedName =
                        _resolvedParticipantName(provider, participant);
                    final resolvedAvatar =
                        _resolvedParticipantAvatar(provider, participant);
                    final avatarProvider = (resolvedAvatar != null &&
                            resolvedAvatar.isNotEmpty)
                        ? avatarImageProvider(
                            resolvedAvatar,
                            maxDecodeDimension: 240,
                          )
                        : null;
                    return Row(
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.25),
                          backgroundImage: avatarProvider,
                          onBackgroundImageError:
                              avatarProvider != null ? (_, __) {} : null,
                          child: avatarProvider == null
                              ? Text(
                                  resolvedName.isNotEmpty
                                      ? resolvedName[0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                )
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                resolvedName,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                'Роль: ${participant.role}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white60,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),
                if (participant.userId != provider.currentUserId &&
                    participant.userId != 'local') ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Индивидуальная громкость',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                      Text(
                        '$vol%',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  AdaptiveSlider(
                    value: vol.toDouble(),
                    min: 0,
                    max: 200,
                    divisions: 40,
                    onChanged: (v) {
                      setModalState(() => vol = v.round());
                      provider.setParticipantVolume(participant.userId, vol);
                    },
                  ),
                  if (widget.isStage && participant.role == 'listener')
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.record_voice_over_rounded,
                        color: Color(0xFF00E676),
                      ),
                      title: const Text(
                        'Пригласить на трибуну (Спикер)',
                        style: TextStyle(color: Colors.white),
                      ),
                      onTap: () {
                        provider.moderateParticipant(
                          participant.userId,
                          'promote_speaker',
                        );
                        Navigator.of(ctx).pop();
                      },
                    ),
                  if (widget.isStage && participant.role == 'speaker')
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.hearing_rounded,
                        color: Colors.amberAccent,
                      ),
                      title: const Text(
                        'Перевести в слушатели',
                        style: TextStyle(color: Colors.white),
                      ),
                      onTap: () {
                        provider.moderateParticipant(
                          participant.userId,
                          'demote_listener',
                        );
                        Navigator.of(ctx).pop();
                      },
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      participant.serverMuted
                          ? Icons.mic_rounded
                          : Icons.mic_off_rounded,
                      color: Colors.orangeAccent,
                    ),
                    title: Text(
                      participant.serverMuted
                          ? 'Включить микрофон на сервере'
                          : 'Отключить микрофон на сервере',
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      provider.moderateParticipant(
                        participant.userId,
                        participant.serverMuted ? 'unmute' : 'mute',
                      );
                      Navigator.of(ctx).pop();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      participant.serverDeafened
                          ? Icons.headset_rounded
                          : Icons.headset_off_rounded,
                      color: Colors.orangeAccent,
                    ),
                    title: Text(
                      participant.serverDeafened
                          ? 'Включить звук на сервере'
                          : 'Отключить звук на сервере',
                      style: const TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      provider.moderateParticipant(
                        participant.userId,
                        participant.serverDeafened ? 'undeafen' : 'deafen',
                      );
                      Navigator.of(ctx).pop();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.person_remove_rounded,
                      color: Colors.redAccent,
                    ),
                    title: const Text(
                      'Отключить от голосового канала',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    onTap: () {
                      provider.moderateParticipant(participant.userId, 'kick');
                      Navigator.of(ctx).pop();
                    },
                  ),
                ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showReactionsSheet(BuildContext context, CallStateProvider provider) {
    showTheavModalSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => const SizedBox.shrink(),
      customSheetBuilder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
        child: TheavSheetSurface(
          cornerRadius: 24.0,
          matteColor: const Color(0xFF161A24),
          glassTintOverride: const Color(0x9E161A24),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Отправить реакцию или звук (Soundboard)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: _quickReactions.map((emoji) {
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.lightImpact();
                          provider.sendReaction(emoji);
                          Navigator.of(ctx).pop();
                        },
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(emoji, style: const TextStyle(fontSize: 24)),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final matchesTarget = _activeMatchesTarget(callProvider);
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
        widget.onLeave?.call();
        if (!widget.embedded && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }

    if (callProvider.hasActiveCall && !matchesTarget) {
      final channelTitle =
          widget.title ?? (widget.isStage ? 'Трибуна' : 'Голосовой канал');
      final busyContent = Column(
        children: [
          if (!widget.embedded)
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(context).padding.top + 8,
                16,
                0,
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                    tooltip: 'Назад',
                  ),
                ],
              ),
            ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.phone_in_talk_rounded,
                      size: 46,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      channelTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Вы уже находитесь в другом звонке',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
      if (widget.embedded) {
        return Container(
          color: const Color(0xFF0E121B),
          child: busyContent,
        );
      }
      return Scaffold(
        backgroundColor: const Color(0xFF0E121B),
        body: busyContent,
      );
    }

    final glassProvider = context.watch<LiquidGlassProvider>();
    final useGlass = glassProvider.enabled;
    final isFullGlass = glassProvider.isFull;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final call = matchesTarget ? callProvider.activeCall : null;
    final participants = call?.participants ?? const <CallParticipant>[];
    final streams = call?.streams ?? const <CallStream>[];
    final stream = matchesTarget ? callProvider.focusedStream : null;
    final title =
        widget.title ?? call?.title ?? (widget.isStage ? 'Трибуна' : 'Голосовой канал');

    if (!callProvider.hasActiveCall &&
        callProvider.conflictCallId != null &&
        !_showingTransferDialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && callProvider.conflictCallId != null) {
          _showDeviceTransferDialog(context, callProvider);
        }
      });
    }

    final content = Stack(
      children: [
        Column(
          children: [
            // Header
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                widget.embedded ? 12 : MediaQuery.of(context).padding.top + 8,
                16,
                10,
              ),
              child: Row(
                children: [
                  if (!widget.embedded)
                    IconButton(
                      onPressed: () {
                        if (_activeMatchesTarget(callProvider)) {
                          callProvider.setMinimized(true);
                        }
                        Navigator.of(context).maybePop();
                      },
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                      tooltip: 'Свернуть',
                    ),
                  Icon(
                    widget.isStage
                        ? Icons.podcasts_rounded
                        : Icons.volume_up_rounded,
                    color: const Color(0xFF00E676),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${participants.length} участн. • ${callProvider.formattedDuration}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if ((call?.streams.isNotEmpty ?? false) || callProvider.isScreenSharing) ...[
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _isFocusView = !_isFocusView);
                      },
                      icon: Icon(
                        _isFocusView ? Icons.grid_view_rounded : Icons.view_sidebar_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      tooltip: _isFocusView ? 'Режим сетки (Grid View)' : 'Режим фокуса (Focus View)',
                    ),
                    const SizedBox(width: 4),
                  ],
                  // Server Recording Button
                  GestureDetector(
                    onTap: () => callProvider.toggleRecording(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: callProvider.isRecording
                            ? Colors.redAccent.withValues(alpha: 0.24)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: callProvider.isRecording
                              ? Colors.redAccent
                              : Colors.white24,
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: callProvider.isRecording
                                  ? Colors.redAccent
                                  : Colors.white54,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            callProvider.isRecording ? 'REC' : 'Запись',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      callProvider.toggleHighFidelityAudio();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(callProvider.highFidelityAudio
                              ? 'Hi-Fi звук включён (48 кГц Opus)'
                              : 'Стандартный звук'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: callProvider.highFidelityAudio
                            ? const Color(0xFF00E676).withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: callProvider.highFidelityAudio
                              ? const Color(0xFF00E676)
                              : Colors.white24,
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 13,
                            color: callProvider.highFidelityAudio
                                ? const Color(0xFF00E676)
                                : Colors.white60,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Hi-Fi',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: callProvider.highFidelityAudio
                                  ? const Color(0xFF00E676)
                                  : Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            if (_isFocusView && call != null && call.streams.length > 1)
              _buildStreamFilmstrip(context, callProvider, call.streams, stream),

            // Active High-FPS Go Live Stage (if a stream is active in focus view)
            if (_isFocusView && stream != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: GestureDetector(
                  onTap: () {
                    final streamRenderer = callProvider.rendererForStream(stream.streamerId) ??
                        callProvider.screenShareRenderer;
                    final streamerName =
                        _resolvedStreamerName(callProvider, stream);
                    CallFullscreenVideoModal.show(
                      context,
                      title: callProvider.isSelfScreenShare
                          ? 'Ваша трансляция экрана'
                          : 'Трансляция $streamerName',
                      subtitle:
                          '${stream.resolutionWidth}×${stream.resolutionHeight} @ ${stream.fps} FPS • ${stream.codec}',
                      participantUserId: callProvider.isSelfScreenShare
                          ? null
                          : stream.streamerId,
                      isScreenShare: true,
                      fallbackRenderer: streamRenderer,
                    );
                  },
                  child: Container(
                    height: 220,
                    width: double.infinity,
                    padding: const EdgeInsets.all(1.2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF090B10),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: primaryColor.withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18.6),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (callProvider.hasScreenShareStream)
                            RTCVideoView(
                              callProvider.rendererForStream(stream.streamerId) ??
                                  callProvider.screenShareRenderer,
                              objectFit: RTCVideoViewObjectFit
                                  .RTCVideoViewObjectFitContain,
                            )
                          else if (callProvider.screenSharePreviewOverride != null)
                            Image(
                              image: callProvider.screenSharePreviewOverride!,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.high,
                            )
                          else
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  32,
                                  16,
                                  12,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.screen_share_rounded,
                                      size: 38,
                                      color: primaryColor,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      callProvider.isSelfScreenShare
                                          ? 'Вы делитесь экраном'
                                          : 'Трансляция ${_resolvedStreamerName(callProvider, stream)}',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${stream.resolutionWidth}×${stream.resolutionHeight} @ ${stream.fps} FPS • ${stream.codec} • ${(stream.bitrateKbps / 1000).toStringAsFixed(1)} Mbps',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white70,
                                      ),
                                    ),
                                    if (callProvider.isSelfScreenShare) ...[
                                      const SizedBox(height: 12),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              backgroundColor: Colors.white
                                                  .withValues(alpha: 0.1),
                                              foregroundColor: Colors.white,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 6,
                                              ),
                                            ),
                                            onPressed: () {
                                              HapticFeedback.selectionClick();
                                              callProvider
                                                  .setPreviewOwnScreenShare(
                                                true,
                                              );
                                            },
                                            icon: const Icon(
                                              Icons.visibility_rounded,
                                              size: 15,
                                            ),
                                            label: const Text(
                                              'Превью',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              backgroundColor: Colors.redAccent
                                                  .withValues(alpha: 0.22),
                                              foregroundColor: Colors.redAccent,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 6,
                                              ),
                                            ),
                                            onPressed: () {
                                              HapticFeedback.mediumImpact();
                                              callProvider.stopScreenShare();
                                            },
                                            icon: const Icon(
                                              Icons.stop_screen_share_rounded,
                                              size: 15,
                                            ),
                                            label: const Text(
                                              'Остановить',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          if (callProvider.isSelfScreenShare &&
                              callProvider.previewOwnScreenShare)
                            Positioned(
                              right: 12,
                              bottom: 10,
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  callProvider.setPreviewOwnScreenShare(false);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: Colors.white24,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.visibility_off_rounded,
                                        size: 14,
                                        color: Colors.white,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'Скрыть превью',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            left: 12,
                            top: 10,
                            right: 12,
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.redAccent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'LIVE',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${stream.qualityBadge} • ${stream.codec}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFFFAB40),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                GestureDetector(
                                  onTap: () async {
                                    if (callProvider.isSelfScreenShare) {
                                      await _onTapGoLive(callProvider);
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
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.black.withValues(alpha: 0.65),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: Colors.white24,
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          callProvider.isSelfScreenShare
                                              ? Icons.tune_rounded
                                              : Icons.hd_rounded,
                                          size: 15,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          callProvider.isSelfScreenShare
                                              ? 'Качество'
                                              : callProvider
                                                  .viewerQuality.shortLabel,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: Colors.white24,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.open_in_full_rounded,
                                    size: 15,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Interactive Miro-style Collaborative Whiteboard Stage OR Participants Grid
            if (callProvider.isWhiteboardOpen)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    0,
                    12,
                    96 + (widget.embedded ? 0 : MediaQuery.of(context).padding.bottom),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: InteractiveWhiteboard(
                      roomId: call?.id ?? widget.callId,
                      chatId: call?.chatId ?? widget.chatId,
                      title: 'Доска • $title',
                      embeddedInCall: true,
                      onClose: () => callProvider.setWhiteboardOpen(false),
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.05,
                ),
                itemCount: (!_isFocusView && streams.isNotEmpty)
                    ? streams.length + participants.length
                    : participants.length,
                itemBuilder: (context, index) {
                  if (!_isFocusView && streams.isNotEmpty && index < streams.length) {
                    return _buildGridStreamCard(
                      context,
                      callProvider,
                      streams[index],
                      primaryColor,
                    );
                  }
                  final pIndex = (!_isFocusView && streams.isNotEmpty)
                      ? index - streams.length
                      : index;
                  final participant = participants[pIndex];
                  final isSelf =
                      participant.userId == callProvider.currentUserId ||
                      participant.userId == 'local';
                  final videoRenderer =
                      callProvider.rendererForParticipant(participant.userId);
                  final showVideo =
                      participant.isVideoOn && videoRenderer != null;
                  final canOpenScreenShare = participant.isScreenSharing &&
                      (callProvider.hasScreenShareStream ||
                          (isSelf && callProvider.isScreenSharing));
                  final participantName =
                      _resolvedParticipantName(callProvider, participant);
                  final resolvedAvatar =
                      _resolvedParticipantAvatar(callProvider, participant) ??
                          '';
                  final isSpeaking =
                      participant.isSpeaking && !participant.isMuted;
                  return GestureDetector(
                    onTap: () {
                      if (showVideo) {
                        CallFullscreenVideoModal.show(
                          context,
                          title: participantName,
                          subtitle: callProvider.formattedDuration,
                          participantUserId: participant.userId,
                          mirror: isSelf,
                          fallbackRenderer: videoRenderer,
                        );
                      } else if (canOpenScreenShare) {
                        CallFullscreenVideoModal.show(
                          context,
                          title: isSelf
                              ? 'Ваша трансляция экрана'
                              : 'Трансляция $participantName',
                          participantUserId: isSelf ? null : participant.userId,
                          isScreenShare: true,
                          fallbackRenderer: callProvider.screenShareRenderer,
                        );
                      } else {
                        _showParticipantOptions(
                          context,
                          callProvider,
                          participant,
                        );
                      }
                    },
                    onLongPress: () => _showParticipantOptions(
                      context,
                      callProvider,
                      participant,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: EdgeInsets.all(isSpeaking ? 2.0 : 1.0),
                      decoration: BoxDecoration(
                        color: const Color(0xFF171C28),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSpeaking
                              ? const Color(0xFF00E676)
                              : Colors.white.withValues(alpha: 0.08),
                          width: isSpeaking ? 2.0 : 1.0,
                        ),
                        boxShadow: isSpeaking
                            ? [
                                BoxShadow(
                                  color: const Color(0xFF00E676)
                                      .withValues(alpha: 0.22),
                                  blurRadius: 12,
                                ),
                              ]
                            : null,
                      ),
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(isSpeaking ? 18.0 : 18.8),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (showVideo) ...[
                              RotatedBox(
                                quarterTurns: callProvider
                                        .getParticipantRotation(
                                            participant.userId) ~/
                                    90,
                                child: RTCVideoView(
                                  videoRenderer,
                                  mirror: isSelf && callProvider.isFrontCamera,
                                  objectFit: RTCVideoViewObjectFit
                                      .RTCVideoViewObjectFitCover,
                                ),
                              ),
                              Positioned(
                                left: 8,
                                top: 8,
                                right: 8,
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            color: Colors.black
                                                .withValues(alpha: 0.55),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                            Icons.open_in_full_rounded,
                                            size: 13,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        if (isSelf) ...[
                                          GestureDetector(
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              callProvider.switchCamera();
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.all(5),
                                              decoration: BoxDecoration(
                                                color: Colors.black
                                                    .withValues(alpha: 0.55),
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.flip_camera_ios_rounded,
                                                size: 13,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                        GestureDetector(
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            callProvider.rotateParticipant(
                                              participant.userId,
                                            );
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.55),
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                              Icons.rotate_90_degrees_cw_rounded,
                                              size: 13,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    GestureDetector(
                                      onTap: () => _showParticipantOptions(
                                        context,
                                        callProvider,
                                        participant,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: Colors.black
                                              .withValues(alpha: 0.55),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.more_horiz_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    18,
                                    10,
                                    10,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.72),
                                      ],
                                    ),
                                  ),
                                  child: Text(
                                    participantName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ] else
                              Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Builder(
                                      builder: (_) {
                                        final ImageProvider? participantAvatarProvider =
                                            resolvedAvatar.isNotEmpty
                                                ? avatarImageProvider(
                                                    resolvedAvatar,
                                                    maxDecodeDimension: 240,
                                                  )
                                                : null;
                                        return CircleAvatar(
                                          radius: 30,
                                          backgroundColor:
                                              primaryColor.withValues(alpha: 0.26),
                                          backgroundImage:
                                              participantAvatarProvider,
                                          onBackgroundImageError:
                                              participantAvatarProvider != null
                                                  ? (_, __) {}
                                                  : null,
                                          child: participantAvatarProvider == null
                                              ? Text(
                                                  participantName.isNotEmpty
                                                      ? participantName[0]
                                                          .toUpperCase()
                                                      : '?',
                                                  style: const TextStyle(
                                                    fontSize: 22,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white,
                                                  ),
                                                )
                                              : null,
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 10),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      child: Text(
                                        participantName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            // Status badges (Muted / Deafened / Hand Raised / Screen Share)
                            Positioned(
                              right: 10,
                              bottom: 10,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (participant.isHandRaised)
                                    Container(
                                      margin: const EdgeInsets.only(right: 4),
                                      padding: const EdgeInsets.all(4),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFFFAB00),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.front_hand_rounded,
                                        size: 12,
                                        color: Colors.black,
                                      ),
                                    ),
                                  if (participant.isScreenSharing)
                                    Container(
                                      margin: const EdgeInsets.only(right: 4),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.redAccent,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'LIVE',
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  if (participant.isMuted)
                                    Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color: Colors.redAccent
                                            .withValues(alpha: 0.22),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.mic_off_rounded,
                                        size: 13,
                                        color: Colors.redAccent,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),

        // Floating Emoji Reactions
        if (callProvider.reactions.isNotEmpty)
          Positioned(
            right: 24,
            bottom: 104,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: callProvider.reactions.map((r) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      r.emoji,
                      style: const TextStyle(fontSize: 22),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

        // Bottom Control Dock (LiquidGlassLens or Material Matte)
        Positioned(
          left: 16,
          right: 16,
          bottom: 16 + (widget.embedded ? 0 : MediaQuery.of(context).padding.bottom),
          child: SizedBox(
            height: 70,
            width: double.infinity,
            child: useGlass
                ? LiquidGlassLens(
                    style: glassProvider.createStyle(
                      context: context,
                      cornerRadius: 35,
                      color: Colors.white.withValues(alpha: 0.08),
                      refractionIndex: isFullGlass ? 1.12 : 1.05,
                      refractionWidth: 24.0,
                    ),
                    child: _buildDockRow(context, callProvider, primaryColor),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(35),
                    child: BackdropFilter.grouped(
                      filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        height: 70,
                        decoration: BoxDecoration(
                          color: const Color(0xFF181D2A).withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(35),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.12),
                            width: 0.8,
                          ),
                        ),
                        child: _buildDockRow(
                          context,
                          callProvider,
                          primaryColor,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );

    if (widget.embedded) {
      return Container(
        color: const Color(0xFF0E121B),
        child: content,
      );
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_isLeavingCall && _activeMatchesTarget(callProvider)) {
          callProvider.setMinimized(true);
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0E121B),
        body: content,
      ),
    );
  }

  Widget _buildDockRow(
    BuildContext context,
    CallStateProvider callProvider,
    Color primaryColor,
  ) {
    final myParticipant = callProvider.activeCall?.participants
        .where((p) =>
            p.userId == callProvider.currentUserId || p.userId == 'local')
        .firstOrNull;
    final isStageListener =
        widget.isStage && (myParticipant?.role == 'listener');

    final items = <Widget>[
      _buildDockItem(
        icon: (callProvider.isMuted || isStageListener)
            ? Icons.mic_off_rounded
            : Icons.mic_rounded,
        label: isStageListener
            ? 'Слушатель'
            : (callProvider.isMuted ? 'Вкл. микр.' : 'Микрофон'),
        danger: callProvider.isMuted || isStageListener,
        active: !callProvider.isMuted && !isStageListener,
        onTap: () {
          if (isStageListener) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Поднимите руку, чтобы выступить на трибуне'),
                duration: Duration(seconds: 2),
              ),
            );
            return;
          }
          callProvider.toggleMute();
        },
      ),
      _buildDockItem(
        icon: callProvider.isDeafened
            ? Icons.headset_off_rounded
            : Icons.headset_rounded,
        label: 'Звук',
        danger: callProvider.isDeafened,
        active: !callProvider.isDeafened,
        onTap: () => callProvider.toggleDeafen(),
      ),
      if (!isStageListener)
        _buildDockItem(
          icon: callProvider.isVideoOn
              ? Icons.videocam_rounded
              : Icons.videocam_off_rounded,
          label: 'Видео',
          active: callProvider.isVideoOn,
          accentColor: primaryColor,
          onTap: () => callProvider.toggleVideo(),
        ),
      if (callProvider.isVideoOn && !isStageListener)
        _buildDockItem(
          icon: Icons.flip_camera_ios_rounded,
          label: 'Камера',
          active: true,
          accentColor: primaryColor,
          onTap: () => callProvider.switchCamera(),
        ),
      if (callProvider.isScreenSharing) ...[
        _buildDockItem(
          icon: Icons.stop_screen_share_rounded,
          label: 'Стоп экран',
          danger: true,
          active: true,
          onTap: () {
            HapticFeedback.mediumImpact();
            callProvider.stopScreenShare();
          },
        ),
        _buildDockItem(
          icon: Icons.tune_rounded,
          label: callProvider.streamConfig.badgeLabel,
          active: true,
          accentColor: primaryColor,
          onTap: () => _onTapGoLive(callProvider),
        ),
      ] else if (!isStageListener)
        _buildDockItem(
          icon: Icons.screen_share_rounded,
          label: 'Go Live',
          active: false,
          accentColor: primaryColor,
          onTap: () => _onTapGoLive(callProvider),
        ),
      _buildDockItem(
        icon: Icons.draw_rounded,
        label: 'Доска',
        active: callProvider.isWhiteboardOpen,
        accentColor: const Color(0xFFAA00FF),
        onTap: () => callProvider.toggleWhiteboard(),
      ),
      if (widget.isStage && isStageListener)
        _buildDockItem(
          icon: Icons.front_hand_rounded,
          label: 'Рука',
          active: callProvider.isHandRaised,
          accentColor: const Color(0xFFFFAB00),
          onTap: () => callProvider.toggleHandRaise(),
        )
      else
        _buildDockItem(
          icon: Icons.emoji_emotions_outlined,
          label: 'Реакции',
          onTap: () => _showReactionsSheet(context, callProvider),
        ),
      if (!isStageListener)
        _buildDockItem(
          icon: Icons.music_note_rounded,
          label: 'Звуки',
          onTap: () => SoundboardSheet.show(
            context,
            callId: callProvider.activeCall?.id ?? widget.callId,
            communityId: callProvider.activeCall?.communityId,
          ),
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: (constraints.maxWidth - 76).clamp(0.0, 9999.0),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (int i = 0; i < items.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          items[i],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _leaveGroupCall(callProvider),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.call_end_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDockItem({
    required IconData icon,
    required String label,
    bool active = false,
    bool danger = false,
    Color? accentColor,
    required VoidCallback onTap,
  }) {
    final bg = danger
        ? Colors.redAccent.withValues(alpha: 0.22)
        : (active
            ? (accentColor ?? Colors.white).withValues(alpha: 0.20)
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
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, color: fg, size: 20),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: Colors.white.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}