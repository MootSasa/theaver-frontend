import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ref-counted native screen protection controller (`WindowManager.LayoutParams.FLAG_SECURE`
/// on Android, secure layer + capture curtain on iOS) and OS screenshot event bridge
/// for chats/channels with `hasProtectedContent == true` and view-once media.
class ScreenProtectionService {
  ScreenProtectionService._();
  static final ScreenProtectionService instance = ScreenProtectionService._();

  static const MethodChannel _channel =
      MethodChannel('app.theaver.messenger/screen_security');

  final Set<String> _activeOwners = <String>{};
  final StreamController<void> _screenshotController =
      StreamController<void>.broadcast();
  bool _isSecured = false;
  bool _handlerRegistered = false;

  void _ensureMethodCallHandler() {
    if (_handlerRegistered || kIsWeb) return;
    try {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'onScreenshotTaken') {
          if (!_screenshotController.isClosed) {
            _screenshotController.add(null);
          }
        }
      });
      _handlerRegistered = true;
    } catch (_) {
      // Safe no-op when invoked before Flutter binding initialization in tests.
    }
  }

  /// Broadcast stream emitting whenever Android (API 34+) or iOS reports a screenshot.
  Stream<void> get onScreenshotTaken {
    _ensureMethodCallHandler();
    return _screenshotController.stream;
  }

  @visibleForTesting
  void debugEmitScreenshotForTesting() {
    if (!_screenshotController.isClosed) {
      _screenshotController.add(null);
    }
  }

  @visibleForTesting
  bool get isSecured => _isSecured;

  @visibleForTesting
  int get activeOwnerCount => _activeOwners.length;

  /// Acquires screenshot/screen-recording protection for [ownerKey].
  Future<void> acquire(String ownerKey) async {
    if (ownerKey.isEmpty) return;
    _ensureMethodCallHandler();
    final added = _activeOwners.add(ownerKey);
    if (added && !_isSecured) {
      await _applyPlatformFlag(true);
    }
  }

  /// Releases protection for [ownerKey]; clears secure flag only when no owners remain.
  Future<void> release(String ownerKey) async {
    if (ownerKey.isEmpty) return;
    _activeOwners.remove(ownerKey);
    if (_activeOwners.isEmpty && _isSecured) {
      await _applyPlatformFlag(false);
    }
  }

  /// Synchronizes [ownerKey] protection with [protected].
  Future<void> sync(String ownerKey, bool protected) async {
    if (protected) {
      await acquire(ownerKey);
    } else {
      await release(ownerKey);
    }
  }

  /// Clears all active protection owners (used in tests/session reset).
  @visibleForTesting
  Future<void> resetForTesting() async {
    _activeOwners.clear();
    _isSecured = false;
    await _applyPlatformFlag(false);
  }

  Future<void> _applyPlatformFlag(bool enabled) async {
    _isSecured = enabled;
    _ensureMethodCallHandler();
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>(
        'setSecureFlag',
        <String, dynamic>{'enabled': enabled},
      );
    } on MissingPluginException {
      // Safe no-op in widget/unit test bindings.
    } on PlatformException catch (e) {
      debugPrint('ScreenProtectionService platform error: ${e.message}');
    } catch (_) {}
  }
}
