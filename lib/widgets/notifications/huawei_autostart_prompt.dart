import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../services/notification_service.dart';
import '../../services/push_service_detector.dart';
import '../design_system/theav_design_system.dart';

/// Huawei/Honor (HMS): chat pushes are data messages rendered by the app; Huawei
/// delivers them to a killed app only when "App launch" (auto-launch) is allowed.
/// Shows a one-time explanation with a button to the right settings screen.
class HuaweiAutoStartPrompt {
  HuaweiAutoStartPrompt._();

  static const String _prefKey = 'hms_autostart_prompt_shown_v1';
  static const String _snoozeKey = 'hms_autostart_prompt_snooze_until';
  static const MethodChannel _channel =
      MethodChannel('app.theaver.messenger/native_notifications');

  /// Whether the device uses HMS push (the prompt / settings row is relevant).
  static bool get isRelevant =>
      !kIsWeb &&
      Platform.isAndroid &&
      NotificationService().pushServiceType == PushServiceType.hms;

  /// Opens the Huawei "App launch" screen (falls back to app details).
  static Future<void> openSettings() async {
    try {
      await _channel.invokeMethod('openAutoStartSettings');
    } catch (e) {
      debugPrint('HuaweiAutoStartPrompt: open settings failed: $e');
    }
  }

  static String _tr(AppLocalizations? l10n, String key, String fallback) {
    if (l10n == null) return fallback;
    final val = l10n.translate(key);
    return val == key ? fallback : val;
  }

  static Future<void> maybeShow(BuildContext context) async {
    if (!isRelevant) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKey) ?? false) return;
      final snoozeUntil = prefs.getInt(_snoozeKey) ?? 0;
      if (snoozeUntil > DateTime.now().millisecondsSinceEpoch) return;
      if (!context.mounted) return;

      final l10n = AppLocalizations.of(context);
      final openedSettings = await showTheavDialog<bool>(
        context: context,
        title: _tr(l10n, 'notif_huawei_dialog_title', 'Уведомления на Huawei'),
        message: _tr(
          l10n,
          'notif_huawei_dialog_body',
          'Чтобы сообщения и звонки приходили, когда Theaver закрыт, разрешите автозапуск:\n\n'
              '«Запуск приложений» → Theaver → отключите «Управлять автоматически» и '
              'включите «Автозапуск», «Косвенный запуск» и «Работа в фоне».',
        ),
        actions: [
          TheavDialogAction<bool>(
            label: _tr(l10n, 'notif_perm_later', 'Позже'),
            result: false,
          ),
          TheavDialogAction<bool>(
            label: _tr(l10n, 'notif_open_settings', 'Открыть настройки'),
            result: true,
            isPrimary: true,
          ),
        ],
      );
      if (openedSettings == true) {
        await prefs.setBool(_prefKey, true);
        await prefs.remove(_snoozeKey);
        await openSettings();
      } else {
        await prefs.setInt(
          _snoozeKey,
          DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch,
        );
      }
    } catch (e) {
      debugPrint('HuaweiAutoStartPrompt error: $e');
    }
  }
}
