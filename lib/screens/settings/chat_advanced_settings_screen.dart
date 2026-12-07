import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/emoji_haptic_service.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Advanced / niche chat interaction preferences tucked away from the primary
/// [ChatSettingsScreen].
class ChatAdvancedSettingsScreen extends StatelessWidget {
  const ChatAdvancedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SettingsFloatingScaffold(
      title: l10n.trOr('chat_settings_advanced_title', 'Расширенные настройки'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          ListenableBuilder(
            listenable: EmojiHapticService.instance,
            builder: (context, _) {
              final hapticService = EmojiHapticService.instance;
              final enabled = hapticService.isUniformHaptics;
              return TheavInsetGroup(
                header: l10n.trOr(
                  'chat_settings_advanced_feedback_section',
                  'Отклик и эффекты',
                ),
                children: [
                  TheavListRow(
                    key: const ValueKey<String>(
                      'chat_advanced_uniform_haptics_tile',
                    ),
                    leading: iconoir.SingleTapGesture(
                      width: 22,
                      height: 22,
                      color: enabled ? palette.primary : palette.subtext,
                    ),
                    title: l10n.translate('settings_haptic_uniform_title'),
                    subtitle:
                        l10n.translate('settings_haptic_uniform_subtitle'),
                    trailing: TheavSwitch(
                      value: enabled,
                      onChanged: (val) => hapticService.setUniformHaptics(val),
                    ),
                    onTap: () => hapticService.setUniformHaptics(!enabled),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
