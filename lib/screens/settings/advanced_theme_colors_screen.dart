import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:ios_color_picker/show_ios_color_picker.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/theav_theme_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/chat/chat_list_tile_item.dart';
import '../../widgets/chat/chat_selection_header.dart';
import '../../widgets/chat/floating_glass_app_bar.dart';
import '../../widgets/chat/liquid_glass_input_field.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/message/message_bubble.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/theme/baked_chat_wallpaper.dart';
import '../../widgets/tiling/tile_viewport_scope.dart';

enum _PaletteCategory {
  messages,
  chatChrome,
  chatList,
  interface,
}

/// Granular color palette editor for [TheavPalette], organized into 4 logical
/// categories (`Messages`, `Chat`, `Chat List`, `Interface`) with 1-to-1 live
/// previews built from real production Theaver widgets ([MessageBubble],
/// [FloatingGlassAppBar], [LiquidGlassInputField], [ChatListAdaptiveTopBar],
/// [ChatListTileItem], [TheavInsetGroup], [TheavListRow], [TheavSwitch]).
class AdvancedThemeColorsScreen extends StatefulWidget {
  final TheavTheme? initialTheme;
  final ValueChanged<TheavTheme>? onThemeChanged;

  const AdvancedThemeColorsScreen({
    super.key,
    this.initialTheme,
    this.onThemeChanged,
  });

  @override
  State<AdvancedThemeColorsScreen> createState() =>
      _AdvancedThemeColorsScreenState();
}

class _AdvancedThemeColorsScreenState extends State<AdvancedThemeColorsScreen> {
  late TheavTheme _theme;
  late TheavPalette _resetTargetPalette;
  late String _resetTargetJson;

  final IOSColorPickerController _colorPickerController =
      IOSColorPickerController();
  final TextEditingController _previewInputCtrl = TextEditingController();
  final FocusNode _previewFocusNode = FocusNode(canRequestFocus: false);

  _PaletteCategory _category = _PaletteCategory.messages;
  bool _previewSelectionMode = false;

  Timer? _saveDebounceTimer;
  bool _hasPendingSave = false;
  ThemeProvider? _themeProvider;

  // Cached ThemeData & localized real widget fixtures.
  TheavTheme? _cachedThemeObj;
  double? _cachedFontSize;
  ThemeData? _cachedPreviewThemeData;

  String? _cachedLocaleKey;
  late String _contactName;
  late String _onlineText;
  late String _todayText;
  late String _hintText;
  late String _chatsTitle;
  late List<Message> _previewMessages;
  late List<Chat> _previewChats;

  @override
  void initState() {
    super.initState();
    final tp = context.read<ThemeProvider>();
    _themeProvider = tp;
    if (widget.initialTheme != null) {
      _theme = widget.initialTheme!;
    } else {
      final isDark = tp.themeMode == ThemeMode.dark;
      _theme = isDark ? tp.activeDarkTheme : tp.activeLightTheme;
    }
    _resetTargetPalette = _resolveResetPalette(_theme);
    _resetTargetJson = jsonEncode(_resetTargetPalette.toJson());
  }

  @override
  void dispose() {
    _saveDebounceTimer?.cancel();
    if (_hasPendingSave) {
      _commitThemeToProvider(_theme);
    }
    _colorPickerController.dispose();
    _previewInputCtrl.dispose();
    _previewFocusNode.dispose();
    super.dispose();
  }

  TheavPalette _resolveResetPalette(TheavTheme theme) {
    if (theme.isBuiltIn) {
      for (final builtIn in TheavThemeService.builtInThemes) {
        if (builtIn.id == theme.id) {
          return builtIn.palette;
        }
      }
    }
    return theme.palette;
  }

  bool get _canReset =>
      jsonEncode(_theme.palette.toJson()) != _resetTargetJson;

