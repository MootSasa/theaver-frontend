import 'package:flutter/foundation.dart';

class WebNotificationHelper {
  static void init({
    required VoidCallback onTabHidden,
    required VoidCallback onTabVisible,
  }) {}

  static Future<bool> requestPermission() async => false;

  static bool get hasPermission => false;

  static bool get isTabFocused => true;

  static void showBrowserNotification({
    required String title,
    required String body,
    String? iconUrl,
    String? tag,
    VoidCallback? onTap,
    VoidCallback? onClose,
    bool requireInteraction = false,
    bool silent = false,
  }) {}

  static void closeByTag(String tag) {}

  static void closeByTagPrefix(String prefix) {}

  static void closeAll() {}

  static void updateBadgeCount(int count) {}

  static void playNotificationSound() {}
}
