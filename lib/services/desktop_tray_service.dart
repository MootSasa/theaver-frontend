import 'dart:async' show unawaited;
import 'dart:io' show Platform, File;
import 'dart:math' as math;
import 'dart:typed_data' show ByteData, Endian, Uint8List;
import 'dart:ui' as ui;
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
  int? _pendingBadgeCount;
  bool _trayShowsBadge = false;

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

  /// Wraps a 64x64 RGBA PNG inside a minimal valid Windows `.ico` container.
  static Uint8List _wrapPngAsIco(Uint8List pngBytes, {int size = 64}) {
    final out = Uint8List(22 + pngBytes.length);
    final header = ByteData.view(out.buffer, 0, 22);
    // ICONDIR
    header.setUint16(0, 0, Endian.little);
    header.setUint16(2, 1, Endian.little); // 1 = ICO
    header.setUint16(4, 1, Endian.little); // 1 image entry
    // ICONDIRENTRY
    out[6] = size >= 256 ? 0 : size;
    out[7] = size >= 256 ? 0 : size;
    out[8] = 0; // color palette
    out[9] = 0; // reserved
    header.setUint16(10, 1, Endian.little); // planes
    header.setUint16(12, 32, Endian.little); // bpp
    header.setUint32(14, pngBytes.length, Endian.little);
    header.setUint32(18, 22, Endian.little); // image offset
    out.setRange(22, 22 + pngBytes.length, pngBytes);
    return out;
  }

  /// Generates (and caches on disk) a tray icon with a Telegram-style red unread indicator.
  Future<String> _resolveBadgedTrayIconPath([String? iconId]) async {
    try {
      final isWin = Platform.isWindows;
      final variant =
          AppIconVariant.byId(iconId ?? AppIconService.instance.activeIconId);
      final fileName = isWin
          ? 'app_icon_v3_${variant.id}_badge.ico'
          : 'app_icon_v3_${variant.id}_badge.png';

      final appSupportDir = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      final basePath = appSupportDir.path.endsWith(sep)
          ? appSupportDir.path.substring(0, appSupportDir.path.length - 1)
          : appSupportDir.path;
      final targetFile = File('$basePath$sep$fileName');

      if (!await targetFile.exists() || (await targetFile.length()) == 0) {
        final rawAsset = await rootBundle.load(variant.squircleAssetPath);
        final codec = await ui.instantiateImageCodec(
          rawAsset.buffer.asUint8List(
            rawAsset.offsetInBytes,
            rawAsset.lengthInBytes,
          ),
          targetWidth: 64,
          targetHeight: 64,
        );
        final frame = await codec.getNextFrame();
        final baseImage = frame.image;

        const double sz = 64.0;
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, sz, sz));
        paintImage(
          canvas: canvas,
          rect: const Rect.fromLTWH(0, 0, sz, sz),
          image: baseImage,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        );

        // Crisp red unread dot with subtle dark/white contrast ring in bottom-right corner.
        const Offset center = Offset(sz - 15.0, sz - 15.0);
        canvas.drawCircle(
          center,
          14.5,
          Paint()..color = const Color(0xFFFFFFFF),
        );
        canvas.drawCircle(
          center,
          11.8,
          Paint()..color = const Color(0xFFEF4444),
        );

        final picture = recorder.endRecording();
        final rendered = await picture.toImage(64, 64);
        final pngData =
            await rendered.toByteData(format: ui.ImageByteFormat.png);
        baseImage.dispose();
        rendered.dispose();
        if (pngData == null) return '';

        final pngBytes = pngData.buffer.asUint8List(
          pngData.offsetInBytes,
          pngData.lengthInBytes,
        );
        final fileBytes = isWin ? _wrapPngAsIco(pngBytes, size: 64) : pngBytes;
        await targetFile.writeAsBytes(fileBytes, flush: true);
      }
      return targetFile.path;
    } catch (e) {
      debugPrint('DesktopTrayService: badged tray icon warning: $e');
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
        final hasUnread = _lastBadgeCount > 0;
        final trayPath = hasUnread
            ? (await _resolveBadgedTrayIconPath(variant.id))
            : iconPath;
        await trayManager.setIcon(trayPath.isNotEmpty ? trayPath : iconPath);
        _trayShowsBadge = hasUnread && trayPath.isNotEmpty;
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
      if (_pendingBadgeCount != null) {
        final pending = _pendingBadgeCount!;
        _pendingBadgeCount = null;
        await updateUnreadBadge(pending, force: true);
      }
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
      // Re-apply taskbar overlay icon because Windows destroys & recreates the
      // taskbar button whenever a window is hidden to tray and shown again.
      if (_lastBadgeCount > 0) {
        unawaited(updateUnreadBadge(_lastBadgeCount, force: true));
      }
    } catch (e) {
      debugPrint('DesktopTrayService: showAndFocusWindow error: $e');
    }
  }

  /// Обновляет счётчик непрочитанных в подсказке системного трея, заголовке
  /// окна, иконке трея и нативном бейдже панели задач (Windows ITaskbarList3 / Linux Unity LauncherEntry).
  Future<void> updateUnreadBadge(int count, {bool force = false}) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)) return;
    final normalized = count < 0 ? 0 : count;
    if (!_isInitialized) {
      _pendingBadgeCount = normalized;
      return;
    }
    if (!force && normalized == _lastBadgeCount) return;
    _lastBadgeCount = normalized;
    try {
      await trayManager.setToolTip(normalized > 0 ? 'Theaver ($normalized)' : 'Theaver');
      await windowManager.setTitle(normalized > 0 ? '($normalized) Theaver' : 'Theaver');

      final shouldShowTrayBadge = normalized > 0;
      if (force || shouldShowTrayBadge != _trayShowsBadge) {
        final trayPath = shouldShowTrayBadge
            ? await _resolveBadgedTrayIconPath()
            : await _resolveTrayIconPath();
        if (trayPath.isNotEmpty) {
          await trayManager.setIcon(trayPath);
          _trayShowsBadge = shouldShowTrayBadge;
        }
      }

      if (Platform.isWindows) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setTaskbarBadge',
          {'count': normalized},
        );
      } else if (Platform.isLinux) {
        await _appIconChannel.invokeMethod<dynamic>(
          'setLauncherBadge',
          {'count': normalized},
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
    if (_lastBadgeCount > 0) {
      unawaited(updateUnreadBadge(_lastBadgeCount, force: true));
    }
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
