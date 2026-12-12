import 'on_device_stt_models.dart';
import 'on_device_stt_storage_web.dart'
    if (dart.library.io) 'on_device_stt_storage_io.dart' as impl;

/// Platform storage abstraction for on-device STT model assets:
/// - Native (Android, iOS, Windows, macOS, Linux): `<ApplicationSupportDir>/theaver_stt_models/`
///   using streaming Dio download + native zlib `gzip.decoder` in a background Isolate.
/// - Web: browser `CacheStorage` via `/theaver_asr_worker.js`.
abstract class OnDeviceSttStorage {
  /// Returns installed asset key -> byte size.
  /// Key matches [storageKeyFor] for each [OnDeviceSttAsset].
  Future<Map<String, int>> listInstalledFiles();

  /// Storage lookup key used by this platform backend for [asset].
  String storageKeyFor(OnDeviceSttAsset asset);

  /// Returns absolute local file path (native) or CacheStorage filename (web)
  /// if [asset] is installed, or `null` otherwise.
  Future<String?> resolveInstalledPath(OnDeviceSttAsset asset);

  /// Downloads and installs [asset] from [url], invoking [onProgress] (`0.0..1.0`).
  /// Returns final stored size in bytes.
  Future<int> downloadAndInstall({
    required OnDeviceSttAsset asset,
    required String url,
    required void Function(double progress) onProgress,
  });

  /// Cancels an active download for [asset] if any.
  Future<void> cancelDownload(OnDeviceSttAsset asset);

  /// Deletes [asset] from disk or CacheStorage.
  Future<void> deleteAsset(OnDeviceSttAsset asset);

  /// Deletes all stored on-device STT model assets.
  Future<void> deleteAllAssets();
}

OnDeviceSttStorage createPlatformOnDeviceSttStorage({String? overrideRootPath}) =>
    impl.createPlatformOnDeviceSttStorage(overrideRootPath: overrideRootPath);
