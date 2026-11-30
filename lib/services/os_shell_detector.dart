import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/widgets.dart' show Size;

/// Visual OS home screen / desktop shell families supported by the full-screen
/// app icon preview.
enum OsHomeShell {
  ios,
  ipadOs,
  macOs,
  windows11,
  ubuntu,
  pixel,
  hyperOs,
  harmonyOs,
  oneUi,
  colorOs,
}

extension OsHomeShellX on OsHomeShell {
  bool get isDesktop =>
      this == OsHomeShell.macOs ||
      this == OsHomeShell.windows11 ||
      this == OsHomeShell.ubuntu;

  bool get isTablet => this == OsHomeShell.ipadOs;

  /// Canonical icon corner ratio (relative to icon side) used during morphing.
  double get iconCornerRatio {
    switch (this) {
      case OsHomeShell.pixel:
        return 0.50; // Adaptive circle
      case OsHomeShell.oneUi:
        return 0.36; // Samsung One UI soft superellipse
      case OsHomeShell.windows11:
        return 0.22; // Crisp Fluent rounded square
      case OsHomeShell.ubuntu:
        return 0.24; // GNOME / Yaru rounded tile
      case OsHomeShell.ios:
      case OsHomeShell.ipadOs:
      case OsHomeShell.macOs:
      case OsHomeShell.hyperOs:
      case OsHomeShell.harmonyOs:
      case OsHomeShell.colorOs:
        return 0.28; // Squircle proportion
    }
  }

  /// Whether the shell clips icons to a smooth Apple/Android squircle rather
  /// than a pure circle or standard rounded rectangle.
  bool get usesSquircleMask =>
      this != OsHomeShell.pixel &&
      this != OsHomeShell.windows11 &&
      this != OsHomeShell.ubuntu;
}

/// Strictly auto-detects the host OS & Android OEM skin so the full-screen
/// home screen preview matches the user's real device.
class OsShellDetector {
  OsShellDetector._();

  static OsHomeShell? _cachedShell;

  @visibleForTesting
  static OsHomeShell? debugShellOverride;

  @visibleForTesting
  static void clearCacheForTesting() {
    _cachedShell = null;
    debugShellOverride = null;
  }

  /// Pure brand/manufacturer classifier for Android OEM shells.
  static OsHomeShell classifyAndroidBrand({
    required String manufacturer,
    required String brand,
    String product = '',
  }) {
    final combined = '${manufacturer.toLowerCase()} '
        '${brand.toLowerCase()} '
        '${product.toLowerCase()}';

    if (combined.contains('xiaomi') ||
        combined.contains('redmi') ||
        combined.contains('poco') ||
        combined.contains('blackshark')) {
      return OsHomeShell.hyperOs;
    }
    if (combined.contains('huawei') || combined.contains('honor')) {
      return OsHomeShell.harmonyOs;
    }
    if (combined.contains('samsung')) {
      return OsHomeShell.oneUi;
    }
    if (combined.contains('oppo') ||
        combined.contains('oneplus') ||
        combined.contains('realme') ||
        combined.contains('vivo') ||
        combined.contains('iqoo')) {
      return OsHomeShell.colorOs;
    }
    return OsHomeShell.pixel;
  }

  /// Synchronous best-guess fallback before async `device_info_plus` resolves.
  static OsHomeShell guessSync(Size viewportSize) {
    if (debugShellOverride != null) return debugShellOverride!;
    if (_cachedShell != null) return _cachedShell!;
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return viewportSize.shortestSide >= 600
            ? OsHomeShell.ipadOs
            : OsHomeShell.ios;
      case TargetPlatform.macOS:
        return OsHomeShell.macOs;
      case TargetPlatform.windows:
        return OsHomeShell.windows11;
      case TargetPlatform.linux:
        return OsHomeShell.ubuntu;
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
        return OsHomeShell.pixel;
    }
  }

  /// Resolves the exact OS shell using platform + `DeviceInfoPlugin` OEM metadata.
  static Future<OsHomeShell> detect(Size viewportSize) async {
    if (debugShellOverride != null) return debugShellOverride!;
    if (_cachedShell != null) return _cachedShell!;

    final platform = defaultTargetPlatform;
    if (kIsWeb) {
      final resolved = guessSync(viewportSize);
      _cachedShell = resolved;
      return resolved;
    }

    switch (platform) {
      case TargetPlatform.macOS:
        _cachedShell = OsHomeShell.macOs;
        return OsHomeShell.macOs;
      case TargetPlatform.windows:
        _cachedShell = OsHomeShell.windows11;
        return OsHomeShell.windows11;
      case TargetPlatform.linux:
        _cachedShell = OsHomeShell.ubuntu;
        return OsHomeShell.ubuntu;
      case TargetPlatform.iOS:
        try {
          final ios = await DeviceInfoPlugin().iosInfo;
          final model = '${ios.model} ${ios.name}'.toLowerCase();
          final resolved =
              (model.contains('ipad') || viewportSize.shortestSide >= 600)
                  ? OsHomeShell.ipadOs
                  : OsHomeShell.ios;
          _cachedShell = resolved;
          return resolved;
        } catch (_) {
          final resolved = viewportSize.shortestSide >= 600
              ? OsHomeShell.ipadOs
              : OsHomeShell.ios;
          _cachedShell = resolved;
          return resolved;
        }
      case TargetPlatform.android:
        try {
          final android = await DeviceInfoPlugin().androidInfo;
          final resolved = classifyAndroidBrand(
            manufacturer: android.manufacturer,
            brand: android.brand,
            product: android.product,
          );
          _cachedShell = resolved;
          return resolved;
        } catch (_) {
          _cachedShell = OsHomeShell.pixel;
          return OsHomeShell.pixel;
        }
      case TargetPlatform.fuchsia:
        _cachedShell = OsHomeShell.pixel;
        return OsHomeShell.pixel;
    }
  }
}
