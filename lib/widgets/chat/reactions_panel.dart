import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/theav_theme.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/emoji_effect_cache_service.dart';
import '../../services/settings_service.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/haptic_utils.dart';
import '../user/avatar_with_status.dart';
import 'sticker_item_widget.dart';
import 'theav_avatar_stack.dart';

/// Visual surface context in which [MessageReactionsRow] is rendered so pill
/// fill, active contrast, and border legibility automatically harmonize with
/// outgoing gradients, incoming surfaces, channel cards, or raw chat wallpapers.
enum ReactionSurfaceContext {
  /// Rendered inside an outgoing message bubble (often a vibrant gradient).
  insideOutgoing,

  /// Rendered inside an incoming message bubble.
  insideIncoming,

  /// Rendered inside a [ChannelPostCard].
  insideChannelCard,

  /// Rendered outside below bubble-less / pure-media items over chat wallpaper.
  outsideMedia,
}

/// Persists and surfaces adaptive recent/frequent reactions for quick strips
/// and double-tap fallbacks.
class ReactionRecentsService {
  ReactionRecentsService._();
  static final ReactionRecentsService instance = ReactionRecentsService._();

  static const String _prefsKey = 'recent_reactions_v1';
  static const int _maxStored = 18;

  List<String> _recents = const [];
  bool _loaded = false;
  Future<void>? _loadFuture;

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadFromPrefs();
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_prefsKey);
      if (list != null && list.isNotEmpty) {
        _recents = List<String>.unmodifiable(
          list.map((e) => e.trim()).where((e) => e.isNotEmpty),
        );
      }
    } catch (_) {}
    _loaded = true;
    _loadFuture = null;
  }

  Future<void> recordReaction(String emoji) async {
    final trimmed = emoji.trim();
    if (trimmed.isEmpty) return;
    await ensureLoaded();
    final norm = ReactionSettings.normalizeEmoji(trimmed);
    final next = <String>[
      trimmed,
      ..._recents.where((e) => ReactionSettings.normalizeEmoji(e) != norm),
    ];
    if (next.length > _maxStored) {
      next.removeRange(_maxStored, next.length);
    }
    _recents = List<String>.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, next);
    } catch (_) {}
  }

  /// Builds an ordered quick-reaction strip honoring [settings], putting the
  /// user's chosen quick reaction first, and surfacing any non-default emojis
  /// already selected on the target message.
  List<String> getQuickEmojis({
    ReactionSettings? settings,
    Set<String> selectedEmojis = const {},
    String? preferredQuickEmoji,
    int maxCount = 10,
  }) {
    if (settings != null && settings.isNone) return const [];

    final String preferred =
        (preferredQuickEmoji ?? SettingsService().quickReaction).trim();
    final List<String> candidates = <String>[];
    final Set<String> seenNorm = <String>{};

    void tryAdd(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final norm = ReactionSettings.normalizeEmoji(trimmed);
      if (seenNorm.contains(norm)) return;
      if (settings != null &&
          !settings.isReactionAllowed(trimmed) &&
          !selectedEmojis.contains(trimmed)) {
        return;
      }
      seenNorm.add(norm);
      candidates.add(trimmed);
    }

    if (settings != null && settings.isSelected) {
      // Selected-only chat: put currently selected first, then preferred quick
      // reaction if allowed, then allowed recents, then the rest of allowedReactions.
      for (final em in selectedEmojis) {
        tryAdd(em);
      }
      if (preferred.isNotEmpty && settings.isReactionAllowed(preferred)) {
        tryAdd(preferred);
      }
      for (final em in _recents) {
        if (settings.isReactionAllowed(em)) tryAdd(em);
      }
      for (final em in settings.allowedReactions) {
        tryAdd(em);
      }
      return candidates;
    }

    // All-reactions chat: user's chosen quick reaction first, then recents,
    // then defaults, then any active selections not yet present.
    if (preferred.isNotEmpty) {
      tryAdd(preferred);
    }
    for (final em in _recents) {
      tryAdd(em);
    }
    for (final em in EmojiUtils.getFrequentEmojis()) {
      tryAdd(em);
    }
    for (final em in selectedEmojis) {
      tryAdd(em);
    }
    return candidates.take(maxCount).toList(growable: false);
  }
}

class _PendingFlightOrigin {
  final Offset globalOrigin;
  final DateTime recordedAt;
  const _PendingFlightOrigin(this.globalOrigin, this.recordedAt);
}

/// Coordinates Telegram-style flying emoji arc animations from a tap or context
/// menu selection straight into the destination reaction pill on the message.
class ReactionAnimationBus {
  ReactionAnimationBus._();

  static final Map<String, _PendingFlightOrigin> _pendingOrigins = {};

  static String _key(String messageId, String emoji) =>
      '$messageId::${ReactionSettings.normalizeEmoji(emoji)}';

  static void recordOrigin({
    required String messageId,
    required String emoji,
    required Offset globalOrigin,
  }) {
    if (messageId.isEmpty || emoji.isEmpty) return;
    _pruneStale();
    _pendingOrigins[_key(messageId, emoji)] =
        _PendingFlightOrigin(globalOrigin, DateTime.now());
  }

  static Offset? consumeOrigin(String? messageId, String emoji) {
    if (messageId == null || messageId.isEmpty || emoji.isEmpty) return null;
    _pruneStale();
    final entry = _pendingOrigins.remove(_key(messageId, emoji));
    return entry?.globalOrigin;
  }

