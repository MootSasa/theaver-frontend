import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/chat_service.dart';
import '../../services/settings_service.dart';
import '../../services/sticker_service.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/chat/sticker_item_widget.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/chat_swipe_setting_card.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'chat_advanced_settings_screen.dart';
import 'in_app_browser_settings_screen.dart';

/// Concise screen for chat behavior and interaction settings:
/// - Scrollable Telegram-style chat swipe gesture wheel
/// - Quick double-tap reaction
/// - Send by Enter
/// - Raise to listen (mobile platforms only)
/// - In-app browser sub-screen entry (supported platforms only)
/// - Advanced chat settings sub-screen (uniform emoji/dice haptics, etc.)
class ChatSettingsScreen extends StatefulWidget {
  final bool openQuickReactionPicker;

  const ChatSettingsScreen({
    super.key,
    this.openQuickReactionPicker = false,
  });

  @override
  State<ChatSettingsScreen> createState() => _ChatSettingsScreenState();
}

class _ChatSettingsScreenState extends State<ChatSettingsScreen> {
  static const List<String> _popularQuickReactions = <String>[
    '❤️',
    '👍',
    '👎',
    '🔥',
    '🥰',
    '👏',
    '😁',
    '🤔',
    '🤯',
    '😱',
    '🤬',
    '😢',
    '🎉',
    '🤩',
    '🤮',
    '💩',
    '🙏',
    '👌',
    '🕊️',
    '🤡',
    '🥱',
    '🥴',
    '😍',
    '🐳',
    '❤️‍🔥',
    '💯',
    '🤣',
    '⚡',
    '🏆',
    '💔',
    '😈',
    '👀',
    '🫡',
    '😎',
    '😡',
  ];

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    if (widget.openQuickReactionPicker) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showQuickReactionPicker(context);
        }
      });
    }
  }

  Widget _buildQuickReactionPreview(String emoji, {double size = 24}) {
    if (emoji.startsWith('custom:')) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: InlineCustomEmojiWidget(
            customEmojiId: emoji.substring(7),
            size: size,
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: FittedBox(
          fit: BoxFit.contain,
          child: EmojiUtils.appleEmoji(
            emoji,
            size: size,
            fallbackStyle: const TextStyle(
              height: 1.0,
              leadingDistribution: TextLeadingDistribution.even,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final showInAppBrowser = !kIsWeb && LinkOpener.isInAppBrowserSupported;

    return SettingsFloatingScaffold(
      title: l10n.translate('settings_chat_settings'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          // 1. Scrollable Telegram-style Chat Swipe Gesture Card
          const ChatSwipeSettingCard(),

          // 2. Primary Chat Interaction Controls
          TheavInsetGroup(
            header: l10n.trOr(
              'chat_settings_section_interaction',
              'Взаимодействие',
            ),
            children: [
              ValueListenableBuilder<String>(
                valueListenable: SettingsService().quickReactionNotifier,
                builder: (context, quickReaction, _) {
                  return TheavListRow(
                    key: const ValueKey<String>(
                      'chat_settings_quick_reaction_tile',
                    ),
                    leading: iconoir.Heart(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: l10n.trOr(
                      'settings_quick_reaction_title',
                      'Быстрая реакция',
                    ),
                    subtitle: l10n.trOr(
                      'settings_quick_reaction_subtitle',
                      'Реакция по двойному нажатию на сообщение',
                    ),
                    trailing: _buildQuickReactionPreview(
                      quickReaction,
                      size: 24,
                    ),
                    showChevron: true,
                    onTap: () => _showQuickReactionPicker(context),
                  );
                },
              ),
              ValueListenableBuilder<bool>(
                valueListenable: SettingsService().sendByEnterNotifier,
                builder: (context, sendByEnter, _) {
                  return TheavListRow(
                    key: const ValueKey<String>(
                      'chat_settings_send_by_enter_tile',
                    ),
                    leading: iconoir.SendDiagonal(
                      width: 22,
                      height: 22,
                      color: sendByEnter ? palette.primary : palette.subtext,
                    ),
                    title: l10n.translate('settings_send_by_enter_title'),
                    subtitle: l10n.translate(
                      sendByEnter
                          ? 'settings_send_by_enter_subtitle_on'
                          : 'settings_send_by_enter_subtitle_off',
                    ),
                    trailing: TheavSwitch(
                      value: sendByEnter,
                      onChanged: (val) =>
                          SettingsService().setSendByEnter(val),
                    ),
                    onTap: () =>
                        SettingsService().setSendByEnter(!sendByEnter),
                  );
                },
              ),
              if (_isMobilePlatform)
                ValueListenableBuilder<bool>(
                  valueListenable: SettingsService().raiseToListenNotifier,
                  builder: (context, raiseToListen, _) {
                    return TheavListRow(
                      key: const ValueKey<String>(
                        'chat_settings_raise_to_listen_tile',
                      ),
                      leading: iconoir.SoundHigh(
                        width: 22,
                        height: 22,
                        color:
                            raiseToListen ? palette.primary : palette.subtext,
                      ),
                      title: l10n.translate('settings_raise_to_listen_title'),
                      subtitle:
                          l10n.translate('settings_raise_to_listen_subtitle'),
                      trailing: TheavSwitch(
                        value: raiseToListen,
                        onChanged: (val) =>
                            SettingsService().setRaiseToListen(val),
                      ),
                      onTap: () =>
                          SettingsService().setRaiseToListen(!raiseToListen),
                    );
                  },
                ),
              if (!kIsWeb)
                ValueListenableBuilder<bool>(
                  valueListenable:
                      SettingsService().liveVoiceTranscriptionNotifier,
                  builder: (context, liveStt, _) {
                    return TheavListRow(
                      key: const ValueKey<String>(
                        'chat_settings_live_voice_stt_tile',
                      ),
                      leading: iconoir.Microphone(
                        width: 22,
                        height: 22,
                        color: liveStt ? palette.primary : palette.subtext,
                      ),
                      title: l10n.trOr(
                        'settings_live_voice_stt_title',
                        'Живая расшифровка голоса',
                      ),
                      subtitle: l10n.trOr(
                        'settings_live_voice_stt_subtitle',
                        'Показывать распознанный текст в реальном времени при записи',
                      ),
                      trailing: TheavSwitch(
                        value: liveStt,
                        onChanged: (val) =>
                            SettingsService().setLiveVoiceTranscription(val),
                      ),
                      onTap: () => SettingsService()
                          .setLiveVoiceTranscription(!liveStt),
                    );
                  },
                ),
            ],
          ),

          // 3. In-App Browser (supported platforms) + Advanced Chat Settings
          TheavInsetGroup(
            header: l10n.trOr('chat_settings_section_more', 'Дополнительно'),
            children: [
              if (showInAppBrowser)
                ValueListenableBuilder<bool>(
                  valueListenable: SettingsService().inAppBrowserNotifier,
                  builder: (context, inAppBrowser, _) {
                    return TheavListRow(
                      key: const ValueKey<String>(
                        'chat_settings_in_app_browser_entry_tile',
                      ),
                      leading: iconoir.Internet(
                        width: 22,
                        height: 22,
                        color: inAppBrowser ? palette.primary : palette.subtext,
                      ),
                      title: l10n.translate('settings_in_app_browser_title'),
                      valueText: inAppBrowser
                          ? l10n.trOr('chat_settings_browser_status_on', 'Вкл')
                          : l10n.trOr(
                              'chat_settings_browser_status_off',
                              'Выкл',
                            ),
                      showChevron: true,
                      onTap: () {
                        HapticUtils.tap();
                        Navigator.of(context).push(
                          SwipeBackPageRoute<void>(
                            builder: (_) => const InAppBrowserSettingsScreen(),
                          ),
                        );
                      },
                    );
                  },
                ),
              TheavListRow(
                key: const ValueKey<String>('chat_settings_advanced_tile'),
                leading: iconoir.Settings(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.trOr(
                  'chat_settings_advanced_title',
                  'Расширенные настройки',
                ),
                subtitle: l10n.trOr(
                  'chat_settings_advanced_subtitle',
                  'Вибрация эмодзи и дополнительные параметры чатов',
                ),
                showChevron: true,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.of(context).push(
                    SwipeBackPageRoute<void>(
                      builder: (_) => const ChatAdvancedSettingsScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showQuickReactionPicker(BuildContext context) async {
    HapticUtils.tap();
    final l10n = context.l10n;
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.trOr('settings_quick_reaction_picker_title', 'Быстрая реакция'),
      showCloseButton: true,
      maxHeightFactor: 0.78,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
      builder: (sheetCtx) => _QuickReactionPickerSheet(
        popularEmojis: _popularQuickReactions,
        selectedEmoji: SettingsService().quickReaction,
        onSelected: (emoji) async {
          HapticUtils.tap();
          await SettingsService().setQuickReaction(emoji);
          if (sheetCtx.mounted) {
            Navigator.of(sheetCtx).pop();
          }
        },
      ),
    );
  }
}

class _IndexedEmoji {
  final String emoji;
  final String name;
  final String normalized;

  const _IndexedEmoji({
    required this.emoji,
    required this.name,
    required this.normalized,
  });
}

class _QuickReactionPickerSheet extends StatefulWidget {
  final List<String> popularEmojis;
  final String selectedEmoji;
  final ValueChanged<String> onSelected;

  const _QuickReactionPickerSheet({
    required this.popularEmojis,
    required this.selectedEmoji,
    required this.onSelected,
  });

  @override
  State<_QuickReactionPickerSheet> createState() =>
      _QuickReactionPickerSheetState();
}

class _QuickReactionPickerSheetState extends State<_QuickReactionPickerSheet> {
  static List<_IndexedEmoji>? _cachedStandardCatalog;

  static List<_IndexedEmoji> _getStandardCatalog() {
    if (_cachedStandardCatalog != null) return _cachedStandardCatalog!;
    final result = <_IndexedEmoji>[];
    final seen = <String>{};
    for (final cat in defaultEmojiSet) {
      for (final e in cat.emoji) {
        final norm = ReactionSettings.normalizeEmoji(e.emoji);
        if (seen.add(norm)) {
          result.add(
            _IndexedEmoji(emoji: e.emoji, name: e.name, normalized: norm),
          );
        }
      }
    }
    _cachedStandardCatalog = List<_IndexedEmoji>.unmodifiable(result);
    return _cachedStandardCatalog!;
  }

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  late List<String> _filteredPopular;
  late List<String> _filteredStandard;
  late String _selectedNormalized;

  @override
  void initState() {
    super.initState();
    _selectedNormalized = widget.selectedEmoji.startsWith('custom:')
        ? widget.selectedEmoji
        : ReactionSettings.normalizeEmoji(widget.selectedEmoji);
    _recomputeFilteredLists();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String next) {
    if (_query == next) return;
    setState(() {
      _query = next;
      _recomputeFilteredLists();
    });
  }

  void _recomputeFilteredLists() {
    final query = _query.trim();
    final catalog = _getStandardCatalog();
    final seen = <String>{};

    if (query.isEmpty) {
      final popular = <String>[];
      for (final e in widget.popularEmojis) {
        final norm = ReactionSettings.normalizeEmoji(e);
        if (seen.add(norm)) {
          popular.add(e);
        }
      }
      final rest = <String>[];
      for (final entry in catalog) {
        if (seen.add(entry.normalized)) {
          rest.add(entry.emoji);
        }
      }
      _filteredPopular = popular;
      _filteredStandard = rest;
      return;
    }

    _filteredPopular = const <String>[];
    final matches = <String>[];
    for (final e in widget.popularEmojis) {
      if (EmojiUtils.matchesEmojiSearch(e, '', query)) {
        final norm = ReactionSettings.normalizeEmoji(e);
        if (seen.add(norm)) {
          matches.add(e);
        }
      }
    }
    for (final entry in catalog) {
      if (seen.contains(entry.normalized)) continue;
      if (EmojiUtils.matchesEmojiSearch(entry.emoji, entry.name, query)) {
        seen.add(entry.normalized);
        matches.add(entry.emoji);
      }
    }
    _filteredStandard = matches;
  }

  bool _isSelected(String candidate) {
    if (candidate == widget.selectedEmoji) return true;
    if (candidate.startsWith('custom:') ||
        widget.selectedEmoji.startsWith('custom:')) {
      return false;
    }
    return ReactionSettings.normalizeEmoji(candidate) == _selectedNormalized;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final palette = context.theav;
    final qLower = _query.trim().toLowerCase();

    return ListenableBuilder(
      listenable: StickerService.instance,
      builder: (context, _) {
        final installedEmojiPacks = StickerService.instance.installedEmojiPacks;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  iconoir.Search(
                    width: 16,
                    height: 16,
                    color: palette.subtext,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('quick_reaction_search_field'),
                      controller: _searchController,
                      onChanged: _onQueryChanged,
                      style: TextStyle(
                        fontSize: 14,
                        color: theme.colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.trOr(
                          'settings_quick_reaction_search_hint',
                          'Поиск эмодзи',
                        ),
                        hintStyle: TextStyle(
                          fontSize: 14,
                          color: palette.subtext,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        fillColor: Colors.transparent,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    InkWell(
                      onTap: () {
                        _searchController.clear();
                        _onQueryChanged('');
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: palette.subtext,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 440.0),
                child: CustomScrollView(
                  shrinkWrap: true,
                  physics: TheavScrollBehavior.settingsPhysicsOf(
                    context,
                    listen: false,
                  ),
                  slivers: [
                    if (_filteredPopular.isNotEmpty) ...[
                      _buildSectionHeader(
                        l10n.trOr('settings_quick_reaction_popular', 'Популярные'),
                        palette,
                      ),
                      _buildEmojiSliverGrid(
                        emojis: _filteredPopular,
                        primary: palette.primary,
                      ),
                    ],
                    for (final pack in installedEmojiPacks)
                      Builder(
                        builder: (context) {
                          final filtered = pack.items
                              .where(
                                (item) =>
                                    qLower.isEmpty ||
                                    item.matchesLocalQuery(qLower),
                              )
                              .toList();
                          if (filtered.isEmpty) {
                            return const SliverToBoxAdapter(
                              child: SizedBox.shrink(),
                            );
                          }
                          return SliverMainAxisGroup(
                            slivers: [
                              _buildSectionHeader(pack.title, palette),
                              SliverPadding(
                                padding: const EdgeInsets.only(bottom: 10),
                                sliver: SliverGrid(
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 7,
                                    mainAxisSpacing: 6,
                                    crossAxisSpacing: 6,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    (context, idx) {
                                      final item = filtered[idx];
                                      final keyStr = 'custom:${item.id}';
                                      final selected = _isSelected(keyStr);
                                      return InkWell(
                                        key: ValueKey<String>(
                                          'quick_reaction_option_$keyStr',
                                        ),
                                        onTap: () => widget.onSelected(keyStr),
                                        borderRadius: BorderRadius.circular(12),
                                        child: Container(
                                          decoration: selected
                                              ? BoxDecoration(
                                                  color: palette.primary
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                    color: palette.primary,
                                                    width: 1.5,
                                                  ),
                                                )
                                              : null,
                                          child: Center(
                                            child: StickerMediaView(
                                              fileUrl: item.fileUrl,
                                              thumbnailUrl: item.thumbnailUrl,
                                              stickerId: item.id,
                                              format: item.format,
                                              width: 28,
                                              height: 28,
                                              animate: true,
                                              isAdaptiveOverride:
                                                  item.isAdaptiveTextColor,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                    childCount: filtered.length,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    if (_filteredStandard.isNotEmpty) ...[
                      _buildSectionHeader(
                        l10n.trOr('settings_quick_reaction_all', 'Все эмодзи'),
                        palette,
                      ),
                      _buildEmojiSliverGrid(
                        emojis: _filteredStandard,
                        primary: palette.primary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSectionHeader(String title, TheavPalette palette) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Text(
          title.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: palette.subtext,
          ),
        ),
      ),
    );
  }

  Widget _buildEmojiSliverGrid({
    required List<String> emojis,
    required Color primary,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 10),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, idx) {
            final emoji = emojis[idx];
            final selected = _isSelected(emoji);
            return RepaintBoundary(
              child: InkWell(
                key: ValueKey<String>('quick_reaction_option_$emoji'),
                onTap: () => widget.onSelected(emoji),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: selected
                      ? BoxDecoration(
                          color: primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: primary,
                            width: 1.5,
                          ),
                        )
                      : null,
                  child: Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: EmojiUtils.appleEmoji(
                          emoji,
                          size: 26,
                          fallbackStyle: const TextStyle(
                            height: 1.0,
                            leadingDistribution: TextLeadingDistribution.even,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          childCount: emojis.length,
        ),
      ),
    );
  }
}
