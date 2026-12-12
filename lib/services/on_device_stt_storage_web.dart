import 'on_device_stt_engine.dart';
import 'on_device_stt_models.dart';
import 'on_device_stt_storage.dart';

class _WebOnDeviceSttStorage implements OnDeviceSttStorage {
  @override
  String storageKeyFor(OnDeviceSttAsset asset) => asset.filename;

  @override
  Future<Map<String, int>> listInstalledFiles() async {
    final items = await OnDeviceSttEngine.instance.webListInstalledAssets();
    final out = <String, int>{};
    for (final item in items) {
      out[item.filename] = item.sizeBytes;
    }
    return out;
  }

  @override
  Future<String?> resolveInstalledPath(OnDeviceSttAsset asset) async {
    final items = await listInstalledFiles();
    if (items.containsKey(asset.filename)) {
      return asset.filename;
    }
    return null;
  }

  @override
  Future<int> downloadAndInstall({
    required OnDeviceSttAsset asset,
    required String url,
    required void Function(double progress) onProgress,
  }) {
    return OnDeviceSttEngine.instance.webDownloadAsset(
      filename: asset.filename,
      url: url,
      expectedBytes: asset.sizeBytes,
      onProgress: onProgress,
    );
  }

  @override
  Future<void> cancelDownload(OnDeviceSttAsset asset) {
    return OnDeviceSttEngine.instance.webCancelDownload(asset.filename);
  }

  @override
  Future<void> deleteAsset(OnDeviceSttAsset asset) {
    return OnDeviceSttEngine.instance.webDeleteAsset(asset.filename);
  }

  @override
  Future<void> deleteAllAssets() async {
    final items = await listInstalledFiles();
    for (final filename in items.keys) {
      await OnDeviceSttEngine.instance.webDeleteAsset(filename);
    }
  }
}

OnDeviceSttStorage createPlatformOnDeviceSttStorage({String? overrideRootPath}) =>
    _WebOnDeviceSttStorage();