  static void _pruneStale() {
    final now = DateTime.now();
    _pendingOrigins.removeWhere(
      (_, v) => now.difference(v.recordedAt).inMilliseconds > 1600,
    );
  }

  /// Launches a parabolic flying emoji arc in the nearest [Overlay] from [from]
  /// to the live position of [targetPillKey] (falling back to [to] if detached),
  /// invoking [onLanded] when the emoji arrives at the target pill.
  static void launchFlyingEmoji({
    required BuildContext context,
    required Offset from,
    Offset? to,
    GlobalKey? targetPillKey,
    required String emoji,
    ReactionCustomMeta? customMeta,
    VoidCallback? onLanded,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      onLanded?.call();
      return;
    }
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _FlyingReactionArcOverlay(
        from: from,
        fallbackTo: to ?? from,
        targetPillKey: targetPillKey,
        emoji: emoji,
        customMeta: customMeta,
        onComplete: () {
          if (entry.mounted) {
            entry.remove();
          }
          onLanded?.call();
        },
      ),
    );
    overlay.insert(entry);
  }
}

class _FlyingReactionArcOverlay extends StatefulWidget {
  final Offset from;
  final Offset fallbackTo;
  final GlobalKey? targetPillKey;
  final String emoji;
  final ReactionCustomMeta? customMeta;
  final VoidCallback onComplete;

  const _FlyingReactionArcOverlay({
    required this.from,
    required this.fallbackTo,
    this.targetPillKey,
    required this.emoji,
    this.customMeta,
    required this.onComplete,
  });

  @override
  State<_FlyingReactionArcOverlay> createState() =>
      _FlyingReactionArcOverlayState();
}

class _FlyingReactionArcOverlayState extends State<_FlyingReactionArcOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;
  late Offset _liveTarget = widget.fallbackTo;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _progress = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete();
      }
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Dynamically resolves the live global center of the target emoji slot on
  /// every animation frame so the arc tracks bubble expansion and reversed
  /// ListView shifts seamlessly without drifting off-target.
  Offset _resolveLiveTarget() {
    final ro = widget.targetPillKey?.currentContext?.findRenderObject();
    if (ro is RenderBox && ro.attached && ro.hasSize && ro.size.height > 2.0) {
      // Pill left padding (8dp) + half 20dp icon slot (10dp) = 18.0dp.
      final double localX = math.min(18.0, ro.size.width * 0.5);
      final double localY = ro.size.height * 0.5;
      final Offset resolved = ro.localToGlobal(Offset(localX, localY));
      if (resolved.dx.isFinite && resolved.dy.isFinite) {
        _liveTarget = resolved;
      }
    }
    return _liveTarget;
  }

  @override
  Widget build(BuildContext context) {
    final bool isCustom = widget.emoji.startsWith('custom:');
    final ui.Image? cachedSettled = isCustom
        ? null
        : EmojiUtils.getBakedLottieFrameSync(
            'reaction_pill_${ReactionSettings.normalizeEmoji(widget.emoji)}_64:vis',
          );
    final Widget iconWidget = isCustom
        ? InlineCustomEmojiWidget(
            customEmojiId: widget.emoji.substring(7),
            directUrl: widget.customMeta?.url,
            directFormat: widget.customMeta?.format,
            size: 24,
          )
        : (cachedSettled != null
            ? RawImage(
                image: cachedSettled,
                width: 24,
                height: 24,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              )
            : SizedBox(
                width: 24,
                height: 24,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: EmojiUtils.appleEmoji(
                    widget.emoji,
                    size: 22,
                    fallbackStyle: const TextStyle(
                      height: 1.0,
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                ),
              ));

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _progress,
        builder: (context, child) {
          final double t = _progress.value;
          final double omt = 1.0 - t;
          final Offset p0 = widget.from;
          final Offset p2 = _resolveLiveTarget();
          final double dist = (p2 - p0).distance;
          final double arcLift = (dist * 0.22).clamp(18.0, 56.0);
          final Offset p1 = Offset(
            (p0.dx + p2.dx) * 0.5,
            math.min(p0.dy, p2.dy) - arcLift,
          );

          // Quadratic Bezier P(t) = (1-t)^2 P0 + 2(1-t)t P1 + t^2 P2
          final double x =
              omt * omt * p0.dx + 2 * omt * t * p1.dx + t * t * p2.dx;
          final double y =
              omt * omt * p0.dy + 2 * omt * t * p1.dy + t * t * p2.dy;

          // Smooth peak lift mid-flight, settling cleanly to exact 20dp pill
          // icon scale (20 / 24 = 0.833) at t = 1.0 with zero premature fadeout.
          final double scale;
          if (t < 0.35) {
            final double rise = Curves.easeOut.transform(t / 0.35);
            scale = 1.22 + 0.28 * rise;
          } else {
            final double fall =
                Curves.easeInOutCubic.transform((t - 0.35) / 0.65);
            scale = 1.50 - 0.667 * fall;
          }

          return Stack(
            children: [
              Positioned(
                left: x - 14.0,
                top: y - 14.0,
                child: Transform.scale(
                  scale: scale,
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(child: child),
                  ),
                ),
              ),
            ],
          );
        },
        child: iconWidget,
      ),
    );
  }
}

