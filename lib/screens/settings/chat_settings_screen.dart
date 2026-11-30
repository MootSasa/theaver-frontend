import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/browser_data_service.dart';
import '../../services/emoji_haptic_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/settings_service.dart';
import '../../theme/theme_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/chat_swipe_setting_card.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'browser_vault_and_data_screen.dart';
import 'folders_screen.dart';

/// Screen for chat behavior and interaction settings: folders shortcut,
/// swipe gesture, uniform haptics, Enter to send, raise to listen, and the
/// in-app browser controls.
class ChatSettingsScreen extends StatelessWidget {
  const ChatSettingsScreen({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final themeProvider = Provider.of<ThemeProvider?>(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activePrimary = themeProvider != null
        ? (isDark
                ? themeProvider.activeDarkTheme
                : themeProvider.activeLightTheme)
            .palette
            .primary
        : Theme.of(context).colorScheme.primary;

    final listView = ListView(
      padding: EdgeInsets.only(
        top: SettingsFloatingHeader.topClearanceOf(context) + 4,
        bottom: 30,
      ),
      children: [
        // Quick link to chat folders organization
        ListTile(
          key: const ValueKey('chat_settings_folders_tile'),
          leading: iconoir.Folder(
            width: 22,
            height: 22,
            color: activePrimary,
          ),
          title: Text(l10n.translate('settings_folders')),
          subtitle: Text(
            l10n.trOr(
              'chat_settings_folders_subtitle',
              'Сортировка диалогов и вкладки',
            ),
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            HapticUtils.tap();
            Navigator.push(
              context,
              SwipeBackPageRoute<void>(
                builder: (_) => const FoldersScreen(),
              ),
            );
          },
        ),

        const SizedBox(height: 12),

        // Chat Swipe Gesture Setting (Theaver style)
        const ChatSwipeSettingCard(),

        const SizedBox(height: 12),

        // Emoji & Dice Uniform Haptic Feedback Setting
        ListenableBuilder(
          listenable: EmojiHapticService.instance,
          builder: (context, _) {
            final hapticService = EmojiHapticService.instance;
            return ListTile(
              leading: iconoir.SingleTapGesture(
                color: hapticService.isUniformHaptics
                    ? activePrimary
                    : Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(l10n.translate('settings_haptic_uniform_title')),
              subtitle: Text(
                l10n.translate('settings_haptic_uniform_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: AdaptiveSwitch(
                value: hapticService.isUniformHaptics,
                onChanged: (val) => hapticService.setUniformHaptics(val),
              ),
            );
          },
        ),

        const SizedBox(height: 6),

        // Send by Enter / Ctrl+Enter Setting
        ValueListenableBuilder<bool>(
          valueListenable: SettingsService().sendByEnterNotifier,
          builder: (context, sendByEnter, _) {
            return ListTile(
              leading: iconoir.SendDiagonal(
                color: sendByEnter ? activePrimary : Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(l10n.translate('settings_send_by_enter_title')),
              subtitle: Text(
                l10n.translate(
                  sendByEnter
                      ? 'settings_send_by_enter_subtitle_on'
                      : 'settings_send_by_enter_subtitle_off',
                ),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: AdaptiveSwitch(
                value: sendByEnter,
                onChanged: (val) => SettingsService().setSendByEnter(val),
              ),
            );
          },
        ),

        const SizedBox(height: 6),

        // Raise to Listen Setting (Proximity Sensor + Earpiece routing)
        ValueListenableBuilder<bool>(
          valueListenable: SettingsService().raiseToListenNotifier,
          builder: (context, raiseToListen, _) {
            return ListTile(
              leading: iconoir.SoundHigh(
                color: raiseToListen ? activePrimary : Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(l10n.translate('settings_raise_to_listen_title')),
              subtitle: Text(
                l10n.translate('settings_raise_to_listen_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: AdaptiveSwitch(
                value: raiseToListen,
                onChanged: (val) => SettingsService().setRaiseToListen(val),
              ),
            );
          },
        ),

        if (!kIsWeb) ...[
          const SizedBox(height: 6),
          if (LinkOpener.isInAppBrowserSupported) ...[
            ValueListenableBuilder<bool>(
              valueListenable: SettingsService().inAppBrowserNotifier,
              builder: (context, inAppBrowser, _) {
                return ListTile(
                  key: const ValueKey('settings_in_app_browser_tile'),
                  leading: iconoir.Internet(
                    color: inAppBrowser ? activePrimary : Colors.grey,
                    width: 22,
                    height: 22,
                  ),
                  title: Text(
                    l10n.translate('settings_in_app_browser_title'),
                  ),
                  subtitle: Text(
                    l10n.translate(
                      inAppBrowser
                          ? 'settings_in_app_browser_on'
                          : 'settings_in_app_browser_off',
                    ),
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  trailing: AdaptiveSwitch(
                    value: inAppBrowser,
                    onChanged: (val) => SettingsService().setInAppBrowser(val),
                  ),
                  onTap: () => _showInAppBrowserSheet(context, l10n, inAppBrowser),
                );
              },
            ),
            const SizedBox(height: 6),
            ListTile(
              key: const ValueKey('settings_browser_vault_tile'),
              leading: const Icon(
                Icons.key_rounded,
                color: Colors.grey,
                size: 22,
              ),
              title: Text(l10n.translate('settings_browser_vault_title')),
              subtitle: Text(
                l10n.translate('settings_browser_vault_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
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
            ListTile(
              key: const ValueKey('settings_browser_cookies_tile'),
              leading: const Icon(
                Icons.cookie_outlined,
                color: Colors.grey,
                size: 22,
              ),
              title: Text(
                l10n.translate('settings_browser_cookies_sites_title'),
              ),
              subtitle: Text(
                l10n.translate('settings_browser_cookies_sites_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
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
            ListTile(
              key: const ValueKey('settings_clear_browser_data_tile'),
              leading: const iconoir.Trash(
                color: Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(
                l10n.translate('settings_clear_browser_data_title'),
              ),
              subtitle: Text(
                l10n.translate('settings_clear_browser_data_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              onTap: () => _confirmAndClearBrowserData(context, l10n),
            ),
          ] else ...[
            ListTile(
              key: const ValueKey('settings_in_app_browser_tile'),
              enabled: false,
              leading: const iconoir.Internet(
                color: Colors.grey,
                width: 22,
                height: 22,
              ),
              title: Text(
                l10n.translate('settings_in_app_browser_title'),
                style: const TextStyle(color: Colors.grey),
              ),
              subtitle: Text(
                context.trOr(
                  'settings_in_app_browser_unsupported',
                  l10n.locale.languageCode == 'en'
                      ? 'In-app WebView browser is unavailable on this platform — links open in your system browser'
                      : 'Встроенный браузер недоступен на этой платформе — ссылки открываются в системном браузере',
                ),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              trailing: const AdaptiveSwitch(
                value: false,
                onChanged: null,
              ),
            ),
            const SizedBox(height: 6),
            ListTile(
              key: const ValueKey('settings_browser_vault_tile'),
              leading: const Icon(
                Icons.key_rounded,
                color: Colors.grey,
                size: 22,
              ),
              title: Text(l10n.translate('settings_browser_vault_title')),
              subtitle: Text(
                l10n.translate('settings_browser_vault_subtitle'),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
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
          ],
        ],
      ],
    );

    return SettingsFloatingScaffold(
      title: l10n.translate('settings_chat_settings'),
      body: listView,
    );
  }

  Future<void> _showInAppBrowserSheet(
    BuildContext context,
    AppLocalizations l10n,
    bool inAppBrowser,
  ) async {
    HapticUtils.tap();
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('settings_in_app_browser_sheet_title'),
      showCloseButton: true,
      builder: (sheetCtx) {
        final palette = sheetCtx.theav;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: iconoir.Internet(
                width: 22,
                height: 22,
                color: inAppBrowser ? palette.primary : palette.subtext,
              ),
              title: Text(
                l10n.translate('settings_in_app_browser_option_internal'),
              ),
              subtitle: Text(
                l10n.translate('settings_in_app_browser_on'),
                style: TextStyle(fontSize: 12, color: palette.subtext),
              ),
              trailing: inAppBrowser
                  ? Icon(Icons.check_rounded, color: palette.primary)
                  : null,
              onTap: () async {
                await SettingsService().setInAppBrowser(true);
                if (sheetCtx.mounted) {
                  Navigator.of(sheetCtx).pop();
                }
              },
            ),
            ListTile(
              leading: iconoir.OpenNewWindow(
                width: 22,
                height: 22,
                color: !inAppBrowser ? palette.primary : palette.subtext,
              ),
              title: Text(
                l10n.translate('settings_in_app_browser_option_external'),
              ),
              subtitle: Text(
                l10n.translate('settings_in_app_browser_off'),
                style: TextStyle(fontSize: 12, color: palette.subtext),
              ),
              trailing: !inAppBrowser
                  ? Icon(Icons.check_rounded, color: palette.primary)
                  : null,
              onTap: () async {
                await SettingsService().setInAppBrowser(false);
                if (sheetCtx.mounted) {
                  Navigator.of(sheetCtx).pop();
                }
              },
            ),
          ],
        );
      },
    );
  }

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
        icon: Icons.check,
      );
    }
  }
}
