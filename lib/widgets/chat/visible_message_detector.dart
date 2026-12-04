import 'dart:async';
import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'unread_separator.dart' show isChatRenderBoxActivelyLaidOut;

/// Schedules a frame in any [SchedulerPhase] and waits for its post-frame
/// completion.
///
/// Unlike bare `addPostFrameCallback` (which does not schedule a frame when
/// Flutter is idle and can deadlock an awaited future until the next user
/// interaction), this always requests a visual update first.
Future<void> ensureEndOfFrame() {
  final binding = WidgetsBinding.instance;
  binding.ensureVisualUpdate();
  return binding.endOfFrame;
}

/// Returns the IDs of candidate message widgets whose rendered bounds currently
/// intersect the [scrollController]'s viewport by at least [minVisibleFraction]
/// of their height or [minVisibleHeight] logical pixels.
///
/// Safe to invoke at any point in the widget lifecycle; returns an empty list
/// if the scrollable or candidate render boxes are detached or kept alive
/// outside the active viewport.
List<String> collectVisibleMessageIds({
  required ScrollController scrollController,
  required Iterable<({String id, GlobalKey? key})> candidates,
  double minVisibleFraction = 0.2,
  double minVisibleHeight = 40.0,
  EdgeInsets viewportInsets = EdgeInsets.zero,
}) {
  if (!scrollController.hasClients || scrollController.positions.isEmpty) {
    return const [];
  }
  final position = scrollController.positions.first;
  final storageContext = position.context.storageContext;
  final viewportRo = storageContext.findRenderObject();
  if (viewportRo is! RenderBox ||
      !viewportRo.attached ||
      !viewportRo.hasSize ||
      viewportRo.size.isEmpty) {
    return const [];
  }

  final viewportOrigin = viewportRo.localToGlobal(Offset.zero);
  final rawViewportRect = viewportOrigin & viewportRo.size;
  final viewportRect = Rect.fromLTRB(
    rawViewportRect.left + viewportInsets.left,
    rawViewportRect.top + viewportInsets.top,
    rawViewportRect.right - viewportInsets.right,
    rawViewportRect.bottom - viewportInsets.bottom,
  );
  if (viewportRect.width <= 0 || viewportRect.height <= 0) {
    return const [];
  }

  final visibleIds = <String>[];
  for (final candidate in candidates) {
    final ctx = candidate.key?.currentContext;
    if (ctx == null || !ctx.mounted) continue;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !isChatRenderBoxActivelyLaidOut(ro)) continue;
    if (ro.size.height <= 0 || ro.size.width <= 0) continue;

    final itemOrigin = ro.localToGlobal(Offset.zero);
    final itemRect = itemOrigin & ro.size;
    final intersection = viewportRect.intersect(itemRect);
    if (intersection.width <= 0 || intersection.height <= 0) continue;

    final visibleFraction = intersection.height / ro.size.height;
    if (visibleFraction >= minVisibleFraction ||
        intersection.height >= minVisibleHeight) {
      visibleIds.add(candidate.id);
    }
  }
  return visibleIds;
}

/// Resolves the first unread incoming message ID from locally cached messages
/// so the "Unread messages" divider can appear immediately on Frame 0 before
/// the network `getUnreadInfo()` call returns.
///
/// [messagesOldestFirst] must be ordered from oldest to newest. The scan is
/// capped at [knownUnreadCount] newest incoming messages so stale `isRead: false`
/// rows on older cached history cannot misplace the divider far up the chat.
String? resolveLocalFirstUnreadMessageId<T>({
  required List<T> messagesOldestFirst,
  required int knownUnreadCount,
  required bool Function(T message) isIncoming,
  required bool Function(T message) isUnread,
  required String Function(T message) idOf,
}) {
  if (knownUnreadCount <= 0 || messagesOldestFirst.isEmpty) return null;
  String? firstUnreadId;
  int matchedIncoming = 0;
  for (int i = messagesOldestFirst.length - 1; i >= 0; i--) {
    final msg = messagesOldestFirst[i];
    if (!isIncoming(msg)) continue;
    matchedIncoming++;
    if (isUnread(msg)) {
      firstUnreadId = idOf(msg);
    } else if (firstUnreadId != null) {
      break;
    } else {
      // Newest incoming message is already read locally (e.g. manual "Mark as unread").
      return null;
    }
    if (matchedIncoming >= knownUnreadCount) break;
  }
  return firstUnreadId;
}

