import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/theav_theme_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/theme_provider.dart';
import '../chat/chat_list_tile_item.dart';
import '../chat/chat_scaffold.dart';
import '../chat/chat_selection_header.dart';
import '../chat/classic_bottom_bar.dart';
import '../chat/floating_glass_app_bar.dart';
import '../chat/liquid_glass_input_field.dart';
import '../design_system/theav_design_system.dart';
import '../message/message_bubble.dart';
import '../tiling/tile_viewport_scope.dart';
import '../user/avatar_with_status.dart';
import 'baked_chat_wallpaper.dart';
import 'motion_wallpaper_wrapper.dart';

/// Identifiers and canonical logical canvas sizes for sanitized marketing &
/// documentation showcase renders derived from [RealAppAppearancePreview].
enum DemoShowcaseSceneId {
  heroDesktop('hero-desktop', Size(1200, 750)),
  heroPaneChats('hero-pane-chats', Size(320, 750)),
  heroPaneDialog('hero-pane-dialog', Size(580, 750)),
  heroPaneInspector('hero-pane-inspector', Size(300, 750)),
  chatsMobile('chats-mobile', Size(390, 780)),
  callsStream('calls-stream', Size(880, 550)),
  botsMiniapp('bots-miniapp', Size(880, 550)),
  themeGlass('theme-glass', Size(880, 550)),
  themeClassic('theme-classic', Size(880, 550));

  const DemoShowcaseSceneId(this.slug, this.logicalSize);

  final String slug;
  final Size logicalSize;
}

class _StaticThemeProvider extends ThemeProvider {
  _StaticThemeProvider({
    required TheavTheme lightTheme,
    required TheavTheme darkTheme,
    required ThemeMode fixedMode,
  })  : _fixedLight = lightTheme,
        _fixedDark = darkTheme,
        _fixedMode = fixedMode;

  final TheavTheme _fixedLight;
  final TheavTheme _fixedDark;
  final ThemeMode _fixedMode;

  @override
  TheavTheme get activeLightTheme => _fixedLight;

  @override
  TheavTheme get activeDarkTheme => _fixedDark;

  @override
  ThemeMode get themeMode => _fixedMode;
}

class _StaticGlassProvider extends LiquidGlassProvider {
  _StaticGlassProvider(this._fixedMode);

  final GlassMode _fixedMode;

  @override
  GlassMode get mode => _fixedMode;

  @override
  bool get enabled => _fixedMode != GlassMode.disabled;

  @override
  bool get isLite => _fixedMode == GlassMode.lite;

  @override
  bool get isFull => _fixedMode == GlassMode.full;

  @override
  bool get isSupported => _fixedMode != GlassMode.disabled;
}

/// Renders one of the 9 sanitized Theaver showcase scenes using production UI
/// components ([ChatListTileItem], [FloatingGlassAppBar], [MessageBubble],
/// [LiquidGlassInputField], [BakedChatWallpaper], [LiquidGlassScaffold], and
/// [TileViewportScope]).
class DemoShowcaseScene extends StatelessWidget {
  final DemoShowcaseSceneId sceneId;
  final Brightness brightness;
  final GlassMode? glassModeOverride;
  final List<String> fontFamilyFallback;

  const DemoShowcaseScene({
    super.key,
    required this.sceneId,
    required this.brightness,
    this.glassModeOverride,
    this.fontFamilyFallback = const ['Noto Sans', 'AppleColorEmoji'],
  });

  TheavTheme _resolveTheme(Brightness b) {
    final themes = TheavThemeService.builtInThemes;
    final wantDark = b == Brightness.dark;
    return themes.firstWhere(
      (t) => t.isDark == wantDark,
      orElse: () => themes.first,
    );
  }

  GlassMode _effectiveGlassMode() {
    if (sceneId == DemoShowcaseSceneId.themeClassic) {
      return GlassMode.disabled;
    }
    if (glassModeOverride != null) {
      return glassModeOverride!;
    }
    return GlassMode.full;
  }

