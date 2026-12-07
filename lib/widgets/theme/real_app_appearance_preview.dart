import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';

import '../../l10n/app_localizations.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/profile_theme_provider.dart';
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
import 'baked_chat_wallpaper.dart';

/// Scene rendered inside [RealAppAppearancePreview].
enum AppearancePreviewScene {
  dialog,
  workspace,
}

/// Interactive live preview of the real Theaver UI using actual production
/// widgets ([BakedChatWallpaper], [FloatingGlassAppBar], [MessageBubble],
/// [LiquidGlassInputField], [ChatListTileItem], [LiquidGlassTabBar], and
/// [ClassicBottomBar]) inside a bounded [TileViewportScope].
///
/// Performance & gesture guarantees:
/// - Disables workspace tile gestures (`enableTileGestures: false`) so desktop
///   trackpad swipe-back never fires twice (inside preview + host route).
/// - Disables live motion/gyroscope listeners on the preview wallpaper.
/// - Memoizes [ThemeData] and localized preview [Message]/[Chat] fixtures.
/// - Supports live [bubbleRadiusListenable] and [messageFontSizeListenable]
///   updates without triggering full-screen or root [MaterialApp] rebuilds.
/// - Shader-safe: never wraps [LiquidGlassLens] or [LiquidGlassMorph]
///   descendants in [Opacity] or [FadeTransition].
class RealAppAppearancePreview extends StatefulWidget {
  final double height;
  final AppearancePreviewScene initialScene;
  final ValueChanged<AppearancePreviewScene>? onSceneChanged;
  final ValueListenable<double>? bubbleRadiusListenable;
  final ValueListenable<double>? messageFontSizeListenable;

  const RealAppAppearancePreview({
    super.key,
    this.height = 356,
    this.initialScene = AppearancePreviewScene.dialog,
    this.onSceneChanged,
    this.bubbleRadiusListenable,
    this.messageFontSizeListenable,
  });

  @override
  State<RealAppAppearancePreview> createState() =>
      _RealAppAppearancePreviewState();
}

class _RealAppAppearancePreviewState extends State<RealAppAppearancePreview> {
  late AppearancePreviewScene _scene = widget.initialScene;
  final TextEditingController _previewInputCtrl = TextEditingController();
  final FocusNode _previewFocusNode = FocusNode(canRequestFocus: false);
  final ScrollController _dialogScrollCtrl = ScrollController();
  final ScrollController _workspaceScrollCtrl = ScrollController();
  int _workspaceTabIndex = 1;
  bool _isTopMenuOpen = false;

  late Listenable _overridesListenable;

  // Cached ThemeData so slider drags or tab switches don't re-run
  // AppTheme.fromTheavTheme unnecessarily.
  TheavTheme? _cachedBaseTheme;
  double? _cachedBubbleRadius;
  double? _cachedFontSize;
  ThemeData? _cachedThemeData;

  // Cached localized preview fixtures so every rebuild reuses the exact same
  // Message / Chat / menu instances instead of allocating with DateTime.now().
  String? _cachedLocaleKey;
  late String _cachedContactName;
  late String _cachedOnlineText;
  late String _cachedTodayText;
  late String _cachedHintText;
  late String _cachedChatsTitle;
  late List<Message> _cachedDialogMessages;
  late List<Chat> _cachedWorkspaceChats;
  late List<SelectionMorphMenuItem> _cachedTopMenuItems;

  @override
  void initState() {
    super.initState();
    _overridesListenable = _buildOverridesListenable();
  }