/// Decides which observed viewport-visible unread message IDs are safe to mark
/// as read when a chat screen closes, pauses, or becomes hidden.
///
/// - Once [isInitialPositionReady] is true, every observed visible unread
///   message was genuinely displayed at the settled scroll position.
/// - Before [isInitialPositionReady] completes (very fast open & close), only
///   flush if the chat actually rendered in the foreground and every known
///   unread message fits in [visibleUnreadIds], preventing premature clearing
///   when dozens of unread messages exist above the bottom of the chat.
List<String> selectQuickCloseUnreadIdsToFlush({
  required Iterable<String> visibleUnreadIds,
  required bool isInitialPositionReady,
  required int knownUnreadCount,
  required bool canReadBeforeReady,
}) {
  final validIds = <String>[];
  for (final id in visibleUnreadIds) {
    final parsed = int.tryParse(id.trim());
    if (parsed != null && parsed > 0) {
      validIds.add(id);
    }
  }
  if (validIds.isEmpty) return const [];
  if (isInitialPositionReady) return validIds;
  if (!canReadBeforeReady) return const [];
  if (knownUnreadCount <= 0 || validIds.length < knownUnreadCount) {
    return const [];
  }
  return validIds;
}

/// A widget that detects when a message becomes visible on screen
/// and triggers a callback. Used for marking messages (or reactions/views)
/// as read/seen when the user actually views them.
///
/// The message is considered "seen" when:
/// - the app is in foreground ([AppLifecycleState.resumed]), AND
/// - either at least [visibilityThreshold] of the widget is visible OR at least
///   [minVisibleHeight] logical pixels are visible (so tall messages/albums
///   exceeding viewport height still trigger reliably),
/// for [visibleDuration] continuous milliseconds.
class VisibleMessageDetector extends StatefulWidget {
  final String messageId;
  final String keyPrefix;

  /// Optional pane/instance scope discriminator so opening the same chat in
  /// multiple tiling panes never collides in [VisibilityDetectorController].
  final String? scopeId;

  /// Increment to reset `_hasBeenSeen` on a reused widget (e.g. after a failed
  /// mark-read call or when a new unread reaction arrives on the same message).
  final int retryToken;

  /// When false, visibility is still observed so `_isCurrentlyVisible` stays
  /// accurate, but the seen timer will not start or fire until [enabled]
  /// becomes true (e.g. once initial scroll-to-unread / tile visibility / app
  /// foreground state are ready).
  final bool enabled;

  /// Optional live callback fired whenever the message transitions between
  /// visible and non-visible (even while [enabled] is false), allowing the
  /// host chat screen to track genuinely visible unread items for quick-exit
  /// read flushing.
  final ValueChanged<bool>? onVisibilityStateChanged;

  final Widget child;
  final VoidCallback onMessageSeen;
  final double visibilityThreshold;

  /// Fallback visible height in logical pixels for tall messages/albums whose
  /// total height exceeds `viewportHeight / visibilityThreshold`.
  final double minVisibleHeight;

  final Duration visibleDuration;

  const VisibleMessageDetector({
    Key? key,
    required this.messageId,
    this.keyPrefix = 'msg_visibility_',
    this.scopeId,
    this.retryToken = 0,
    this.enabled = true,
    this.onVisibilityStateChanged,
    required this.child,
    required this.onMessageSeen,
    this.visibilityThreshold = 0.5,
    this.minVisibleHeight = 120.0,
    this.visibleDuration = const Duration(milliseconds: 500),
  }) : super(key: key);

