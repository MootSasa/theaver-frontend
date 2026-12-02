import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../utils/image_utils.dart';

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
class InAppNotificationBannerController {
  InAppNotificationBannerController._();
  static final InAppNotificationBannerController instance =
      InAppNotificationBannerController._();

  final ValueNotifier<InAppBannerItem?> current = ValueNotifier<InAppBannerItem?>(null);
  Timer? _autoDismissTimer;

  void show(InAppBannerItem item, {Duration duration = const Duration(seconds: 5)}) {
    _autoDismissTimer?.cancel();
    current.value = item;
    _autoDismissTimer = Timer(duration, () {
      if (current.value?.id == item.id) {
        current.value = null;
      }
    });
  }

  void dismissForChat(String chatId) {
    if (current.value?.chatId == chatId) {
      _autoDismissTimer?.cancel();
      current.value = null;
    }
  }

  void dismiss({bool userInitiated = false}) {
    final prev = current.value;
    _autoDismissTimer?.cancel();
    current.value = null;
    if (userInitiated) {
      prev?.onDismiss?.call();
    }
  }
}

/// Glass in-app notification banner mounted inside `AppLockGate` so locked
/// screens never leak previews, while unlocked sessions still display clean
/// foreground alerts when OS/Web notification permission is denied.
class InAppNotificationBannerOverlay extends StatelessWidget {
  const InAppNotificationBannerOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<InAppBannerItem?>(
      valueListenable: InAppNotificationBannerController.instance.current,
      builder: (context, item, _) {
        if (item == null) return const SizedBox.shrink();
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final topInset = MediaQuery.of(context).padding.top;
        final avatarUrl = getValidAvatarUrl(item.avatarUrl);
        final initial = item.title.trim().isNotEmpty
            ? item.title.trim().characters.first.toUpperCase()
            : 'T';
        final primary = Theme.of(context).colorScheme.primary;

        return Positioned(
          top: topInset + 10,
          left: 12,
          right: 12,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Dismissible(
                key: ValueKey('in_app_banner_${item.id}'),
                direction: DismissDirection.up,
                onDismissed: (_) =>
                    InAppNotificationBannerController.instance.dismiss(userInitiated: true),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Material(
                      color: isDark
                          ? const Color(0xFF181C24).withValues(alpha: 0.90)
                          : Colors.white.withValues(alpha: 0.94),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: primary.withValues(alpha: 0.25),
                          width: 1.0,
                        ),
                      ),
                      elevation: 10,
                      shadowColor: Colors.black.withValues(alpha: 0.28),
                      child: InkWell(
                        onTap: () {
                          final cb = item.onTap;
                          InAppNotificationBannerController.instance.dismiss();
                          cb?.call();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 20,
                                backgroundColor: primary.withValues(alpha: 0.16),
                                backgroundImage: (avatarUrl != null && avatarUrl.isNotEmpty)
                                    ? NetworkImage(avatarUrl)
                                    : null,
                                child: (avatarUrl == null || avatarUrl.isEmpty)
                                    ? Text(
                                        initial,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: primary,
                                        ),
                                      )
                                    : null,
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
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        decoration: TextDecoration.none,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF111827),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.body,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        decoration: TextDecoration.none,
                                        color: isDark
                                            ? Colors.white.withValues(alpha: 0.78)
                                            : const Color(0xFF4B5563),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: isDark
                                      ? Colors.white54
                                      : const Color(0xFF6B7280),
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: () =>
                                    InAppNotificationBannerController.instance
                                        .dismiss(userInitiated: true),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
