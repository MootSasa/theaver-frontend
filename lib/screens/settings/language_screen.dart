import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/campaign_provider.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/translation_languages.dart';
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
              // 0. Telegram-style Message & Chat Translation section
              _buildTranslationSettingsGroup(
                context: context,
                l10n: l10n,
                activeUiCode: activeCode,
              ),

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

  Widget _buildTranslationSettingsGroup({
    required BuildContext context,
    required AppLocalizations l10n,
    required String activeUiCode,
  }) {
    final palette = context.theav;
    final settings = SettingsService();
    return TheavInsetGroup(
      header: l10n.trOr('settings_translate_section', 'Перевод сообщений'),
      footer: l10n.trOr(
        'settings_translate_footer',
        'Кнопка «Перевести» в меню сообщений и автоматический перевод иностранных чатов. Языки из списка «Не переводить» остаются на языке оригинала.',
      ),
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: settings.showTranslateButtonNotifier,
          builder: (context, showBtn, _) {
            return TheavListRow(
              key: const ValueKey<String>('language_show_translate_button_row'),
              leading: iconoir.Translate(
                width: 22,
                height: 22,
                color: showBtn ? palette.primary : palette.subtext,
              ),
              title: l10n.trOr(
                'settings_show_translate_button',
                'Кнопка перевода',
              ),
              subtitle: l10n.trOr(
                'settings_show_translate_button_desc',
                'Показывать пункт «Перевести» в меню сообщения',
              ),
              trailing: TheavSwitch(
                value: showBtn,
                onChanged: (v) {
                  HapticUtils.selection();
                  settings.setShowTranslateButton(v);
                },
              ),
              onTap: () {
                HapticUtils.selection();
                settings.setShowTranslateButton(!showBtn);
              },
            );
          },
        ),
        ValueListenableBuilder<bool>(
          valueListenable: settings.translateEntireChatsNotifier,
          builder: (context, wholeChats, _) {
            return TheavListRow(
              key: const ValueKey<String>('language_translate_entire_chats_row'),
              leading: iconoir.ChatBubbleTranslate(
                width: 22,
                height: 22,
                color: wholeChats ? palette.primary : palette.subtext,
              ),
              title: l10n.trOr(
                'settings_translate_entire_chats',
                'Перевод чатов целиком',
              ),
              subtitle: l10n.trOr(
                'settings_translate_entire_chats_desc',
                'Предлагать перевод в чатах, группах и каналах на других языках',
              ),
              trailing: TheavSwitch(
                value: wholeChats,
                onChanged: (v) {
                  HapticUtils.selection();
                  settings.setTranslateEntireChats(v);
                },
              ),
              onTap: () {
                HapticUtils.selection();
                settings.setTranslateEntireChats(!wholeChats);
              },
            );
          },
        ),
        ValueListenableBuilder<Set<String>>(
          valueListenable: settings.doNotTranslateLanguagesNotifier,
          builder: (context, _, __) {
            final excluded =
                settings.effectiveDoNotTranslateLanguages(activeUiCode);
            final summary = _formatDoNotTranslateSummary(
              excluded,
              activeUiCode,
              l10n,
            );
            return TheavListRow(
              key: const ValueKey<String>('language_do_not_translate_row'),
              leading: iconoir.Language(
                width: 22,
                height: 22,
                color: palette.primary,
              ),
              title: l10n.trOr(
                'settings_do_not_translate',
                'Не переводить',
              ),
              subtitle: summary,
              showChevron: true,
              onTap: () {
                HapticUtils.selection();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DoNotTranslateLanguagesScreen(
                      activeUiCode: activeUiCode,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }

  static String _formatDoNotTranslateSummary(
    Set<String> codes,
    String activeUiCode,
    AppLocalizations l10n,
  ) {
    if (codes.isEmpty) {
      return l10n.trOr('settings_do_not_translate_none', 'Нет исключений');
    }
    final sorted = codes.toList()..sort();
    if (sorted.length <= 2) {
      return sorted
          .map((c) => TranslationLanguages.displayName(c, uiLocale: activeUiCode))
          .join(', ');
    }
    final firstTwo = sorted
        .take(2)
        .map((c) => TranslationLanguages.displayName(c, uiLocale: activeUiCode))
        .join(', ');
    return '$firstTwo +${sorted.length - 2}';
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

/// Multi-select screen for choosing languages that should never be auto-translated
/// ("Не переводить" / "Do Not Translate"), modeled after Telegram's Language settings.
class DoNotTranslateLanguagesScreen extends StatefulWidget {
  final String activeUiCode;

  const DoNotTranslateLanguagesScreen({
    super.key,
    required this.activeUiCode,
  });

  @override
  State<DoNotTranslateLanguagesScreen> createState() =>
      _DoNotTranslateLanguagesScreenState();
}

class _DoNotTranslateLanguagesScreenState
    extends State<DoNotTranslateLanguagesScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final settings = SettingsService();
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final normalizedQuery = _query.trim().toLowerCase();

    final filtered = TranslationLanguages.all.where((opt) {
      if (normalizedQuery.isEmpty) return true;
      return opt.nativeName.toLowerCase().contains(normalizedQuery) ||
          opt.englishName.toLowerCase().contains(normalizedQuery) ||
          opt.russianName.toLowerCase().contains(normalizedQuery) ||
          opt.code.contains(normalizedQuery);
    }).toList();

    return SettingsFloatingScaffold(
      title: l10n.trOr('settings_do_not_translate', 'Не переводить'),
      body: ValueListenableBuilder<Set<String>>(
        valueListenable: settings.doNotTranslateLanguagesNotifier,
        builder: (context, _, __) {
          final excluded =
              settings.effectiveDoNotTranslateLanguages(widget.activeUiCode);
          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: MediaQuery.paddingOf(context).bottom + 36,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (val) => setState(() => _query = val),
                  decoration: InputDecoration(
                    hintText: l10n.trOr('search_languages_hint', 'Поиск языка'),
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(12),
                      child: iconoir.Search(
                        width: 18,
                        height: 18,
                        color: palette.subtext,
                      ),
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                            icon: iconoir.Xmark(
                              width: 16,
                              height: 16,
                              color: palette.subtext,
                            ),
                          )
                        : null,
                    filled: true,
                    fillColor: palette.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              TheavInsetGroup(
                footer: l10n.trOr(
                  'settings_do_not_translate_hint',
                  'Сообщения на выбранных языках не будут переводиться автоматически и не вызовут плашку перевода чата.',
                ),
                children: [
                  for (final opt in filtered)
                    TheavListRow(
                      key: ValueKey<String>('dnt_lang_${opt.code}'),
                      title: opt.nativeName,
                      subtitle: TranslationLanguages.displayName(
                                opt.code,
                                uiLocale: widget.activeUiCode,
                              ).toLowerCase() !=
                              opt.nativeName.toLowerCase()
                          ? TranslationLanguages.displayName(
                              opt.code,
                              uiLocale: widget.activeUiCode,
                            )
                          : null,
                      trailing: TheavCheckCircle(
                        selected: excluded.contains(opt.code),
                      ),
                      onTap: () {
                        HapticUtils.selection();
                        settings.toggleDoNotTranslateLanguage(
                          opt.code,
                          activeUiLang: widget.activeUiCode,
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
}
