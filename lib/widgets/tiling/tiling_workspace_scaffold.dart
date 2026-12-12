import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../models/community_models.dart';
import '../../screens/call/video_call_screen.dart';
import '../../screens/call/voice_call_screen.dart';
import '../../screens/chat/channel_screen.dart';
import '../../screens/chat/group_chat_screen.dart';
import '../../screens/chat/private_chat_screen.dart';
import '../../screens/chat/user_profile_screen.dart';
import '../../screens/community/community_screen.dart';
import '../../screens/main/main_screen.dart';
import '../../screens/search/search_screen.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/community_service.dart';
import '../../services/contacts_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/sticker_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../theme/theav_theme.dart';
import '../../utils/swipe_back_route.dart';
import '../chat/chat_scaffold.dart';
import '../chat/emoji_sticker_panel.dart';
import '../user/avatar_with_status.dart';
import 'static_tile_cache_boundary.dart';
import 'tile_drag_preview_overlay.dart';
import 'tile_resize_divider.dart';
import 'tile_viewport_scope.dart';

/// Корневой виджет адаптивного тайлингового (многооконного) рабочего пространства.
///
/// - На экранах `>= 640px` отображает слева закреплённый тайл [MainScreen] (`320..480px`),
///   а справа — рабочую область чатов [ChatWorkspaceArea] (от 0 до 2 тайлов чатов
///   в горизонтальном или вертикальном сплите).
/// - На экранах `< 640px` плавно переходит в однооконный режим, сохраняя состояние
///   открытых чатов и вложенных `Navigator` с помощью стабильных `GlobalKey`.
class TilingWorkspaceScaffold extends StatefulWidget {
  const TilingWorkspaceScaffold({super.key});

  @override
  State<TilingWorkspaceScaffold> createState() =>
      _TilingWorkspaceScaffoldState();
}

