import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../design_system/theav_design_system.dart';
import '../user/avatar_with_status.dart';

/// Builds a concise, fully localized summary of per-chat notification overrides.
String formatNotificationExceptionSummary(
  AppLocalizations l10n,
  ChatNotificationSettings s,
) {
  final parts = <String>[];
  if (s.muteState == MuteState.muted) {
    parts.add(l10n.translate('notif_ex_muted'));
  } else if (s.muteState == MuteState.notMuted) {
    parts.add(l10n.translate('notif_ex_unmuted'));
  } else if (s.muteState == MuteState.mutedUntil && s.muteUntil != null) {
    final remaining = s.muteUntil!.difference(DateTime.now());
    if (remaining.inDays >= 1) {
      parts.add(
        l10n
            .translate('notif_ex_muted_days')
            .replaceAll('{days}', '${remaining.inDays}'),
      );
    } else if (remaining.inHours >= 1) {
      parts.add(
        l10n
            .translate('notif_ex_muted_hours')
            .replaceAll('{hours}', '${remaining.inHours}'),
      );
    } else if (!remaining.isNegative) {
      parts.add(l10n.translate('notif_ex_muted'));
    }
  }

  if (s.previewEnabled == false) {
    parts.add(l10n.translate('notif_ex_no_preview'));
  } else if (s.previewEnabled == true) {
    parts.add(l10n.translate('notif_ex_preview_on'));
  }
  if (s.soundEnabled == false) {
    parts.add(l10n.translate('notif_ex_sound_off'));
  }
  if (s.mentionsOnly) {
    parts.add(l10n.translate('chat_notif_mentions_only'));
  }
  if (s.keywords.isNotEmpty) {
    parts.add(
      l10n
          .translate('notif_ex_keywords_count')
          .replaceAll('{count}', '${s.keywords.length}'),
    );
  }
  return parts.isEmpty
      ? l10n.translate('notif_ex_custom')
      : parts.join(' • ');
}

/// Resolves display title & avatar for a [ChatNotificationException], honoring
/// contact overrides for private chats and cached DB metadata.
class ResolvedExceptionPeer {
  final String title;
  final String? avatarUrl;
  final String? peerUserId;
  final bool isPrivate;
  final bool canResolvePrivate;

  const ResolvedExceptionPeer({
    required this.title,
    required this.avatarUrl,
    required this.peerUserId,
    required this.isPrivate,
    required this.canResolvePrivate,
  });

  static ResolvedExceptionPeer resolve(
    ChatNotificationException ex, {
    DbChat? dbChat,
  }) {
    final cachedChat = ChatInstantCache.instance.getSync(ex.settings.chatId)?.chat;
    final isPrivate = ex.chatType == 'private';
    final isBot = cachedChat?.isBot ?? dbChat?.isBot ?? false;
    final rawPeerId = (ex.otherUserId != null && ex.otherUserId!.isNotEmpty)
        ? ex.otherUserId
        : (cachedChat?.otherUserId ?? dbChat?.otherUserId);
    final canResolvePrivate = isPrivate &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(rawPeerId);

    final title = canResolvePrivate
        ? ContactsService.resolvePeerName(
            rawPeerId,
            ex.chatTitle,
            isBot: isBot,
          )
        : ex.chatTitle;

    final baseAvatar =
        ex.avatarUrl ?? cachedChat?.avatarUrl ?? dbChat?.avatarUrl;
    final avatar = canResolvePrivate
        ? ContactsService.resolvePeerAvatarUrl(
            rawPeerId,
            baseAvatar,
            isBot: isBot,
          )
        : baseAvatar;

    return ResolvedExceptionPeer(
      title: title,
      avatarUrl: avatar,
      peerUserId: rawPeerId,
      isPrivate: isPrivate,
      canResolvePrivate: canResolvePrivate,
    );
  }
}

/// Unified Theaver row for a chat notification exception shared across
/// `ChatTypeNotificationsScreen` and `NotificationExceptionsScreen`.
class NotificationExceptionTile extends StatelessWidget {
  final ChatNotificationException exception;
  final DbChat? dbChat;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const NotificationExceptionTile({
    super.key,
    required this.exception,
    this.dbChat,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final peer = ResolvedExceptionPeer.resolve(exception, dbChat: dbChat);
    final summary = formatNotificationExceptionSummary(l10n, exception.settings);
    final isMuted = exception.settings.muteState == MuteState.muted ||
        (exception.settings.muteState == MuteState.mutedUntil &&
            (exception.settings.muteUntil?.isAfter(DateTime.now()) ?? false));
    final avatarProvider =
        !peer.isPrivate ? avatarImageProvider(peer.avatarUrl) : null;

    final Widget avatar = peer.isPrivate
        ? AvatarWithStatus(
            userId: peer.peerUserId,
            avatarUrl: peer.avatarUrl,
            name: peer.title,
            radius: 19,
            isOnline: false,
            resolveContactOverride: peer.canResolvePrivate,
          )
        : CircleAvatar(
            radius: 19,
            backgroundColor: palette.primary.withValues(alpha: isDark ? 0.2 : 0.13),
            backgroundImage: avatarProvider,
            onBackgroundImageError: avatarProvider != null ? (_, __) {} : null,
            child: avatarProvider == null
                ? Text(
                    peer.title.trim().isNotEmpty
                        ? peer.title.trim().characters.first.toUpperCase()
                        : '?',
                    style: TextStyle(
                      color: palette.primary,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  )
                : null,
          );

    return TheavListRow(
      leading: avatar,
      title: peer.title,
      subtitleWidget: Text(
        summary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isMuted
              ? (isDark ? const Color(0xFFFFC168) : const Color(0xFFC27200))
              : palette.subtext,
          fontSize: 13,
          height: 1.3,
        ),
      ),
      trailing: Tooltip(
        message: l10n.translate('notif_ex_remove_tooltip'),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticUtils.tap();
              onRemove();
            },
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: iconoir.Xmark(
                width: 17,
                height: 17,
                color: palette.subtext,
              ),
            ),
          ),
        ),
      ),
      onTap: onTap,
    );
  }
}
