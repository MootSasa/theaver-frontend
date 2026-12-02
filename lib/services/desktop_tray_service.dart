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

  /// Извлекает иконку приложения из assets в директорию поддержки приложения
  /// для передачи канонического пути в Win32/GTK/AppKit API и системный трей.
  Future<String> _resolveTrayIconPath([String? iconId]) async {
    try {
      final isWin = Platform.isWindows;
      final variant =
          AppIconVariant.byId(iconId ?? AppIconService.instance.activeIconId);
      final assetKey = isWin ? variant.icoAssetPath : variant.squircleAssetPath;
      // v2 suffix invalidates legacy PNG-only .ico caches from earlier builds.
      final fileName = isWin
          ? 'app_icon_v2_${variant.id}.ico'
          : 'app_icon_v2_${variant.id}.png';

      final appSupportDir = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      final basePath = appSupportDir.path.endsWith(sep)
          ? appSupportDir.path.substring(0, appSupportDir.path.length - 1)
          : appSupportDir.path;
      final targetFile = File('$basePath$sep$fileName');

      if (!await targetFile.exists() || (await targetFile.length()) == 0) {
        final byteData = await rootBundle.load(assetKey);
        final bytes = byteData.buffer
            .asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
        await targetFile.writeAsBytes(bytes, flush: true);
      }
      return targetFile.path;
    } catch (e) {
      debugPrint('DesktopTrayService: failed to resolve tray icon path: $e');
      if (Platform.isWindows) {
        return r'windows\runner\resources\app_icon.ico';
      }
      return '';
    }
  }

  Future<void> _updateNativeWindowIcon(
    String iconPath, {
    required String iconId,
    bool updateShortcuts = true,
  }) async {
    if (iconPath.isEmpty) return;
    final bool isDefault = iconId == AppIconVariant.defaultIconId;
    try {
      if (Platform.isWindows) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setWindowIcon',
          {
            'icoPath': iconPath,
            'iconId': iconId,
            'isDefault': isDefault,
            'updateShortcuts': updateShortcuts,
          },
        );
      } else if (Platform.isLinux || Platform.isMacOS) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setWindowIcon',
          {
            'pngPath': iconPath,
            'iconId': iconId,
            'isDefault': isDefault,
          },
        );
      }
    } catch (e) {
      debugPrint('DesktopTrayService: setWindowIcon warning: $e');
    }
  }

  /// Обновляет иконку системного трея, окна ОС и ярлыков для [iconId].
  Future<void> updateAppIcon(String iconId) async {
    if (kIsWeb ||
        (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) {
      return;
    }
    final variant = AppIconVariant.byId(iconId);
    final iconPath = await _resolveTrayIconPath(variant.id);
    if (iconPath.isEmpty) return;
    if (_isInitialized) {
      try {
        await trayManager.setIcon(iconPath);
      } catch (e) {
        debugPrint('DesktopTrayService: updateAppIcon tray warning: $e');
      }
    }
    await _updateNativeWindowIcon(
      iconPath,
      iconId: variant.id,
      updateShortcuts: true,
    );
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

      final activeIconId = AppIconService.instance.activeIconId;
      final iconPath = await _resolveTrayIconPath(activeIconId);

      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        if (iconPath.isNotEmpty) {
          await _updateNativeWindowIcon(
            iconPath,
            iconId: activeIconId,
            updateShortcuts: true,
          );
        }
        await windowManager.show();
        await windowManager.focus();
      });

      // Перехватываем закрытие окна, чтобы сворачивать в трей
      await windowManager.setPreventClose(true);
      windowManager.addListener(this);

      // Инициализируем системный трей
      trayManager.addListener(this);

      if (iconPath.isNotEmpty) {
        try {
          await trayManager.setIcon(iconPath);
          await trayManager.setToolTip('Theaver');
        } catch (e) {
          debugPrint('DesktopTrayService: setIcon warning: $e');
        }
        await _updateNativeWindowIcon(
          iconPath,
          iconId: activeIconId,
          updateShortcuts: false,
        );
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

  /// Обновляет счётчик непрочитанных в подсказке системного трея, заголовке
  /// окна и нативном бейдже панели задач (Windows ITaskbarList3 / Linux Unity LauncherEntry).
  Future<void> updateUnreadBadge(int count) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) return;
    if (!_isInitialized || count == _lastBadgeCount) return;
    _lastBadgeCount = count;
    try {
      await trayManager.setToolTip(count > 0 ? 'Theaver ($count)' : 'Theaver');
      await windowManager.setTitle(count > 0 ? '($count) Theaver' : 'Theaver');
      if (Platform.isWindows) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setTaskbarBadge',
          {'count': count},
        );
      } else if (Platform.isLinux) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setLauncherBadge',
          {'count': count},
        );
      }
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
    final isMinimized = await windowManager.isMinimized();
    if (isVisible && !isMinimized) {
      NotificationService().onAppPause();
      await windowManager.hide();
    } else {
      await showAndFocusWindow();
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
        await showAndFocusWindow();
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