/// Telegram-style reaction pills row supporting adaptive bubble contrast,
/// overlapping mini reactor avatars, smooth 1st-add & last-remove collapse,
/// vertical odometer counters, spring bounce, flying emoji arc, 1-cycle cached
/// Lottie playback (without synthetic Flutter particles), and haptics.
class MessageReactionsRow extends StatefulWidget {
  final String? messageId;
  final String? chatId;
  final Map<String, int> reactions; // emoji (or 'custom:<id>') -> count
  final Set<String>? myReactions; // emojis selected by current user
  final String? myReaction; // legacy single-reaction compat
  final Function(String emoji)? onTap;
  final Map<String, List<ReactionUser>>? reactionUsers;
  final Map<String, ReactionCustomMeta>? customMeta;
  final ReactionSurfaceContext surfaceContext;
  final Color? bubbleBaseColor;
  final Color? onBubbleColor;
  final bool wrapEnd;
  final bool showAvatars;
  final EdgeInsetsGeometry padding;
  final Widget? trailingMetadata;
  final ValueChanged<String>? onUserTap;
  final ValueChanged<String>? onOpenCustomEmojiPack;

  const MessageReactionsRow({
    Key? key,
    this.messageId,
    this.chatId,
    required this.reactions,
    this.myReactions,
    this.myReaction,
    this.onTap,
    this.reactionUsers,
    this.customMeta,
    this.surfaceContext = ReactionSurfaceContext.outsideMedia,
    this.bubbleBaseColor,
    this.onBubbleColor,
    this.wrapEnd = false,
    this.showAvatars = true,
    this.padding = EdgeInsets.zero,
    this.trailingMetadata,
    this.onUserTap,
    this.onOpenCustomEmojiPack,
  }) : super(key: key);

  /// Formats large reaction counts compactly (`1.4K`, `12K`, `1.2M`).
  static String formatCount(int count) {
    if (count < 1000) return '$count';
    if (count < 10000) {
      final k = count / 1000.0;
      final str = k.toStringAsFixed(1);
      return str.endsWith('.0') ? '${str.substring(0, str.length - 2)}K' : '${str}K';
    }
    if (count < 1000000) {
      return '${(count / 1000).floor()}K';
    }
    final m = count / 1000000.0;
    final str = m.toStringAsFixed(1);
    return str.endsWith('.0') ? '${str.substring(0, str.length - 2)}M' : '${str}M';
  }

  /// Opens the interactive "Who reacted" bottom sheet with emoji filter tabs,
  /// user avatars, and optional lazy fetch via [ChatService.getReactions].
  static Future<void> showReactorsSheet(
    BuildContext context, {
    required Map<String, int> reactions,
    Map<String, List<ReactionUser>>? reactionUsers,
    Map<String, ReactionCustomMeta>? customMeta,
    String? initialEmoji,
    String? chatId,
    String? messageId,
    ValueChanged<String>? onUserTap,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ReactorsBottomSheet(
        reactions: reactions,
        initialUsers: reactionUsers ?? const {},
        customMeta: customMeta ?? const {},
        initialEmoji: initialEmoji,
        chatId: chatId,
        messageId: messageId,
        onUserTap: onUserTap,
      ),
    );
  }

  @override
  State<MessageReactionsRow> createState() => _MessageReactionsRowState();
}

class _ReactionItemEntry {
  final String emoji;
  int count;
  int prevCount;
  bool isMine;
  bool isExiting = false;
  final GlobalKey pillKey = GlobalKey();
  final AnimationController enterController;
  final Animation<double> scaleAnimation;
  final Animation<double> opacityAnimation;
  final Animation<double> sizeAnimation;
  final AnimationController bounceController;
  final Animation<double> bounceAnimation;

  LottieComposition? activeLottie;
  AnimationController? lottieController;
  ui.Image? settledLottieFrame;
  bool hideIconDuringFlight = false;

