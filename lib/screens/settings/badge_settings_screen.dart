import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

class BadgeSettingsScreen extends StatelessWidget {
  const BadgeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final motionDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 240);

    return SettingsFloatingScaffold(
      title: l10n.translate('notif_badge_screen_title'),
      body: Consumer<NotificationSettingsProvider>(
        builder: (context, provider, _) {
          final s = provider.globalSettings;

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(top: topClearance, bottom: 32),
            children: [
              TheavInsetGroup(
                header: l10n.translate('notif_badge_section'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.AppNotification(),
                    ),
                    title: l10n.translate('notif_badge_show'),
                    subtitle: l10n.translate('notifications_badge_desc'),
                    trailing: TheavSwitch(
                      value: s.badgeEnabled,
                      onChanged: (val) {
                        provider.updateGlobalSettings(badgeEnabled: val);
                      },
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: motionDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: s.badgeEnabled
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TheavInsetGroup(
                            header: l10n.translate('notif_badge_mode_section'),
                            dividerIndent: 16,
                            children: [
                              TheavListRow(
                                title:
                                    l10n.translate('notif_badge_mode_messages'),
                                subtitle: l10n.translate(
                                  'notif_badge_mode_messages_desc',
                                ),
                                trailing: TheavCheckCircle(
                                  selected: s.badgeMode == BadgeMode.messages,
                                  size: 22,
                                ),
                                onTap: () => provider.updateGlobalSettings(
                                  badgeMode: BadgeMode.messages,
                                ),
                              ),
                              TheavListRow(
                                title: l10n.translate('notif_badge_mode_chats'),
                                subtitle: l10n.translate(
                                  'notif_badge_mode_chats_desc',
                                ),
                                trailing: TheavCheckCircle(
                                  selected: s.badgeMode == BadgeMode.chats,
                                  size: 22,
                                ),
                                onTap: () => provider.updateGlobalSettings(
                                  badgeMode: BadgeMode.chats,
                                ),
                              ),
                            ],
                          ),
                          TheavInsetGroup(
                            header: l10n.translate('notif_badge_muted_section'),
                            children: [
                              TheavListRow(
                                leading: const PrivacyIconBadge(
                                  icon: iconoir.BellOff(),
                                ),
                                title:
                                    l10n.translate('notifications_include_muted'),
                                subtitle: l10n.translate(
                                  'notifications_include_muted_desc',
                                ),
                                trailing: TheavSwitch(
                                  value: s.includeMutedChats,
                                  onChanged: (val) {
                                    provider.updateGlobalSettings(
                                      includeMutedChats: val,
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          );
        },
      ),
    );
  }
}
