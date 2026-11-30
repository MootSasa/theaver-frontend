import 'dart:io' show Platform, File;
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/app_icon_variant.dart';
import 'app_icon_service.dart';
import 'notification_service.dart';

/// Сервис управления окном и системным треем для Desktop (Windows, Linux, macOS).
/// 
/// Позволяет приложению сворачиваться в трей вместо закрытия,
/// сохраняя постоянное WebSocket-соединение для мгновенной доставки уведомлений.
class DesktopTrayService with TrayListener, WindowListener {
  DesktopTrayService._internal();
  static final DesktopTrayService _instance = DesktopTrayService._internal();
  factory DesktopTrayService() => _instance;

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  int _lastBadgeCount = -1;

  Size _currentMinSize = const Size(360, 420);
  Size get currentMinSize => _currentMinSize;

  /// Динамически обновляет минимальный размер окна ОС в зависимости от числа
  /// открытых тайлов и возможности их перестроения по горизонтали/вертикали.
  Future<void> updateMinimumWindowSize(Size minSize, {bool expandIfNeeded = false}) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) {
      return;
    }
    if (!_isInitialized) return;
    if (_currentMinSize == minSize && !expandIfNeeded) return;

    _currentMinSize = minSize;
    try {
      await windowManager.setMinimumSize(minSize);
      if (expandIfNeeded) {
        final currentSize = await windowManager.getSize();
        final targetW = math.max(currentSize.width, minSize.width);
        final targetH = math.max(currentSize.height, minSize.height);
        if (targetW > currentSize.width || targetH > currentSize.height) {
          await windowManager.setSize(Size(targetW, targetH), animate: true);
        }
      }
    } catch (e) {
      debugPrint('DesktopTrayService: updateMinimumWindowSize error: $e');
    }
  }

  static const MethodChannel _appIconChannel =
      MethodChannel('app.theaver.messenger/app_icon');

  /// Извлекает иконку приложения из assets во временную/системную директорию
  /// для передачи абсолютного пути в Win32/X11 API trayManager и нативное окно.
  Future<String> _resolveTrayIconPath([String? iconId]) async {
    try {
      final isWin = Platform.isWindows;
      final variant =
          AppIconVariant.byId(iconId ?? AppIconService.instance.activeIconId);
      final assetKey = isWin ? variant.icoAssetPath : variant.squircleAssetPath;
      final fileName =
          isWin ? 'tray_icon_${variant.id}.ico' : 'tray_icon_${variant.id}.png';

      final appSupportDir = await getApplicationSupportDirectory();
      final targetFile = File('${appSupportDir.path}/$fileName');

      if (!await targetFile.exists() || (await targetFile.length()) == 0) {
        final byteData = await rootBundle.load(assetKey);
        final bytes = byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
        await targetFile.writeAsBytes(bytes, flush: true);
      }
      return targetFile.path;
    } catch (e) {
      debugPrint('DesktopTrayService: failed to resolve tray icon path: $e');
      if (Platform.isWindows) {
        return 'windows/runner/resources/app_icon.ico';
      }
      return '';
    }
  }

  Future<void> _updateNativeWindowIcon(String iconPath) async {
    if (iconPath.isEmpty) return;
    try {
      if (Platform.isWindows) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setWindowIcon',
          {'icoPath': iconPath},
        );
      } else if (Platform.isLinux || Platform.isMacOS) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setWindowIcon',
          {'pngPath': iconPath},
        );
      }
    } catch (e) {
      debugPrint('DesktopTrayService: setWindowIcon warning: $e');
    }
  }

  /// Обновляет иконку системного трея и окна ОС для выбранного варианта [iconId].
  Future<void> updateAppIcon(String iconId) async {
    if (kIsWeb ||
        (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) {
      return;
    }
    final iconPath = await _resolveTrayIconPath(iconId);
    if (iconPath.isEmpty) return;
    if (_isInitialized) {
      try {
        await trayManager.setIcon(iconPath);
      } catch (e) {
        debugPrint('DesktopTrayService: updateAppIcon tray warning: $e');
      }
    }
    await _updateNativeWindowIcon(iconPath);
  }

  /// Инициализация управления окном и треем
  Future<void> init() async {
    if (_isInitialized) return;
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;

    try {
      await windowManager.ensureInitialized();

      const windowOptions = WindowOptions(
        size: Size(1100, 750),
        minimumSize: Size(360, 420),
        center: true,
        backgroundColor: Colors.transparent,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.normal,
        title: 'Theaver',
      );

      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.show();
        await windowManager.focus();
      });

      // Перехватываем закрытие окна, чтобы сворачивать в трей
      await windowManager.setPreventClose(true);
      windowManager.addListener(this);

      // Инициализируем системный трей
      trayManager.addListener(this);

      final iconPath = await _resolveTrayIconPath();
      if (iconPath.isNotEmpty) {
        try {
          await trayManager.setIcon(iconPath);
          await trayManager.setToolTip('Theaver');
        } catch (e) {
          debugPrint('DesktopTrayService: setIcon warning: $e');
        }
        await _updateNativeWindowIcon(iconPath);
      }

      final menu = Menu(
        items: [
          MenuItem(
            key: 'show_window',
            label: 'Открыть Theaver',
          ),
          MenuItem.separator(),
          MenuItem(
            key: 'quit_app',
            label: 'Выйти из Theaver',
          ),
        ],
      );
      await trayManager.setContextMenu(menu);

      _isInitialized = true;
      debugPrint('DesktopTrayService: successfully initialized');
    } catch (e) {
      debugPrint('DesktopTrayService: init warning: $e');
    }
  }

  /// Показать и сфокусировать окно приложения
  Future<void> showAndFocusWindow() async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
      NotificationService().onAppResume();
    } catch (e) {
      debugPrint('DesktopTrayService: showAndFocusWindow error: $e');
    }
  }

  /// Обновляет счётчик непрочитанных в подсказке системного трея.
  Future<void> updateUnreadBadge(int count) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) return;
    if (!_isInitialized || count == _lastBadgeCount) return;
    _lastBadgeCount = count;
    try {
      await trayManager.setToolTip(count > 0 ? 'Theaver ($count)' : 'Theaver');
    } catch (e) {
      debugPrint('DesktopTrayService: updateUnreadBadge warning: $e');
    }
  }

  @override
  void onWindowMinimize() {
    NotificationService().onAppPause();
  }

  @override
  void onWindowRestore() {
    NotificationService().onAppResume();
  }

  @override
  void onWindowFocus() {
    NotificationService().onAppResume();
  }

  @override
  void onWindowBlur() {
    NotificationService().onAppPause();
  }

  @override
  void onWindowClose() async {
    final isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      NotificationService().onAppPause();
      // Сворачиваем в трей вместо закрытия
      await windowManager.hide();
    }
  }

  @override
  void onTrayIconMouseDown() async {
    final isVisible = await windowManager.isVisible();
    if (isVisible) {
      NotificationService().onAppPause();
      await windowManager.hide();
    } else {
      await windowManager.show();
      await windowManager.focus();
      NotificationService().onAppResume();
    }
  }

  @override
  void onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'show_window':
        await windowManager.show();
        await windowManager.focus();
        break;
      case 'quit_app':
        await windowManager.setPreventClose(false);
        await windowManager.destroy();
        break;
    }
  }

  void dispose() {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
  }
}
