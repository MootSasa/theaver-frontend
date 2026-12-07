import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/browser_data_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'browser_vault_and_data_screen.dart';

/// Dedicated sub-screen consolidating the in-app browser toggle, saved
/// passwords / autofill vault, cookies / site data, and data clearing.
class InAppBrowserSettingsScreen extends StatelessWidget {
  const InAppBrowserSettingsScreen({super.key});

  Future<void> _confirmAndClearBrowserData(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    HapticUtils.tap();
    final confirm = await showTheavDialog<bool>(
          context: context,
          title: l10n.translate('settings_clear_browser_data_title'),
          message: l10n.translate('settings_clear_browser_data_confirm'),
          actions: [
            TheavDialogAction<bool>(
              label: l10n.translate('storage_cancel'),
              result: false,
            ),
            TheavDialogAction<bool>(
              label: l10n.translate('storage_clear'),
              result: true,
              isDestructive: true,
            ),
          ],
        ) ??
        false;
    if (!confirm) return;
    await BrowserDataService.instance.clearHistoryAndCookies();
    if (context.mounted) {
      GlassToastService().show(
        context,
        l10n.translate('settings_clear_browser_data_done'),
        icon: Icons.check_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SettingsFloatingScaffold(
      title: l10n.translate('settings_in_app_browser_title'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: SettingsService().inAppBrowserNotifier,
            builder: (context, inAppBrowser, _) {
              return TheavInsetGroup(
                footer: l10n.translate(
                  inAppBrowser
                      ? 'settings_in_app_browser_on'
                      : 'settings_in_app_browser_off',
                ),
                children: [
                  TheavListRow(
                    key: const ValueKey<String>('settings_in_app_browser_tile'),
                    leading: iconoir.Internet(
                      width: 22,
                      height: 22,
                      color: inAppBrowser ? palette.primary : palette.subtext,
                    ),
                    title: l10n.translate('settings_in_app_browser_title'),
                    trailing: TheavSwitch(
                      value: inAppBrowser,
                      onChanged: (val) =>
                          SettingsService().setInAppBrowser(val),
                    ),
                    onTap: () =>
                        SettingsService().setInAppBrowser(!inAppBrowser),
                  ),
                ],
              );
            },
          ),
          TheavInsetGroup(
            header: l10n.trOr(
              'chat_settings_browser_data_section',
              'Данные браузера',
            ),
            children: [
              TheavListRow(
                key: const ValueKey<String>('settings_browser_vault_tile'),
                leading: iconoir.Key(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('settings_browser_vault_title'),
                subtitle: l10n.translate('settings_browser_vault_subtitle'),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.of(context).push(
                    SwipeBackPageRoute<void>(
                      builder: (_) =>
                          const BrowserVaultAndDataScreen(initialSection: 0),
                    ),
                  );
                },
              ),
              TheavListRow(
                key: const ValueKey<String>('settings_browser_cookies_tile'),
                leading: iconoir.Database(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('settings_browser_cookies_sites_title'),
                subtitle:
                    l10n.translate('settings_browser_cookies_sites_subtitle'),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.of(context).push(
                    SwipeBackPageRoute<void>(
                      builder: (_) =>
                          const BrowserVaultAndDataScreen(initialSection: 2),
                    ),
                  );
                },
              ),
              TheavListRow(
                key: const ValueKey<String>('settings_clear_browser_data_tile'),
                leading: iconoir.Trash(
                  width: 22,
                  height: 22,
                  color: palette.error,
                ),
                title: l10n.translate('settings_clear_browser_data_title'),
                subtitle:
                    l10n.translate('settings_clear_browser_data_subtitle'),
                isDestructive: true,
                onTap: () => _confirmAndClearBrowserData(context, l10n),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
