import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/app_lock_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'passcode_screen.dart';

/// Dedicated Telegram-style App Lock & Passcode management screen:
/// welcome/setup view when unset; full lock controls (change/disable PIN,
/// biometrics, auto-lock timer, app-switcher blur, Android screenshot block)
/// once configured.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  bool _canUseBiometrics = false;

  @override
  void initState() {
    super.initState();
    _checkBiometrics();
  }

  Future<void> _checkBiometrics() async {
    final supported = await AppLockService.instance.canCheckBiometrics();
    if (mounted) {
      setState(() => _canUseBiometrics = supported);
    }
  }

  bool get _supportsScreenshotBlock => !kIsWeb && Platform.isAndroid;

  String _autoLockLabel(AppLocalizations l10n, String timeout) {
    switch (timeout) {
      case 'immediately':
        return l10n.translate('security_autolock_immediately');
      case '1min':
        return l10n.translate('security_autolock_1min');
      case '5min':
        return l10n.translate('security_autolock_5min');
      case '15min':
        return l10n.translate('security_autolock_15min');
      case '1hour':
        return l10n.translate('security_autolock_1hour');
      default:
        return timeout;
    }
  }

  void _openPinFlow(PasscodeMode mode) {
    Navigator.of(context).push(
      SwipeBackPageRoute(builder: (_) => PasscodeScreen(mode: mode)),
    );
  }

  void _showAutoLockPicker(BuildContext context, AppLockService appLock) {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    const options = ['immediately', '1min', '5min', '15min', '1hour'];
    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('security_auto_lock'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        children: [
          for (final opt in options)
            TheavListRow(
              title: _autoLockLabel(l10n, opt),
              trailing: TheavCheckCircle(
                selected: appLock.autoLockTimeout == opt,
                size: 22,
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                await appLock.setAutoLockTimeout(opt);
                await provider.saveAppLock(
                  AppLockSettings(
                    hasPin: appLock.hasPin,
                    biometricsEnabled: appLock.biometricsEnabled,
                    autoLockTimeout: opt,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 10;

    return SettingsFloatingScaffold(
      title: l10n.translate('security_app_lock'),
      body: Consumer<AppLockService>(
        builder: (context, appLock, _) {
          if (!appLock.hasPin) {
            return _buildSetupIntro(
              context,
              l10n,
              palette,
              appLock,
              topClearance,
            );
          }

          return ListView(
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: 32,
            ),
            children: [
              Center(
                child: Column(
                  children: [
                    const PrivacyStateEmblem(
                      kind: PrivacyEmblemKind.lock,
                      progress: 1.0,
                      size: 80,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.translate('passcode_enabled_status'),
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n
                          .translate('passcode_digits_active')
                          .replaceAll('{digits}', '${appLock.pinLength}'),
                      style: TextStyle(color: palette.subtext, fontSize: 13.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Lock(),
                      tone: PrivacyTone.lavender,
                    ),
                    title: l10n.translate('security_change_pin'),
                    showChevron: true,
                    onTap: () => _openPinFlow(PasscodeMode.change),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.LockSlash(),
                      tone: PrivacyTone.rose,
                    ),
                    title: l10n.translate('passcode_disable_action'),
                    isDestructive: true,
                    showChevron: true,
                    onTap: () => _openPinFlow(PasscodeMode.disable),
                  ),
                ],
              ),
              TheavInsetGroup(
                header: l10n.translate('passcode_protection_section'),
                footer: _supportsScreenshotBlock
                    ? l10n.translate('passcode_screenshots_footer')
                    : l10n.translate('passcode_recents_footer'),
                children: [
                  if (_canUseBiometrics)
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.Fingerprint(),
                        tone: PrivacyTone.sky,
                      ),
                      title: l10n.translate('security_biometrics'),
                      trailing: TheavSwitch(
                        value: appLock.biometricsEnabled,
                        onChanged: (v) async {
                          final provider =
                              context.read<PrivacySettingsProvider>();
                          await appLock.setBiometricsEnabled(v);
                          await provider.saveAppLock(
                            AppLockSettings(
                              hasPin: appLock.hasPin,
                              biometricsEnabled: appLock.biometricsEnabled,
                              autoLockTimeout: appLock.autoLockTimeout,
                            ),
                          );
                        },
                      ),
                    ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Timer(),
                      tone: PrivacyTone.lilac,
                    ),
                    title: l10n.translate('security_auto_lock'),
                    valueText: _autoLockLabel(l10n, appLock.autoLockTimeout),
                    showChevron: true,
                    onTap: () => _showAutoLockPicker(context, appLock),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.EyeClosed(),
                      tone: PrivacyTone.sage,
                    ),
                    title: l10n.translate('passcode_hide_in_recents'),
                    trailing: TheavSwitch(
                      value: appLock.hideInRecents,
                      onChanged: (v) => appLock.setHideInRecents(v),
                    ),
                  ),
                  if (_supportsScreenshotBlock)
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.Screenshot(),
                        tone: PrivacyTone.peach,
                      ),
                      title: l10n.translate('passcode_block_screenshots'),
                      trailing: TheavSwitch(
                        value: appLock.blockScreenshots,
                        onChanged: (v) => appLock.setBlockScreenshots(v),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSetupIntro(
    BuildContext context,
    AppLocalizations l10n,
    TheavPalette palette,
    AppLockService appLock,
    double topClearance,
  ) {
    return ListView(
      padding: EdgeInsets.only(
        top: topClearance + 16,
        left: 20,
        right: 20,
        bottom: 32,
      ),
      children: [
        Center(
          child: Column(
            children: [
              const PrivacyStateEmblem(
                kind: PrivacyEmblemKind.lock,
                progress: 0.0,
                size: 92,
              ),
              const SizedBox(height: 18),
              Text(
                l10n.translate('security_app_lock'),
                style: TextStyle(
                  color: palette.onSurface,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  l10n.translate('passcode_intro_description'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.subtext,
                    fontSize: 14,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: PrivacyActionButton(
                  label: l10n.translate('passcode_enable_button'),
                  onPressed: () => _openPinFlow(PasscodeMode.setup),
                ),
              ),
            ],
          ),
        ),
        if (_supportsScreenshotBlock) ...[
          const SizedBox(height: 28),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            footer: l10n.translate('passcode_screenshots_footer'),
            children: [
              TheavListRow(
                leading: const PrivacyIconBadge(
                  icon: iconoir.Screenshot(),
                  tone: PrivacyTone.peach,
                ),
                title: l10n.translate('passcode_block_screenshots'),
                trailing: TheavSwitch(
                  value: appLock.blockScreenshots,
                  onChanged: (v) => appLock.setBlockScreenshots(v),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
