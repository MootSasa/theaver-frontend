import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/campaign_provider.dart';
import '../../services/peer_customization_cache.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Language selector screen with a "System default" option, native + localized
/// language names, and Theaver's animated [TheavCheckCircle] indicator.
class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});

  static const Map<String, String> _nativeNames = {
    'en': 'English',
    'ru': 'Русский',
    'es': 'Español',
    'fr': 'Français',
    'de': 'Deutsch',
    'it': 'Italiano',
    'pt': 'Português',
    'zh': '中文',
    'ja': '日本語',
    'ko': '한국어',
  };

  static String _capitalize(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return trimmed;
    final first = String.fromCharCode(trimmed.runes.first).toUpperCase();
    final rest = trimmed.substring(String.fromCharCode(trimmed.runes.first).length);
    return '$first$rest';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('language_title'),
      body: Consumer<LocaleProvider>(
        builder: (context, localeProvider, _) {
          final isSystemSelected = !localeProvider.hasExplicitSelection;
          final activeCode = localeProvider.locale.languageCode;
          final systemCode = LocaleProvider.resolveSystemLanguageCode();
          final systemNativeName =
              _nativeNames[systemCode] ?? systemCode.toUpperCase();

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: MediaQuery.paddingOf(context).bottom + 36,
            ),
            children: [
              // 1. Follow system language
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    key: const ValueKey('language_option_system'),
                    leading: iconoir.Globe(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.trOr('language_system', 'Как в системе'),
                    subtitle:
                        '${l10n.trOr('language_system_desc', 'Язык устройства')}: $systemNativeName',
                    trailing: TheavCheckCircle(
                      key: const ValueKey('language_check_system'),
                      selected: isSystemSelected,
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      localeProvider.resetToSystemLocale();
                      final nextCode = LocaleProvider.resolveSystemLanguageCode();
                      unawaited(
                        CampaignProvider.activeInstance?.refreshActive(
                          force: true,
                          localeOverride: nextCode,
                        ),
                      );
                      unawaited(
                        PeerCustomizationCache.instance.refreshCatalogs(
                          force: true,
                          localeOverride: nextCode,
                        ),
                      );
                    },
                  ),
                ],
              ),

              // 2. Explicit interface languages
              TheavInsetGroup(
                header: l10n.trOr(
                  'language_interface_header',
                  'Язык интерфейса',
                ),
                children: [
                  for (final entry in _nativeNames.entries)
                    _buildLanguageRow(
                      l10n: l10n,
                      code: entry.key,
                      nativeName: entry.value,
                      selected: !isSystemSelected && activeCode == entry.key,
                      onTap: () {
                        HapticUtils.selection();
                        localeProvider.setLocaleByCode(entry.key);
                        unawaited(
                          CampaignProvider.activeInstance?.refreshActive(
                            force: true,
                            localeOverride: entry.key,
                          ),
                        );
                        unawaited(
                          PeerCustomizationCache.instance.refreshCatalogs(
                            force: true,
                            localeOverride: entry.key,
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLanguageRow({
    required AppLocalizations l10n,
    required String code,
    required String nativeName,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final localizedRaw = l10n.translate('language_$code');
    final localized = localizedRaw == 'language_$code'
        ? null
        : _capitalize(localizedRaw);
    final showSubtitle = localized != null &&
        localized.toLowerCase() != nativeName.toLowerCase();

    return TheavListRow(
      key: ValueKey('language_option_$code'),
      title: nativeName,
      subtitle: showSubtitle ? localized : null,
      trailing: TheavCheckCircle(
        key: ValueKey('language_check_$code'),
        selected: selected,
      ),
      onTap: onTap,
    );
  }
}