  @override
  State<VisibleMessageDetector> createState() => _VisibleMessageDetectorState();
}

class _VisibleMessageDetectorState extends State<VisibleMessageDetector>
    with WidgetsBindingObserver {
  bool _hasBeenSeen = false;
  bool _isCurrentlyVisible = false;
  Timer? _visibleTimer;

  bool get _isAppForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_hasBeenSeen || !mounted) return;
    if (state != AppLifecycleState.resumed) {
      _visibleTimer?.cancel();
      _visibleTimer = null;
    } else if (_isCurrentlyVisible && widget.enabled) {
      _scheduleOrFireSeen();
    }
  }

  @override
  void didUpdateWidget(covariant VisibleMessageDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messageId != widget.messageId ||
        oldWidget.keyPrefix != widget.keyPrefix ||
        oldWidget.scopeId != widget.scopeId ||
        oldWidget.retryToken != widget.retryToken) {
      _visibleTimer?.cancel();
      _visibleTimer = null;
      _hasBeenSeen = false;
      _isCurrentlyVisible = false;
      return;
    }
    if (oldWidget.enabled != widget.enabled) {
      if (!widget.enabled) {
        _visibleTimer?.cancel();
        _visibleTimer = null;
      } else if (!_hasBeenSeen && _isCurrentlyVisible && _isAppForeground) {
        _scheduleOrFireSeen();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _visibleTimer?.cancel();
    _visibleTimer = null;
    super.dispose();
  }

  Key _buildDetectorKey() {
    final scope = widget.scopeId;
    if (scope != null && scope.isNotEmpty) {
      return Key(
        '${widget.keyPrefix}${scope}_${widget.messageId}_r${widget.retryToken}',
      );
    }
    return Key('${widget.keyPrefix}${widget.messageId}_r${widget.retryToken}');
  }

  @override
  Widget build(BuildContext context) {
    if (_hasBeenSeen) {
      // Already seen, no need to track anymore
      return widget.child;
    }

    return VisibilityDetector(
      key: _buildDetectorKey(),
      onVisibilityChanged: _onVisibilityChanged,
      child: widget.child,
    );
  }

  void _scheduleOrFireSeen() {
    if (_hasBeenSeen || !mounted || !widget.enabled || !_isAppForeground) {
      return;
    }
    if (widget.visibleDuration == Duration.zero) {
      _visibleTimer?.cancel();
      _visibleTimer = null;
      setState(() {
        _hasBeenSeen = true;
      });
      widget.onMessageSeen();
      return;
    }

    _visibleTimer ??= Timer(widget.visibleDuration, () {
      _visibleTimer = null;
      if (!mounted ||
          _hasBeenSeen ||
          !_isCurrentlyVisible ||
          !widget.enabled ||
          !_isAppForeground) {
        return;
      }
      setState(() {
        _hasBeenSeen = true;
      });
      widget.onMessageSeen();
    });
  }

  void _onVisibilityChanged(VisibilityInfo info) {
    if (_hasBeenSeen || !mounted) return;

    final visibleHeight = info.visibleBounds.height;
    final visibleEnough =
        info.visibleFraction >= widget.visibilityThreshold ||
        (info.visibleFraction > 0 && visibleHeight >= widget.minVisibleHeight);

    final wasVisible = _isCurrentlyVisible;
    _isCurrentlyVisible = visibleEnough;
    if (wasVisible != visibleEnough) {
      widget.onVisibilityStateChanged?.call(visibleEnough);
    }

    if (visibleEnough && widget.enabled && _isAppForeground) {
      _scheduleOrFireSeen();
    } else {
      // Message is no longer sufficiently visible (or detector disabled / app not resumed) — cancel timer
      _visibleTimer?.cancel();
      _visibleTimer = null;
    }
  }
}
