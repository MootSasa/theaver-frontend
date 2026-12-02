import 'dart:async';
import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';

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

    _isCurrentlyVisible = visibleEnough;

    if (visibleEnough && widget.enabled && _isAppForeground) {
      _scheduleOrFireSeen();
    } else {
      // Message is no longer sufficiently visible (or detector disabled / app not resumed) — cancel timer
      _visibleTimer?.cancel();
      _visibleTimer = null;
    }
  }
}
