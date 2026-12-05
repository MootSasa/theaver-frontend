import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../services/power_saving_provider.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';
import '../user/avatar_with_status.dart';

/// Data model for a foreground in-app notification glass banner (fallback when
/// OS/Web notifications are unavailable or permission is denied).
class InAppBannerItem {
  final String id;
  final String chatId;
  final String title;
  final String body;
  final String? avatarUrl;
  final VoidCallback? onTap;
  final VoidCallback? onDismiss;

  const InAppBannerItem({
    required this.id,
    required this.chatId,
    required this.title,
    required this.body,
    this.avatarUrl,
    this.onTap,
    this.onDismiss,
  });
}

/// Singleton controller driving [InAppNotificationBannerOverlay].
///
/// Maintains a bounded FIFO queue per distinct chat so rapid notifications from
/// different chats are shown sequentially instead of silently overwriting each other.
class InAppNotificationBannerController {
  InAppNotificationBannerController._();
  static final InAppNotificationBannerController instance =
      InAppNotificationBannerController._();

  static const int _maxQueueSize = 8;

  final ValueNotifier<InAppBannerItem?> current =
      ValueNotifier<InAppBannerItem?>(null);
  final List<InAppBannerItem> _queue = <InAppBannerItem>[];
  Timer? _autoDismissTimer;
  Duration _currentDuration = const Duration(seconds: 5);

  /// Visible for diagnostics/tests.
  int get queuedCount => _queue.length;

  void show(
    InAppBannerItem item, {
    Duration duration = const Duration(seconds: 5),
  }) {
    final active = current.value;
    if (active == null) {
      _presentNow(item, duration);
      return;
    }
    // Same chat: refresh the active banner in place without flicker.
    if (active.chatId == item.chatId) {
      _presentNow(item, duration);
      return;
    }
    // Different chat: coalesce by chatId in the queue so nothing is silently lost.
    final existingIdx = _queue.indexWhere((q) => q.chatId == item.chatId);
    if (existingIdx >= 0) {
      _queue[existingIdx] = item;
    } else {
      if (_queue.length >= _maxQueueSize) {
        _queue.removeAt(0);
      }
      _queue.add(item);
    }
    // Shorten remaining display of the current banner so queued chats appear promptly.
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(const Duration(milliseconds: 2200), () {
      if (current.value?.id == active.id) {
        _advanceQueue();
      }
    });
  }

  void _presentNow(InAppBannerItem item, Duration duration) {
    _currentDuration = duration;
    _autoDismissTimer?.cancel();
    current.value = item;
    _autoDismissTimer = Timer(duration, () {
      if (current.value?.id == item.id) {
        _advanceQueue();
      }
    });
  }

  void _advanceQueue() {
    _autoDismissTimer?.cancel();
    if (_queue.isNotEmpty) {
      final next = _queue.removeAt(0);
      _presentNow(next, _currentDuration);
    } else {
      current.value = null;
    }
  }

  void dismissForChat(String chatId) {
    _queue.removeWhere((item) => item.chatId == chatId);
    if (current.value?.chatId == chatId) {
      _advanceQueue();
    }
  }

  void dismiss({bool userInitiated = false, bool clearQueue = false}) {
    final prev = current.value;
    _autoDismissTimer?.cancel();
    if (clearQueue) {
      _queue.clear();
      current.value = null;
    } else if (_queue.isNotEmpty) {
      final next = _queue.removeAt(0);
      _presentNow(next, _currentDuration);
    } else {
      current.value = null;
    }
    if (userInitiated) {
      prev?.onDismiss?.call();
    }
  }
}

/// Theaver-styled in-app notification banner mounted inside `AppLockGate` so
/// locked screens never leak previews. Respects [TheavSurfaceStyle],
/// [PowerSavingProvider] (disables blur/motion when active), and system
/// reduced-motion accessibility settings.
class InAppNotificationBannerOverlay extends StatelessWidget {
  const InAppNotificationBannerOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 240,
    );

    return Positioned(
      top: topInset + 10,
      left: 12,
      right: 12,
      child: ValueListenableBuilder<InAppBannerItem?>(
        valueListenable: InAppNotificationBannerController.instance.current,
        builder: (context, item, _) {
          return AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              if (duration == Duration.zero) return child;
              final slide = Tween<Offset>(
                begin: const Offset(0, -0.35),
                end: Offset.zero,
              ).animate(animation);
              return SlideTransition(
                position: slide,
                child: FadeTransition(opacity: animation, child: child),
              );
            },
            child: item == null
                ? const SizedBox.shrink(key: ValueKey<String>('banner_empty'))
                : _InAppBannerCard(
                    key: ValueKey<String>('in_app_banner_${item.id}'),
                    item: item,
                  ),
          );
        },
      ),
    );
  }
}

class _InAppBannerCard extends StatelessWidget {
  final InAppBannerItem item;

  const _InAppBannerCard({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final useBlur = style.isGlass && PowerSavingProvider.instance.allowBlur;
    final fillColor = useBlur
        ? palette.surface.withValues(alpha: style.isDark ? 0.84 : 0.92)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.08 : 0.04),
            palette.surface,
          );
    final borderColor = useBlur
        ? (style.isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.black.withValues(alpha: 0.08))
        : palette.divider;

    final Widget cardSurface = Material(
      color: fillColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor, width: 0.6),
      ),
      elevation: style.isDark ? 8 : 6,
      shadowColor: Colors.black.withValues(alpha: style.isDark ? 0.34 : 0.14),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          final cb = item.onTap;
          InAppNotificationBannerController.instance.dismiss();
          cb?.call();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              AvatarWithStatus(
                name: item.title,
                avatarUrl: item.avatarUrl,
                isOnline: false,
                radius: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                        color: palette.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        decoration: TextDecoration.none,
                        color: palette.subtext,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => InAppNotificationBannerController.instance
                      .dismiss(userInitiated: true),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: iconoir.Xmark(
                      width: 17,
                      height: 17,
                      color: palette.subtext,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Dismissible(
          key: ValueKey<String>('in_app_dismiss_${item.id}'),
          direction: DismissDirection.up,
          onDismissed: (_) => InAppNotificationBannerController.instance
              .dismiss(userInitiated: true),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: useBlur
                ? BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: cardSurface,
                  )
                : cardSurface,
          ),
        ),
      ),
    );
  }
}
