import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        ChangeNotifier,
        TargetPlatform,
        debugPrint,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_icon_variant.dart';
import 'app_icon_web_stub.dart'
    if (dart.library.js_interop) 'app_icon_web.dart';
import 'desktop_tray_service.dart';

/// Device-wide manager for the selected Theaver application icon across
/// Android (`<activity-alias>`), iOS (`CFBundleAlternateIcons`), Desktop
/// (window icon & tray), Web (favicon), and in-app brand emblems.
class AppIconService extends ChangeNotifier {
  AppIconService._internal();
  static final AppIconService instance = AppIconService._internal();
  factory AppIconService() => instance;

  static const String prefKey = 'selected_app_icon_id';
  static const MethodChannel _channel =
      MethodChannel('app.theaver.messenger/app_icon');

  String _activeIconId = AppIconVariant.defaultIconId;
  bool _isInitialized = false;

  @visibleForTesting
  TargetPlatform? debugPlatformOverride;

  String get activeIconId => _activeIconId;
  AppIconVariant get activeVariant => AppIconVariant.byId(_activeIconId);
  bool get isInitialized => _isInitialized;

  /// Safe lookup helper that falls back to [AppIconService.instance] when a
  /// widget tree (such as an isolated widget test) omits it from MultiProvider.
  static AppIconService of(BuildContext context, {bool listen = true}) {
    try {
      return Provider.of<AppIconService?>(context, listen: listen) ?? instance;
    } catch (_) {
      return instance;
    }
  }

  /// Loads persisted icon selection and syncs platform surfaces at startup.
  Future<void> init() async {
    String resolvedId = AppIconVariant.defaultIconId;
    try {
      final prefs = await SharedPreferences.getInstance();
      resolvedId = AppIconVariant.byId(prefs.getString(prefKey)).id;
    } catch (e) {
      debugPrint('AppIconService.init prefs warning: $e');
    }

    if (!kIsWeb) {
      final TargetPlatform platform =
          debugPlatformOverride ?? defaultTargetPlatform;
      if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
        try {
          final nativeIcon =
              await _channel.invokeMethod<dynamic>('getCurrentAppIcon');
          if (platform == TargetPlatform.android &&
              nativeIcon is String &&
              nativeIcon.isNotEmpty) {
            resolvedId = AppIconVariant.byId(nativeIcon).id;
          } else if (platform == TargetPlatform.iOS) {
            if (nativeIcon == null) {
              resolvedId = AppIconVariant.defaultIconId;
            } else if (nativeIcon is String &&
                nativeIcon.startsWith('AppIcon_')) {
              resolvedId =
                  AppIconVariant.byId(nativeIcon.substring('AppIcon_'.length))
                      .id;
            }
          }
        } on MissingPluginException {
          // Expected in widget tests and unsupported embedders.
        } catch (e) {
          debugPrint('AppIconService.init native sync warning: $e');
        }
      }
    }

    final changed = resolvedId != _activeIconId;
    _activeIconId = resolvedId;
    _isInitialized = true;

    if (kIsWeb) {
      updateWebAppIcon(activeVariant.squircleAssetPath);
    }

    if (changed) {
      notifyListeners();
    }
  }

  /// Applies [iconId] across preferences, in-app listeners, and OS surfaces.
  Future<void> applyIcon(String iconId) async {
    final variant = AppIconVariant.byId(iconId);
    final changed = _activeIconId != variant.id;
    _activeIconId = variant.id;
    _isInitialized = true;
    if (changed) {
      notifyListeners();
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, variant.id);
    } catch (e) {
      debugPrint('AppIconService.applyIcon persist warning: $e');
    }

    if (kIsWeb) {
      updateWebAppIcon(variant.squircleAssetPath);
      return;
    }

    final TargetPlatform platform =
        debugPlatformOverride ?? defaultTargetPlatform;
    try {
      switch (platform) {
        case TargetPlatform.android:
          await _channel.invokeMethod<dynamic>(
            'scheduleAppIcon',
            {'iconId': variant.id},
          );
          break;
        case TargetPlatform.iOS:
          await _channel.invokeMethod<dynamic>(
            'setAlternateIcon',
            {'iconName': variant.iosAlternateIconName},
          );
          break;
        case TargetPlatform.windows:
        case TargetPlatform.linux:
        case TargetPlatform.macOS:
          await DesktopTrayService().updateAppIcon(variant.id);
          break;
        case TargetPlatform.fuchsia:
          break;
      }
    } on MissingPluginException {
      // Expected in widget tests and unsupported embedders.
    } on PlatformException catch (e) {
      debugPrint('AppIconService platform update warning: ${e.message}');
    } catch (e) {
      debugPrint('AppIconService platform update error: $e');
    }
  }

  @visibleForTesting
  void resetForTesting([String iconId = AppIconVariant.defaultIconId]) {
    _activeIconId = AppIconVariant.byId(iconId).id;
    _isInitialized = false;
    debugPlatformOverride = null;
    notifyListeners();
  }
}