  @override
  void didUpdateWidget(covariant RealAppAppearancePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bubbleRadiusListenable != widget.bubbleRadiusListenable ||
        oldWidget.messageFontSizeListenable !=
            widget.messageFontSizeListenable) {
      _overridesListenable = _buildOverridesListenable();
    }
  }

  Listenable _buildOverridesListenable() {
    final list = <Listenable>[
      if (widget.bubbleRadiusListenable != null) widget.bubbleRadiusListenable!,
      if (widget.messageFontSizeListenable != null)
        widget.messageFontSizeListenable!,
    ];
    if (list.isEmpty) return _neverListenable;
    if (list.length == 1) return list.first;
    return Listenable.merge(list);
  }

  static final Listenable _neverListenable = _NoopListenable();

  @override
  void dispose() {
    _previewInputCtrl.dispose();
    _previewFocusNode.dispose();
    _dialogScrollCtrl.dispose();
    _workspaceScrollCtrl.dispose();
    super.dispose();
  }

  void _setScene(AppearancePreviewScene next) {
    if (_scene == next) return;
    setState(() {
      _scene = next;
      _isTopMenuOpen = false;
    });
    widget.onSceneChanged?.call(next);
  }

  void _ensureLocalizedFixtures(AppLocalizations l10n) {
    final localeKey = l10n.locale.toLanguageTag();
    if (_cachedLocaleKey == localeKey) return;
    _cachedLocaleKey = localeKey;

    final contactName = l10n.trOr('onboarding_preview_contact_name', 'Anna');
    final onlineText = l10n.trOr('online', 'online');
    final todayText = l10n.trOr('today', 'Today');
    final hintText = l10n.trOr('chat_type_message', 'Message');
    final chatsTitle = l10n.trOr('nav_chats', 'Chats');

    final msg1 = l10n.trOr(
      'onboarding_preview_msg_1',
      'Look how smooth the glass bar and message gradient look over this wallpaper.',
    );
    final msg2 = l10n.trOr(
      'onboarding_preview_msg_2',
      'And when scrolling under the header and input bar, the refraction updates live.',
    );
    final msg3 = l10n.trOr(
      'onboarding_preview_msg_3',
      'Everything switches cleanly between Material and Liquid Glass modes.',
    );
    final quoteTitle =
        l10n.trOr('onboarding_preview_quote', 'This theme looks great');

    _cachedContactName = contactName;
    _cachedOnlineText = onlineText;
    _cachedTodayText = todayText;
    _cachedHintText = hintText;
    _cachedChatsTitle = chatsTitle;

    _cachedDialogMessages = <Message>[
      Message(
        id: 'onb_prev_1',
        chatId: 'onb_preview',
        senderId: 'anna',
        senderName: contactName,
        content: msg1,
        messageType: 'text',
        createdAt: '10:14',
        isRead: true,
        isEdited: false,
      ),
      Message(
        id: 'onb_prev_2',
        chatId: 'onb_preview',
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
      Message(
        id: 'onb_prev_3',
        chatId: 'onb_preview',
        senderId: 'me',
        senderName: 'Me',
        content: msg2,
        messageType: 'text',
        replyToMessageId: 'onb_prev_1',
        isQuote: true,
        quoteText: quoteTitle,
        replyInfo: ReplyInfo(
          messageId: 'onb_prev_1',
          senderId: 'anna',
          senderName: contactName,
          content: quoteTitle,
          messageType: 'text',
        ),
        createdAt: '10:16',
        isRead: true,
        isEdited: false,
      ),
      Message(
        id: 'onb_prev_4',
        chatId: 'onb_preview',
        senderId: 'me',
        senderName: 'Me',
        content: msg3,
        messageType: 'text',
        createdAt: '10:17',
        isRead: true,
        isEdited: false,
      ),
    ];

    final anchorNow = DateTime.now().toUtc();
    String isoAgo(Duration delta) => anchorNow.subtract(delta).toIso8601String();

    _cachedWorkspaceChats = <Chat>[
      Chat(
        id: 'onb_ws_saved',
        chatType: 'saved',
        name: l10n.trOr('chat_saved', 'Saved Messages'),
        lastMessage: l10n.trOr(
          'onboarding_preview_saved_subtitle',
          'Notes, media, and links',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 2)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 2)),
        unreadCount: 0,
      ),
      Chat(
        id: 'onb_ws_anna',
        chatType: 'private',
        name: contactName,
        lastMessage: l10n.trOr(
          'onboarding_preview_msg_1',
          'Look how smooth the glass bar looks over this wallpaper.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 9)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 9)),
        unreadCount: 2,
        isOnline: true,
      ),
      Chat(
        id: 'onb_ws_news',
        chatType: 'channel',
        name: l10n.trOr('onboarding_preview_news_name', 'Theaver News'),
        lastMessage: l10n.trOr(
          'onboarding_preview_news_subtitle',
          'Themes, glass refraction, and instant cross-device sync.',
        ),
        lastMessageTime: isoAgo(const Duration(minutes: 26)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(minutes: 26)),
        unreadCount: 1,
      ),
      Chat(
        id: 'onb_ws_team',
        chatType: 'group',
        name: l10n.trOr('onboarding_preview_team_name', 'Design Team'),
        lastMessage: l10n.trOr(
          'onboarding_preview_team_subtitle',
          'Updated palette contrast for light and OLED themes.',
        ),
        lastMessageTime: isoAgo(const Duration(hours: 2)),
        lastMessageType: 'text',
        updatedAt: isoAgo(const Duration(hours: 2)),
        lastMessageSenderId: 'me',
        lastReadOutboxMessageId: 10,
      ),
    ];

    _cachedTopMenuItems = <SelectionMorphMenuItem>[
      SelectionMorphMenuItem(
        id: 'saved',
        label: l10n.trOr('chat_saved', 'Saved Messages'),
        iconBuilder: (color, size) =>
            iconoir.Bookmark(color: color, width: size, height: size),
      ),
      SelectionMorphMenuItem(
        id: 'contacts',
        label: l10n.trOr('contacts_title', 'Contacts'),
        iconBuilder: (color, size) =>
            iconoir.Group(color: color, width: size, height: size),
      ),
      SelectionMorphMenuItem(
        id: 'settings',
        label: l10n.trOr('nav_settings', 'Settings'),
        iconBuilder: (color, size) =>
            iconoir.Settings(color: color, width: size, height: size),
      ),
    ];
  }

  ThemeData _resolveThemeData(
    TheavTheme baseTheme,
    double effectiveBubbleRadius,
    double effectiveFontSize,
  ) {
    if (identical(_cachedBaseTheme, baseTheme) &&
        _cachedBubbleRadius == effectiveBubbleRadius &&
        _cachedFontSize == effectiveFontSize &&
        _cachedThemeData != null) {
      return _cachedThemeData!;
    }
    final TheavTheme effectiveTheme =
        (effectiveBubbleRadius - baseTheme.bubbleRadius).abs() < 0.01
            ? baseTheme
            : baseTheme.copyWith(bubbleRadius: effectiveBubbleRadius);
    _cachedBaseTheme = baseTheme;
    _cachedBubbleRadius = effectiveBubbleRadius;
    _cachedFontSize = effectiveFontSize;
    _cachedThemeData = AppTheme.fromTheavTheme(
      effectiveTheme,
      messageFontSize: effectiveFontSize,
    );
    return _cachedThemeData!;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    _ensureLocalizedFixtures(l10n);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeSlice = context.select<ThemeProvider, (TheavTheme, double)>(
      (p) => (
        isDark ? p.activeDarkTheme : p.activeLightTheme,
        p.messageFontSize,
      ),
    );
    final activeTheme = themeSlice.$1;
    final providerFontSize = themeSlice.$2;

    final LiquidGlassProvider? glassProvider =
        LiquidGlassProvider.maybeOf(context, listen: false);
    final (bool, bool, double, double, bool) glassSlice = glassProvider != null
        ? context.select<LiquidGlassProvider, (bool, bool, double, double, bool)>(
            (g) => (
              g.enabled,
              g.isLite,
              g.lightAngle,
              g.blur,
              g.shaderBlur,
            ),
          )
        : (false, false, 62.0, 8.0, true);
    final glassEnabled = glassSlice.$1;
    final isLite = glassSlice.$2;
    final palette = activeTheme.palette;

    final Widget previewContent = ListenableBuilder(
      listenable: _overridesListenable,
      builder: (context, _) {
        final double effectiveBubbleRadius =
            widget.bubbleRadiusListenable?.value ?? activeTheme.bubbleRadius;
        final double effectiveFontSize =
            widget.messageFontSizeListenable?.value ?? providerFontSize;
        final ThemeData themeData = _resolveThemeData(
          activeTheme,
          effectiveBubbleRadius,
          effectiveFontSize,
        );

        final Widget rawScene = _scene == AppearancePreviewScene.dialog
            ? _DialogPreviewScene(
                theme: activeTheme,
                glassEnabled: glassEnabled,
                isLite: isLite,
                contactName: _cachedContactName,
                onlineText: _cachedOnlineText,
                todayText: _cachedTodayText,
                hintText: _cachedHintText,
                messages: _cachedDialogMessages,
                controller: _previewInputCtrl,
                focusNode: _previewFocusNode,
                scrollController: _dialogScrollCtrl,
              )
            : _WorkspacePreviewScene(
                theme: activeTheme,
                glassProvider: glassProvider,
                glassEnabled: glassEnabled,
                isLite: isLite,
                chatsTitle: _cachedChatsTitle,
                chats: _cachedWorkspaceChats,
                topMenuItems: _cachedTopMenuItems,
                scrollController: _workspaceScrollCtrl,
                selectedTabIndex: _workspaceTabIndex,
                isTopMenuOpen: _isTopMenuOpen,
                onTabSelected: (idx) => setState(() => _workspaceTabIndex = idx),
                onTopMenuOpenChanged: (open) =>
                    setState(() => _isTopMenuOpen = open),
              );

        return Theme(
          data: themeData,
          child: rawScene,
        );
      },
    );

    final Widget framedScene = RepaintBoundary(
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: palette.onSurface.withValues(alpha: isDark ? 0.14 : 0.08),
            width: 0.75,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.09),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(27.25),
          child: TileViewportScope(
            tileId: 'appearance_preview_tile',
            isChatTile: _scene == AppearancePreviewScene.dialog,
            enableTileGestures: false,
            child: MediaQuery(
              // Preserve window MediaQuery.sizeOf so liquid_glass_easy shaders
              // map backdrop coordinates without offset, while compacting inner
              // edge padding to match the preview card frame.
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                viewPadding: const EdgeInsets.only(top: 6, bottom: 6),
                viewInsets: EdgeInsets.zero,
              ),
              child: LiquidGlassBatch.exclude(
                child: BlurBatch.exclude(
                  child: BackdropGroup(
                    child: previewContent,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        framedScene,
        const SizedBox(height: 12),
        Center(
          child: SizedBox(
            width: 280,
            child: TheavSegmentedControl<AppearancePreviewScene>(
              selected: _scene,
              onChanged: _setScene,
              height: 36,
              expand: true,
              useGlass: glassEnabled,
              options: [
                TheavSegmentOption(
                  value: AppearancePreviewScene.dialog,
                  label: l10n.trOr('onboarding_preview_dialog', 'Dialog'),
                ),
                TheavSegmentOption(
                  value: AppearancePreviewScene.workspace,
                  label: l10n.trOr('onboarding_preview_workspace', 'Main Screen'),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (_hasProfileThemeProvider(context)) {
      return content;
    }
    return ChangeNotifierProvider<ProfileThemeProvider>(
      create: (_) => ProfileThemeProvider(),
      child: content,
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
}

class _NoopListenable extends Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _DialogPreviewScene extends StatelessWidget {
  final TheavTheme theme;
  final bool glassEnabled;
  final bool isLite;
  final String contactName;
  final String onlineText;
  final String todayText;
  final String hintText;
  final List<Message> messages;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ScrollController scrollController;

  const _DialogPreviewScene({
    required this.theme,
    required this.glassEnabled,
    required this.isLite,
    required this.contactName,
    required this.onlineText,
    required this.todayText,
    required this.hintText,
    required this.messages,
    required this.controller,
    required this.focusNode,
    required this.scrollController,
  });

  static String _identityTime(String ts) => ts;
  static void _noop() {}

  @override
  Widget build(BuildContext context) {
    final palette = theme.palette;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Render static baked wallpaper directly inside a RepaintBoundary
        // without MotionWallpaperWrapper sensor listeners.
        Positioned.fill(
          child: RepaintBoundary(
            child: BakedChatWallpaper(wallpaper: theme.wallpaper),
          ),
        ),
        Positioned.fill(
          child: ListView(
            controller: scrollController,
            physics: TheavScrollBehavior.settingsPhysicsOf(
              context,
              listen: false,
            ),
            padding: const EdgeInsets.fromLTRB(10, 74, 10, 80),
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
                    todayText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: palette.chatDateBadgeText,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              MessageBubble(
                message: messages[0],
                isMe: false,
                currentUserId: 'me',
                isFirstInCluster: true,
                isLastInCluster: false,
                formatTime: _identityTime,
              ),
              MessageBubble(
                message: messages[1],
                isMe: false,
                currentUserId: 'me',
                isFirstInCluster: false,
                isLastInCluster: true,
                formatTime: _identityTime,
              ),
              const SizedBox(height: 6),
              MessageBubble(
                message: messages[2],
                isMe: true,
                currentUserId: 'me',
                isFirstInCluster: true,
                isLastInCluster: false,
                formatTime: _identityTime,
              ),
              MessageBubble(
                message: messages[3],
                isMe: true,
                currentUserId: 'me',
                isFirstInCluster: false,
                isLastInCluster: true,
                formatTime: _identityTime,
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
            controller: controller,
            focusNode: focusNode,
            hintText: hintText,
            onEmoji: _noop,
            onAttach: _noop,
            onVoice: _noop,
            onSend: _noop,
          ),
        ),
      ],
    );
  }
}

class _WorkspacePreviewScene extends StatelessWidget {
  final TheavTheme theme;
  final LiquidGlassProvider? glassProvider;
  final bool glassEnabled;
  final bool isLite;
  final String chatsTitle;
  final List<Chat> chats;
  final List<SelectionMorphMenuItem> topMenuItems;
  final ScrollController scrollController;
  final int selectedTabIndex;
  final bool isTopMenuOpen;
  final ValueChanged<int> onTabSelected;
  final ValueChanged<bool> onTopMenuOpenChanged;

  const _WorkspacePreviewScene({
    required this.theme,
    required this.glassProvider,
    required this.glassEnabled,
    required this.isLite,
    required this.chatsTitle,
    required this.chats,
    required this.topMenuItems,
    required this.scrollController,
    required this.selectedTabIndex,
    required this.isTopMenuOpen,
    required this.onTabSelected,
    required this.onTopMenuOpenChanged,
  });

  static void _noop() {}
  static Future<void> _noopSwipe(dynamic _) async {}

  @override
  Widget build(BuildContext context) {
    final palette = theme.palette;
    final isDark = theme.isDark;

    final Widget topBar = ChatListAdaptiveTopBar(
      isSelectMode: false,
      selectedCount: 0,
      onCancelSelection: _noop,
      normalTitle: chatsTitle,
      normalTitleKey: 'preview_chats',
      isTitleConnected: true,
      normalMenuItems: topMenuItems,
      isNormalMenuOpen: isTopMenuOpen,
      onNormalMenuOpenChanged: onTopMenuOpenChanged,
      onNormalMenuAction: (_) => onTopMenuOpenChanged(false),
    );

    final Widget chatListView = ListView.builder(
      controller: scrollController,
      physics: TheavScrollBehavior.settingsPhysicsOf(context, listen: false),
      padding: const EdgeInsets.only(top: 66, bottom: 84),
      itemCount: chats.length,
      itemBuilder: (ctx, i) {
        final chat = chats[i];
        return ChatListTileItem(
          chat: chat,
          isSelectMode: false,
          isSelected: false,
          isMuted: false,
          currentUserId: 'me',
          lastMessageIsRead: chat.lastMessageSenderId == 'me',
          onTap: () {
            if (isTopMenuOpen) onTopMenuOpenChanged(false);
          },
          onLongPress: _noop,
          onSwipeAction: _noopSwipe,
        );
      },
    );

    final provider = glassProvider;
    if (glassEnabled && provider != null) {
      return LayoutBuilder(
        builder: (layoutCtx, constraints) {
          final double width = constraints.maxWidth.isFinite &&
                  constraints.maxWidth > 0
              ? constraints.maxWidth
              : TileViewportScope.widthOf(layoutCtx);
          const double barHeight = 56.0;
          const double edgePadding = 12.0;
          const double spacing = 8.0;
          const double actionSize = 56.0;
          const double bottomMargin = 10.0;
          final double barWidth = math.max(
            120.0,
            width - edgePadding * 2 - actionSize - spacing,
          );

          final barStyle = provider.createStyle(
            context: layoutCtx,
            cornerRadius: barHeight / 2,
            refractionIndex: 1.1,
            refractionWidth: 24.0,
            isLiteOverride: isLite,
          );
          final actionStyle = provider.createStyle(
            context: layoutCtx,
            cornerRadius: barHeight / 2,
            refractionIndex: 1.1,
            refractionWidth: 24.0,
            isLiteOverride: isLite,
          );

          return LiquidGlassScaffold(
            key: ValueKey<String>(
              'preview_ws_glass_${isLite}_${isDark}_${theme.id}',
            ),
            pixelRatio: 1.0,
            useSync: true,
            batch: false,
            backgroundColor: palette.background,
            appBar: topBar,
            appBarTopMargin: 8.0,
            body: Stack(
              fit: StackFit.expand,
              children: [
                chatListView,
                if (isTopMenuOpen)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => onTopMenuOpenChanged(false),
                    ),
                  ),
              ],
            ),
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
              selectedIndex: selectedTabIndex,
              onChanged: onTabSelected,
              width: barWidth,
              height: barHeight,
              alignment: Alignment.bottomLeft,
              margin: const EdgeInsets.only(
                left: edgePadding,
                bottom: bottomMargin,
              ),
              itemPadding: 3,
              swell: const LiquidGlassTabBarSwell(scale: 0.024),
              style: barStyle,
              itemStyle: LiquidGlassTabItemStyle(
                selectedColor: palette.primary,
                unselectedColor: isDark
                    ? const Color(0xFF8E8E93)
                    : const Color(0xFF636366),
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
                growHeight: isLite ? 0.0 : 6.0,
                rest: LiquidGlassStyle(
                  shape: const LiquidGlassShape.continuousRoundedRectangle(
                    cornerRadius: 28,
                    clipQuality: LiquidGlassClipQuality.roundedRectangle,
                  ),
                  color: isDark
                      ? const Color(0x38FFFFFF)
                      : const Color(0x2EAEAEB2),
                  liteGlass: isLite,
                ),
              ),
            ),
            bottomNavigationBarAction: SizedBox(
              width: actionSize,
              height: actionSize,
              child: LiquidGlassMorph(
                key: ValueKey<String>('preview_ws_plus_${isLite}_$isDark'),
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
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          key: const ValueKey<String>('preview_classic_bg'),
          child: ColoredBox(color: palette.background),
        ),
        Positioned.fill(
          key: const ValueKey<String>('preview_classic_list'),
          child: chatListView,
        ),
        if (isTopMenuOpen)
          Positioned.fill(
            key: const ValueKey<String>('preview_classic_dismiss_backdrop'),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => onTopMenuOpenChanged(false),
            ),
          ),
        Positioned(
          key: const ValueKey<String>('preview_classic_top_bar'),
          top: 8,
          left: 0,
          right: 0,
          child: topBar,
        ),
        Positioned(
          key: const ValueKey<String>('preview_classic_bottom_bar'),
          left: 0,
          right: 0,
          bottom: 0,
          child: ClassicBottomBar(
            selectedIndex: selectedTabIndex,
            onTabSelected: onTabSelected,
            onAddTap: _noop,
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
}
