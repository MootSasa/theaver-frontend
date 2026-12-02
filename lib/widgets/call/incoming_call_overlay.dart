import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/call_models.dart';
import '../../services/call_state_provider.dart';
import '../../services/contacts_service.dart';
import '../../utils/image_utils.dart';

/// Global incoming-call overlay mounted inside `MaterialApp.builder`.
///
/// Shown whenever `CallStateProvider.hasIncomingCall` is true — e.g. when a user
/// taps the incoming-call notification body (`open_call`), wakes the device via
/// full-screen intent, or receives a call on Web/Desktop while the app is open.
class IncomingCallOverlay extends StatelessWidget {
  final VoidCallback onCallAccepted;

  const IncomingCallOverlay({
    super.key,
    required this.onCallAccepted,
  });

  String _subtitle(BuildContext context, CallSession call) {
    final l10n = AppLocalizations.of(context);
    final isEn = l10n?.locale.languageCode.toLowerCase().startsWith('en') ?? false;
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
    for (final p in call.participants) {
      if (p.avatarUrl != null && p.avatarUrl!.isNotEmpty) {
        raw = p.avatarUrl;
        break;
      }
    }
    if (!call.isGroupOrCommunity &&
        ContactsService.shouldResolveUserIdentity(call.initiatorId)) {
      raw = ContactsService.resolvePeerAvatarUrl(call.initiatorId, raw);
    }
    return getValidAvatarUrl(raw);
  }

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final incoming = callProvider.incomingCall;
    if (!callProvider.hasIncomingCall || incoming == null) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topInset = MediaQuery.of(context).padding.top;
    final callerName = _resolveCallerName(incoming);
    final avatarUrl = _resolveCallerAvatar(incoming);
    final initial = callerName.trim().isNotEmpty
        ? callerName.trim().characters.first.toUpperCase()
        : '?';
    final isEn =
        AppLocalizations.of(context)?.locale.languageCode.toLowerCase().startsWith('en') ??
            false;

    return Positioned(
      top: topInset + 10,
      left: 12,
      right: 12,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Material(
                color: isDark
                    ? const Color(0xFF151922).withValues(alpha: 0.92)
                    : Colors.white.withValues(alpha: 0.95),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(
                    color: const Color(0xFF2ECC71).withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                ),
                elevation: 12,
                shadowColor: Colors.black.withValues(alpha: 0.35),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: const Color(0xFF2ECC71).withValues(alpha: 0.18),
                        backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
                            ? NetworkImage(avatarUrl)
                            : null,
                        child: (avatarUrl == null || avatarUrl.isEmpty)
                            ? Text(
                                initial,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : const Color(0xFF1B5E20),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              callerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.none,
                                color: isDark ? Colors.white : const Color(0xFF111827),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _subtitle(context, incoming),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                decoration: TextDecoration.none,
                                color: isDark
                                    ? const Color(0xFF81C784)
                                    : const Color(0xFF2E7D32),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        label: isEn ? 'Decline' : 'Отклонить',
                        button: true,
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.mediumImpact();
                            callProvider.declineIncomingCall();
                          },
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: const BoxDecoration(
                              color: Color(0xFFE74C3C),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.call_end_rounded,
                              color: Colors.white,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                      if (incoming.isVideo) ...[
                        const SizedBox(width: 8),
                        Semantics(
                          label: isEn ? 'Accept (Audio)' : 'Принять (аудио)',
                          button: true,
                          child: InkWell(
                            onTap: () async {
                              HapticFeedback.mediumImpact();
                              final session = await callProvider.acceptIncomingCall(
                                isVideo: false,
                              );
                              if (session != null) {
                                onCallAccepted();
                              }
                            },
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: const BoxDecoration(
                                color: Color(0xFF27AE60),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.call_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Semantics(
                        label: incoming.isVideo
                            ? (isEn ? 'Accept (Video)' : 'Принять (видео)')
                            : (isEn ? 'Accept' : 'Принять'),
                        button: true,
                        child: InkWell(
                          onTap: () async {
                            HapticFeedback.mediumImpact();
                            final session = await callProvider.acceptIncomingCall(
                              isVideo: incoming.isVideo,
                            );
                            if (session != null) {
                              onCallAccepted();
                            }
                          },
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: const BoxDecoration(
                              color: Color(0xFF2ECC71),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              incoming.isVideo
                                  ? Icons.videocam_rounded
                                  : Icons.call_rounded,
                              color: Colors.white,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
