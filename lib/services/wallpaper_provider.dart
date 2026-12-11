import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'account_manager.dart';
import 'auth_service.dart';
import 'websocket_service.dart';

class WallpaperProvider extends ChangeNotifier {
  static const String _legacyWallpaperPathKey = 'chat_wallpaper_path';
  static String _wallpaperPathKey(String uid) => '${uid}_chat_wallpaper_path';
  static String _wallpaperUrlKey(String uid) => '${uid}_chat_wallpaper_url';

  WallpaperProvider()
      : _accountUidAtSwitch = AccountManager().currentAccount?.userId;

  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;
  String? _wallpaperPath;
  String? _wallpaperUrl;
  bool _isInitialized = false;
  bool _disposed = false;
  StreamSubscription<WebSocketEvent>? _wsSubscription;

  String? get currentUserId => _currentUserId;
  String? get wallpaperPath => _wallpaperPath;
  String? get wallpaperUrl => _wallpaperUrl;

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Verifies that an async cloud sync/upload/delete operation still belongs to
  /// the active wallpaper owner and active [AccountManager] session.
  bool _isCurrentSyncOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed) return false;
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        expectedUid != null &&
        expectedUid.isNotEmpty &&
        currentAccUid != expectedUid) {
      return false;
    }
    if ((expectedUid == null || expectedUid.isEmpty) &&
        currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    if (expectedUid != null &&
        expectedUid.isNotEmpty &&
        _accountUidAtSwitch == expectedUid &&
        (currentAccUid == null || currentAccUid.isEmpty)) {
      return false;
    }
    return true;
  }

  /// Verifies that a local persistence or in-memory mutation still belongs to
  /// the active wallpaper owner. Allows isolated unit tests that call
  /// [switchUser] without setting up [AccountManager] while immediately
  /// aborting stale writes during real multi-account switches (including the
  /// pre-notify window after [AccountManager.setCurrentAccount] mutates
  /// `currentAccount`).
  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed) return false;
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != expectedUid && currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  String? _captureOwnerTokenSync(String? targetUid) {
    if (targetUid == null || targetUid.isEmpty) return null;
    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null &&
        currentAcc.userId == targetUid &&
        currentAcc.token.isNotEmpty) {
      return currentAcc.token;
    }
    return null;
  }

  Future<String?> _resolveOwnerToken(int epoch, String? targetUid) async {
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (targetUid == null || targetUid.isEmpty) return null;

    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null) {
      if (currentAcc.userId != targetUid || currentAcc.token.isEmpty) {
        return null;
      }
      return currentAcc.token;
    }

    // Fall back to AuthService ONLY when AccountManager().currentAccount == null.
    final token = await AuthService.getToken();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (token == null || token.isEmpty) return null;

    final authUid = await AuthService.getUserId();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (authUid != targetUid) return null;

    final liveAcc = AccountManager().currentAccount;
    if (liveAcc != null &&
        (liveAcc.userId != targetUid || liveAcc.token.isEmpty)) {
      return null;
    }

    return token;
  }

  Future<void> init() async {
    if (_isInitialized || _disposed) return;
    _isInitialized = true;

    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountManagerChanged);
    accountManager.addListener(_onAccountManagerChanged);

    // Listen to WebSocket appearance updates for wallpaper sync
    if (_wsSubscription != null) {
      unawaited(_wsSubscription!.cancel());
      _wsSubscription = null;
    }
    _wsSubscription =
        WebSocketService().eventStream.listen(_handleWebSocketEvent);

    final currentUid =
        accountManager.currentAccount?.userId ?? await AuthService.getUserId();
    if (_disposed) return;
    final resolvedUid = accountManager.currentAccount?.userId ?? currentUid;
    await switchUser(resolvedUid, force: true);
  }

  void _onAccountManagerChanged() {
    if (_disposed) return;
    final newUid = AccountManager().currentAccount?.userId;
    if (newUid != _currentUserId) {
      unawaited(switchUser(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  void _handleWebSocketEvent(WebSocketEvent event) {
    if (_disposed) return;
    if (event.type == WebSocketEventType.userAppearanceUpdated) {
      final data = event.data;
      final eventUserId = data['user_id']?.toString();
      final epoch = _accountEpoch;
      final ownerUid = _currentUserId;
      if (eventUserId != null &&
          eventUserId.isNotEmpty &&
          eventUserId == ownerUid &&
          _isCurrentSyncOwner(epoch, ownerUid)) {
        if (data.containsKey('wallpaper_url')) {
          final newWpUrl = data['wallpaper_url'] as String?;
          if (newWpUrl == null || newWpUrl.isEmpty) {
            final pathKey = _wallpaperPathKey(eventUserId);
            final urlKey = _wallpaperUrlKey(eventUserId);
            final pathToDelete = _wallpaperPath;
            unawaited(
              _clearLocalWallpaperForOwner(
                epoch,
                eventUserId,
                pathKey,
                urlKey,
                capturedFilePath: pathToDelete,
              ),
            );
          } else {
            unawaited(
              _applyRemoteWallpaperForOwner(
                newWpUrl,
                expectedEpoch: epoch,
                ownerUid: eventUserId,
                capturedOwnerToken: _captureOwnerTokenSync(eventUserId),
              ),
            );
          }
        }
      }
    }
  }

  /// Switch active wallpaper to specific user
  Future<void> switchUser(String? userId, {bool force = false}) async {
    if (_disposed) return;
    if (!force && _currentUserId == userId) return;
    final epoch = ++_accountEpoch;
    _currentUserId = userId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;

    // Immediately clear in-memory wallpaper so outgoing account wallpaper never flashes.
    _wallpaperPath = null;
    _wallpaperUrl = null;

    if (userId == null || userId.isEmpty) {
      _notifySafely();
      return;
    }

    // Pre-capture user-scoped SharedPreferences keys synchronously before any await.
    final pathKey = _wallpaperPathKey(userId);
    final urlKey = _wallpaperUrlKey(userId);

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, userId)) return;

    // Migrate legacy non-scoped key to current user if needed
    if (!kIsWeb && prefs.containsKey(_legacyWallpaperPathKey)) {
      final legacyPath = prefs.getString(_legacyWallpaperPathKey);
      var legacyExists = false;
      if (legacyPath != null && legacyPath.isNotEmpty) {
        legacyExists = await File(legacyPath).exists();
        if (!_isCurrentLocalOwner(epoch, userId)) return;
      }
      await prefs.remove(_legacyWallpaperPathKey);
      if (!_isCurrentLocalOwner(epoch, userId)) return;
      if (legacyPath != null && legacyExists) {
        await prefs.setString(pathKey, legacyPath);
        if (!_isCurrentLocalOwner(epoch, userId)) return;
      }
    }

    var loadedPath = kIsWeb ? null : prefs.getString(pathKey);
    final loadedUrl = prefs.getString(urlKey);

    if (!kIsWeb && loadedPath != null) {
      final exists = await File(loadedPath).exists();
      if (!_isCurrentLocalOwner(epoch, userId)) return;
      if (!exists) {
        loadedPath = null;
        await prefs.remove(pathKey);
        if (!_isCurrentLocalOwner(epoch, userId)) return;
      }
    }

    if (!_isCurrentLocalOwner(epoch, userId)) return;
    _wallpaperPath = loadedPath;
    _wallpaperUrl = loadedUrl;
    _notifySafely();

    // Background sync from server
    if (_isCurrentSyncOwner(epoch, userId)) {
      unawaited(_syncFromServer(userId, epoch));
    }
  }

  Future<void> _clearLocalWallpaperForOwner(
    int epoch,
    String targetUid,
    String pathKey,
    String urlKey, {
    String? capturedFilePath,
  }) async {
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final pathToDelete = capturedFilePath ?? _wallpaperPath;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.remove(pathKey);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.remove(urlKey);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    if (!kIsWeb && pathToDelete != null && pathToDelete.isNotEmpty) {
      try {
        final file = File(pathToDelete);
        final exists = await file.exists();
        if (!_isCurrentLocalOwner(epoch, targetUid)) return;
        if (exists) {
          await file.delete();
        }
      } catch (_) {}
    }

    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    _wallpaperPath = null;
    _wallpaperUrl = null;
    _notifySafely();
  }

  Future<void> _syncFromServer(String targetUid, int epoch) async {
    if (!_isCurrentSyncOwner(epoch, targetUid)) return;
    final pathKey = _wallpaperPathKey(targetUid);
    final urlKey = _wallpaperUrlKey(targetUid);

    try {
      final ownerToken = await _resolveOwnerToken(epoch, targetUid);
      if (ownerToken == null || ownerToken.isEmpty) return;
      if (!_isCurrentSyncOwner(epoch, targetUid)) return;

      final res = await AuthService.getAppearance(token: ownerToken);
      if (!_isCurrentSyncOwner(epoch, targetUid)) return;

      if (res['success'] == true && res['appearance'] is Map) {
        final appearance = res['appearance'] as Map;
        final serverWpUrl = appearance['wallpaper_url'] as String?;
        if (serverWpUrl != null && serverWpUrl.isNotEmpty) {
          if (serverWpUrl != _wallpaperUrl ||
              (!kIsWeb && _wallpaperPath == null)) {
            await _applyRemoteWallpaperForOwner(
              serverWpUrl,
              expectedEpoch: epoch,
              ownerUid: targetUid,
              capturedOwnerToken: ownerToken,
            );
          }
        } else if (_wallpaperUrl != null && _wallpaperUrl!.isNotEmpty) {
          // Server has no wallpaper, remove local if it was synced
          await _clearLocalWallpaperForOwner(
            epoch,
            targetUid,
            pathKey,
            urlKey,
            capturedFilePath: _wallpaperPath,
          );
        }
      }
    } catch (e) {
      debugPrint('WallpaperProvider: Sync from server error: $e');
    }
  }

  /// Set local wallpaper path and sync to server asynchronously
  Future<void> setWallpaper(String path, {bool syncToServer = true}) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (ownerUid == null || ownerUid.isEmpty) {
      _wallpaperPath = path;
      _notifySafely();
      return;
    }

    final pathKey = _wallpaperPathKey(ownerUid);
    final urlKey = _wallpaperUrlKey(ownerUid);
    final ownerToken = _captureOwnerTokenSync(ownerUid);

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    await prefs.setString(pathKey, path);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    _wallpaperPath = path;
    _notifySafely();

    if (syncToServer && !kIsWeb && _isCurrentSyncOwner(epoch, ownerUid)) {
      unawaited(
        _uploadToServer(
          epoch: epoch,
          ownerUid: ownerUid,
          filePath: path,
          urlKey: urlKey,
          capturedOwnerToken: ownerToken,
        ),
      );
    }
  }

  Future<void> _uploadToServer({
    required int epoch,
    required String ownerUid,
    required String filePath,
    required String urlKey,
    String? capturedOwnerToken,
  }) async {
    if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
    try {
      String? token;
      if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != ownerUid ||
            currentAcc.token.isEmpty) {
          return;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(epoch, ownerUid);
      }
      if (token == null || token.isEmpty) return;
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return;

      final res = await AuthService.uploadWallpaper(filePath, token: token);
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return;

      if (res['success'] == true && res['wallpaper_url'] != null) {
        final serverUrl = res['wallpaper_url'] as String;
        final prefs = await SharedPreferences.getInstance();
        if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
        await prefs.setString(urlKey, serverUrl);
        if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
        _wallpaperUrl = serverUrl;
        _notifySafely();
        debugPrint(
          'WallpaperProvider: Successfully synced wallpaper to server for $ownerUid',
        );
      } else {
        debugPrint('WallpaperProvider: Upload failed: ${res['message']}');
      }
    } catch (e) {
      debugPrint('WallpaperProvider: Upload to server error: $e');
    }
  }

  /// Remove wallpaper locally and from server
  Future<void> removeWallpaper({bool syncToServer = true}) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final pathToDelete = _wallpaperPath;
    final ownerToken = _captureOwnerTokenSync(ownerUid);

    if (ownerUid == null || ownerUid.isEmpty) {
      if (!kIsWeb && pathToDelete != null && pathToDelete.isNotEmpty) {
        try {
          final file = File(pathToDelete);
          final exists = await file.exists();
          if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
          if (exists) {
            await file.delete();
          }
        } catch (_) {}
      }
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
      _wallpaperPath = null;
      _wallpaperUrl = null;
      _notifySafely();
      return;
    }

    final pathKey = _wallpaperPathKey(ownerUid);
    final urlKey = _wallpaperUrlKey(ownerUid);
    await _clearLocalWallpaperForOwner(
      epoch,
      ownerUid,
      pathKey,
      urlKey,
      capturedFilePath: pathToDelete,
    );

    if (syncToServer && _isCurrentSyncOwner(epoch, ownerUid)) {
      try {
        String? token;
        if (ownerToken != null && ownerToken.isNotEmpty) {
          final currentAcc = AccountManager().currentAccount;
          if (currentAcc == null ||
              currentAcc.userId != ownerUid ||
              currentAcc.token.isEmpty) {
            return;
          }
          token = currentAcc.token;
        } else {
          token = await _resolveOwnerToken(epoch, ownerUid);
        }
        if (token == null || token.isEmpty) return;
        if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
        await AuthService.deleteWallpaper(token: token);
      } catch (e) {
        debugPrint('WallpaperProvider: Delete from server error: $e');
      }
    }
  }

  /// Handle remote wallpaper update (download and save locally)
  Future<void> onRemoteWallpaperUpdated(
    String remoteUrl, {
    String? targetUserId,
  }) async {
    final epoch = _accountEpoch;
    final ownerUid = targetUserId ?? _currentUserId;
    if (ownerUid == null || ownerUid.isEmpty) return;
    await _applyRemoteWallpaperForOwner(
      remoteUrl,
      expectedEpoch: epoch,
      ownerUid: ownerUid,
      capturedOwnerToken: _captureOwnerTokenSync(ownerUid),
    );
  }

  Future<void> _applyRemoteWallpaperForOwner(
    String remoteUrl, {
    required int expectedEpoch,
    required String ownerUid,
    String? capturedOwnerToken,
  }) async {
    if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
    final pathKey = _wallpaperPathKey(ownerUid);
    final urlKey = _wallpaperUrlKey(ownerUid);

    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
      await prefs.setString(urlKey, remoteUrl);
      if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
      _wallpaperUrl = remoteUrl;
      _notifySafely();
      return;
    }

    try {
      Uint8List? imageBytes;
      if (remoteUrl.startsWith('data:')) {
        final commaIdx = remoteUrl.indexOf(',');
        if (commaIdx != -1) {
          final base64Str = remoteUrl.substring(commaIdx + 1);
          imageBytes = base64Decode(base64Str);
        }
      } else {
        String fullUrl = remoteUrl;
        if (fullUrl.startsWith('/')) {
          fullUrl = '${AppConfig.baseUrl}$fullUrl';
        }
        String? token;
        if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
          final currentAcc = AccountManager().currentAccount;
          if (currentAcc == null ||
              currentAcc.userId != ownerUid ||
              currentAcc.token.isEmpty) {
            return;
          }
          token = currentAcc.token;
        } else {
          token = await _resolveOwnerToken(expectedEpoch, ownerUid);
        }
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        if ((token == null || token.isEmpty) &&
            AccountManager().currentAccount != null) {
          return;
        }
        final res = await http.get(
          Uri.parse(fullUrl),
          headers: (token != null && token.isNotEmpty)
              ? {'Authorization': 'Bearer $token'}
              : null,
        );
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        if (res.statusCode == 200) {
          imageBytes = res.bodyBytes;
        }
      }

      if (imageBytes != null && imageBytes.isNotEmpty) {
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        final appDir = await getApplicationDocumentsDirectory();
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        final wallpaperDir = Directory('${appDir.path}/wallpapers');
        if (!await wallpaperDir.exists()) {
          if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
          await wallpaperDir.create(recursive: true);
        }
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        final localFile =
            File('${wallpaperDir.path}/chat_wallpaper_$ownerUid.png');
        await localFile.writeAsBytes(imageBytes);
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;

        final prefs = await SharedPreferences.getInstance();
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        await prefs.setString(pathKey, localFile.path);
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
        await prefs.setString(urlKey, remoteUrl);
        if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;

        _wallpaperPath = localFile.path;
        _wallpaperUrl = remoteUrl;
        _notifySafely();
        debugPrint(
          'WallpaperProvider: Downloaded and applied remote wallpaper for $ownerUid',
        );
      }
    } catch (e) {
      debugPrint('WallpaperProvider: Failed to download remote wallpaper: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountEpoch++;
    unawaited(_wsSubscription?.cancel());
    _wsSubscription = null;
    AccountManager().removeListener(_onAccountManagerChanged);
    super.dispose();
  }
}
