import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/browser_data_service.dart';
import '../../services/chat_service.dart';
import '../../services/emoji_haptic_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/settings_service.dart';
import '../../services/sticker_service.dart';
import '../../theme/theme_provider.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/chat/sticker_item_widget.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/chat_swipe_setting_card.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'browser_vault_and_data_screen.dart';
import 'folders_screen.dart';

/// Screen for chat behavior and interaction settings: folders shortcut,
/// swipe gesture, quick reaction, uniform haptics, Enter to send, raise to
/// listen, and the in-app browser controls.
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

        // Quick Reaction (double-tap reaction)
        ValueListenableBuilder<String>(
          valueListenable: SettingsService().quickReactionNotifier,
          builder: (context, quickReaction, _) {
            return ListTile(
              key: const ValueKey('chat_settings_quick_reaction_tile'),
              leading: iconoir.Heart(
                width: 22,
                height: 22,
                color: activePrimary,
              ),
              title: Text(
                l10n.trOr('settings_quick_reaction_title', 'Быстрая реакция'),
              ),
              subtitle: Text(
                l10n.trOr(
                  'settings_quick_reaction_subtitle',
                  'Реакция по двойному нажатию на сообщение',
                ),
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildQuickReactionPreview(quickReaction, size: 24),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
              onTap: () => _showQuickReactionPicker(context),
            );
          },
        ),

        const SizedBox(height: 6),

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
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isSelected(String candidate) {
    if (candidate == widget.selectedEmoji) return true;
    if (candidate.startsWith('custom:') ||
        widget.selectedEmoji.startsWith('custom:')) {
      return false;
    }
    return ReactionSettings.normalizeEmoji(candidate) ==
        ReactionSettings.normalizeEmoji(widget.selectedEmoji);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final palette = context.theav;
    final query = _query.trim();
    final qLower = query.toLowerCase();

    return ListenableBuilder(
      listenable: StickerService.instance,
      builder: (context, _) {
        final installedEmojiPacks = StickerService.instance.installedEmojiPacks;

        final List<String> popularList = <String>[];
        final Set<String> seenNormalized = <String>{};
        if (query.isEmpty) {
          for (final e in widget.popularEmojis) {
            if (seenNormalized.add(ReactionSettings.normalizeEmoji(e))) {
              popularList.add(e);
            }
          }
        }

        final List<String> allStandardEmojis = <String>[];
        if (query.isNotEmpty) {
          for (final e in widget.popularEmojis) {
            if (EmojiUtils.matchesEmojiSearch(e, '', query) &&
                seenNormalized.add(ReactionSettings.normalizeEmoji(e))) {
              allStandardEmojis.add(e);
            }
          }
        }
        for (final cat in defaultEmojiSet) {
          for (final e in cat.emoji) {
            if (query.isEmpty ||
                EmojiUtils.matchesEmojiSearch(e.emoji, e.name, query)) {
              if (seenNormalized.add(
                ReactionSettings.normalizeEmoji(e.emoji),
              )) {
                allStandardEmojis.add(e.emoji);
              }
            }
          }
        }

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
                      key: const ValueKey('quick_reaction_search_field'),
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v),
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
                        setState(() => _query = '');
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
                  physics: const ClampingScrollPhysics(),
                  slivers: [
                  if (popularList.isNotEmpty) ...[
                    _buildSectionHeader(
                      l10n.trOr('settings_quick_reaction_popular', 'Популярные'),
                      palette,
                    ),
                    _buildEmojiSliverGrid(
                      emojis: popularList,
                      primary: palette.primary,
                    ),
                  ],
                  for (final pack in installedEmojiPacks) ...[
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
                                      key: ValueKey(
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
                  ],
                  if (allStandardEmojis.isNotEmpty) ...[
                    _buildSectionHeader(
                      l10n.trOr('settings_quick_reaction_all', 'Все эмодзи'),
                      palette,
                    ),
                    _buildEmojiSliverGrid(
                      emojis: allStandardEmojis,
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
            return InkWell(
              key: ValueKey('quick_reaction_option_$emoji'),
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
                    child: Center(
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