  void _updateTheme(TheavTheme newTheme, {bool immediate = false}) {
    setState(() => _theme = newTheme);
    if (widget.onThemeChanged != null) {
      widget.onThemeChanged!(newTheme);
      return;
    }
    _hasPendingSave = true;
    _saveDebounceTimer?.cancel();
    if (immediate) {
      _commitThemeToProvider(newTheme);
    } else {
      _saveDebounceTimer = Timer(const Duration(milliseconds: 260), () {
        _commitThemeToProvider(_theme);
      });
    }
  }

  void _commitThemeToProvider(TheavTheme target) {
    _hasPendingSave = false;
    final tp = _themeProvider;
    if (tp == null) return;
    tp.setActiveTheme(target, preserveSystemMode: true);
    TheavThemeService().saveTheme(
      target,
      saveToCloud: !target.isBuiltIn || target.isCloudSaved,
    );
  }

  Future<void> _confirmResetColors(BuildContext context) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
          context: context,
          title: l10n.trOr('theme_palette_reset_title', 'Сбросить цвета?'),
          message: l10n.trOr(
            'theme_palette_reset_confirm',
            'Все изменённые цвета палитры вернутся к исходным значениям темы.',
          ),
          actions: [
            TheavDialogAction<bool>(
              label: l10n.translate('cancel'),
              result: false,
            ),
            TheavDialogAction<bool>(
              label: l10n.trOr('theme_palette_reset_action', 'Сбросить'),
              result: true,
              isDestructive: true,
            ),
          ],
        ) ??
        false;
    if (!confirmed || !mounted) return;
    _updateTheme(
      _theme.copyWith(palette: _resetTargetPalette),
      immediate: true,
    );
    if (context.mounted) {
      GlassToastService().show(
        context,
        l10n.trOr('theme_palette_reset_done', 'Цвета палитры сброшены'),
        icon: Icons.check_rounded,
      );
    }
  }

  void _pickColor(
    BuildContext context,
    Color currentColor,
    ValueChanged<Color> onChanged, {
    bool allowOpacity = true,
  }) {
    HapticUtils.tap();
    _colorPickerController.showIOSCustomColorPicker(
      context: context,
      startingColor:
          allowOpacity ? currentColor : currentColor.withValues(alpha: 1.0),
      onColorChanged: (c) {
        onChanged(allowOpacity ? c : c.withValues(alpha: 1.0));
      },
    );
  }

  void _ensureLocalizedFixtures(AppLocalizations l10n) {
    final localeKey = l10n.locale.toLanguageTag();
    if (_cachedLocaleKey == localeKey) return;
    _cachedLocaleKey = localeKey;

    _contactName = l10n.trOr('onboarding_preview_contact_name', 'Anna');
    _onlineText = l10n.trOr('online', 'online');
    _todayText = l10n.trOr('today', 'Today');
    _hintText = l10n.trOr('chat_type_message', 'Message');
    _chatsTitle = l10n.trOr('nav_chats', 'Chats');

    final quoteTitle =
        l10n.trOr('onboarding_preview_quote', 'This theme looks great');
    final incomingBody = l10n.trOr(
      'palette_preview_incoming_msg',
      'Look how clean the colors look: https://theaver.app',
    );
    final outgoingBody = l10n.trOr(
      'palette_preview_outgoing_msg',
      'Matches the app 1-to-1! Docs: https://theaver.app/docs',
    );

    _previewMessages = <Message>[
      Message(
        id: 'pal_prev_in',
        chatId: 'pal_preview',
        senderId: 'anna',
        senderName: _contactName,
        content: incomingBody,
        messageType: 'text',
        createdAt: '12:44',
        isRead: true,
        isEdited: false,
      ),
      Message(
        id: 'pal_prev_voice',
        chatId: 'pal_preview',
        senderId: 'anna',
        senderName: _contactName,
        content: '',
        messageType: 'voice',
        fileUrl: 'preview_voice.m4a',
        duration: 18,
        waveform: const [
          6, 10, 16, 22, 13, 18, 25, 29, 20, 14,
          11, 17, 26, 28, 21, 15, 10, 15, 22, 27,
          22, 16, 11, 14, 21, 25, 18, 12, 8,
        ],
        createdAt: '12:45',
        isRead: true,
        isEdited: false,
      ),
      Message(
        id: 'pal_prev_out',
        chatId: 'pal_preview',
        senderId: 'me',
        senderName: 'Me',
        content: outgoingBody,
        messageType: 'text',
        replyToMessageId: 'pal_prev_in',
        isQuote: true,
        quoteText: quoteTitle,
        replyInfo: ReplyInfo(
          messageId: 'pal_prev_in',
          senderId: 'anna',
          senderName: _contactName,
          content: quoteTitle,
          messageType: 'text',
        ),
        createdAt: '12:46',
        isRead: true,
        isEdited: false,
      ),
    ];

    final anchor = DateTime.now().toUtc();
    String isoAgo(Duration d) => anchor.subtract(d).toIso8601String();
    _previewChats = <Chat>[
      Chat(
        id: 'pal_chat_1',
        chatType: 'private',
        name: _contactName,
        lastMessage: l10n.trOr(
          'onboarding_preview_msg_1',
          'Look how smooth the glass bar and message gradient look over this wallpaper.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 4)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 4)),
        unreadCount: 3,
        isOnline: true,
      ),
      Chat(
        id: 'pal_chat_2',
        chatType: 'group',
        name: l10n.trOr('onboarding_preview_team_name', 'Design Team'),
        lastMessage: l10n.trOr(
          'onboarding_preview_team_subtitle',
          'Updated palette contrast for light and OLED themes.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 28)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 28)),
        lastMessageSenderId: 'me',
        lastReadOutboxMessageId: 10,
      ),
    ];
  }

  ThemeData _resolvePreviewThemeData(double fontSize) {
    if (identical(_cachedThemeObj, _theme) &&
        _cachedFontSize == fontSize &&
        _cachedPreviewThemeData != null) {
      return _cachedPreviewThemeData!;
    }
    _cachedThemeObj = _theme;
    _cachedFontSize = fontSize;
    _cachedPreviewThemeData = AppTheme.fromTheavTheme(
      _theme,
      messageFontSize: fontSize,
    );
    return _cachedPreviewThemeData!;
  }

  static String _formatHex(Color color) {
    final argb = color.toARGB32();
    final hex = argb.toRadixString(16).toUpperCase().padLeft(8, '0');
    return hex.startsWith('FF') ? '#${hex.substring(2)}' : '#$hex';
  }

  static String _identityTime(String ts) => ts;
  static void _noop() {}
  static Future<void> _noopSwipe(dynamic _) async {}

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    _ensureLocalizedFixtures(l10n);

    final double fontSize = context.select<ThemeProvider, double>(
      (tp) => tp.messageFontSize,
    );
    final LiquidGlassProvider? glassProvider =
        LiquidGlassProvider.maybeOf(context, listen: false);
    final (bool, bool) glassSlice = glassProvider != null
        ? context.select<LiquidGlassProvider, (bool, bool)>(
            (g) => (g.enabled, g.isLite),
          )
        : (false, false);
    final bool glassEnabled = glassSlice.$1;
    final bool isLite = glassSlice.$2;

    final ThemeData previewThemeData = _resolvePreviewThemeData(fontSize);
    final palette = _theme.palette;

    final Widget scaffold = Theme(
      data: previewThemeData,
      child: DefaultSvgTheme(
        theme: SvgTheme(currentColor: palette.onSurface),
        child: Builder(
          builder: (themedCtx) {
            final headerFg =
                SettingsFloatingHeader.foregroundColorOf(themedCtx);
            return SettingsFloatingScaffold(
              title: l10n.trOr('theme_advanced_settings', 'Палитра цветов'),
              backgroundColor: palette.background,
              actions: [
                SettingsHeaderAction(
                  icon: iconoir.Undo(
                    width: 20,
                    height: 20,
                    color: _canReset
                        ? headerFg
                        : headerFg.withValues(alpha: 0.35),
                  ),
                  tooltip: l10n.trOr('theme_palette_reset_action', 'Сбросить'),
                  enabled: _canReset,
                  onTap: () => _confirmResetColors(themedCtx),
                ),
              ],
              body: ListView(
                physics: TheavScrollBehavior.settingsPhysicsOf(themedCtx),
                padding: EdgeInsets.only(
                  top: SettingsFloatingHeader.topClearanceOf(themedCtx) + 8,
                  bottom: 40,
                ),
                children: [
                  // 1. Category Tabs (Messages | Chat | Chat List | Interface)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: TheavSegmentedControl<_PaletteCategory>(
                      key: const ValueKey<String>('palette_category_segmented'),
                      selected: _category,
                      expand: true,
                      height: 38,
                      useGlass: glassEnabled,
                      onChanged: (next) => setState(() => _category = next),
                      options: [
                        TheavSegmentOption<_PaletteCategory>(
                          value: _PaletteCategory.messages,
                          label: l10n.trOr(
                            'theme_palette_tab_messages',
                            'Сообщения',
                          ),
                        ),
                        TheavSegmentOption<_PaletteCategory>(
                          value: _PaletteCategory.chatChrome,
                          label: l10n.trOr('theme_palette_tab_chat', 'Чат'),
                        ),
                        TheavSegmentOption<_PaletteCategory>(
                          value: _PaletteCategory.chatList,
                          label: l10n.trOr('theme_palette_tab_list', 'Список'),
                        ),
                        TheavSegmentOption<_PaletteCategory>(
                          value: _PaletteCategory.interface,
                          label: l10n.trOr(
                            'theme_palette_tab_interface',
                            'Интерфейс',
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 2. Real 1-to-1 Production Widget Preview for the active category
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: _buildCategoryPreview(
                      themedCtx,
                      l10n: l10n,
                      glassEnabled: glassEnabled,
                      isLite: isLite,
                    ),
                  ),

                  // 3. Relevant Color Groups for the active category
                  ..._buildCategoryColorGroups(themedCtx, l10n),
                ],
              ),
            );
          },
        ),
      ),
    );

    if (_hasProfileThemeProvider(context)) {
      return scaffold;
    }
    return ChangeNotifierProvider<ProfileThemeProvider>(
      create: (_) => ProfileThemeProvider(),
      child: scaffold,
    );
  }

  static bool _hasProfileThemeProvider(BuildContext context) {
    try {
      Provider.of<ProfileThemeProvider>(context, listen: false);
      return true;
    } on ProviderNotFoundException {
      return false;
    }
  }

  Widget _buildPreviewFrame({
    required Widget child,
    required bool isChatTile,
    double? height,
  }) {
    final palette = _theme.palette;
    final isDark = _theme.isDark;
    return RepaintBoundary(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: palette.onSurface.withValues(alpha: isDark ? 0.14 : 0.08),
            width: 0.75,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(23.25),
          child: TileViewportScope(
            tileId: 'palette_preview_tile',
            isChatTile: isChatTile,
            enableTileGestures: false,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                viewPadding: const EdgeInsets.only(top: 6, bottom: 6),
                viewInsets: EdgeInsets.zero,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryPreview(
    BuildContext context, {
    required AppLocalizations l10n,
    required bool glassEnabled,
    required bool isLite,
  }) {
    switch (_category) {
      case _PaletteCategory.messages:
        return _buildMessagesPreview(l10n);
      case _PaletteCategory.chatChrome:
        return _buildChatChromePreview(
          glassEnabled: glassEnabled,
          isLite: isLite,
        );
      case _PaletteCategory.chatList:
        return _buildChatListPreview();
      case _PaletteCategory.interface:
        return _buildInterfacePreview(l10n);
    }
  }

  Widget _buildMessagesPreview(AppLocalizations l10n) {
    final palette = _theme.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPreviewFrame(
          isChatTile: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: BakedChatWallpaper(wallpaper: _theme.wallpaper),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _wrapSelectablePreviewRow(
                      selected: _previewSelectionMode,
                      child: MessageBubble(
                        message: _previewMessages[0],
                        isMe: false,
                        currentUserId: 'me',
                        senderName: _contactName,
                        isSelected: _previewSelectionMode,
                        isSelectionMode: _previewSelectionMode,
                        reactions: const {'👍': 2, '🔥': 1},
                        myReaction: '👍',
                        myReactions: const {'👍'},
                        isFirstInCluster: true,
                        isLastInCluster: false,
                        formatTime: _identityTime,
                      ),
                    ),
                    MessageBubble(
                      message: _previewMessages[1],
                      isMe: false,
                      currentUserId: 'me',
                      isFirstInCluster: false,
                      isLastInCluster: true,
                      formatTime: _identityTime,
                    ),
                    const SizedBox(height: 6),
                    _wrapSelectablePreviewRow(
                      selected: _previewSelectionMode,
                      child: MessageBubble(
                        message: _previewMessages[2],
                        isMe: true,
                        currentUserId: 'me',
                        isSelected: _previewSelectionMode,
                        isSelectionMode: _previewSelectionMode,
                        isFirstInCluster: true,
                        isLastInCluster: true,
                        formatTime: _identityTime,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: _previewSelectionMode
                ? palette.primary.withValues(alpha: 0.16)
                : palette.surface,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey<String>('palette_preview_selection_toggle'),
              onTap: () {
                HapticUtils.selection();
                setState(() => _previewSelectionMode = !_previewSelectionMode);
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _previewSelectionMode
                        ? palette.primary
                        : palette.divider,
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconoir.CheckCircle(
                      width: 15,
                      height: 15,
                      color: _previewSelectionMode
                          ? palette.primary
                          : palette.subtext,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l10n.trOr(
                        'theme_palette_preview_selection',
                        'Режим выделения',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _previewSelectionMode
                            ? palette.primary
                            : palette.subtext,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _wrapSelectablePreviewRow({
    required bool selected,
    required Widget child,
  }) {
    if (!selected) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _theme.palette.messageSelectionOverlay,
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  Widget _buildChatChromePreview({
    required bool glassEnabled,
    required bool isLite,
  }) {
    final palette = _theme.palette;
    return _buildPreviewFrame(
      isChatTile: true,
      height: 196,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: BakedChatWallpaper(wallpaper: _theme.wallpaper),
            ),
          ),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: palette.chatDateBadge,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _todayText,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: palette.chatDateBadgeText,
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FloatingGlassAppBar(
              name: _contactName,
              isOnline: true,
              isConnected: true,
              statusText: _onlineText,
              onBack: _noop,
              onTitleTap: _noop,
              onVoiceCall: _noop,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 6,
            child: LiquidGlassInputField(
              enabled: glassEnabled,
              isLite: isLite,
              controller: _previewInputCtrl,
              focusNode: _previewFocusNode,
              hintText: _hintText,
              onEmoji: _noop,
              onAttach: _noop,
              onVoice: _noop,
              onSend: _noop,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatListPreview() {
    final palette = _theme.palette;
    return _buildPreviewFrame(
      isChatTile: false,
      height: 224,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: ColoredBox(color: palette.background)),
          Positioned.fill(
            child: ListView.builder(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 62, bottom: 8),
              itemCount: _previewChats.length,
              itemBuilder: (_, i) {
                final chat = _previewChats[i];
                return ChatListTileItem(
                  chat: chat,
                  isSelectMode: false,
                  isSelected: false,
                  isMuted: false,
                  currentUserId: 'me',
                  lastMessageIsRead: chat.lastMessageSenderId == 'me',
                  onTap: _noop,
                  onLongPress: _noop,
                  onSwipeAction: _noopSwipe,
                );
              },
            ),
          ),
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: ChatListAdaptiveTopBar(
              isSelectMode: false,
              selectedCount: 0,
              onCancelSelection: _noop,
              normalTitle: _chatsTitle,
              normalTitleKey: 'palette_preview_chats',
              isTitleConnected: true,
              normalMenuItems: const [],
              isNormalMenuOpen: false,
              onNormalMenuOpenChanged: (_) {},
              onNormalMenuAction: (_) {},
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInterfacePreview(AppLocalizations l10n) {
    final palette = _theme.palette;
    return _buildPreviewFrame(
      isChatTile: false,
      child: ColoredBox(
        color: palette.background,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TheavInsetGroup(
                header: l10n.trOr('nav_settings', 'Настройки'),
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                children: [
                  TheavListRow(
                    leading: iconoir.Palette(
                      width: 20,
                      height: 20,
                      color: palette.primary,
                    ),
                    title: l10n.trOr('settings_appearance', 'Оформление'),
                    subtitle: l10n.trOr(
                      'theme_advanced_settings_desc',
                      'Настроить каждый цвет приложения',
                    ),
                    trailing: TheavSwitch(
                      value: true,
                      onChanged: (_) {},
                    ),
                  ),
                  TheavListRow(
                    leading: iconoir.Trash(
                      width: 20,
                      height: 20,
                      color: palette.error,
                    ),
                    title: l10n.translate('common_delete'),
                    isDestructive: true,
                    onTap: _noop,
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: palette.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        l10n.trOr('save', 'Сохранить'),
                        style: TextStyle(
                          color: palette.onPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      l10n.trOr('cancel', 'Отмена'),
                      style: TextStyle(
                        color: palette.subtext,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildCategoryColorGroups(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final p = _theme.palette;
    switch (_category) {
      case _PaletteCategory.messages:
        return [
          TheavInsetGroup(
            header: l10n.translate('theme_section_outgoing'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_outgoing'),
                color: p.chatBubbleOutgoing,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatBubbleOutgoing: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_outgoing_text'),
                color: p.chatBubbleOutgoingText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleOutgoingText: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_outgoing_subtext'),
                color: p.chatBubbleOutgoingSubtext,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleOutgoingSubtext: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_outgoing_link'),
                color: p.chatBubbleOutgoingLink,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleOutgoingLink: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_outgoing_selected'),
                color: p.chatBubbleOutgoingSelected,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleOutgoingSelected: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_selection_overlay'),
                color: p.messageSelectionOverlay,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(messageSelectionOverlay: c),
                  ),
                ),
              ),
            ],
          ),
          TheavInsetGroup(
            header: l10n.translate('theme_section_incoming'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_incoming'),
                color: p.chatBubbleIncoming,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatBubbleIncoming: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_incoming_text'),
                color: p.chatBubbleIncomingText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleIncomingText: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_incoming_subtext'),
                color: p.chatBubbleIncomingSubtext,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleIncomingSubtext: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_incoming_link'),
                color: p.chatBubbleIncomingLink,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleIncomingLink: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_bubble_incoming_selected'),
                color: p.chatBubbleIncomingSelected,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(chatBubbleIncomingSelected: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_reaction_active'),
                color: p.reactionActiveBackground,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(reactionActiveBackground: c),
                  ),
                ),
              ),
              _buildColorRow(
                title: l10n.trOr(
                  'theme_color_reaction_active_text',
                  'Текст активной реакции',
                ),
                color: p.reactionActiveText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(reactionActiveText: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_reaction_inactive'),
                color: p.reactionInactiveBackground,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(reactionInactiveBackground: c),
                  ),
                ),
              ),
            ],
          ),
          TheavInsetGroup(
            header: l10n.translate('theme_section_voice_media'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_voice_play_btn'),
                color: p.voicePlayButton,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(voicePlayButton: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_voice_wave_active'),
                color: p.voiceWaveformActive,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(voiceWaveformActive: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_voice_wave_inactive'),
                color: p.voiceWaveformInactive,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(
                    palette: p.copyWith(voiceWaveformInactive: c),
                  ),
                ),
              ),
            ],
          ),
          TheavInsetGroup(
            header: l10n.translate('theme_section_replies'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_reply_line'),
                color: p.chatReplyLine,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatReplyLine: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_reply_title'),
                color: p.chatReplyTitle,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatReplyTitle: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_reply_text'),
                color: p.chatReplyText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatReplyText: c)),
                ),
              ),
            ],
          ),
        ];

      case _PaletteCategory.chatChrome:
        return [
          TheavInsetGroup(
            header: l10n.translate('theme_section_interface'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_app_bar_bg'),
                color: p.appBarBackground,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(appBarBackground: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_app_bar_fg'),
                color: p.appBarForeground,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(appBarForeground: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_online'),
                color: p.onlineIndicator,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(onlineIndicator: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_date_badge'),
                color: p.chatDateBadge,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatDateBadge: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_date_badge_text'),
                color: p.chatDateBadgeText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatDateBadgeText: c)),
                ),
              ),
            ],
          ),
          TheavInsetGroup(
            header: l10n.translate('theme_section_input'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_input_bg'),
                color: p.chatInputBackground,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatInputBackground: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_input_text'),
                color: p.chatInputText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatInputText: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_input_buttons'),
                color: p.chatInputButtons,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatInputButtons: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_send_button'),
                color: p.chatSendButton,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(chatSendButton: c)),
                ),
              ),
            ],
          ),
        ];

      case _PaletteCategory.chatList:
        return [
          TheavInsetGroup(
            header: l10n.translate('theme_section_badges'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_color_unread_badge'),
                color: p.unreadBadge,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(unreadBadge: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_unread_badge_text'),
                color: p.unreadBadgeText,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(unreadBadgeText: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_online'),
                color: p.onlineIndicator,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(onlineIndicator: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_subtext'),
                color: p.subtext,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(subtext: c)),
                ),
              ),
            ],
          ),
        ];

      case _PaletteCategory.interface:
        return [
          TheavInsetGroup(
            header: l10n.translate('theme_section_other'),
            dividerIndent: 16,
            children: [
              _buildColorRow(
                title: l10n.translate('theme_primary_color'),
                color: p.primary,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(primary: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.trOr('theme_color_on_primary', 'Текст на акценте'),
                color: p.onPrimary,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(onPrimary: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_background'),
                color: p.background,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(background: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_surface'),
                color: p.surface,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(surface: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_on_surface'),
                color: p.onSurface,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(onSurface: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_subtext'),
                color: p.subtext,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(subtext: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_divider'),
                color: p.divider,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(divider: c)),
                ),
              ),
              _buildColorRow(
                title: l10n.translate('theme_color_error'),
                color: p.error,
                onChanged: (c) => _updateTheme(
                  _theme.copyWith(palette: p.copyWith(error: c)),
                ),
              ),
            ],
          ),
        ];
    }
  }

  Widget _buildColorRow({
    required String title,
    required Color color,
    required ValueChanged<Color> onChanged,
    bool allowOpacity = true,
  }) {
    final palette = _theme.palette;
    return TheavListRow(
      title: title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _formatHex(color),
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w500,
              color: palette.subtext,
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: palette.onSurface.withValues(alpha: 0.22),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
      onTap: () => _pickColor(
        context,
        color,
        onChanged,
        allowOpacity: allowOpacity,
      ),
    );
  }
}
