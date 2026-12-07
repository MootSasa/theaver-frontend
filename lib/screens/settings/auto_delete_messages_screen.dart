import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Telegram-style global auto-delete timer for newly started private chats.
class AutoDeleteMessagesScreen extends StatelessWidget {
  const AutoDeleteMessagesScreen({super.key});

  static const List<int> presetsSeconds = [
    0,
    86400, // 24 hours
    604800, // 7 days
    2592000, // 30 days
  ];

  static String formatLabel(AppLocalizations l10n, int seconds) {
    switch (seconds) {
      case 86400:
        return l10n.translate('privacy_auto_delete_24h');
      case 604800:
        return l10n.translate('privacy_auto_delete_7d');
      case 2592000:
        return l10n.translate('privacy_auto_delete_30d');
      default:
        return l10n.translate('privacy_auto_delete_off');
    }
  }

  static String formatShortBadge(AppLocalizations l10n, int seconds) {
    switch (seconds) {
      case 86400:
        return l10n.translate('privacy_auto_delete_short_24h');
      case 604800:
        return l10n.translate('privacy_auto_delete_short_7d');
      case 2592000:
        return l10n.translate('privacy_auto_delete_short_30d');
      default:
        return l10n.translate('privacy_off');
    }
  }

  double _progressFor(int seconds) {
    return switch (seconds) {
      86400 => 0.34,
      604800 => 0.67,
      2592000 => 1.0,
      _ => 0.0,
    };
  }

  Future<void> _select(BuildContext context, int seconds) async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    if (provider.privacy.defaultMessageAutoDeleteTime == seconds) return;
    final ok = await provider.updatePrivacyField(
      'default_message_auto_delete_time',
      seconds,
    );
    if (!context.mounted) return;
    if (!ok) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 10;

    return SettingsFloatingScaffold(
      title: l10n.translate('privacy_auto_delete_title'),
      body: Consumer<PrivacySettingsProvider>(
        builder: (context, provider, _) {
          final current = provider.privacy.defaultMessageAutoDeleteTime;

          return ListView(
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: 32,
            ),
            children: [
              Center(
                child: Column(
                  children: [
                    PrivacyStateEmblem(
                      kind: PrivacyEmblemKind.autoDelete,
                      progress: _progressFor(current),
                      size: 84,
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Text(
                        l10n.translate('privacy_auto_delete_intro'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 13.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              TheavInsetGroup(
                header: l10n.translate('privacy_auto_delete_section'),
                footer: l10n.translate('privacy_auto_delete_footer'),
                dividerIndent: 16,
                children: [
                  for (final sec in presetsSeconds)
                    TheavListRow(
                      title: formatLabel(l10n, sec),
                      trailing: TheavCheckCircle(
                        selected: current == sec,
                        size: 22,
                      ),
                      onTap: () => _select(context, sec),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
