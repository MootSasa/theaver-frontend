import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'on_device_stt_engine.dart';
import 'on_device_stt_models.dart';
import 'on_device_stt_storage.dart';

/// Manages downloading, caching, inspecting, and deleting on-device STT models
/// (`silero_vad`, `tinylid`, `tinypar`, and 29 `tinyasr` language packs) across
/// all 6 platforms (native disk + Web CacheStorage).
class OnDeviceSttModelManager with ChangeNotifier {
  OnDeviceSttModelManager._({OnDeviceSttStorage? storage})
      : _storage = storage ?? createPlatformOnDeviceSttStorage();

  static OnDeviceSttModelManager? _instance;
  static OnDeviceSttModelManager get instance =>
      _instance ??= OnDeviceSttModelManager._();

  @visibleForTesting
  factory OnDeviceSttModelManager.forTest({
    required OnDeviceSttStorage storage,
    OnDeviceSttCatalog? catalog,
  }) {
    final mgr = OnDeviceSttModelManager._(storage: storage);
    if (catalog != null) {
      mgr._catalog = catalog;
    }
    return mgr;
  }

  @visibleForTesting
  static void setInstanceForTest(OnDeviceSttModelManager? override) {
    _instance = override;
  }

  final OnDeviceSttStorage _storage;

  OnDeviceSttCatalog _catalog = OnDeviceSttCatalog.embeddedDefault;
  Map<String, int> _installedFiles = <String, int>{};
  final Map<String, double> _downloadProgress = <String, double>{};
  final Map<String, Future<bool>> _activePackDownloads =
      <String, Future<bool>>{};
  final Map<String, String> _downloadErrors = <String, String>{};

  bool _initialized = false;
  Future<void>? _initFuture;
  bool _catalogRefreshed = false;

  OnDeviceSttCatalog get catalog => _catalog;
  bool get isInitialized => _initialized;

  /// Set of installed language pack IDs (e.g. `{'en-ru-uk', 'fr-de'}`).
  Set<String> get installedPackIds {
    final ids = <String>{};
    for (final pack in _catalog.languagePacks) {
      if (_isAssetInstalled(pack)) {
        ids.add(pack.id);
      }
    }
    return ids;
  }

  bool _isAssetInstalled(OnDeviceSttAsset asset) {
    final key = _storage.storageKeyFor(asset);
    return (_installedFiles[key] ?? 0) > 0;
  }

  bool isCoreInstalled(String coreId) {
    final core = _catalog.findCoreById(coreId);
    return core != null && _isAssetInstalled(core);
  }

  /// True when required core assets (`silero_vad` and `tinylid`) are installed.
  bool get hasRequiredCoreAssets =>
      isCoreInstalled('silero_vad') && isCoreInstalled('tinylid');

  /// True when all 3 core assets (`silero_vad`, `tinylid`, `tinypar`) are installed.
  bool get hasAllCoreAssets =>
      hasRequiredCoreAssets && isCoreInstalled('tinypar');

  bool isPackInstalled(String packId) {
    final pack = _catalog.findPackById(packId);
    return pack != null && _isAssetInstalled(pack);
  }

  /// True when a pack is currently being downloaded (including its core deps).
  bool isPackDownloading(String packId) => _downloadProgress.containsKey(packId);

  /// Current download progress (`0.0..1.0`) for [packId], or `null` if idle.
  double? downloadProgressFor(String packId) => _downloadProgress[packId];

  String? lastErrorFor(String packId) => _downloadErrors[packId];

  /// Total bytes currently used on disk / browser CacheStorage by all STT models.
  int get totalInstalledBytes {
    var sum = 0;
    for (final bytes in _installedFiles.values) {
      sum += bytes;
    }
    return sum;
  }

  /// Disk size in bytes for a specific installed language pack (or 0 if absent).
  int installedBytesForPack(String packId) {
    final pack = _catalog.findPackById(packId);
    if (pack == null) return 0;
    return _installedFiles[_storage.storageKeyFor(pack)] ?? 0;
  }

  /// Initializes installed-file inventory from disk/CacheStorage.
  Future<void> init({bool refreshCatalogFromServer = false}) async {
    if (_initialized && !refreshCatalogFromServer) return;
    _initFuture ??= _doInit();
    await _initFuture;
    if (refreshCatalogFromServer && !_catalogRefreshed) {
      unawaited(refreshCatalog());
    }
  }

