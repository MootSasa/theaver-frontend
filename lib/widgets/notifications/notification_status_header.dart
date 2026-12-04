import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/push_service_detector.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';

/// Compact theme-tinted header card at the top of Notifications & Sounds.
/// Surfaces the true delivery state (OS permission revoked, globally muted,
/// Quiet Hours active, or active push channel) together with the master switch.
class NotificationStatusHeader extends StatelessWidget {
  final bool notificationsEnabled;
  final bool osPermissionGranted;
  final bool isDndActive;
  final String? dndUntilLabel;
  final PushServiceType pushServiceType;
  final bool pushTokenReady;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback? onRequestOsPermission;

  const NotificationStatusHeader({
    super.key,
    required this.notificationsEnabled,
    required this.osPermissionGranted,
    required this.isDndActive,
    this.dndUntilLabel,
    required this.pushServiceType,
    required this.pushTokenReady,
    required this.onToggleEnabled,
    this.onRequestOsPermission,
  });

  String _channelTag(AppLocalizations l10n) {
    switch (pushServiceType) {
      case PushServiceType.gms:
        return 'FCM';
      case PushServiceType.hms:
        return 'HMS';
      case PushServiceType.none:
        return l10n.translate('notif_channel_local_short');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 240,
    );

    final bool blockedByOs = !osPermissionGranted;
    final Color warningColor =
        isDark ? const Color(0xFFFFC168) : const Color(0xFFD98200);
    final Color okDotColor =
        isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A);
    final Color accent = blockedByOs
        ? palette.error
        : (!notificationsEnabled
            ? palette.subtext
            : palette.primary);

    final Color cardFill = Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.13 : 0.085),
      palette.surface,
    );
    final Color badgeFill = accent.withValues(alpha: isDark ? 0.22 : 0.14);

    final Widget glyph;
    final String title;
    final String subtitle;

    if (blockedByOs) {
      glyph = iconoir.WarningTriangle(width: 22, height: 22, color: accent);
      title = l10n.translate('notif_status_os_denied_title');
      subtitle = l10n.translate('notif_status_os_denied_desc');
    } else if (!notificationsEnabled) {
      glyph = iconoir.BellOff(width: 22, height: 22, color: accent);
      title = l10n.translate('notif_status_off_title');
      subtitle = l10n.translate('notif_status_off_desc');
    } else if (isDndActive) {
      glyph = iconoir.HalfMoon(width: 22, height: 22, color: accent);
      title = l10n.translate('notif_status_dnd_title');
      subtitle = dndUntilLabel != null && dndUntilLabel!.isNotEmpty
          ? l10n
              .translate('notif_status_dnd_until')
              .replaceAll('{time}', dndUntilLabel!)
          : l10n.translate('notifications_dnd_title');
    } else {
      glyph = iconoir.BellNotification(width: 22, height: 22, color: accent);
      title = l10n.translate('notif_status_active_title');
      subtitle = l10n.translate('notif_status_active_desc');
    }

    final bool showChannelPill =
        !blockedByOs && notificationsEnabled;
    final Color dotColor = pushServiceType == PushServiceType.none
        ? warningColor
        : (pushTokenReady ? okDotColor : warningColor);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: duration,
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: badgeFill,
                    shape: BoxShape.circle,
                  ),
                  child: Center(child: glyph),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.onSurface,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (showChannelPill) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.onSurface
                                    .withValues(alpha: isDark ? 0.08 : 0.06),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    _channelTag(l10n),
                                    style: TextStyle(
                                      color: palette.subtext,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 13,
                          height: 1.32,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                TheavSwitch(
                  value: notificationsEnabled,
                  onChanged: onToggleEnabled,
                ),
              ],
            ),
            if (blockedByOs && onRequestOsPermission != null) ...[
              const SizedBox(height: 12),
              Material(
                color: palette.error.withValues(alpha: isDark ? 0.22 : 0.13),
                borderRadius: BorderRadius.circular(13),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onRequestOsPermission,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.translate('notif_status_os_denied_cta'),
                            style: TextStyle(
                              color: palette.error,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        iconoir.NavArrowRight(
                          width: 17,
                          height: 17,
                          color: palette.error,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
