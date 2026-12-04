import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../services/notification_service.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';

/// Диалог запроса разрешений на уведомления при первом входе.
class NotificationPermissionDialog {
  static const String _prefKey = 'has_prompted_notification_permission';

  /// Проверяет статус разрешений и показывает диалог, если они ещё не запрошены.
  static Future<void> checkAndPrompt(BuildContext context) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final alreadyPrompted = prefs.getBool(_prefKey) ?? false;
      if (alreadyPrompted) return;

      final status = await Permission.notification.status;
      if (status.isGranted) {
        await prefs.setBool(_prefKey, true);
        return;
      }

      if (!context.mounted) return;

      await showTheavModalSheet<void>(
        context: context,
        padding: const EdgeInsets.fromLTRB(24, 6, 24, 18),
        builder: (ctx) => _PermissionBottomSheet(prefs: prefs),
      );
    } catch (e) {
      debugPrint('NotificationPermissionDialog error: $e');
    }
  }
}

class _PermissionBottomSheet extends StatelessWidget {
  final SharedPreferences prefs;

  const _PermissionBottomSheet({required this.prefs});

  String _tr(AppLocalizations? l10n, String key, String fallback) {
    if (l10n == null) return fallback;
    final val = l10n.translate(key);
    return val == key ? fallback : val;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: isDark ? 0.2 : 0.12),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: iconoir.BellNotification(
                width: 32,
                height: 32,
                color: palette.primary,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _tr(l10n, 'notif_perm_title', 'Включите уведомления'),
            style: TextStyle(
              color: palette.onSurface,
              fontWeight: FontWeight.w700,
              fontSize: 20,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          Text(
            _tr(
              l10n,
              'notif_perm_desc',
              'Разрешите Theaver присылать уведомления, чтобы сразу видеть личные сообщения, ответы в группах и входящие звонки.',
            ),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 14,
              height: 1.42,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          PrivacyActionButton(
            label: _tr(l10n, 'notif_perm_enable', 'Включить уведомления'),
            tone: PrivacyTone.primary,
            onPressed: () async {
              HapticUtils.selection();
              Navigator.of(context).pop();
              await prefs.setBool(NotificationPermissionDialog._prefKey, true);

              final result = await Permission.notification.request();
              if (result.isGranted) {
                await NotificationService().registerCurrentToken();
              } else if (result.isPermanentlyDenied) {
                openAppSettings();
              }
            },
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: palette.subtext,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () async {
                HapticUtils.selection();
                Navigator.of(context).pop();
                await prefs.setBool(
                  NotificationPermissionDialog._prefKey,
                  true,
                );
              },
              child: Text(
                _tr(l10n, 'notif_perm_later', 'Позже'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