class _TilingWorkspaceScaffoldState extends State<TilingWorkspaceScaffold>
    with SingleTickerProviderStateMixin {
  final TilingLayoutController _controller = TilingLayoutController.instance;
  final GlobalKey _rightWorkspaceKey = GlobalKey(debugLabel: 'RightChatWorkspace');
  final GlobalKey _leftTileSubtreeKey = GlobalKey(debugLabel: 'LeftMainTileSubtree');
  final GlobalKey<NavigatorState> _leftTileNavigatorKey =
      GlobalKey<NavigatorState>(debugLabel: 'LeftMainTileNavigator');
  final Map<String, GlobalKey> _chatTileSubtreeKeys = {};
  late final HeroController _leftHeroController =
      MaterialApp.createMaterialHeroController();
  final Map<String, HeroController> _chatTileHeroControllers = {};
  final TilingBackGuardNavigatorObserver _leftBackObserver =
      TilingBackGuardNavigatorObserver();
  final Map<String, TilingBackGuardNavigatorObserver> _chatTileBackObservers = {};

  late final AnimationController _singlePaneChatController;
  bool _wasShowingSinglePaneChat = false;
  String? _lastSinglePaneChatSignature;
  bool _isSinglePaneInteractiveDrag = false;
  bool _isClosingSinglePaneAnimated = false;

  Offset? _lastPointerPos;
  int? _lastPointerTimeMs;
  Size? _lastReportedWindowSize;
  bool _windowMetricsUpdateScheduled = false;

  @override
  void initState() {
    super.initState();
    final initialActive = _controller.focusedChatTile;
    final bool hasInitialSinglePane =
        _controller.singlePaneShowingChat && initialActive != null;
    _wasShowingSinglePaneChat = hasInitialSinglePane;
    _lastSinglePaneChatSignature = hasInitialSinglePane
        ? '${initialActive.tileId}_${initialActive.chatId}_${initialActive.revision}'
        : null;
    _singlePaneChatController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 260),
      value: _wasShowingSinglePaneChat ? 1.0 : 0.0,
    );
    _controller.attachWorkspace(
      owner: this,
      leftTileNavigatorKey: _leftTileNavigatorKey,
      rightWorkspaceRectResolver: _getRightWorkspaceGlobalRect,
      onRequestAnimatedSinglePaneClose: _animateCloseSinglePaneChat,
    );
    _controller.addListener(_onControllerChanged);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _controller.removeListener(_onControllerChanged);
    _controller.detachWorkspace(this);
    _singlePaneChatController.dispose();
    _leftHeroController.dispose();
    for (final ctrl in _chatTileHeroControllers.values) {
      ctrl.dispose();
    }
    _chatTileHeroControllers.clear();
    super.dispose();
  }

  bool _isCurrentlySinglePaneMode() {
    final double w = _lastReportedWindowSize?.width ??
        (mounted ? MediaQuery.maybeSizeOf(context)?.width : null) ??
        _controller.windowSize.width;
    return w < TilingLayoutController.kTwoColumnBreakpoint &&
        _controller.chatTiles.length < 2;
  }

  Future<void> _animateCloseSinglePaneChat(String tileId) async {
    if (!mounted) return;
    if (!_isCurrentlySinglePaneMode()) return;
    if (_singlePaneChatController.value <= 0.0) return;
    _isClosingSinglePaneAnimated = true;
    _isSinglePaneInteractiveDrag = false;
    try {
      await _singlePaneChatController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } finally {
      _isClosingSinglePaneAnimated = false;
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    // Очищаем ключи и HeroController'ы удалённых тайлов
    final currentIds = _controller.chatTiles.map((t) => t.tileId).toSet();
    _chatTileSubtreeKeys.removeWhere((id, _) => !currentIds.contains(id));
    _chatTileBackObservers.removeWhere((id, _) => !currentIds.contains(id));
    final removedHeroIds = _chatTileHeroControllers.keys
        .where((id) => !currentIds.contains(id))
        .toList();
    for (final id in removedHeroIds) {
      _chatTileHeroControllers.remove(id)?.dispose();
    }

    final activeChat = _controller.focusedChatTile;
    final bool nowShowingChat =
        _controller.singlePaneShowingChat && activeChat != null;
    final String? nextChatSig = nowShowingChat
        ? '${activeChat.tileId}_${activeChat.chatId}_${activeChat.revision}'
        : null;
    final bool chatReplacedInSinglePane = nowShowingChat &&
        _wasShowingSinglePaneChat &&
        _lastSinglePaneChatSignature != null &&
        _lastSinglePaneChatSignature != nextChatSig;

    if ((nowShowingChat && !_wasShowingSinglePaneChat) ||
        chatReplacedInSinglePane) {
      _isClosingSinglePaneAnimated = false;
      _isSinglePaneInteractiveDrag = false;
      if (_isCurrentlySinglePaneMode()) {
        _singlePaneChatController.value = 0.0;
        _singlePaneChatController.animateTo(
          1.0,
          duration: const Duration(milliseconds: 300),
          curve: const Cubic(0.22, 0.82, 0.24, 1.0),
        );
      } else {
        _singlePaneChatController.value = 1.0;
      }
    } else if (!nowShowingChat && _wasShowingSinglePaneChat) {
      _isSinglePaneInteractiveDrag = false;
      if (!_isClosingSinglePaneAnimated) {
        _singlePaneChatController.value = 0.0;
      }
    }
    _wasShowingSinglePaneChat = nowShowingChat;
    _lastSinglePaneChatSignature = nextChatSig;

    setState(() {});
  }

  bool _onHardwareKey(KeyEvent event) {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null) {
      if (!route.isCurrent) return false;
      final secAnim = route.secondaryAnimation;
      if (secAnim != null && secAnim.status != AnimationStatus.dismissed) {
        return false;
      }
    }
    // Системная клавиша «Назад» на Android (LogicalKeyboardKey.goBack) обрабатывается
    // нативно через SystemNavigator / PopScope. Перехват goBack здесь вызывал двойной pop.
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.browserBack)) {
      if (_controller.isPopTransitionActive) return true;
      final rootNav = Navigator.maybeOf(context, rootNavigator: true);
      _controller.handleBackAction(rootNavigator: rootNav);
      return true;
    }
    return false;
  }

  Rect? _getRightWorkspaceGlobalRect() {
    final renderBox =
        _rightWorkspaceKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return null;
    final topLeft = renderBox.localToGlobal(Offset.zero);
    return topLeft & renderBox.size;
  }

  void _onGlobalPointerMove(PointerMoveEvent event) {
    if (!_controller.isDragging) return;
    final now = event.timeStamp.inMilliseconds;
    Offset velocity = Offset.zero;
    if (_lastPointerPos != null && _lastPointerTimeMs != null) {
      final dt = math.max(1, now - _lastPointerTimeMs!);
      velocity = (event.position - _lastPointerPos!) * (1000.0 / dt);
    }
    _lastPointerPos = event.position;
    _lastPointerTimeMs = now;

    _controller.updateDraggingChat(
      event.position,
      velocity: velocity,
      rightWorkspaceGlobalRect: _getRightWorkspaceGlobalRect(),
    );
  }

  void _onGlobalPointerUp(PointerUpEvent event) {
    if (!_controller.isDragging) return;
    _lastPointerPos = null;
    _lastPointerTimeMs = null;
    _controller.endDraggingChat();
  }

  void _onGlobalPointerCancel(PointerCancelEvent event) {
    if (!_controller.isDragging) return;
    _lastPointerPos = null;
    _lastPointerTimeMs = null;
    _controller.cancelDraggingChat();
  }

  Route<dynamic>? _onGenerateSubRoute(RouteSettings settings) {
    if (settings.name == '/profile') {
      final args = settings.arguments as Map<String, dynamic>? ?? {};
      final userId = args['userId']?.toString() ?? '';
      final name = args['name']?.toString();
      final avatarUrl = args['avatarUrl']?.toString();
      return SwipeBackPageRoute(
        builder: (_) => UserProfileScreen(
          userId: userId,
          initialName: name,
          initialAvatarUrl: avatarUrl,
        ),
        settings: settings,
      );
    }
    if (settings.name == '/search') {
      final args = settings.arguments as Map<String, dynamic>? ?? {};
      final chatId = args['chatId']?.toString();
      final chatName = args['chatName']?.toString();
      return SwipeBackPageRoute(
        builder: (_) => SearchScreen(
          initialChatId: chatId,
          initialChatName: chatName,
        ),
        settings: settings,
      );
    }
    if (settings.name == '/voice-call') {
      final args = settings.arguments as Map<String, dynamic>? ?? {};
      final chatId = args['chatId']?.toString() ?? '0';
      final peerName = (args['peerName'] ?? args['userName'])?.toString();
      final avatarUrl = args['avatarUrl']?.toString();
      return MaterialPageRoute(
        builder: (_) => VoiceCallScreen(
          callId: chatId,
          chatId: chatId,
          isCaller: true,
          peerName: peerName,
          peerAvatarUrl: avatarUrl,
        ),
        settings: settings,
      );
    }
    if (settings.name == '/video-call') {
      final args = settings.arguments as Map<String, dynamic>? ?? {};
      final chatId = args['chatId']?.toString() ?? '0';
      final peerName = (args['peerName'] ?? args['userName'])?.toString();
      final avatarUrl = args['avatarUrl']?.toString();
      return MaterialPageRoute(
        builder: (_) => VideoCallScreen(
          callId: chatId,
          chatId: chatId,
          isCaller: true,
          peerName: peerName,
          peerAvatarUrl: avatarUrl,
        ),
        settings: settings,
      );
    }
    return null;
  }

  bool get _shouldCacheStationaryTiles {
    if (_controller.isDragging) return false;
    final double w =
        _lastReportedWindowSize?.width ?? _controller.windowSize.width;
    return w >= TilingLayoutController.kTwoColumnBreakpoint;
  }

  Widget _buildLeftMainTile() {
    return KeyedSubtree(
      key: _leftTileSubtreeKey,
      child: StaticTileCacheBoundary(
        enabled: _shouldCacheStationaryTiles,
        child: TileViewportScope(
          tileId: TilingLayoutController.kLeftTileId,
          isChatTile: false,
          child: HeroControllerScope(
            controller: _leftHeroController,
            child: Navigator(
              key: _leftTileNavigatorKey,
              observers: [_leftBackObserver],
              onGenerateRoute: (settings) {
                final sub = _onGenerateSubRoute(settings);
                if (sub != null) return sub;
                final route = MaterialPageRoute(
                  builder: (_) => const MainScreen(),
                  settings: settings,
                );
                _controller.leftRootRoute = route;
                return route;
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatTileWidget(
    ChatTileDescriptor descriptor, {
    bool isVisible = true,
    bool hasTopNeighbor = false,
    bool hasBottomNeighbor = false,
    bool enableMultiPaneSwipeClose = true,
  }) {
    final subtreeKey = _chatTileSubtreeKeys.putIfAbsent(
      descriptor.tileId,
      () => GlobalKey(debugLabel: 'ChatTileSubtree_${descriptor.tileId}'),
    );
    final heroController = _chatTileHeroControllers.putIfAbsent(
      descriptor.tileId,
      () => MaterialApp.createMaterialHeroController(),
    );
    final backObserver = _chatTileBackObservers.putIfAbsent(
      descriptor.tileId,
      () => TilingBackGuardNavigatorObserver(),
    );

    final bool isFocusedChatTile =
        _controller.activeTileId == descriptor.tileId;

    return KeyedSubtree(
      key: subtreeKey,
      child: StaticTileCacheBoundary(
        enabled: _shouldCacheStationaryTiles && !isFocusedChatTile,
        child: TileViewportScope(
          tileId: descriptor.tileId,
          isChatTile: true,
          isVisible: isVisible,
          hasTopNeighbor: hasTopNeighbor,
          hasBottomNeighbor: hasBottomNeighbor,
          child: _MultiPaneChatTileSwipeCloser(
            descriptor: descriptor,
            controller: _controller,
            enabled: enableMultiPaneSwipeClose,
            child: HeroControllerScope(
              controller: heroController,
              child: Navigator(
                key: descriptor.navigatorKey,
                observers: [backObserver],
                onGenerateRoute: (settings) {
                  final sub = _onGenerateSubRoute(settings);
                  if (sub != null) return sub;
                  final route = MaterialPageRoute(
                    builder: (_) => ValueListenableBuilder<int>(
                      valueListenable: descriptor.contentRevisionNotifier,
                      builder: (_, __, ___) => KeyedSubtree(
                        key: descriptor.contentKey,
                        child: _buildChatRootScreen(descriptor),
                      ),
                    ),
                    settings: settings,
                  );
                  descriptor.rootRoute = route;
                  return route;
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatRootScreen(ChatTileDescriptor descriptor) {
    switch (descriptor.chatType) {
      case 'community':
        final rawCommId = descriptor.otherUserId ??
            (descriptor.chatId.startsWith('community_')
                ? descriptor.chatId.substring('community_'.length)
                : descriptor.chatId);
        final cached = CommunityService.getCachedCommunity(rawCommId) ??
            Community(
              id: rawCommId,
              name: descriptor.chatName.isNotEmpty
                  ? descriptor.chatName
                  : 'Сообщество',
              avatarUrl: descriptor.avatarUrl,
              createdAt: DateTime.now(),
            );
        return CommunityScreen(community: cached);
      case 'group':
      case 'supergroup':
        return GroupChatScreen(
          chatId: descriptor.chatId,
          groupName: descriptor.chatName,
          groupAvatar: descriptor.avatarUrl,
          initialMessageId: descriptor.initialMessageId,
        );
      case 'channel':
        return ChannelScreen(
          channelId: descriptor.chatId,
          channelName: descriptor.chatName,
          channelAvatar: descriptor.avatarUrl,
          highlightMessageId: descriptor.initialMessageId,
        );
      case 'system':
        return PrivateChatScreen(
          chatId: descriptor.chatId,
          otherUserName: descriptor.chatName,
          otherUserAvatar: descriptor.avatarUrl,
          otherUserOnline: descriptor.isOnline,
          otherUserLastSeen: descriptor.lastSeen,
          otherUserId: descriptor.otherUserId,
          initialMessageId: descriptor.initialMessageId,
          initialChatType: 'system',
        );
      case 'saved':
      case 'private':
      default:
        final isPrivate = descriptor.chatType == 'private';
        final snap = ChatInstantCache.instance.getSync(descriptor.chatId);
        final bool isBot = (snap?.isBot ?? snap?.chat?.isBot) == true;
        final bool canResolvePeer = isPrivate &&
            ContactsService.shouldResolveUserIdentity(
              descriptor.otherUserId,
              isBot: isBot,
            );
        final effectiveOtherName = canResolvePeer
            ? ContactsService.resolvePeerName(
                descriptor.otherUserId,
                descriptor.chatName,
                isBot: isBot,
              )
            : descriptor.chatName;
        final effectiveOtherAvatar = canResolvePeer
            ? ContactsService.resolvePeerAvatarUrl(
                descriptor.otherUserId,
                descriptor.avatarUrl,
                isBot: isBot,
              )
            : descriptor.avatarUrl;
        final effectiveLastSeenStatus = snap?.chat?.lastSeenStatus;
        return PrivateChatScreen(
          chatId: descriptor.chatId,
          otherUserName: effectiveOtherName,
          otherUserAvatar: effectiveOtherAvatar,
          otherUserOnline: descriptor.isOnline,
          otherUserLastSeen: descriptor.lastSeen,
          otherUserLastSeenStatus: effectiveLastSeenStatus,
          otherUserId: descriptor.otherUserId,
          initialMessageId: descriptor.initialMessageId,
          initialChatType: descriptor.chatType == 'saved' ? 'saved' : 'private',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          final rootNav = Navigator.maybeOf(context, rootNavigator: true);
          _controller.handleBackAction(rootNavigator: rootNav);
        }
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerMove: _onGlobalPointerMove,
        onPointerUp: _onGlobalPointerUp,
        onPointerCancel: _onGlobalPointerCancel,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final windowWidth = constraints.maxWidth;
            final windowHeight = constraints.maxHeight;
            final currentSize = Size(windowWidth, windowHeight);

            if (_lastReportedWindowSize != currentSize) {
              _lastReportedWindowSize = currentSize;
              if (!_windowMetricsUpdateScheduled) {
                _windowMetricsUpdateScheduled = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _windowMetricsUpdateScheduled = false;
                  if (mounted && _lastReportedWindowSize != null) {
                    _controller.updateWindowMetrics(_lastReportedWindowSize!);
                  }
                });
              }
            }

            final bool isSinglePaneMode =
                windowWidth < TilingLayoutController.kTwoColumnBreakpoint &&
                _controller.chatTiles.length < 2;

            return Material(
              type: MaterialType.transparency,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (isSinglePaneMode)
                    _buildSinglePaneLayout(currentSize)
                  else
                    _buildMultiPaneLayout(windowWidth, windowHeight),

                  // Слой плавающего заблюренного мини-окна при перетаскивании
                  if (_controller.activeDrag != null)
                    TileDragPreviewOverlay(
                      payload: _controller.activeDrag!,
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  bool _canSinglePaneSwipeBack(ChatTileDescriptor activeChat) {
    if (!mounted) return false;
    if (!_isCurrentlySinglePaneMode()) return false;
    if (!_controller.singlePaneShowingChat) return false;
    if (_isClosingSinglePaneAnimated) return false;
    if (_controller.isPopTransitionActive) return false;
    if (_singlePaneChatController.isAnimating) return false;
    if (_singlePaneChatController.value < 0.99) return false;

    final rootModal = ModalRoute.of(context);
    if (rootModal != null) {
      if (!rootModal.isCurrent) return false;
      final rootSecAnim = rootModal.secondaryAnimation;
      if (rootSecAnim != null &&
          rootSecAnim.status != AnimationStatus.dismissed) {
        return false;
      }
    }

    final chatNav = activeChat.navigatorKey.currentState;
    if (chatNav != null && (chatNav.canPop() || chatNav.userGestureInProgress)) {
      return false;
    }
    final chatRootRoute = activeChat.rootRoute;
    if (chatRootRoute != null) {
      if (!chatRootRoute.isCurrent) return false;
      if (!SwipeBackPopScope.isEnabledForRoute(chatRootRoute)) return false;
      final secAnim = chatRootRoute.secondaryAnimation;
      if (secAnim != null &&
          (secAnim.status != AnimationStatus.dismissed ||
              secAnim.value > 0.001)) {
        return false;
      }
    }

    return true;
  }

  /// Однооконный режим для узкого окна (`< 640px` при `<= 1` открытом чате):
  /// Показывает либо список чатов (`MainScreen`), либо открытый активный чат
  /// с плавной анимацией и интерактивным 1:1 жестом свайпа «Назад» (с параллаксом и пружинной физикой).
  Widget _buildSinglePaneLayout(Size viewportSize) {
    final activeChat = _controller.focusedChatTile;
    final showChat = _controller.singlePaneShowingChat && activeChat != null;
    final leftMainTile = _buildLeftMainTile();
    final chatTileWidget = activeChat != null
        ? _buildChatTileWidget(
            activeChat,
            isVisible: showChat,
            enableMultiPaneSwipeClose: false,
          )
        : null;

    return AnimatedBuilder(
      animation: _singlePaneChatController,
      builder: (context, _) {
        final double t = _singlePaneChatController.value.clamp(0.0, 1.0);
        final bool hideMain =
            showChat && t >= 1.0 && !_isSinglePaneInteractiveDrag;
        final bool hideChat = !showChat && t <= 0.0;

        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              ignoring: showChat || t > 0.02,
              child: ExcludeSemantics(
                excluding: hideMain,
                child: TickerMode(
                  enabled: !hideMain && t < 0.02,
                  child: FractionalTranslation(
                    translation: Offset(hideMain ? -1.05 : -0.28 * t, 0.0),
                    child: RepaintBoundary(child: leftMainTile),
                  ),
                ),
              ),
            ),
            if (t > 0.001 && !hideMain)
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.28 * t),
                ),
              ),
            if (activeChat != null && chatTileWidget != null)
              Offstage(
                offstage: hideChat,
                child: TickerMode(
                  enabled: !hideChat,
                  child: FractionalTranslation(
                    translation: Offset(1.0 - t, 0.0),
                    child: Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.none,
                      children: [
                        if (t > 0.002 && t < 0.998)
                          Positioned(
                            left: -16.0,
                            top: 0.0,
                            bottom: 0.0,
                            width: 16.0,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.centerLeft,
                                    end: Alignment.centerRight,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.14 * t),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        InteractiveSwipeBackGestureDetector(
                          animationController: _singlePaneChatController,
                          viewportSizeOverride: viewportSize,
                          canSwipeBack: () => _canSinglePaneSwipeBack(activeChat),
                          isPopBlocked: () =>
                              activeChat.rootRoute?.popDisposition ==
                              RoutePopDisposition.doNotPop,
                          onDragStart: () {
                            if (!_isSinglePaneInteractiveDrag) {
                              setState(() => _isSinglePaneInteractiveDrag = true);
                            }
                          },
                          onRestored: () {
                            if (_isSinglePaneInteractiveDrag) {
                              setState(() => _isSinglePaneInteractiveDrag = false);
                            }
                          },
                          onDismissed: () {
                            _isSinglePaneInteractiveDrag = false;
                            _controller.recordInteractiveSwipePopCompleted();
                            _controller.closeChatTile(activeChat.tileId);
                          },
                          child: RepaintBoundary(child: chatTileWidget),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Многооконный тайлинговый режим (`>= 640px`):
  /// `[MainScreen (320..480px) | Divider | ChatWorkspaceArea | (Docked EmojiStickerSidecar)]`.
  Widget _buildMultiPaneLayout(double totalWidth, double totalHeight) {
    const seamThickness = TileResizeDivider.kSeamThickness;
    const overlaySpan = TileResizeDivider.kOverlaySpan;

    final bool showSidecar = _controller.isEmojiSidecarOpen;
    final bool dockSidecar =
        showSidecar && _controller.canDockEmojiSidecar(totalWidth);
    final double dockedSidecarWidth = dockSidecar
        ? _controller.sidecarWidth.clamp(
            TilingLayoutController.kMinSidecarWidth,
            TilingLayoutController.kMaxSidecarWidth,
          )
        : 0.0;
    final double dockedSidecarTotalSpan =
        dockSidecar ? (dockedSidecarWidth + seamThickness) : 0.0;

    final minChatAreaRequired = (_controller.chatTiles.length == 2 &&
            _controller.effectiveSplitAxis == Axis.horizontal)
        ? TilingLayoutController.kMinTileWidth * 2
        : TilingLayoutController.kMinTileWidth;
    final minRightRequired = minChatAreaRequired + dockedSidecarTotalSpan;

    final maxAllowedLeft = math.min(
      TilingLayoutController.kMaxLeftTileWidth,
      math.max(
        TilingLayoutController.kMinTileWidth,
        totalWidth - minRightRequired - seamThickness,
      ),
    );
    final leftWidth = _controller.leftTileWidth.clamp(
      TilingLayoutController.kMinTileWidth,
      maxAllowedLeft,
    );
    final rightLeft = leftWidth + seamThickness;
    final rightWidth =
        math.max(0.0, totalWidth - rightLeft - dockedSidecarTotalSpan);

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: leftWidth,
          height: totalHeight,
          child: _buildLeftMainTile(),
        ),
        Positioned(
          left: rightLeft,
          top: 0,
          width: rightWidth,
          height: totalHeight,
          child: Container(
            key: _rightWorkspaceKey,
            child: _buildRightChatWorkspace(
              isSidecarDocked: dockSidecar,
            ),
          ),
        ),
        if (dockSidecar) ...[
          Positioned(
            left: rightLeft + rightWidth + seamThickness,
            top: 0,
            width: dockedSidecarWidth,
            height: totalHeight,
            child: _buildEmojiStickerSidecar(isFloating: false),
          ),
          Positioned(
            left: rightLeft + rightWidth + (seamThickness - overlaySpan) * 0.5,
            top: 0,
            width: overlaySpan,
            height: totalHeight,
            child: TileResizeDivider(
              lineAxis: Axis.vertical,
              onDelta: (dx) => _controller.updateSidecarWidth(dx),
              onDoubleTap: () {
                final diff = _controller.sidecarWidth -
                    TilingLayoutController.kDefaultSidecarWidth;
                _controller.updateSidecarWidth(diff);
              },
            ),
          ),
        ],
        Positioned(
          left: leftWidth + (seamThickness - overlaySpan) * 0.5,
          top: 0,
          width: overlaySpan,
          height: totalHeight,
          child: TileResizeDivider(
            lineAxis: Axis.vertical,
            onDelta: (dx) => _controller.updateLeftTileWidth(dx),
            onDoubleTap: () {
              final diff = TilingLayoutController.kDefaultLeftTileWidth -
                  _controller.leftTileWidth;
              _controller.updateLeftTileWidth(diff);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRightChatWorkspace({bool isSidecarDocked = false}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final areaW = constraints.maxWidth;
        final areaH = constraints.maxHeight;
        final double statusBarTop = MediaQuery.of(context).padding.top;
        final double floatingTopInset = statusBarTop + 8.0;
        final tiles = _controller.chatTiles;
        final drag = _controller.activeDrag;
        final dropSlot = _controller.hoveredDropSlot;
        final bool showFloatingSidecar =
            _controller.isEmojiSidecarOpen && !isSidecarDocked && tiles.isNotEmpty;

        // 1. Ни один чат не открыт -> обои темы + «Выберите чат»
        if (tiles.isEmpty) {
          return Stack(
            fit: StackFit.expand,
            children: [
              _buildEmptyChatPlaceholder(context),
              if (drag != null && dropSlot != null)
                Positioned.fill(
                  child: GlassDropPlaceholder(
                    slot: TilingDropSlot.replace,
                    chatName: drag.chatName,
                    chatId: drag.chatId,
                    chatType: drag.chatType,
                    otherUserId: drag.otherUserId,
                  ),
                ),
            ],
          );
        }

        // 2. Режим живого сдвига соседних тайлов во время перетаскивания (Live Reflow)
        final bool isDraggingExistingTile =
            drag != null && drag.sourceTileId != null;

        // Если открыт 1 тайл и пользователь перетаскивает второй чат из списка
        if (tiles.length == 1 && !isDraggingExistingTile && drag != null && dropSlot != null) {
          return _buildLiveReflowWithOneRemainingTile(
            remainingTile: tiles.first,
            drag: drag,
            dropSlot: dropSlot,
            areaW: areaW,
            areaH: areaH,
          );
        }

        // Если открыто 2 тайла и пользователь перетаскивает один из них за шапку
        if (tiles.length == 2 && isDraggingExistingTile && dropSlot != null) {
          final remaining = tiles.firstWhere(
            (t) => t.tileId != drag.sourceTileId,
            orElse: () => tiles.first,
          );
          return _buildLiveReflowWithOneRemainingTile(
            remainingTile: remaining,
            drag: drag,
            dropSlot: dropSlot,
            areaW: areaW,
            areaH: areaH,
          );
        }

        // 3. Стандартное отображение 1 открытого тайла чата
        if (tiles.length == 1) {
          final double overlayW = math.min(
            TilingLayoutController.kDefaultSidecarWidth,
            math.max(260.0, areaW - 16.0),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: _buildChatTileWidget(tiles.first),
              ),
              if (showFloatingSidecar)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: math.max(8.0, areaW - overlayW - 8.0),
                  top: floatingTopInset,
                  width: overlayW,
                  height: math.max(240.0, areaH - floatingTopInset - 8.0),
                  child: _buildEmojiStickerSidecar(isFloating: true),
                ),
              if (drag != null && dropSlot == TilingDropSlot.replace)
                Positioned.fill(
                  child: GlassDropPlaceholder(
                    slot: TilingDropSlot.replace,
                    chatName: drag.chatName,
                    chatId: drag.chatId,
                    chatType: drag.chatType,
                    otherUserId: drag.otherUserId,
                  ),
                ),
            ],
          );
        }

        // 4. Стандартное отображение 2 открытых тайлов чатов (Горизонтально или Вертикально)
        final axis = _controller.effectiveSplitAxis;
        const seamThickness = TileResizeDivider.kSeamThickness;
        const overlaySpan = TileResizeDivider.kOverlaySpan;
        final activeTile = _controller.focusedChatTile ?? tiles.first;
        final bool isFirstActive = activeTile.tileId == tiles[0].tileId;

        if (axis == Axis.horizontal) {
          final usableW = math.max(0.0, areaW - seamThickness);
          final minTileW = math.min(TilingLayoutController.kMinTileWidth, usableW * 0.5);
          final maxTileW = math.max(minTileW, math.min(TilingLayoutController.kMaxChatTileWidth, usableW - minTileW));
          final firstW = (usableW * _controller.chatSplitRatio).clamp(minTileW, maxTileW);
          final secondW = math.max(0.0, usableW - firstW);
          final bool showFullReplaceOverlay = drag != null &&
              dropSlot == TilingDropSlot.replace &&
              _controller.hoveredTargetTileId == null;

          // В режиме Flyout Overlay при 2 чатах панель открывается поверх НЕАКТИВНОГО тайла,
          // чтобы не перекрывать чат, в котором пользователь печатает.
          final double targetTileLeft = isFirstActive ? (firstW + seamThickness) : 0.0;
          final double targetTileWidth = isFirstActive ? secondW : firstW;
          final double overlayW = math.min(
            TilingLayoutController.kDefaultSidecarWidth,
            math.max(260.0, targetTileWidth - 16.0),
          );
          final double overlayLeft = isFirstActive
              ? targetTileLeft + 8.0
              : math.max(8.0, firstW - overlayW - 8.0);

          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                key: ValueKey('tile_pos_${tiles[0].tileId}'),
                left: 0,
                top: 0,
                width: firstW,
                height: areaH,
                child: _buildChatTileWithDropOverlay(tiles[0], drag, dropSlot),
              ),
              Positioned(
                key: ValueKey('tile_pos_${tiles[1].tileId}'),
                left: firstW + seamThickness,
                top: 0,
                width: secondW,
                height: areaH,
                child: _buildChatTileWithDropOverlay(tiles[1], drag, dropSlot),
              ),
              Positioned(
                left: firstW + (seamThickness - overlaySpan) * 0.5,
                top: 0,
                width: overlaySpan,
                height: areaH,
                child: TileResizeDivider(
                  lineAxis: Axis.vertical,
                  onDelta: (dx) => _controller.updateChatSplitRatio(dx, usableW),
                  onDoubleTap: () {
                    HapticFeedback.selectionClick();
                    _controller.swapChatTiles();
                  },
                ),
              ),
              if (showFloatingSidecar)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: overlayLeft,
                  top: floatingTopInset,
                  width: overlayW,
                  height: math.max(240.0, areaH - floatingTopInset - 8.0),
                  child: _buildEmojiStickerSidecar(isFloating: true),
                ),
              if (showFullReplaceOverlay)
                Positioned.fill(
                  child: GlassDropPlaceholder(
                    slot: TilingDropSlot.replace,
                    chatName: drag.chatName,
                    chatId: drag.chatId,
                    chatType: drag.chatType,
                    otherUserId: drag.otherUserId,
                  ),
                ),
            ],
          );
        } else {
          // Вертикальный сплит: [Chat 1 сверху / Chat 2 снизу]
          final usableH = math.max(0.0, areaH - seamThickness);
          final minTileH = math.min(
            TilingLayoutController.kMinVerticalSplitTileHeight,
            usableH * 0.5,
          );
          final maxTileH = math.max(minTileH, usableH - minTileH);
          final firstH = (usableH * _controller.chatSplitRatio).clamp(minTileH, maxTileH);
          final secondH = math.max(0.0, usableH - firstH);
          final bool showFullReplaceOverlay = drag != null &&
              dropSlot == TilingDropSlot.replace &&
              _controller.hoveredTargetTileId == null;

          // В вертикальном сплите Flyout Overlay располагается поверх НЕАКТИВНОГО тайла
          // (над нижним чатом, если фокус в верхнем, и над верхним, если фокус в нижнем).
          final double overlayTop =
              isFirstActive ? (firstH + seamThickness + 8.0) : floatingTopInset;
          final double overlayHeight = math.max(
            200.0,
            isFirstActive
                ? (secondH - 16.0)
                : (firstH - floatingTopInset - 8.0),
          );

          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                key: ValueKey('tile_pos_${tiles[0].tileId}'),
                left: 0,
                top: 0,
                width: areaW,
                height: firstH,
                child: _buildChatTileWithDropOverlay(
                  tiles[0],
                  drag,
                  dropSlot,
                  hasBottomNeighbor: true,
                ),
              ),
              Positioned(
                key: ValueKey('tile_pos_${tiles[1].tileId}'),
                left: 0,
                top: firstH + seamThickness,
                width: areaW,
                height: secondH,
                child: _buildChatTileWithDropOverlay(
                  tiles[1],
                  drag,
                  dropSlot,
                  hasTopNeighbor: true,
                ),
              ),
              Positioned(
                left: 0,
                top: firstH + (seamThickness - overlaySpan) * 0.5,
                width: areaW,
                height: overlaySpan,
                child: TileResizeDivider(
                  lineAxis: Axis.horizontal,
                  onDelta: (dy) => _controller.updateChatSplitRatio(dy, usableH),
                  onDoubleTap: () {
                    HapticFeedback.selectionClick();
                    _controller.swapChatTiles();
                  },
                ),
              ),
              if (showFloatingSidecar)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: 8.0,
                  top: overlayTop,
                  width: math.max(260.0, areaW - 16.0),
                  height: overlayHeight,
                  child: _buildEmojiStickerSidecar(isFloating: true),
                ),
              if (showFullReplaceOverlay)
                Positioned.fill(
                  child: GlassDropPlaceholder(
                    slot: TilingDropSlot.replace,
                    chatName: drag.chatName,
                    chatId: drag.chatId,
                    chatType: drag.chatType,
                    otherUserId: drag.otherUserId,
                  ),
                ),
            ],
          );
        }
      },
    );
  }

  /// Единая боковая или плавающая панель Эмодзи / GIF / Стикеров в многооконном режиме.
  /// Отображает индикатор целевого активного чата в шапке (`40px`) и направляет все клики
  /// в [StickerService.instance.activeInputTarget].
  Widget _buildEmojiStickerSidecar({required bool isFloating}) {
    final theme = TheavTheme.of(context);
    final activeTile = _controller.focusedChatTile;
    final double statusBarTop =
        isFloating ? 0.0 : MediaQuery.of(context).padding.top;

    return Container(
      decoration: BoxDecoration(
        color: theme.secondaryBg,
        borderRadius: isFloating ? BorderRadius.circular(16) : BorderRadius.zero,
        border: isFloating
            ? Border.all(color: theme.dividerColor, width: 0.5)
            : Border(
                left: BorderSide(color: theme.dividerColor, width: 0.5),
              ),
        boxShadow: isFloating
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : const [],
      ),
      clipBehavior: isFloating ? Clip.antiAlias : Clip.none,
      child: Column(
        children: [
          Container(
            height: 40 + statusBarTop,
            padding: EdgeInsets.only(
              left: 12,
              right: 12,
              top: statusBarTop,
            ),
            decoration: BoxDecoration(
              color: theme.secondaryBg,
              border: Border(
                bottom: BorderSide(color: theme.dividerColor, width: 0.5),
              ),
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                StickerService.instance,
                ContactsService.revisionNotifier,
              ]),
              builder: (context, _) {
                final currentActiveTile =
                    _controller.focusedChatTile ?? activeTile;
                final activeInput = StickerService.instance.activeInputTarget;
                final rawTargetName =
                    currentActiveTile?.chatName.isNotEmpty == true
                        ? currentActiveTile!.chatName
                        : (activeInput?.chatName.isNotEmpty == true
                            ? activeInput!.chatName
                            : 'Активный чат');
                final rawTargetAvatarUrl =
                    (currentActiveTile?.avatarUrl?.isNotEmpty == true)
                        ? currentActiveTile!.avatarUrl
                        : activeInput?.chatAvatarUrl;

                final effectiveChatId =
                    currentActiveTile?.chatId ?? activeInput?.chatId ?? '';
                final snap = effectiveChatId.isNotEmpty
                    ? ChatInstantCache.instance.getSync(effectiveChatId)
                    : null;
                final bool isBot =
                    (snap?.isBot ?? snap?.chat?.isBot) == true;
                final bool isPrivateTile =
                    currentActiveTile?.chatType == 'private';
                final String? targetUserId =
                    isPrivateTile ? currentActiveTile?.otherUserId : null;
                final bool canResolvePeer = isPrivateTile &&
                    ContactsService.shouldResolveUserIdentity(
                      targetUserId,
                      isBot: isBot,
                    );
                final targetName = canResolvePeer
                    ? ContactsService.resolvePeerName(
                        targetUserId,
                        rawTargetName,
                        isBot: isBot,
                      )
                    : rawTargetName;
                final targetAvatarUrl = canResolvePeer
                    ? ContactsService.resolvePeerAvatarUrl(
                        targetUserId,
                        rawTargetAvatarUrl,
                        isBot: isBot,
                      )
                    : rawTargetAvatarUrl;

                return Row(
                  children: [
                    AvatarWithStatus(
                      userId: canResolvePeer ? targetUserId : null,
                      avatarUrl: targetAvatarUrl,
                      name: targetName,
                      radius: 12,
                      isOnline: false,
                      resolveContactOverride: canResolvePeer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        targetName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.textPrimary,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: _controller.closeEmojiSidecar,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: iconoir.Xmark(
                          width: 18,
                          height: 18,
                          color: theme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            child: EmojiStickerPanel(
              expandToAvailableHeight: true,
              isVisible: true,
              onBackspace: () {
                StickerService.instance.activeInputTarget?.onBackspace();
              },
              onClose: _controller.closeEmojiSidecar,
              onEmojiSelected: (emoji) {
                StickerService.instance.activeInputTarget?.onInsertEmoji(emoji);
              },
              onCustomEmojiSelected: (item) {
                StickerService.instance.activeInputTarget
                    ?.onInsertCustomEmoji(item);
              },
              onStickerSelected: (item) {
                StickerService.instance.activeInputTarget?.onSendSticker(item);
              },
              onGifSelected: (gif) {
                StickerService.instance.activeInputTarget?.onSendGif(gif);
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Отрисовывает реальный сдвиг оставшегося тайла (`AnimatedPositioned`), освобождающего
  /// половину пространства под перетаскиваемое окно.
  Widget _buildLiveReflowWithOneRemainingTile({
    required ChatTileDescriptor remainingTile,
    required DraggingChatPayload drag,
    required TilingDropSlot dropSlot,
    required double areaW,
    required double areaH,
  }) {
    Rect remainingRect;
    Rect placeholderRect;

    switch (dropSlot) {
      case TilingDropSlot.left:
        placeholderRect = Rect.fromLTWH(0, 0, areaW * 0.5, areaH);
        remainingRect = Rect.fromLTWH(areaW * 0.5, 0, areaW * 0.5, areaH);
        break;
      case TilingDropSlot.right:
        remainingRect = Rect.fromLTWH(0, 0, areaW * 0.5, areaH);
        placeholderRect = Rect.fromLTWH(areaW * 0.5, 0, areaW * 0.5, areaH);
        break;
      case TilingDropSlot.top:
        placeholderRect = Rect.fromLTWH(0, 0, areaW, areaH * 0.5);
        remainingRect = Rect.fromLTWH(0, areaH * 0.5, areaW, areaH * 0.5);
        break;
      case TilingDropSlot.bottom:
        remainingRect = Rect.fromLTWH(0, 0, areaW, areaH * 0.5);
        placeholderRect = Rect.fromLTWH(0, areaH * 0.5, areaW, areaH * 0.5);
        break;
      case TilingDropSlot.replace:
        remainingRect = Rect.fromLTWH(0, 0, areaW, areaH);
        placeholderRect = Rect.fromLTWH(0, 0, areaW, areaH);
        break;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          left: remainingRect.left,
          top: remainingRect.top,
          width: remainingRect.width,
          height: remainingRect.height,
          child: _buildChatTileWidget(
            remainingTile,
            hasTopNeighbor: dropSlot == TilingDropSlot.top,
            hasBottomNeighbor: dropSlot == TilingDropSlot.bottom,
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          left: placeholderRect.left,
          top: placeholderRect.top,
          width: placeholderRect.width,
          height: placeholderRect.height,
          child: GlassDropPlaceholder(
            slot: dropSlot,
            chatName: drag.chatName,
            chatId: drag.chatId,
            chatType: drag.chatType,
            otherUserId: drag.otherUserId,
          ),
        ),
      ],
    );
  }

  Widget _buildChatTileWithDropOverlay(
    ChatTileDescriptor tile,
    DraggingChatPayload? drag,
    TilingDropSlot? dropSlot, {
    bool hasTopNeighbor = false,
    bool hasBottomNeighbor = false,
  }) {
    final bool showReplaceOverlay = drag != null &&
        dropSlot != null &&
        _controller.hoveredTargetTileId == tile.tileId &&
        drag.sourceTileId != tile.tileId;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildChatTileWidget(
          tile,
          hasTopNeighbor: hasTopNeighbor,
          hasBottomNeighbor: hasBottomNeighbor,
        ),
        if (showReplaceOverlay)
          Positioned.fill(
            child: GlassDropPlaceholder(
              slot: dropSlot,
              chatName: drag.chatName,
              chatId: drag.chatId,
              chatType: drag.chatType,
              otherUserId: drag.otherUserId,
            ),
          ),
      ],
    );
  }

  /// Пустое состояние правой области (когда ни один чат не открыт):
  /// Показывает фон выбранной в настройках темы и подсказку «Выберите чат».
  Widget _buildEmptyChatPlaceholder(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glassProvider = context.watch<LiquidGlassProvider?>();
    final isGlass = glassProvider?.enabled ?? false;
    final l10n = AppLocalizations.of(context);
    final label = l10n?.translate('select_chat_prompt') != null &&
            l10n?.translate('select_chat_prompt') != 'select_chat_prompt'
        ? l10n!.translate('select_chat_prompt')
        : 'Выберите чат';

    final badgeContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.chat_bubble_outline_rounded,
            size: 18,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ],
      ),
    );

    return ChatScaffold(
      enableStatusBarBlur: false,
      enableBottomScrollEdge: false,
      body: Center(
        child: isGlass && glassProvider != null
            ? IntrinsicWidth(
                child: IntrinsicHeight(
                  child: LiquidGlassLens(
                    style: glassProvider.createStyle(
                      context: context,
                      cornerRadius: 24,
                    ),
                    child: badgeContent,
                  ),
                ),
              )
              : Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.black.withValues(alpha: 0.42)
                        : Colors.white.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isDark ? Colors.white12 : Colors.black12,
                    ),
                  ),
                  child: badgeContent,
                ),
      ),
    );
  }
}

class _MultiPaneChatTileSwipeCloser extends StatefulWidget {
  final ChatTileDescriptor descriptor;
  final TilingLayoutController controller;
  final bool enabled;
  final Widget child;

  const _MultiPaneChatTileSwipeCloser({
    required this.descriptor,
    required this.controller,
    required this.enabled,
    required this.child,
  });

  @override
  State<_MultiPaneChatTileSwipeCloser> createState() =>
      _MultiPaneChatTileSwipeCloserState();
}

class _MultiPaneChatTileSwipeCloserState
    extends State<_MultiPaneChatTileSwipeCloser>
    with SingleTickerProviderStateMixin {
  late final AnimationController _closeController;
  late String _lastChatSig;

  @override
  void initState() {
    super.initState();
    _lastChatSig =
        '${widget.descriptor.chatId}_${widget.descriptor.revision}';
    _closeController = AnimationController(
      vsync: this,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant _MultiPaneChatTileSwipeCloser oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSig =
        '${widget.descriptor.chatId}_${widget.descriptor.revision}';
    if (nextSig != _lastChatSig) {
      _lastChatSig = nextSig;
      _closeController.value = 1.0;
    } else if (!widget.enabled && _closeController.value < 1.0) {
      _closeController.value = 1.0;
    }
  }

  @override
  void dispose() {
    _closeController.dispose();
    super.dispose();
  }

  bool _canSwipeCloseTile() {
    if (!mounted || !widget.enabled) return false;
    if (widget.controller.isDragging ||
        widget.controller.isResizingDivider ||
        widget.controller.isPopTransitionActive) {
      return false;
    }
    final chatNav = widget.descriptor.navigatorKey.currentState;
    if (chatNav != null && (chatNav.canPop() || chatNav.userGestureInProgress)) {
      return false;
    }
    final chatRootRoute = widget.descriptor.rootRoute;
    if (chatRootRoute != null) {
      if (!chatRootRoute.isCurrent) return false;
      if (!SwipeBackPopScope.isEnabledForRoute(chatRootRoute)) return false;
      final secAnim = chatRootRoute.secondaryAnimation;
      if (secAnim != null &&
          (secAnim.status != AnimationStatus.dismissed ||
              secAnim.value > 0.001)) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _closeController,
      builder: (context, child) {
        final double t =
            widget.enabled ? _closeController.value.clamp(0.0, 1.0) : 1.0;
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            if (t < 0.999)
              ColoredBox(
                color: Theme.of(context)
                    .scaffoldBackgroundColor
                    .withValues(alpha: 0.65),
              ),
            FractionalTranslation(
              translation: Offset(1.0 - t, 0.0),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  if (t > 0.002 && t < 0.998)
                    Positioned(
                      left: -16.0,
                      top: 0.0,
                      bottom: 0.0,
                      width: 16.0,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.14 * t),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  child!,
                ],
              ),
            ),
          ],
        );
      },
      child: InteractiveSwipeBackGestureDetector(
        animationController: _closeController,
        canSwipeBack: _canSwipeCloseTile,
        onDismissed: () {
          widget.controller.recordInteractiveSwipePopCompleted();
          widget.controller.closeChatTile(widget.descriptor.tileId);
        },
        child: widget.child,
      ),
    );
  }
}