  _ReactionItemEntry({
    required this.emoji,
    required this.count,
    required this.isMine,
    required this.enterController,
    required this.bounceController,
  })  : prevCount = count,
        scaleAnimation = CurvedAnimation(
          parent: enterController,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
        opacityAnimation = CurvedAnimation(
          parent: enterController,
          curve: const Interval(0.0, 0.72, curve: Curves.easeOut),
          reverseCurve: Curves.easeIn,
        ),
        sizeAnimation = CurvedAnimation(
          parent: enterController,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
        bounceAnimation = TweenSequence<double>([
          TweenSequenceItem(
            tween: Tween<double>(begin: 1.0, end: 1.28)
                .chain(CurveTween(curve: Curves.easeOut)),
            weight: 36,
          ),
          TweenSequenceItem(
            tween: Tween<double>(begin: 1.28, end: 0.92)
                .chain(CurveTween(curve: Curves.easeInOut)),
            weight: 34,
          ),
          TweenSequenceItem(
            tween: Tween<double>(begin: 0.92, end: 1.0)
                .chain(CurveTween(curve: Curves.easeOut)),
            weight: 30,
          ),
        ]).animate(bounceController);

  void dispose() {
    enterController.dispose();
    bounceController.dispose();
    lottieController?.dispose();
    lottieController = null;
  }
}

class _MessageReactionsRowState extends State<MessageReactionsRow>
    with TickerProviderStateMixin {
  final List<_ReactionItemEntry> _items = [];
  late final AnimationController _rowController;
  late final Animation<double> _rowSizeAnimation;
  late final Animation<double> _rowOpacityAnimation;

  bool get _hasActiveItems => _items.any((it) => !it.isExiting);

  Set<String> _getEffectiveMyReactions() {
    if (widget.myReactions != null) {
      return widget.myReactions!;
    }
    if (widget.myReaction != null && widget.myReaction!.isNotEmpty) {
      return {widget.myReaction!};
    }
    return const {};
  }

  static const double _kReactionIconSize = 20.0;

  static String _reactionSettledCacheKey(String emoji) =>
      'reaction_pill_${ReactionSettings.normalizeEmoji(emoji)}_64';

  void _ensureSettledLottieFrame(
    _ReactionItemEntry item, [
    LottieComposition? explicitComp,
  ]) {
    if (item.emoji.startsWith('custom:') || item.settledLottieFrame != null) {
      return;
    }
    final cacheKey = _reactionSettledCacheKey(item.emoji);
    final syncImg = EmojiUtils.getBakedLottieFrameSync('$cacheKey:vis');
    if (syncImg != null) {
      item.settledLottieFrame = syncImg;
      return;
    }
    final comp = explicitComp ??
        EmojiEffectCacheService.instance.getCachedAnimatedEmojiSync(item.emoji);
    if (comp == null) return;
    EmojiUtils.bakeLottieFrame(
      cacheKey: cacheKey,
      composition: comp,
      progress: 0.0,
      targetPx: 64,
      ensureVisible: true,
    ).then((img) {
      if (!mounted || img == null || item.isExiting) return;
      if (item.settledLottieFrame != img) {
        setState(() {
          item.settledLottieFrame = img;
        });
      }
    });
  }

  _ReactionItemEntry _createEntry(
    String emoji,
    int count,
    bool isMine, {
    required double initialValue,
  }) {
    final enterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 190),
      value: initialValue,
    );
    final bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    final entry = _ReactionItemEntry(
      emoji: emoji,
      count: count,
      isMine: isMine,
      enterController: enterController,
      bounceController: bounceController,
    );
    _ensureSettledLottieFrame(entry);
    return entry;
  }

