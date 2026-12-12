import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Manages transient screen-local foreground overlays rendered above chat
/// effects and settled snow layers inside [ChatScaffold].
class ChatForegroundOverlayController extends ChangeNotifier {
  final LinkedHashMap<Object, WidgetBuilder> _entries =
      LinkedHashMap<Object, WidgetBuilder>();
  bool _disposed = false;
  bool _notifyScheduled = false;

  Iterable<MapEntry<Object, WidgetBuilder>> get entries => _entries.entries;

  /// Registers or updates a foreground overlay entry keyed by [token].
  void setEntry(Object token, WidgetBuilder builder) {
    if (_disposed) return;
    _entries[token] = builder;
    _notifySafely();
  }

  /// Removes the foreground overlay entry registered for [token].
  void removeEntry(Object token) {
    if (_disposed) return;
    if (_entries.remove(token) != null) {
      _notifySafely();
    }
  }

  void _notifySafely() {
    if (_disposed) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      notifyListeners();
      return;
    }
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      if (!_disposed) {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    super.dispose();
  }
}

class _ChatForegroundOverlayInherited extends InheritedWidget {
  final ChatForegroundOverlayController controller;

  const _ChatForegroundOverlayInherited({
    required this.controller,
    required super.child,
  });

  @override
  bool updateShouldNotify(_ChatForegroundOverlayInherited oldWidget) =>
      !identical(controller, oldWidget.controller);
}

/// Provides a [ChatForegroundOverlayController] scoped to a single [ChatScaffold].
class ChatForegroundOverlayScope extends StatefulWidget {
  final ChatForegroundOverlayController? controller;
  final Widget child;

  const ChatForegroundOverlayScope({
    super.key,
    this.controller,
    required this.child,
  });

  /// Returns the enclosing [ChatForegroundOverlayController] without
  /// registering a rebuild dependency.
  static ChatForegroundOverlayController? maybeOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<_ChatForegroundOverlayInherited>()
          ?.controller;

  @override
  State<ChatForegroundOverlayScope> createState() =>
      _ChatForegroundOverlayScopeState();
}

class _ChatForegroundOverlayScopeState
    extends State<ChatForegroundOverlayScope> {
  ChatForegroundOverlayController? _ownedController;

  ChatForegroundOverlayController get _controller =>
      widget.controller ?? (_ownedController ??= ChatForegroundOverlayController());

  @override
  void didUpdateWidget(covariant ChatForegroundOverlayScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        oldWidget.controller == null &&
        widget.controller != null) {
      _ownedController?.dispose();
      _ownedController = null;
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    _ownedController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ChatForegroundOverlayInherited(
      controller: _controller,
      child: widget.child,
    );
  }
}

/// Renders active [ChatForegroundOverlayScope] entries in a full-bleed [Stack].
class ChatForegroundOverlayLayer extends StatelessWidget {
  const ChatForegroundOverlayLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = ChatForegroundOverlayScope.maybeOf(context);
    if (controller == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.entries.toList(growable: false);
        if (entries.isEmpty) {
          return const SizedBox.shrink();
        }
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            for (final entry in entries)
              KeyedSubtree(
                key: ValueKey<Object>(entry.key),
                child: entry.value(context),
              ),
          ],
        );
      },
    );
  }
}
