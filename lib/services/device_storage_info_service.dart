import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Snapshot of device disk capacity used to render the device storage bar.
class DeviceDiskInfo {
  final int totalBytes;
  final int availableBytes;
  final int freeBytes;

  const DeviceDiskInfo({
    required this.totalBytes,
    required this.availableBytes,
    required this.freeBytes,
  });

  int get effectiveFreeBytes =>
      availableBytes > 0 ? availableBytes : freeBytes;

  int get usedBytes => (totalBytes - effectiveFreeBytes).clamp(0, totalBytes);

  bool get isValid => totalBytes > 0 && effectiveFreeBytes >= 0;
}

/// Cross-platform helper that resolves total and free disk space for the
/// current volume without blocking the UI thread.
class DeviceStorageInfoService {
  DeviceStorageInfoService._internal();
  static final DeviceStorageInfoService instance =
      DeviceStorageInfoService._internal();

  static const MethodChannel _channel =
      MethodChannel('app.theaver.messenger/storage');

  DeviceDiskInfo? _cached;
  DateTime? _cachedAt;

  /// Returns current device disk capacity or `null` on Web / unsupported platforms.
  Future<DeviceDiskInfo?> getDiskInfo({bool forceRefresh = false}) async {
    if (kIsWeb) return null;
    final now = DateTime.now();
    if (!forceRefresh &&
        _cached != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!).inSeconds < 30) {
      return _cached;
    }

    DeviceDiskInfo? info;
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'getDiskSpace',
        );
        if (raw != null) {
          final total = (raw['totalBytes'] as num?)?.toInt() ?? 0;
          final available = (raw['availableBytes'] as num?)?.toInt() ?? 0;
          final free = (raw['freeBytes'] as num?)?.toInt() ?? available;
          final parsed = DeviceDiskInfo(
            totalBytes: total,
            availableBytes: available,
            freeBytes: free,
          );
          if (parsed.isValid) info = parsed;
        }
      } else if (Platform.isLinux || Platform.isMacOS) {
        info = await _queryPosixDf();
      } else if (Platform.isWindows) {
        info = await _queryWindowsDiskSpace();
      }
    } catch (_) {
      info = null;
    }

    if (info != null && info.isValid) {
      _cached = info;
      _cachedAt = now;
    }
    return info ?? _cached;
  }

  Future<DeviceDiskInfo?> _queryPosixDf() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final result = await Process.run('df', ['-k', dir.path]).timeout(
        const Duration(seconds: 2),
      );
      if (result.exitCode != 0) return null;
      final lines = result.stdout
          .toString()
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.length < 2) return null;
      final parts = lines.last.trim().split(RegExp(r'\s+'));
      if (parts.length < 4) return null;
      final totalKb = int.tryParse(parts[1]) ?? 0;
      final availKb = int.tryParse(parts[3]) ?? 0;
      if (totalKb <= 0) return null;
      return DeviceDiskInfo(
        totalBytes: totalKb * 1024,
        availableBytes: availKb * 1024,
        freeBytes: availKb * 1024,
      );
    } catch (_) {
      return null;
    }
  }

  Future<DeviceDiskInfo?> _queryWindowsDiskSpace() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final pathStr = dir.path;
      final driveLetter =
          pathStr.length >= 2 && pathStr[1] == ':' ? pathStr[0].toUpperCase() : 'C';
      final result = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "(Get-PSDrive -Name '$driveLetter' | Select-Object Free,Used | ConvertTo-Json -Compress)",
        ],
      ).timeout(const Duration(seconds: 3));
      if (result.exitCode != 0) return null;
      final out = result.stdout.toString().trim();
      final freeMatch = RegExp(r'"Free"\s*:\s*(\d+)').firstMatch(out);
      final usedMatch = RegExp(r'"Used"\s*:\s*(\d+)').firstMatch(out);
      final free = int.tryParse(freeMatch?.group(1) ?? '') ?? 0;
      final used = int.tryParse(usedMatch?.group(1) ?? '') ?? 0;
      final total = free + used;
      if (total <= 0) return null;
      return DeviceDiskInfo(
        totalBytes: total,
        availableBytes: free,
        freeBytes: free,
      );
    } catch (_) {
      return null;
    }
  }
}