  void _pruneExitingAfterRowCollapse() {
    if (!mounted) return;
    if (!_hasActiveItems && widget.trailingMetadata == null && _items.isNotEmpty) {
      setState(() {
        for (final it in _items) {
          it.dispose();
        }
        _items.clear();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final myReactions = _getEffectiveMyReactions();
    bool hasPendingFlight = false;
    final List<(_ReactionItemEntry, Offset)> pendingFlights = [];

    for (final entry in widget.reactions.entries) {
      if (entry.value > 0) {
        final isMine = myReactions.contains(entry.key);
        final pendingOrigin =
            ReactionAnimationBus.consumeOrigin(widget.messageId, entry.key);
        final item = _createEntry(
          entry.key,
          entry.value,
          isMine,
          initialValue: pendingOrigin != null ? 0.0 : 1.0,
        );
        _items.add(item);
        if (pendingOrigin != null) {
          hasPendingFlight = true;
          pendingFlights.add((item, pendingOrigin));
        }
      }
    }

    final bool initiallyVisible =
        _items.isNotEmpty || widget.trailingMetadata != null;
    _rowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 210),
      value: (initiallyVisible && !hasPendingFlight) ? 1.0 : 0.0,
    );
    _rowSizeAnimation = CurvedAnimation(
      parent: _rowController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _rowOpacityAnimation = CurvedAnimation(
      parent: _rowController,
      curve: const Interval(0.0, 0.72, curve: Curves.easeOut),
      reverseCurve: const Interval(0.15, 1.0, curve: Curves.easeIn),
    );
    _rowController.addStatusListener((status) {
      if (status == AnimationStatus.dismissed) {
        _pruneExitingAfterRowCollapse();
      }
    });

    if (hasPendingFlight) {
      _rowController.forward();
      for (final (item, origin) in pendingFlights) {
        item.enterController.forward();
        _scheduleFlightAndLottie(item, origin);
      }
    }
  }

  @override
  void didUpdateWidget(MessageReactionsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final myReactions = _getEffectiveMyReactions();
    final newMap = widget.reactions;
    final bool hadVisibleRow = _hasActiveItems || oldWidget.trailingMetadata != null;
    final bool willHaveActiveReactions = newMap.values.any((c) => c > 0);
    final bool willHaveVisibleRow =
        willHaveActiveReactions || widget.trailingMetadata != null;

    // 1. Update existing items, revive exiting items if re-added mid-exit,
    //    or animate removal of deleted items (preventing duplicate ValueKey!).
    for (final item in List<_ReactionItemEntry>.from(_items)) {
      final newCount = newMap[item.emoji] ?? 0;
      if (newCount <= 0) {
        if (!item.isExiting) {
          item.isExiting = true;
          item.enterController.reverse().then((_) {
            if (!mounted) return;
            // Only remove individual pill if the row itself stays open; when
            // the whole row is collapsing to 0, keep it mounted until
            // _rowController finishes so the pill shrinks seamlessly inside
            // the collapsing bubble.
            if (item.isExiting && (_hasActiveItems || widget.trailingMetadata != null)) {
              setState(() {
                _items.remove(item);
                item.dispose();
              });
            }
          });
        }
      } else {
        final bool wasExiting = item.isExiting;
        final bool wasMine = item.isMine;
        final int oldCount = item.count;
        final bool nowMine = myReactions.contains(item.emoji);

        item.isExiting = false;
        item.prevCount = oldCount;
        item.count = newCount;
        item.isMine = nowMine;

        if (wasExiting) {
          item.enterController.forward();
        }
        final bool freshlyActivated =
            (!wasMine && nowMine) || (wasExiting && nowMine);
        if (freshlyActivated) {
          final origin =
              ReactionAnimationBus.consumeOrigin(widget.messageId, item.emoji);
          if (origin != null) {
            _scheduleFlightAndLottie(item, origin);
          } else {
            _triggerPillReactionEffect(item);
          }
        } else if (newCount > oldCount) {
          item.bounceController.forward(from: 0.0);
        }
      }
    }

    // If the row is reopening from a collapsing state (0 -> 1), immediately
    // drop any stale exiting pills that were not revived so they don't flash.
    if (!hadVisibleRow && willHaveVisibleRow) {
      final stale = _items.where((it) => it.isExiting).toList();
      for (final it in stale) {
        _items.remove(it);
        it.dispose();
      }
    }

    // 2. Append newly added reactions in chronological order (matching backend
    //    `ORDER BY created_at ASC` so pill ordering stays stable across reloads).
    final existingEmojis = _items.map((i) => i.emoji).toSet();
    for (final entry in newMap.entries) {
      if (entry.value > 0 && !existingEmojis.contains(entry.key)) {
        final isMine = myReactions.contains(entry.key);
        final item = _createEntry(
          entry.key,
          entry.value,
          isMine,
          initialValue: 0.0,
        );
        _items.add(item);
        item.enterController.forward();
        if (isMine) {
          final origin =
              ReactionAnimationBus.consumeOrigin(widget.messageId, item.emoji);
          if (origin != null) {
            _scheduleFlightAndLottie(item, origin);
          } else {
            _triggerPillReactionEffect(item);
          }
        }
      }
    }

    // 3. Drive smooth bubble height & width expansion/collapse immediately.
    if (willHaveVisibleRow) {
      if (_rowController.status != AnimationStatus.completed &&
          _rowController.status != AnimationStatus.forward) {
        _rowController.forward();
      }
    } else {
      if (_rowController.status != AnimationStatus.dismissed &&
          _rowController.status != AnimationStatus.reverse) {
        _rowController.reverse();
      }
    }
  }

  void _scheduleFlightAndLottie(_ReactionItemEntry item, Offset origin) {
    if (!mounted) return;
    item.hideIconDuringFlight = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || item.isExiting) {
        item.hideIconDuringFlight = false;
        return;
      }
      final ro = item.pillKey.currentContext?.findRenderObject();
      Offset fallbackTarget = origin;
      if (ro is RenderBox && ro.attached && ro.hasSize) {
        fallbackTarget = ro.localToGlobal(
          Offset(math.min(17.0, ro.size.width * 0.5), ro.size.height * 0.5),
        );
      }
      if (ro is RenderBox && ro.attached) {
        ReactionAnimationBus.launchFlyingEmoji(
          context: context,
          from: origin,
          to: fallbackTarget,
          targetPillKey: item.pillKey,
          emoji: item.emoji,
          customMeta: widget.customMeta?[item.emoji],
          onLanded: () {
            if (!mounted) return;
            setState(() => item.hideIconDuringFlight = false);
            _triggerPillReactionEffect(item);
          },
        );
      } else {
        setState(() => item.hideIconDuringFlight = false);
        _triggerPillReactionEffect(item);
      }
    });
  }

  /// Plays spring bounce + 1-cycle cached Lottie animated emoji playback when
  /// available in [EmojiEffectCacheService] (without synthetic Flutter particles).
  void _triggerPillReactionEffect(_ReactionItemEntry item) {
    if (!mounted || item.isExiting) return;
    item.bounceController.forward(from: 0.0);

    if (item.emoji.startsWith('custom:')) return;

    final cachedComp =
        EmojiEffectCacheService.instance.getCachedAnimatedEmojiSync(item.emoji);
    if (cachedComp != null) {
      _playSingleLottieCycle(item, cachedComp);
    } else if (EmojiEffectCacheService.instance.hasAnimatedEmoji(item.emoji)) {
      // Warm cache quietly in background for subsequent toggles (no fallback particles).
      EmojiEffectCacheService.instance.prefetchAnimatedEmoji(item.emoji);
    }
  }

  void _playSingleLottieCycle(
    _ReactionItemEntry item,
    LottieComposition composition,
  ) {
    if (!mounted || item.isExiting) return;
    _ensureSettledLottieFrame(item, composition);
    item.lottieController?.dispose();
    final duration = composition.duration > Duration.zero
        ? composition.duration
        : const Duration(milliseconds: 900);
    final controller = AnimationController(
      vsync: this,
      duration: duration,
    );
    item.activeLottie = composition;
    item.lottieController = controller;
    setState(() {});

    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        if (!mounted) return;
        if (item.lottieController == controller) {
          setState(() {
            item.activeLottie = null;
            item.lottieController = null;
          });
          controller.dispose();
        }
      }
    });
    controller.forward(from: 0.0);
  }

  @override
  void dispose() {
    _rowController.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  ({Color bg, Color text, Color? border}) _resolvePillColors(
    BuildContext context, {
    required bool isMine,
  }) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final bool isDark = theme.brightness == Brightness.dark;
    final Color primary = themeExt?.palette.primary ?? theme.colorScheme.primary;
    final Color onPrimary =
        themeExt?.palette.onPrimary ?? theme.colorScheme.onPrimary;

    switch (widget.surfaceContext) {
      case ReactionSurfaceContext.insideOutgoing:
        final Color onBubble = widget.onBubbleColor ??
            themeExt?.palette.chatBubbleOutgoingText ??
            onPrimary;
        final Color bubbleBase = widget.bubbleBaseColor ??
            themeExt?.palette.chatBubbleOutgoing ??
            primary;
        if (isMine) {
          // High-contrast crisp light/inverted pill over outgoing gradient/fill
          return (
            bg: onBubble.withValues(alpha: 0.94),
            text: bubbleBase.withValues(alpha: 1.0),
            border: null,
          );
        }
        return (
          bg: onBubble.withValues(alpha: 0.17),
          text: onBubble.withValues(alpha: 0.94),
          border: null,
        );

      case ReactionSurfaceContext.insideIncoming:
      case ReactionSurfaceContext.insideChannelCard:
        final Color onBubble = widget.onBubbleColor ??
            themeExt?.palette.chatBubbleIncomingText ??
            theme.colorScheme.onSurface;
        if (isMine) {
          return (
            bg: primary,
            text: onPrimary,
            border: null,
          );
        }
        return (
          bg: isDark
              ? Colors.white.withValues(alpha: 0.09)
              : primary.withValues(alpha: 0.10),
          text: isDark
              ? onBubble.withValues(alpha: 0.88)
              : primary.withValues(alpha: 0.92),
          border: null,
        );

      case ReactionSurfaceContext.outsideMedia:
        if (isMine) {
          return (
            bg: primary,
            text: onPrimary,
            border: null,
          );
        }
        return (
          bg: Colors.black.withValues(alpha: isDark ? 0.56 : 0.46),
          text: Colors.white.withValues(alpha: 0.94),
          border: Colors.white.withValues(alpha: 0.14),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final int totalReactors =
        _items.fold<int>(0, (acc, it) => acc + (it.isExiting ? 0 : it.count));
    final bool usePerPillWidthSlot = _items.length > 1 || widget.trailingMetadata != null;

    final Widget rowInner = AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      clipBehavior: Clip.none,
      alignment: widget.wrapEnd ? Alignment.topRight : Alignment.topLeft,
      child: (_items.isEmpty && widget.trailingMetadata == null)
          ? const SizedBox.shrink()
          : Padding(
              padding: widget.padding,
              child: Wrap(
                spacing: 5,
                runSpacing: 5,
                alignment:
                    widget.wrapEnd ? WrapAlignment.end : WrapAlignment.start,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final item in _items)
                    KeyedSubtree(
                      key: ValueKey(item.emoji),
                      child: AnimatedBuilder(
                        animation: item.enterController,
                        builder: (context, child) {
                          final double sizeFactor =
                              item.sizeAnimation.value.clamp(0.0, 1.0);
                          // When the whole row is opening/closing (0 <-> 1),
                          // _rowController already drives 1:1 scale & opacity
                          // so avoid squaring the animation on the sole pill.
                          if (!usePerPillWidthSlot) {
                            return child!;
                          }
                          final Widget scaled = FadeTransition(
                            opacity: item.opacityAnimation,
                            child: ScaleTransition(
                              scale: item.scaleAnimation,
                              alignment: widget.wrapEnd
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: child,
                            ),
                          );
                          if (sizeFactor >= 0.999) {
                            return scaled;
                          }
                          // Unclipped horizontal slot (unlike SizeTransition's
                          // ClipRect) so pills slide smoothly without slicing.
                          return Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: sizeFactor,
                            child: scaled,
                          );
                        },
                        child: _buildBadge(context, item, totalReactors),
                      ),
                    ),
                  if (widget.trailingMetadata != null) widget.trailingMetadata!,
                ],
              ),
            ),
    );

    return AnimatedBuilder(
      animation: _rowController,
      child: rowInner,
      builder: (context, child) {
        final double factor = _rowSizeAnimation.value.clamp(0.0, 1.0);
        if (factor <= 0.001 &&
            _items.isEmpty &&
            widget.trailingMetadata == null) {
          return const SizedBox.shrink();
        }
        if (factor >= 0.999) {
          return child!;
        }
        final Alignment anchor =
            widget.wrapEnd ? Alignment.topRight : Alignment.topLeft;
        return Align(
          alignment: anchor,
          widthFactor: factor,
          heightFactor: factor,
          child: Opacity(
            opacity: _rowOpacityAnimation.value.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: factor,
              alignment: anchor,
              child: child,
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmojiIcon(_ReactionItemEntry item) {
    if (item.hideIconDuringFlight) {
      return const SizedBox(
        width: _kReactionIconSize,
        height: _kReactionIconSize,
      );
    }

    final Widget rawIcon;
    if (item.activeLottie != null && item.lottieController != null) {
      rawIcon = SizedBox(
        width: _kReactionIconSize,
        height: _kReactionIconSize,
        child: Lottie(
          composition: item.activeLottie!,
          controller: item.lottieController!,
          width: _kReactionIconSize,
          height: _kReactionIconSize,
          fit: BoxFit.contain,
          renderCache: RenderCache.drawingCommands,
        ),
      );
    } else if (item.emoji.startsWith('custom:')) {
      final meta = widget.customMeta?[item.emoji];
      rawIcon = SizedBox(
        width: _kReactionIconSize,
        height: _kReactionIconSize,
        child: Center(
          child: InlineCustomEmojiWidget(
            customEmojiId: item.emoji.substring(7),
            directUrl: meta?.url,
            directFormat: meta?.format,
            size: _kReactionIconSize,
          ),
        ),
      );
    } else if (item.settledLottieFrame != null) {
      // Keep the exact same Lottie artwork & 20x20 bounds after the 1-cycle
      // animation completes (zero size jump, zero clipping, zero idle CPU).
      rawIcon = SizedBox(
        width: _kReactionIconSize,
        height: _kReactionIconSize,
        child: RawImage(
          image: item.settledLottieFrame!,
          width: _kReactionIconSize,
          height: _kReactionIconSize,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      );
    } else {
      rawIcon = SizedBox(
        width: _kReactionIconSize,
        height: _kReactionIconSize,
        child: Center(
          child: FittedBox(
            fit: BoxFit.contain,
            child: EmojiUtils.appleEmoji(
              item.emoji,
              size: 18,
              fallbackStyle: const TextStyle(
                height: 1.0,
                leadingDistribution: TextLeadingDistribution.even,
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: item.bounceController,
      child: rawIcon,
      builder: (context, child) {
        final double scale = item.bounceAnimation.value;
        if ((scale - 1.0).abs() < 0.001) return child!;
        return Transform.scale(scale: scale, child: child);
      },
    );
  }

  Widget _buildBadge(
    BuildContext context,
    _ReactionItemEntry item,
    int totalReactors,
  ) {
    final colors = _resolvePillColors(context, isMine: item.isMine);
    final List<ReactionUser> users =
        widget.reactionUsers?[item.emoji] ?? const <ReactionUser>[];
    final bool showMiniAvatars = widget.showAvatars &&
        users.isNotEmpty &&
        item.count <= 3 &&
        totalReactors <= 5;
    final bool showCounter = !showMiniAvatars &&
        (item.count > 1 ||
            widget.surfaceContext == ReactionSurfaceContext.insideChannelCard ||
            !widget.showAvatars);

    return Material(
      key: item.pillKey,
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onTap != null
            ? () {
                if (item.isMine) {
                  HapticUtils.selection();
                } else {
                  HapticUtils.tap();
                  ReactionRecentsService.instance.recordReaction(item.emoji);
                }
                widget.onTap!(item.emoji);
              }
            : null,
        onLongPress: () {
          HapticUtils.selection();
          MessageReactionsRow.showReactorsSheet(
            context,
            reactions: widget.reactions,
            reactionUsers: widget.reactionUsers,
            customMeta: widget.customMeta,
            initialEmoji: item.emoji,
            chatId: widget.chatId,
            messageId: widget.messageId,
            onUserTap: widget.onUserTap,
          );
        },
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: EdgeInsets.only(
            left: 8,
            right: showMiniAvatars ? 6 : (showCounter ? 9 : 8),
          ),
          decoration: BoxDecoration(
            color: colors.bg,
            borderRadius: BorderRadius.circular(14),
            border: colors.border != null
                ? Border.all(color: colors.border!, width: 0.6)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildEmojiIcon(item),
              if (showMiniAvatars) ...[
                const SizedBox(width: 5),
                TheavAvatarStack(
                  users: users.map((u) => u.toJson()).toList(growable: false),
                  maxCount: 3,
                  size: 17.0,
                  gap: 1.5,
                ),
              ] else if (showCounter) ...[
                const SizedBox(width: 4),
                _ReactionOdometerCount(
                  count: item.count,
                  previousCount: item.prevCount,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: item.isMine ? FontWeight.w700 : FontWeight.w600,
                    color: colors.text,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Vertical odometer digit roll for reaction counters: slides upward when the
/// count increases and downward when it decreases.
class _ReactionOdometerCount extends StatelessWidget {
  final int count;
  final int previousCount;
  final TextStyle style;

  const _ReactionOdometerCount({
    required this.count,
    required this.previousCount,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final bool isIncreasing = count >= previousCount;
    final String label = MessageReactionsRow.formatCount(count);
    return ClipRect(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            final isIncoming = child.key == ValueKey<String>(label);
            final double beginY = isIncoming
                ? (isIncreasing ? 0.65 : -0.65)
                : (isIncreasing ? -0.65 : 0.65);
            return SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, beginY),
                end: Offset.zero,
              ).animate(animation),
              child: FadeTransition(
                opacity: animation,
                child: child,
              ),
            );
          },
          child: Text(
            label,
            key: ValueKey<String>(label),
            style: style,
          ),
        ),
      ),
    );
  }
}

/// Interactive Telegram-style bottom sheet showing who reacted to a message,
/// with emoji filter tabs and lazy fallback fetch from `/reactions`.
class _ReactorsBottomSheet extends StatefulWidget {
  final Map<String, int> reactions;
  final Map<String, List<ReactionUser>> initialUsers;
  final Map<String, ReactionCustomMeta> customMeta;
  final String? initialEmoji;
  final String? chatId;
  final String? messageId;
  final ValueChanged<String>? onUserTap;

  const _ReactorsBottomSheet({
    required this.reactions,
    required this.initialUsers,
    required this.customMeta,
    this.initialEmoji,
    this.chatId,
    this.messageId,
    this.onUserTap,
  });

  @override
  State<_ReactorsBottomSheet> createState() => _ReactorsBottomSheetState();
}

class _ReactorsBottomSheetState extends State<_ReactorsBottomSheet> {
  late Map<String, List<ReactionUser>> _usersByEmoji;
  late Map<String, ReactionCustomMeta> _customMeta;
  String? _selectedEmoji; // null == All
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _usersByEmoji = {
      for (final e in widget.initialUsers.entries)
        e.key: List<ReactionUser>.from(e.value),
    };
    _customMeta = Map<String, ReactionCustomMeta>.from(widget.customMeta);
    _selectedEmoji = widget.initialEmoji;
    if (_usersByEmoji.isEmpty &&
        widget.chatId != null &&
        widget.chatId!.isNotEmpty &&
        widget.messageId != null &&
        widget.messageId!.isNotEmpty) {
      _fetchFreshReactors();
    }
  }

  Future<void> _fetchFreshReactors() async {
    setState(() => _loading = true);
    try {
      final res = await ChatService.getReactions(
        chatId: widget.chatId!,
        messageId: widget.messageId!,
      );
      final parsed = ParsedMessageReactions.parse(res['reactions']);
      if (!mounted) return;
      setState(() {
        _usersByEmoji = {
          for (final e in parsed.users.entries)
            e.key: e.value.map((u) => u.withResolvedContact()).toList(),
        };
        _customMeta.addAll(parsed.customMeta);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<(ReactionUser user, String emoji)> _filteredRows() {
    final rows = <(ReactionUser, String)>[];
    if (_selectedEmoji != null) {
      for (final u in _usersByEmoji[_selectedEmoji!] ?? const <ReactionUser>[]) {
        rows.add((u, _selectedEmoji!));
      }
      return rows;
    }
    for (final emoji in widget.reactions.keys) {
      for (final u in _usersByEmoji[emoji] ?? const <ReactionUser>[]) {
        rows.add((u, emoji));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final emojis = widget.reactions.entries.where((e) => e.value > 0).toList();
    final totalCount = emojis.fold<int>(0, (acc, e) => acc + e.value);
    final rows = _filteredRows();

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.56,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Реакции ($totalCount)',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (emojis.length > 1) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 32,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _buildFilterChip(
                        theme: theme,
                        selected: _selectedEmoji == null,
                        label: 'Все $totalCount',
                        emoji: null,
                        onTap: () => setState(() => _selectedEmoji = null),
                      ),
                      const SizedBox(width: 6),
                      for (final entry in emojis) ...[
                        _buildFilterChip(
                          theme: theme,
                          selected: _selectedEmoji == entry.key,
                          label: '${entry.value}',
                          emoji: entry.key,
                          onTap: () => setState(() => _selectedEmoji = entry.key),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                )
              else if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Нет данных об участниках',
                    style: TextStyle(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                )
              else
                Flexible(
                  child: ValueListenableBuilder<int>(
                    valueListenable: ContactsService.revisionNotifier,
                    builder: (context, _, __) {
                      return ListView.separated(
                        shrinkWrap: true,
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 52,
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.08),
                        ),
                        itemBuilder: (context, idx) {
                          final (user, emoji) = rows[idx];
                          final name = user.userId.isNotEmpty
                              ? ContactsService.resolvePeerName(
                                  user.userId,
                                  user.displayName,
                                )
                              : user.displayName;
                          final avatar = user.userId.isNotEmpty
                              ? ContactsService.resolvePeerAvatarUrl(
                                  user.userId,
                                  user.avatarUrl,
                                )
                              : user.avatarUrl;
                          final isCustom = emoji.startsWith('custom:');
                          final meta = _customMeta[emoji];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: AvatarWithStatus(
                              userId: user.userId.isNotEmpty ? user.userId : null,
                              avatarUrl: avatar,
                              name: name,
                              radius: 18,
                              isOnline: false,
                              resolveContactOverride: false,
                            ),
                            title: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                                fontSize: 14.5,
                              ),
                            ),
                            trailing: isCustom
                                ? InlineCustomEmojiWidget(
                                    customEmojiId: emoji.substring(7),
                                    directUrl: meta?.url,
                                    directFormat: meta?.format,
                                    size: 20,
                                  )
                                : EmojiUtils.appleEmoji(emoji, size: 20),
                            onTap: (widget.onUserTap != null &&
                                    user.userId.isNotEmpty)
                                ? () {
                                    Navigator.of(context).pop();
                                    widget.onUserTap!(user.userId);
                                  }
                                : null,
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required ThemeData theme,
    required bool selected,
    required String label,
    required String? emoji,
    required VoidCallback onTap,
  }) {
    final bg = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurface.withValues(alpha: 0.08);
    final fg = selected
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface.withValues(alpha: 0.85);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (emoji != null) ...[
                emoji.startsWith('custom:')
                    ? InlineCustomEmojiWidget(
                        customEmojiId: emoji.substring(7),
                        directUrl: _customMeta[emoji]?.url,
                        directFormat: _customMeta[emoji]?.format,
                        size: 16,
                      )
                    : EmojiUtils.appleEmoji(emoji, size: 16),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
