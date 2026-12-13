import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'on_device_stt_models.dart';
import 'on_device_stt_storage.dart';

Future<int> _gunzipFileAtomically(List<String> paths) async {
  final srcPath = paths[0];
  final tmpOutPath = paths[1];
  final finalOutPath = paths[2];

  final srcFile = File(srcPath);
  final raf = srcFile.openSync(mode: FileMode.read);
  final List<int> header;
  try {
    header = raf.readSync(2);
  } finally {
    raf.closeSync();
  }
  if (header.length < 2 || header[0] != 0x1f || header[1] != 0x8b) {
    throw const FormatException('Downloaded model archive is not valid gzip');
  }

  final tmpFile = File(tmpOutPath);
  if (await tmpFile.exists()) {
    await tmpFile.delete();
  }
  final sink = tmpFile.openWrite();
  try {
    await srcFile.openRead().transform(gzip.decoder).pipe(sink);
  } catch (e) {
    try {
      await sink.close();
    } catch (_) {}
    if (await tmpFile.exists()) {
      await tmpFile.delete();
    }
    rethrow;
  }

  final stat = await tmpFile.stat();
  if (stat.size <= 0) {
    await tmpFile.delete();
    throw const FormatException('Decompressed model file is empty');
  }

  final finalFile = File(finalOutPath);
  if (await finalFile.exists()) {
    await finalFile.delete();
  }
  await tmpFile.rename(finalOutPath);
  return stat.size;
}

/// Top-level trampoline so `Isolate.run` ONLY captures the 3 plain String paths
/// and never captures `_IoOnDeviceSttStorage` (`Dio`, `CancelToken`) or the
/// caller's `onProgress` closure (which holds Flutter `ChangeNotifier`/UI refs).
Future<int> _runGunzipInIsolate(
  String srcPath,
  String tmpOutPath,
  String finalOutPath,
) {
  return Isolate.run(
    () => _gunzipFileAtomically(<String>[srcPath, tmpOutPath, finalOutPath]),
  );
}

class _IoOnDeviceSttStorage implements OnDeviceSttStorage {
  final String? _overrideRootPath;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 10),
      followRedirects: true,
    ),
  );
  final Map<String, CancelToken> _cancelTokens = <String, CancelToken>{};
  Directory? _cachedDir;

  _IoOnDeviceSttStorage({String? overrideRootPath})
      : _overrideRootPath = overrideRootPath;

  Future<Directory> _ensureDir() async {
    if (_cachedDir != null && await _cachedDir!.exists()) {
      return _cachedDir!;
    }
    final basePath = _overrideRootPath ??
        p.join((await getApplicationSupportDirectory()).path, 'theaver_stt_models');
    final dir = Directory(basePath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  @override
  String storageKeyFor(OnDeviceSttAsset asset) => asset.localFilename;

  @override
  Future<Map<String, int>> listInstalledFiles() async {
    final dir = await _ensureDir();
    final out = <String, int>{};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.endsWith('.tmp') || name.startsWith('.')) continue;
      try {
        final len = await entity.length();
        if (len > 0) {
          out[name] = len;
        }
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<String?> resolveInstalledPath(OnDeviceSttAsset asset) async {
    final dir = await _ensureDir();
    final file = File(p.join(dir.path, asset.localFilename));
    if (await file.exists()) {
      final len = await file.length();
      if (len > 0) return file.path;
    }
    return null;
  }

  @override
  Future<int> downloadAndInstall({
    required OnDeviceSttAsset asset,
    required String url,
    required void Function(double progress) onProgress,
  }) async {
    final dir = await _ensureDir();
    final downloadPath = p.join(dir.path, '${asset.filename}.download.tmp');
    final extractTmpPath = p.join(dir.path, '${asset.localFilename}.extract.tmp');
    final finalPath = p.join(dir.path, asset.localFilename);

    final cancelToken = CancelToken();
    _cancelTokens[asset.id] = cancelToken;

    try {
      final dlFile = File(downloadPath);
      if (await dlFile.exists()) {
        await dlFile.delete();
      }

      final isGzip = asset.filename.endsWith('.gz');
      final downloadWeight = isGzip ? 0.88 : 1.0;

      await _dio.download(
        url,
        downloadPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          final denom = total > 0 ? total : asset.sizeBytes;
          if (denom > 0) {
            final frac = (received / denom).clamp(0.0, 1.0);
            onProgress((frac * downloadWeight).clamp(0.0, 0.99));
          }
        },
      );

      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'cancelled',
        );
      }

      int finalBytes;
      if (isGzip) {
        onProgress(0.90);
        finalBytes = await _runGunzipInIsolate(
          downloadPath,
          extractTmpPath,
          finalPath,
        );
      } else {
        final finalFile = File(finalPath);
        if (await finalFile.exists()) {
          await finalFile.delete();
        }
        await dlFile.rename(finalPath);
        finalBytes = await finalFile.length();
      }

      onProgress(1.0);
      return finalBytes;
    } finally {
      _cancelTokens.remove(asset.id);
      for (final tmpPath in <String>[downloadPath, extractTmpPath]) {
        try {
          final f = File(tmpPath);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> cancelDownload(OnDeviceSttAsset asset) async {
    final token = _cancelTokens.remove(asset.id);
    if (token != null && !token.isCancelled) {
      token.cancel('Cancelled by user');
    }
  }

  @override
  Future<void> deleteAsset(OnDeviceSttAsset asset) async {
    await cancelDownload(asset);
    final dir = await _ensureDir();
    final file = File(p.join(dir.path, asset.localFilename));
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<void> deleteAllAssets() async {
    for (final token in _cancelTokens.values.toList()) {
      if (!token.isCancelled) token.cancel('Clearing all models');
    }
    _cancelTokens.clear();
    final dir = await _ensureDir();
    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
}

OnDeviceSttStorage createPlatformOnDeviceSttStorage({String? overrideRootPath}) =>
    _IoOnDeviceSttStorage(overrideRootPath: overrideRootPath);