  Future<void> _doInit() async {
    try {
      _installedFiles = await _storage.listInstalledFiles();
    } catch (e) {
      debugPrint('[OnDeviceSttModelManager] Failed to scan installed models: $e');
      _installedFiles = <String, int>{};
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  Future<void> rescanInstalled() async {
    try {
      _installedFiles = await _storage.listInstalledFiles();
      notifyListeners();
    } catch (e) {
      debugPrint('[OnDeviceSttModelManager] rescanInstalled failed: $e');
    }
  }

  /// Fetches the authoritative catalog from `GET /api/stt/models/catalog`.
  /// Falls back silently to [OnDeviceSttCatalog.embeddedDefault] when offline.
  Future<void> refreshCatalog() async {
    try {
      final uri = Uri.parse('${AppConfig.baseUrl}/api/stt/models/catalog');
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) {
          _catalog = OnDeviceSttCatalog.fromJson(decoded);
          _catalogRefreshed = true;
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[OnDeviceSttModelManager] refreshCatalog skipped: $e');
    }
  }

  String resolveAssetDownloadUrl(OnDeviceSttAsset asset) {
    final raw = asset.url.trim();
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    final base = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final rel = raw.startsWith('/') ? raw : '/$raw';
    return '$base$rel';
  }

  Future<String?> pathForCore(String coreId) async {
    await init();
    final asset = _catalog.findCoreById(coreId);
    if (asset == null) return null;
    return _storage.resolveInstalledPath(asset);
  }

  Future<String?> pathForPack(String packId) async {
    await init();
    final asset = _catalog.findPackById(packId);
    if (asset == null) return null;
    return _storage.resolveInstalledPath(asset);
  }

  /// Downloads [packId] along with any missing core assets (`silero_vad`,
  /// `tinylid`, `tinypar`), reporting smooth combined byte-weighted progress.
  /// Returns `true` on success, `false` if cancelled or failed.
  Future<bool> downloadPack(String packId) async {
    await init();
    final existing = _activePackDownloads[packId];
    if (existing != null) return existing;

    final pack = _catalog.findPackById(packId);
    if (pack == null) {
      _downloadErrors[packId] = 'Unknown language pack: $packId';
      notifyListeners();
      return false;
    }

    final future = _runPackDownload(pack);
    _activePackDownloads[packId] = future;
    try {
      return await future;
    } finally {
      _activePackDownloads.remove(packId);
    }
  }

  Future<bool> _runPackDownload(OnDeviceSttAsset pack) async {
    _downloadErrors.remove(pack.id);
    _downloadProgress[pack.id] = 0.0;
    notifyListeners();

    try {
      // Determine which assets actually need downloading (missing core + pack).
      final queue = <OnDeviceSttAsset>[];
      for (final core in _catalog.core) {
        if (!_isAssetInstalled(core)) {
          queue.add(core);
        }
      }
      if (!_isAssetInstalled(pack)) {
        queue.add(pack);
      }
      if (queue.isEmpty) {
        _downloadProgress.remove(pack.id);
        notifyListeners();
        return true;
      }

      var totalExpected = 0;
      for (final a in queue) {
        totalExpected += a.sizeBytes > 0 ? a.sizeBytes : 1;
      }
      var completedExpected = 0;

      for (final asset in queue) {
        // Check if user cancelled this pack download between queued files.
        if (!_downloadProgress.containsKey(pack.id)) {
          return false;
        }
        final weight = asset.sizeBytes > 0 ? asset.sizeBytes : 1;
        final url = resolveAssetDownloadUrl(asset);
        final storedSize = await _storage.downloadAndInstall(
          asset: asset,
          url: url,
          onProgress: (fileFrac) {
            if (!_downloadProgress.containsKey(pack.id)) return;
            final combined =
                ((completedExpected + weight * fileFrac) / totalExpected)
                    .clamp(0.0, 0.99);
            _downloadProgress[pack.id] = combined;
            notifyListeners();
          },
        );
        _installedFiles[_storage.storageKeyFor(asset)] = storedSize;
        completedExpected += weight;
        if (_downloadProgress.containsKey(pack.id)) {
          _downloadProgress[pack.id] =
              (completedExpected / totalExpected).clamp(0.0, 1.0);
          notifyListeners();
        }
      }

      _downloadProgress.remove(pack.id);
      notifyListeners();
      return true;
    } catch (e) {
      final wasCancelled = !_downloadProgress.containsKey(pack.id) ||
          e.toString().toLowerCase().contains('cancel') ||
          e.toString().toLowerCase().contains('abort');
      _downloadProgress.remove(pack.id);
      if (!wasCancelled) {
        _downloadErrors[pack.id] = e.toString();
        debugPrint('[OnDeviceSttModelManager] Download failed (${pack.id}): $e');
      }
      notifyListeners();
      return false;
    }
  }

  /// Ensures only core assets (`silero_vad`, `tinylid`, `tinypar`) are installed.
  Future<bool> ensureCoreAssets() async {
    await init();
    if (hasAllCoreAssets) return true;
    try {
      for (final core in _catalog.core) {
        if (_isAssetInstalled(core)) continue;
        final stored = await _storage.downloadAndInstall(
          asset: core,
          url: resolveAssetDownloadUrl(core),
          onProgress: (_) {},
        );
        _installedFiles[_storage.storageKeyFor(core)] = stored;
        notifyListeners();
      }
      return hasRequiredCoreAssets;
    } catch (e) {
      debugPrint('[OnDeviceSttModelManager] ensureCoreAssets failed: $e');
      return false;
    }
  }

  Future<void> cancelDownload(String packId) async {
    _downloadProgress.remove(packId);
    notifyListeners();
    final pack = _catalog.findPackById(packId);
    if (pack != null) {
      await _storage.cancelDownload(pack);
    }
    // Also cancel any in-flight core downloads if no other pack is downloading.
    if (_downloadProgress.isEmpty) {
      for (final core in _catalog.core) {
        await _storage.cancelDownload(core);
      }
    }
  }

  Future<void> deletePack(String packId) async {
    await init();
    final pack = _catalog.findPackById(packId);
    if (pack == null) return;
    _downloadProgress.remove(packId);
    _downloadErrors.remove(packId);
    await OnDeviceSttEngine.instance.unloadModels();
    await _storage.deleteAsset(pack);
    _installedFiles.remove(_storage.storageKeyFor(pack));
    notifyListeners();
  }

  Future<void> deleteAllModels() async {
    await init();
    _downloadProgress.clear();
    _downloadErrors.clear();
    await OnDeviceSttEngine.instance.unloadModels();
    await _storage.deleteAllAssets();
    _installedFiles.clear();
    notifyListeners();
  }
}