  ThemeData _withFontFallback(ThemeData base) {
    TextStyle? patch(TextStyle? s) {
      if (s == null) return null;
      return s.copyWith(
        fontFamily: s.fontFamily ?? 'Roboto',
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        displayLarge: patch(base.textTheme.displayLarge),
        displayMedium: patch(base.textTheme.displayMedium),
        displaySmall: patch(base.textTheme.displaySmall),
        headlineLarge: patch(base.textTheme.headlineLarge),
        headlineMedium: patch(base.textTheme.headlineMedium),
        headlineSmall: patch(base.textTheme.headlineSmall),
        titleLarge: patch(base.textTheme.titleLarge),
        titleMedium: patch(base.textTheme.titleMedium),
        titleSmall: patch(base.textTheme.titleSmall),
        bodyLarge: patch(base.textTheme.bodyLarge),
        bodyMedium: patch(base.textTheme.bodyMedium),
        bodySmall: patch(base.textTheme.bodySmall),
        labelLarge: patch(base.textTheme.labelLarge),
        labelMedium: patch(base.textTheme.labelMedium),
        labelSmall: patch(base.textTheme.labelSmall),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lightTheme = _resolveTheme(Brightness.light);
    final darkTheme = _resolveTheme(Brightness.dark);
    final activeTheme = brightness == Brightness.dark ? darkTheme : lightTheme;
    final glassMode = _effectiveGlassMode();
    final glassEnabled = glassMode != GlassMode.disabled;
    final isLite = glassMode == GlassMode.lite;
    final themeData = _withFontFallback(AppTheme.fromTheavTheme(activeTheme));
    final size = sceneId.logicalSize;

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>(
          create: (_) => _StaticThemeProvider(
            lightTheme: lightTheme,
            darkTheme: darkTheme,
            fixedMode: brightness == Brightness.dark
                ? ThemeMode.dark
                : ThemeMode.light,
          ),
        ),
        ChangeNotifierProvider<LiquidGlassProvider>(
          create: (_) => _StaticGlassProvider(glassMode),
        ),
        ChangeNotifierProvider<ProfileThemeProvider>(
          create: (_) => ProfileThemeProvider(),
        ),
      ],
      child: Theme(
        data: themeData,
        child: DefaultTextStyle(
          style: TextStyle(
            fontFamily: 'Roboto',
            fontFamilyFallback: fontFamilyFallback,
            color: activeTheme.palette.onSurface,
            fontSize: 14,
            decoration: TextDecoration.none,
          ),
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: ClipRect(
              child: Material(
                type: MaterialType.transparency,
                child: BackdropGroup(
                  child: _buildSceneContent(
                    context: context,
                    activeTheme: activeTheme,
                    glassEnabled: glassEnabled,
                    isLite: isLite,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSceneContent({
    required BuildContext context,
    required TheavTheme activeTheme,
    required bool glassEnabled,
    required bool isLite,
  }) {
    final palette = activeTheme.palette;
    switch (sceneId) {
      case DemoShowcaseSceneId.heroDesktop:
        return ColoredBox(
          color: palette.background,
          child: Row(
            children: [
              SizedBox(
                width: 320,
                height: 750,
                child: _DemoWorkspacePane(
                  theme: activeTheme,
                  glassEnabled: glassEnabled,
                  isLite: isLite,
                  isMobileShell: false,
                  tileId: 'hero_chats',
                ),
              ),
              Container(width: 1, height: 750, color: palette.divider),
              SizedBox(
                width: 580,
                height: 750,
                child: _DemoDialogPane(
                  theme: activeTheme,
                  glassEnabled: glassEnabled,
                  isLite: isLite,
                  tileId: 'hero_dialog',
                ),
              ),
              Container(width: 1, height: 750, color: palette.divider),
              SizedBox(
                width: 298,
                height: 750,
                child: _DemoInspectorPane(
                  theme: activeTheme,
                  glassEnabled: glassEnabled,
                ),
              ),
            ],
          ),
        );

      case DemoShowcaseSceneId.heroPaneChats:
        return SizedBox(
          width: 320,
          height: 750,
          child: _DemoWorkspacePane(
            theme: activeTheme,
            glassEnabled: glassEnabled,
            isLite: isLite,
            isMobileShell: false,
            tileId: 'pane_chats',
          ),
        );

      case DemoShowcaseSceneId.heroPaneDialog:
        return SizedBox(
          width: 580,
          height: 750,
          child: _DemoDialogPane(
            theme: activeTheme,
            glassEnabled: glassEnabled,
            isLite: isLite,
            tileId: 'pane_dialog',
          ),
        );

      case DemoShowcaseSceneId.heroPaneInspector:
        return SizedBox(
          width: 300,
          height: 750,
          child: _DemoInspectorPane(
            theme: activeTheme,
            glassEnabled: glassEnabled,
          ),
        );

      case DemoShowcaseSceneId.chatsMobile:
        return SizedBox(
          width: 390,
          height: 780,
          child: _DemoWorkspacePane(
            theme: activeTheme,
            glassEnabled: glassEnabled,
            isLite: isLite,
            isMobileShell: true,
            tileId: 'mobile_chats',
          ),
        );

      case DemoShowcaseSceneId.callsStream:
        return _DemoCallsStreamScene(
          theme: activeTheme,
          glassEnabled: glassEnabled,
        );

      case DemoShowcaseSceneId.botsMiniapp:
        return _DemoBotsMiniAppScene(
          theme: activeTheme,
          glassEnabled: glassEnabled,
          isLite: isLite,
        );

      case DemoShowcaseSceneId.themeGlass:
      case DemoShowcaseSceneId.themeClassic:
        return ColoredBox(
          color: palette.background,
          child: Row(
            children: [
              SizedBox(
                width: 300,
                height: 550,
                child: _DemoWorkspacePane(
                  theme: activeTheme,
                  glassEnabled: glassEnabled,
                  isLite: isLite,
                  isMobileShell: true,
                  tileId: '${sceneId.slug}_chats',
                ),
              ),
              Container(width: 1, height: 550, color: palette.divider),
              SizedBox(
                width: 579,
                height: 550,
                child: _DemoDialogPane(
                  theme: activeTheme,
                  glassEnabled: glassEnabled,
                  isLite: isLite,
                  tileId: '${sceneId.slug}_dialog',
                  initialScrollOffset: 58,
                ),
              ),
            ],
          ),
        );
    }
  }
}

bool _isRussian(BuildContext context) {
  final loc =
      AppLocalizations.of(context)?.locale ?? Localizations.localeOf(context);
  return loc.languageCode.toLowerCase().startsWith('ru');
}

class _DemoWorkspacePane extends StatefulWidget {
  final TheavTheme theme;
  final bool glassEnabled;
  final bool isLite;
  final bool isMobileShell;
  final String tileId;

  const _DemoWorkspacePane({
    required this.theme,
    required this.glassEnabled,
    required this.isLite,
    required this.isMobileShell,
    required this.tileId,
  });

  @override
  State<_DemoWorkspacePane> createState() => _DemoWorkspacePaneState();
}

class _DemoWorkspacePaneState extends State<_DemoWorkspacePane> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<Chat> _buildChats(BuildContext context) {
    final l10n = context.l10n;
    final ru = _isRussian(context);
    final now = DateTime.utc(2026, 11, 28, 10, 20);
    String isoAgo(Duration delta) => now.subtract(delta).toIso8601String();

    return [
      Chat(
        id: 'demo_saved',
        chatType: 'saved',
        name: l10n.trOr('chat_saved', ru ? 'Избранное' : 'Saved Messages'),
        lastMessage: l10n.trOr(
          'onboarding_preview_saved_subtitle',
          ru ? 'Заметки, файлы и ссылки' : 'Notes, media, and links',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 2)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 2)),
        unreadCount: 0,
      ),
      Chat(
        id: 'demo_anna',
        chatType: 'private',
        name: l10n.trOr('onboarding_preview_contact_name', ru ? 'Анна' : 'Anna'),
        lastMessage: l10n.trOr(
          'onboarding_preview_msg_1',
          ru
              ? 'Посмотри, как мягко смотрятся стеклянные панели поверх обоев.'
              : 'Look how smooth the glass bar looks over this wallpaper.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 6)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 6)),
        unreadCount: widget.isMobileShell ? 2 : 0,
        isOnline: true,
      ),
      Chat(
        id: 'demo_news',
        chatType: 'channel',
        name: l10n.trOr(
          'onboarding_preview_news_name',
          ru ? 'Новости Theaver' : 'Theaver News',
        ),
        lastMessage: l10n.trOr(
          'onboarding_preview_news_subtitle',
          ru
              ? 'Темы оформления, преломление стекла и мгновенная синхронизация.'
              : 'Themes, glass refraction, and instant cross-device sync.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 24)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 24)),
        unreadCount: 1,
      ),
      Chat(
        id: 'demo_team',
        chatType: 'group',
        name: l10n.trOr(
          'onboarding_preview_team_name',
          ru ? 'Команда дизайна' : 'Design Team',
        ),
        lastMessage: l10n.trOr(
          'onboarding_preview_team_subtitle',
          ru
              ? 'Обновлённый контраст палитр для светлой и OLED-темы.'
              : 'Updated palette contrast for light and OLED themes.',
        ),
        lastMessageTime: isoAgo(const Duration(hours: 1)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(hours: 1)),
        lastMessageSenderId: 'me',
        lastReadOutboxMessageId: 10,
      ),
      Chat(
        id: 'demo_botmother',
        chatType: 'private',
        name: 'BotMother',
        lastMessage: ru
            ? 'Aurora Client (api_id: 100420) зарегистрирован'
            : 'Aurora Client (api_id: 100420) is ready',
        lastMessageTime: isoAgo(const Duration(hours: 3)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(hours: 3)),
        unreadCount: 0,
      ),
      Chat(
        id: 'demo_alex',
        chatType: 'private',
        name: ru ? 'Алексей' : 'Alex',
        lastMessage: ru
            ? 'Голосовой разбор нового релиза уже в треде'
            : 'Dropped the 60 fps stream notes into the thread',
        lastMessageTime: isoAgo(const Duration(hours: 5)),
        lastMessageType: 'voice',
        updatedAt: isoAgo(const Duration(hours: 5)),
        unreadCount: 0,
        lastMessageSenderId: 'me',
        lastReadOutboxMessageId: 8,
      ),
    ];
  }

  Widget _buildFolderBar(BuildContext context, TheavPalette palette) {
    final ru = _isRussian(context);
    final folders = ru
        ? const ['Все', 'Личные', 'Каналы', 'Работа']
        : const ['All', 'Personal', 'Channels', 'Work'];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: Row(
          children: [
            for (var i = 0; i < folders.length; i++) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: i == 0
                      ? palette.primary.withValues(alpha: 0.14)
                      : palette.onSurface.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  folders[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w500,
                    color: i == 0 ? palette.primary : palette.subtext,
                  ),
                ),
              ),
              if (i < folders.length - 1) const SizedBox(width: 6),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = widget.theme.palette;
    final isDark = widget.theme.isDark;
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final chats = _buildChats(context);

    final Widget topBar = ChatListAdaptiveTopBar(
      isSelectMode: false,
      selectedCount: 0,
      onCancelSelection: () {},
      normalTitle: l10n.trOr('nav_chats', 'Chats'),
      normalTitleKey: 'demo_chats_${widget.tileId}',
      isTitleConnected: true,
      normalMenuItems: const [],
      isNormalMenuOpen: false,
      onNormalMenuOpenChanged: (_) {},
      onNormalMenuAction: (_) {},
    );

    final Widget chatList = ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.only(
        top: 66,
        bottom: widget.isMobileShell ? 84 : 16,
      ),
      itemCount: chats.length + (widget.isMobileShell ? 0 : 1),
      itemBuilder: (ctx, i) {
        if (!widget.isMobileShell && i == 0) {
          return _buildFolderBar(ctx, palette);
        }
        final chat = chats[widget.isMobileShell ? i : i - 1];
        final isAnnaDesktop = !widget.isMobileShell && chat.id == 'demo_anna';
        return ChatListTileItem(
          chat: chat,
          isSelectMode: false,
          isSelected: false,
          isMuted: false,
          currentUserId: 'me',
          lastMessageIsRead: chat.lastMessageSenderId == 'me',
          isOpenInTile: isAnnaDesktop,
          isFocusedInTile: isAnnaDesktop,
          onTap: () {},
          onLongPress: () {},
          onSwipeAction: (_) async {},
        );
      },
    );

    Widget content;
    if (widget.isMobileShell && widget.glassEnabled && glassProvider != null) {
      content = LayoutBuilder(
        builder: (layoutCtx, constraints) {
          final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : 390.0;
          const barHeight = 56.0;
          const edgePadding = 12.0;
          const spacing = 8.0;
          const actionSize = 56.0;
          final barWidth = math.max(120.0, width - edgePadding * 2 - actionSize - spacing);

          final barStyle = glassProvider.createStyle(
            context: layoutCtx,
            cornerRadius: barHeight / 2,
            refractionIndex: 1.1,
            refractionWidth: 24.0,
            isLiteOverride: widget.isLite,
          );
          final actionStyle = glassProvider.createStyle(
            context: layoutCtx,
            cornerRadius: barHeight / 2,
            refractionIndex: 1.1,
            refractionWidth: 24.0,
            isLiteOverride: widget.isLite,
          );

          return LiquidGlassScaffold(
            key: ValueKey('demo_ws_glass_${widget.tileId}_${widget.isLite}_$isDark'),
            pixelRatio: 1.0,
            useSync: true,
            batch: false,
            backgroundColor: palette.background,
            appBar: topBar,
            appBarTopMargin: 8.0,
            body: chatList,
            bottomNavigationBarActionMargin: edgePadding,
            floatingActionButtonMargin: edgePadding,
            bottomNavigationBar: LiquidGlassTabBar(
              items: [
                LiquidGlassTabBarItem(
                  iconBuilder: (_, glyph) => iconoir.Settings(
                    color: glyph.color,
                    width: glyph.size,
                    height: glyph.size,
                  ),
                ),
                LiquidGlassTabBarItem(
                  iconBuilder: (_, glyph) => Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      iconoir.ChatBubble(
                        color: glyph.color,
                        width: glyph.size,
                        height: glyph.size,
                      ),
                      Positioned(
                        top: -4,
                        right: -10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.primary,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          child: const Text(
                            '3',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                LiquidGlassTabBarItem(
                  iconBuilder: (_, glyph) => iconoir.Search(
                    color: glyph.color,
                    width: glyph.size,
                    height: glyph.size,
                  ),
                ),
              ],
              selectedIndex: 1,
              onChanged: (_) {},
              width: barWidth,
              height: barHeight,
              alignment: Alignment.bottomLeft,
              margin: const EdgeInsets.only(left: edgePadding, bottom: 10),
              itemPadding: 3,
              swell: const LiquidGlassTabBarSwell(scale: 0.024),
              style: barStyle,
              itemStyle: LiquidGlassTabItemStyle(
                selectedColor: palette.primary,
                unselectedColor:
                    isDark ? const Color(0xFF8E8E93) : const Color(0xFF636366),
                iconSize: 24,
                labelFontSize: 10,
                iconLabelGap: 0,
                underGlassIconSize: 28,
                underGlassLabelFontSize: 10,
                selectedFontWeight: FontWeight.w700,
                unselectedFontWeight: FontWeight.w600,
              ),
              pillStyle: LiquidGlassTabPillStyle(
                mode: LiquidGlassPillMode.both,
                show: true,
                animated: true,
                growHeight: widget.isLite ? 0.0 : 6.0,
                rest: LiquidGlassStyle(
                  shape: const LiquidGlassShape.continuousRoundedRectangle(
                    cornerRadius: 28,
                    clipQuality: LiquidGlassClipQuality.roundedRectangle,
                  ),
                  color:
                      isDark ? const Color(0x38FFFFFF) : const Color(0x2EAEAEB2),
                  liteGlass: widget.isLite,
                ),
              ),
            ),
            bottomNavigationBarAction: SizedBox(
              width: actionSize,
              height: actionSize,
              child: LiquidGlassMorph(
                key: ValueKey('demo_ws_plus_${widget.tileId}_${widget.isLite}_$isDark'),
                alignment: Alignment.bottomRight,
                motion: LiquidGlassMorphMotion.fluid,
                smoothness: 28,
                style: actionStyle,
                child: SizedBox(
                  width: actionSize,
                  height: actionSize,
                  child: Center(
                    child: iconoir.Plus(
                      width: 26,
                      height: 26,
                      color: isDark ? Colors.white : const Color(0xFF121215),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    } else {
      content = Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: ColoredBox(color: palette.background)),
          Positioned.fill(child: chatList),
          Positioned(top: 8, left: 0, right: 0, child: topBar),
          if (widget.isMobileShell)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ClassicBottomBar(
                selectedIndex: 1,
                onTabSelected: (_) {},
                onAddTap: () {},
                unreadCount: 3,
                horizontalPadding: 12,
                bottomPadding: 10,
                barHeight: 56,
                spacing: 8,
              ),
            ),
        ],
      );
    }

    return TileViewportScope(
      tileId: widget.tileId,
      isChatTile: false,
      enableTileGestures: false,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          viewPadding: const EdgeInsets.only(top: 6, bottom: 6),
          viewInsets: EdgeInsets.zero,
        ),
        child: content,
      ),
    );
  }
}

class _DemoDialogPane extends StatefulWidget {
  final TheavTheme theme;
  final bool glassEnabled;
  final bool isLite;
  final String tileId;
  final double initialScrollOffset;

  const _DemoDialogPane({
    required this.theme,
    required this.glassEnabled,
    required this.isLite,
    required this.tileId,
    this.initialScrollOffset = 0,
  });

  @override
  State<_DemoDialogPane> createState() => _DemoDialogPaneState();
}

class _DemoDialogPaneState extends State<_DemoDialogPane> {
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode(canRequestFocus: false);
  late final ScrollController _scrollCtrl = ScrollController(
    initialScrollOffset: widget.initialScrollOffset,
  );

  @override
  void dispose() {
    _inputCtrl.dispose();
    _focusNode.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = widget.theme.palette;
    final ru = _isRussian(context);
    final contactName =
        l10n.trOr('onboarding_preview_contact_name', ru ? 'Анна' : 'Anna');
    final onlineText = l10n.trOr('online', ru ? 'в сети' : 'online');
    final quoteTitle = l10n.trOr(
      'onboarding_preview_quote',
      ru ? 'Отличное оформление' : 'This theme looks great',
    );
    final msg1 = l10n.trOr(
      'onboarding_preview_msg_1',
      ru
          ? 'Посмотри, как мягко смотрятся стеклянные панели и градиент сообщений поверх обоев.'
          : 'Look how smooth the glass bar and message gradient look over this wallpaper.',
    );
    final msg2 = l10n.trOr(
      'onboarding_preview_msg_2',
      ru
          ? 'А при прокрутке под шапку и поле ввода преломление обновляется в реальном времени.'
          : 'And when scrolling under the header and input bar, the refraction updates live.',
    );
    final msg3 = l10n.trOr(
      'onboarding_preview_msg_3',
      ru
          ? 'Всё мгновенно переключается между режимами Material, Glass Lite и Liquid Glass.'
          : 'Everything switches cleanly between Material and Liquid Glass modes.',
    );
    final msg4 = ru
        ? 'А в тёмной теме контраст вообще идеальный — текст читается с первого взгляда.'
        : 'And in dark mode the contrast feels effortless — everything reads at a glance.';

    return TileViewportScope(
      tileId: widget.tileId,
      isChatTile: true,
      enableTileGestures: false,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          viewPadding: const EdgeInsets.only(top: 6, bottom: 6),
          viewInsets: EdgeInsets.zero,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: MotionWallpaperWrapper(
                enabled: false,
                child: BakedChatWallpaper(wallpaper: widget.theme.wallpaper),
              ),
            ),
            Positioned.fill(
              child: ListView(
                controller: _scrollCtrl,
                padding: const EdgeInsets.fromLTRB(12, 74, 12, 84),
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.chatDateBadge,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        l10n.trOr('today', ru ? 'Сегодня' : 'Today'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: palette.chatDateBadgeText,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  MessageBubble(
                    message: Message(
                      id: 'demo_m1',
                      chatId: 'demo_anna',
                      senderId: 'anna',
                      senderName: contactName,
                      content: msg1,
                      messageType: 'text',
                      createdAt: '10:14',
                      isRead: true,
                      isEdited: false,
                    ),
                    isMe: false,
                    currentUserId: 'me',
                    isFirstInCluster: true,
                    isLastInCluster: false,
                    formatTime: (ts) => ts,
                  ),
                  MessageBubble(
                    message: Message(
                      id: 'demo_m2',
                      chatId: 'demo_anna',
                      senderId: 'anna',
                      senderName: contactName,
                      content: '',
                      messageType: 'voice',
                      fileUrl: 'preview_voice.m4a',
                      duration: 12,
                      waveform: const [
                        5, 9, 14, 19, 11, 16, 24, 29, 21, 15,
                        12, 18, 26, 28, 22, 16, 10, 14, 21, 27,
                        23, 17, 11, 15, 22, 26, 19, 12, 8,
                      ],
                      createdAt: '10:15',
                      isRead: true,
                      isEdited: false,
                    ),
                    isMe: false,
                    currentUserId: 'me',
                    isFirstInCluster: false,
                    isLastInCluster: true,
                    formatTime: (ts) => ts,
                  ),
                  const SizedBox(height: 6),
                  MessageBubble(
                    message: Message(
                      id: 'demo_m3',
                      chatId: 'demo_anna',
                      senderId: 'me',
                      senderName: ru ? 'Я' : 'Me',
                      content: msg2,
                      messageType: 'text',
                      replyToMessageId: 'demo_m1',
                      isQuote: true,
                      quoteText: quoteTitle,
                      replyInfo: ReplyInfo(
                        messageId: 'demo_m1',
                        senderId: 'anna',
                        senderName: contactName,
                        content: quoteTitle,
                        messageType: 'text',
                        nameColorPresetId: 'name_blue',
                      ),
                      createdAt: '10:16',
                      isRead: true,
                      isEdited: false,
                    ),
                    isMe: true,
                    currentUserId: 'me',
                    isFirstInCluster: true,
                    isLastInCluster: false,
                    formatTime: (ts) => ts,
                  ),
                  MessageBubble(
                    message: Message(
                      id: 'demo_m4',
                      chatId: 'demo_anna',
                      senderId: 'me',
                      senderName: ru ? 'Я' : 'Me',
                      content: msg3,
                      messageType: 'text',
                      createdAt: '10:17',
                      isRead: true,
                      isEdited: false,
                    ),
                    isMe: true,
                    currentUserId: 'me',
                    isFirstInCluster: false,
                    isLastInCluster: true,
                    formatTime: (ts) => ts,
                  ),
                  const SizedBox(height: 6),
                  MessageBubble(
                    message: Message(
                      id: 'demo_m5',
                      chatId: 'demo_anna',
                      senderId: 'anna',
                      senderName: contactName,
                      content: msg4,
                      messageType: 'text',
                      createdAt: '10:18',
                      isRead: true,
                      isEdited: false,
                    ),
                    isMe: false,
                    currentUserId: 'me',
                    isFirstInCluster: true,
                    isLastInCluster: true,
                    formatTime: (ts) => ts,
                  ),
                ],
              ),
            ),
            const ChatBottomScrollEdge(height: 66),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FloatingGlassAppBar(
                name: contactName,
                isOnline: true,
                isConnected: true,
                statusText: onlineText,
                onBack: () {},
                onTitleTap: () {},
                onVoiceCall: () {},
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 6,
              child: LiquidGlassInputField(
                enabled: widget.glassEnabled,
                isLite: widget.isLite,
                controller: _inputCtrl,
                focusNode: _focusNode,
                hintText: l10n.trOr('chat_type_message', ru ? 'Сообщение' : 'Message'),
                onEmoji: () {},
                onAttach: () {},
                onVoice: () {},
                onSend: () {},
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DemoInspectorPane extends StatelessWidget {
  final TheavTheme theme;
  final bool glassEnabled;

  const _DemoInspectorPane({
    required this.theme,
    required this.glassEnabled,
  });

  @override
  Widget build(BuildContext context) {
    final palette = theme.palette;
    final ru = _isRussian(context);
    final isDark = theme.isDark;
    final cardBg = isDark ? const Color(0xFF232327) : const Color(0xFFF6F7F9);
    final subtleText = palette.subtext;

    return ColoredBox(
      color: palette.background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  ru ? 'Профиль' : 'Details',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: palette.onSurface,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: palette.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    ru ? 'В сети' : 'Online',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: palette.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Center(
              child: Column(
                children: [
                  AvatarWithStatus(
                    avatarUrl: null,
                    name: ru ? 'Анна' : 'Anna',
                    radius: 34,
                    isOnline: true,
                    ignoreConnectionState: true,
                    showDecoration: false,
                    resolveContactOverride: false,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ru ? 'Анна' : 'Anna',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: palette.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '@anna_design',
                    style: TextStyle(fontSize: 12.5, color: subtleText),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _InspectorActionChip(
                    cardBg: cardBg,
                    fg: palette.primary,
                    label: ru ? 'Звонок' : 'Call',
                    icon: iconoir.Phone(
                      width: 17,
                      height: 17,
                      color: palette.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InspectorActionChip(
                    cardBg: cardBg,
                    fg: palette.primary,
                    label: ru ? 'Звук' : 'Mute',
                    icon: iconoir.Bell(
                      width: 17,
                      height: 17,
                      color: palette.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InspectorActionChip(
                    cardBg: cardBg,
                    fg: palette.primary,
                    label: ru ? 'Поиск' : 'Search',
                    icon: iconoir.Search(
                      width: 17,
                      height: 17,
                      color: palette.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ru ? 'Оформление' : 'Appearance',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: subtleText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: palette.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          theme.name,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.onSurface,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Liquid Glass',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: palette.onSurface,
                        ),
                      ),
                      TheavSwitch(value: glassEnabled, onChanged: (_) {}),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        ru ? 'Общие медиа' : 'Shared media',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: subtleText,
                        ),
                      ),
                      Text(
                        '148',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: palette.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        Expanded(
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: [
                                  palette.primary.withValues(alpha: 0.16),
                                  const Color(0xFF4DA6FF).withValues(alpha: 0.18),
                                  const Color(0xFFFFB37F).withValues(alpha: 0.24),
                                ][i],
                              ),
                              alignment: Alignment.center,
                              child: [
                                iconoir.MediaImage(
                                  width: 20,
                                  height: 20,
                                  color: palette.primary,
                                ),
                                iconoir.VideoCamera(
                                  width: 20,
                                  height: 20,
                                  color: palette.primary,
                                ),
                                iconoir.Bookmark(
                                  width: 20,
                                  height: 20,
                                  color: isDark
                                      ? const Color(0xFFFFB37F)
                                      : const Color(0xFF8C3F0F),
                                ),
                              ][i],
                            ),
                          ),
                        ),
                        if (i < 2) const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  iconoir.ShieldCheck(
                    width: 18,
                    height: 18,
                    color: palette.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ru ? 'Синхронизация активна' : 'Instant sync active',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: palette.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InspectorActionChip extends StatelessWidget {
  final Color cardBg;
  final Color fg;
  final String label;
  final Widget icon;

  const _InspectorActionChip({
    required this.cardBg,
    required this.fg,
    required this.label,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          icon,
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _DemoCallsStreamScene extends StatelessWidget {
  final TheavTheme theme;
  final bool glassEnabled;

  const _DemoCallsStreamScene({
    required this.theme,
    required this.glassEnabled,
  });

  @override
  Widget build(BuildContext context) {
    final ru = _isRussian(context);
    final isDark = theme.isDark;
    final palette = theme.palette;
    final bg = isDark ? const Color(0xFF0E1014) : const Color(0xFFF3F5F8);
    final surface = isDark ? const Color(0xFF1A1D24) : Colors.white;
    final subtleSurface =
        isDark ? const Color(0xFF232732) : const Color(0xFFF0F2F6);
    final fg = isDark ? const Color(0xFFF5F5F7) : const Color(0xFF1D1D1F);
    final muted = isDark ? const Color(0xFFA1A1A6) : const Color(0xFF6E6E73);
    final accent = isDark ? const Color(0xFF4DA6FF) : const Color(0xFF00558F);

    return ColoredBox(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.divider),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFF22C55E),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    ru ? 'Команда дизайна' : 'Design Team',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    ru ? '3 участника • 14:28' : '3 active • 14:28',
                    style: TextStyle(fontSize: 12.5, color: muted),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '1080p 60 fps',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  iconoir.ShieldCheck(width: 18, height: 18, color: accent),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: palette.divider),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDC2626)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  ru
                                      ? 'ЭФИР • ЭКРАН АННЫ'
                                      : 'LIVE • ANNA\'S SCREEN',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFEF4444),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '60 fps',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: subtleSurface,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: palette.divider),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ru
                                        ? 'Палитра релиза 2.4 — Контраст и стекло'
                                        : 'Release 2.4 System — Glass & Contrast',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: fg,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Expanded(
                                    child: Row(
                                      children: [
                                        for (var idx = 0; idx < 3; idx++) ...[
                                          Expanded(
                                            child: Container(
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color: surface,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Container(
                                                    height: 44,
                                                    decoration: BoxDecoration(
                                                      color: [
                                                        const Color(0xFF00558F),
                                                        const Color(0xFF4DA6FF),
                                                        const Color(0xFFFFB37F),
                                                      ][idx],
                                                      borderRadius:
                                                          BorderRadius.circular(8),
                                                    ),
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    [
                                                      'Marine',
                                                      'Horizon',
                                                      'Stoat Gold',
                                                    ][idx],
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: fg,
                                                    ),
                                                  ),
                                                  Text(
                                                    ru ? 'Контраст AAA' : 'AAA contrast',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: muted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          if (idx < 2) const SizedBox(width: 10),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Text(
                                        ru
                                            ? 'Голосовой канал без задержек'
                                            : 'Spatial voice channel',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: muted,
                                        ),
                                      ),
                                      const Spacer(),
                                      Row(
                                        children: [
                                          for (final h in [
                                            8.0,
                                            16.0,
                                            12.0,
                                            22.0,
                                            14.0,
                                            18.0,
                                            10.0,
                                            15.0,
                                          ])
                                            Container(
                                              width: 3,
                                              height: h,
                                              margin:
                                                  const EdgeInsets.only(left: 3),
                                              decoration: BoxDecoration(
                                                color: accent,
                                                borderRadius:
                                                    BorderRadius.circular(2),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 204,
                    child: Column(
                      children: [
                        Expanded(
                          child: _CallParticipantTile(
                            name: ru ? 'Анна' : 'Anna',
                            subtitle: ru ? 'Показывает экран' : 'Presenting',
                            surface: surface,
                            fg: fg,
                            muted: muted,
                            accent: const Color(0xFF22C55E),
                            isSpeaking: true,
                            isMuted: false,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _CallParticipantTile(
                            name: ru ? 'Макс' : 'Max',
                            subtitle: ru ? 'В эфире' : 'Listening',
                            surface: surface,
                            fg: fg,
                            muted: muted,
                            accent: accent,
                            isSpeaking: false,
                            isMuted: false,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _CallParticipantTile(
                            name: ru ? 'Катя' : 'Kate',
                            subtitle: ru ? 'Микрофон выкл.' : 'Muted',
                            surface: surface,
                            fg: fg,
                            muted: muted,
                            accent: muted,
                            isSpeaking: false,
                            isMuted: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(27),
                border: Border.all(color: palette.divider),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CallDockBtn(
                    bg: subtleSurface,
                    icon: iconoir.Microphone(width: 20, height: 20, color: fg),
                  ),
                  const SizedBox(width: 10),
                  _CallDockBtn(
                    bg: subtleSurface,
                    icon: iconoir.VideoCamera(width: 20, height: 20, color: fg),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Row(
                      children: [
                        const iconoir.OpenNewWindow(
                          width: 18,
                          height: 18,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          ru ? 'Экран' : 'Sharing',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _CallDockBtn(
                    bg: subtleSurface,
                    icon: iconoir.ChatLines(width: 20, height: 20, color: fg),
                  ),
                  const SizedBox(width: 10),
                  const _CallDockBtn(
                    bg: Color(0xFFDC2626),
                    icon: iconoir.Phone(
                      width: 20,
                      height: 20,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallParticipantTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final Color surface;
  final Color fg;
  final Color muted;
  final Color accent;
  final bool isSpeaking;
  final bool isMuted;

  const _CallParticipantTile({
    required this.name,
    required this.subtitle,
    required this.surface,
    required this.fg,
    required this.muted,
    required this.accent,
    required this.isSpeaking,
    required this.isMuted,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSpeaking ? accent : muted.withValues(alpha: 0.2),
          width: isSpeaking ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          AvatarWithStatus(
            avatarUrl: null,
            name: name,
            radius: 20,
            isOnline: isSpeaking,
            ignoreConnectionState: true,
            showDecoration: false,
            resolveContactOverride: false,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Icon(
            isMuted ? Icons.mic_off_rounded : Icons.graphic_eq_rounded,
            size: 18,
            color: isSpeaking ? accent : muted,
          ),
        ],
      ),
    );
  }
}

class _CallDockBtn extends StatelessWidget {
  final Color bg;
  final Widget icon;

  const _CallDockBtn({required this.bg, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: icon,
    );
  }
}

class _DemoBotsMiniAppScene extends StatefulWidget {
  final TheavTheme theme;
  final bool glassEnabled;
  final bool isLite;

  const _DemoBotsMiniAppScene({
    required this.theme,
    required this.glassEnabled,
    required this.isLite,
  });

  @override
  State<_DemoBotsMiniAppScene> createState() => _DemoBotsMiniAppSceneState();
}

class _DemoBotsMiniAppSceneState extends State<_DemoBotsMiniAppScene> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode(canRequestFocus: false);

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ru = _isRussian(context);
    final isDark = widget.theme.isDark;
    final palette = widget.theme.palette;
    final panelBg = isDark ? const Color(0xFF141519) : const Color(0xFFF5F5F7);
    final cardBg = isDark ? const Color(0xFF1F2128) : Colors.white;
    final accent = palette.primary;

    final botReply = ru
        ? 'Клиентское приложение «Aurora Client» зарегистрировано!\n\napi_id: 100420 • Платформа: desktop • 600 RPM'
        : 'Client app "Aurora Client" registered!\n\napi_id: 100420 • Platform: desktop • 600 RPM';

    return Row(
      children: [
        SizedBox(
          width: 384,
          height: 550,
          child: TileViewportScope(
            tileId: 'botmother_chat',
            isChatTile: true,
            enableTileGestures: false,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                viewPadding: const EdgeInsets.only(top: 6, bottom: 6),
                viewInsets: EdgeInsets.zero,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: MotionWallpaperWrapper(
                      enabled: false,
                      child: BakedChatWallpaper(
                        wallpaper: widget.theme.wallpaper,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(10, 72, 10, 76),
                      children: [
                        MessageBubble(
                          message: Message(
                            id: 'bm_1',
                            chatId: 'botmother',
                            senderId: 'me',
                            senderName: ru ? 'Я' : 'Me',
                            content: '/newclient',
                            messageType: 'text',
                            createdAt: '11:02',
                            isRead: true,
                            isEdited: false,
                          ),
                          isMe: true,
                          currentUserId: 'me',
                          formatTime: (ts) => ts,
                        ),
                        const SizedBox(height: 8),
                        MessageBubble(
                          message: Message(
                            id: 'bm_2',
                            chatId: 'botmother',
                            senderId: 'botmother',
                            senderName: 'BotMother',
                            content: botReply,
                            messageType: 'text',
                            createdAt: '11:03',
                            isRead: true,
                            isEdited: false,
                          ),
                          isMe: false,
                          currentUserId: 'me',
                          formatTime: (ts) => ts,
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xCC2C2C32)
                                  : const Color(0xEBFFFFFF),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: palette.divider),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                iconoir.Settings(
                                  width: 15,
                                  height: 15,
                                  color: accent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  ru
                                      ? 'Открыть BotMother Studio'
                                      : 'Open BotMother Studio',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: FloatingGlassAppBar(
                      name: 'BotMother',
                      isOnline: false,
                      isConnected: true,
                      isBot: true,
                      isVerified: true,
                      statusText: ru ? 'системный бот' : 'bot',
                      onBack: () {},
                      onTitleTap: () {},
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 6,
                    child: LiquidGlassInputField(
                      enabled: widget.glassEnabled,
                      isLite: widget.isLite,
                      controller: _ctrl,
                      focusNode: _focus,
                      hintText: '/newbot • /newclient',
                      onEmoji: () {},
                      onAttach: () {},
                      onVoice: () {},
                      onSend: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Container(width: 1, height: 550, color: palette.divider),
        Expanded(
          child: ColoredBox(
            color: panelBg,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        'BotMother Studio',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: palette.onSurface,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '2 / 10',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            alignment: Alignment.center,
                            child: Text(
                              ru ? 'Боты' : 'Bots',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: palette.subtext,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Client Apps',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: palette.onPrimary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ClientAppPreviewCard(
                    cardBg: cardBg,
                    divider: palette.divider,
                    fg: palette.onSurface,
                    muted: palette.subtext,
                    accent: accent,
                    title: 'Aurora Client',
                    meta: 'aurora_desktop • desktop • hash f49a21c8…',
                    apiId: 100420,
                    rpm: 600,
                    rotateLabel: ru ? 'Перевыпустить' : 'Rotate hash',
                    revokeLabel: ru ? 'Отозвать' : 'Revoke',
                  ),
                  const SizedBox(height: 10),
                  _ClientAppPreviewCard(
                    cardBg: cardBg,
                    divider: palette.divider,
                    fg: palette.onSurface,
                    muted: palette.subtext,
                    accent: accent,
                    title: 'PocketPulse',
                    meta: 'pocket_pulse • android • hash 9c1b04e2…',
                    apiId: 100489,
                    rpm: 600,
                    rotateLabel: ru ? 'Перевыпустить' : 'Rotate hash',
                    revokeLabel: ru ? 'Отозвать' : 'Revoke',
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      ru
                          ? '+ Зарегистрировать клиент'
                          : '+ Register client app',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ClientAppPreviewCard extends StatelessWidget {
  final Color cardBg;
  final Color divider;
  final Color fg;
  final Color muted;
  final Color accent;
  final String title;
  final String meta;
  final int apiId;
  final int rpm;
  final String rotateLabel;
  final String revokeLabel;

  const _ClientAppPreviewCard({
    required this.cardBg,
    required this.divider,
    required this.fg,
    required this.muted,
    required this.accent,
    required this.title,
    required this.meta,
    required this.apiId,
    required this.rpm,
    required this.rotateLabel,
    required this.revokeLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'api_id $apiId',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$meta • $rpm RPM',
            style: TextStyle(fontSize: 12, color: muted),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: muted.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  rotateLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFDC2626).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  revokeLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFEF4444),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
