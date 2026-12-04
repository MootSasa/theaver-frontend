import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_manager.dart';

/// Network transport bucket for traffic usage analytics.
enum NetworkTransport {
  wifi,
  cellular,
  roaming;

  static NetworkTransport fromNetworkType(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'cellular':
        return NetworkTransport.cellular;
      case 'roaming':
        return NetworkTransport.roaming;
      case 'wifi':
      default:
        return NetworkTransport.wifi;
    }
  }
}

/// Content category bucket for traffic usage analytics.
enum TrafficCategory {
  photos,
  videos,
  audio,
  files,
  calls,
  messages;

  static TrafficCategory fromMediaCategory(String raw) {
    switch (raw.toLowerCase()) {
      case 'photo':
      case 'photos':
      case 'image':
      case 'sticker':
        return TrafficCategory.photos;
      case 'video':
      case 'videos':
        return TrafficCategory.videos;
      case 'audio':
      case 'voice':
        return TrafficCategory.audio;
      case 'file':
      case 'files':
      case 'document':
        return TrafficCategory.files;
      case 'call':
      case 'calls':
        return TrafficCategory.calls;
      default:
        return TrafficCategory.messages;
    }
  }
}

/// Immutable sent/received byte pair.
class TrafficBytes {
  final int sentBytes;
  final int receivedBytes;

  const TrafficBytes({
    this.sentBytes = 0,
    this.receivedBytes = 0,
  });

  int get totalBytes => sentBytes + receivedBytes;

  TrafficBytes operator +(TrafficBytes other) => TrafficBytes(
        sentBytes: sentBytes + other.sentBytes,
        receivedBytes: receivedBytes + other.receivedBytes,
      );

  Map<String, dynamic> toJson() => {
        's': sentBytes,
        'r': receivedBytes,
      };

  factory TrafficBytes.fromJson(Map<String, dynamic> json) => TrafficBytes(
        sentBytes: (json['s'] as num?)?.toInt() ?? 0,
        receivedBytes: (json['r'] as num?)?.toInt() ?? 0,
      );
}

/// Local per-account, per-device network traffic and compression-savings tracker.
class NetworkUsageService extends ChangeNotifier {
  NetworkUsageService._internal();
  static final NetworkUsageService instance = NetworkUsageService._internal();

  static const String _prefBaseKey = 'network_usage_v1';

  final Map<NetworkTransport, Map<TrafficCategory, TrafficBytes>> _buckets = {};
  int _compressionSavedBytes = 0;
  int _compressedPhotosCount = 0;
  DateTime _since = DateTime.now();
  String? _loadedUserId;
  bool _initialized = false;
  Timer? _persistTimer;

  DateTime get since => _since;
  int get compressionSavedBytes => _compressionSavedBytes;
  int get compressedPhotosCount => _compressedPhotosCount;

  String _prefKeyFor(String? userId) {
    if (userId != null && userId.isNotEmpty) {
      return 'u_${userId}_$_prefBaseKey';
    }
    return _prefBaseKey;
  }

  Future<void> init({String? userId}) async {
    final uid = userId ?? AccountManager().currentAccount?.userId;
    if (_initialized && _loadedUserId == uid) return;
    _loadedUserId = uid;
    _initialized = true;
    await _loadFromPrefs(uid);
  }

  Future<void> reloadForUser(String? userId) async {
    _persistTimer?.cancel();
    _loadedUserId = userId;
    _initialized = true;
    await _loadFromPrefs(userId);
    notifyListeners();
  }

  Future<void> _loadFromPrefs(String? userId) async {
    _buckets.clear();
    _compressionSavedBytes = 0;
    _compressedPhotosCount = 0;
    _since = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKeyFor(userId));
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final sinceMs = (decoded['since'] as num?)?.toInt();
      if (sinceMs != null && sinceMs > 0) {
        _since = DateTime.fromMillisecondsSinceEpoch(sinceMs);
      }
      _compressionSavedBytes =
          (decoded['compression_saved'] as num?)?.toInt() ?? 0;
      _compressedPhotosCount =
          (decoded['compressed_photos'] as num?)?.toInt() ?? 0;

      final rawBuckets = decoded['buckets'];
      if (rawBuckets is Map) {
        for (final transport in NetworkTransport.values) {
          final tMap = rawBuckets[transport.name];
          if (tMap is! Map) continue;
          final catMap = <TrafficCategory, TrafficBytes>{};
          for (final cat in TrafficCategory.values) {
            final cVal = tMap[cat.name];
            if (cVal is Map<String, dynamic>) {
              catMap[cat] = TrafficBytes.fromJson(cVal);
            } else if (cVal is Map) {
              catMap[cat] = TrafficBytes.fromJson(Map<String, dynamic>.from(cVal));
            }
          }
          if (catMap.isNotEmpty) {
            _buckets[transport] = catMap;
          }
        }
      }
    } catch (_) {}
  }

  /// Records transferred bytes under [transport] and [category].
  void recordTransfer({
    required NetworkTransport transport,
    required TrafficCategory category,
    int sentBytes = 0,
    int receivedBytes = 0,
  }) {
    if (sentBytes <= 0 && receivedBytes <= 0) return;
    final catMap = _buckets.putIfAbsent(transport, () => {});
    final prev = catMap[category] ?? const TrafficBytes();
    catMap[category] = TrafficBytes(
      sentBytes: prev.sentBytes + (sentBytes > 0 ? sentBytes : 0),
      receivedBytes:
          prev.receivedBytes + (receivedBytes > 0 ? receivedBytes : 0),
    );
    notifyListeners();
    _schedulePersist();
  }

  /// Convenience helper using raw network type string ('wifi'/'cellular'/'roaming')
  /// and raw media/message category string.
  void recordMediaTransfer({
    required String networkType,
    required String mediaCategory,
    int sentBytes = 0,
    int receivedBytes = 0,
  }) {
    recordTransfer(
      transport: NetworkTransport.fromNetworkType(networkType),
      category: TrafficCategory.fromMediaCategory(mediaCategory),
      sentBytes: sentBytes,
      receivedBytes: receivedBytes,
    );
  }

  /// Records bytes saved by compressing an outgoing image.
  void recordCompressionSavings({
    required int originalBytes,
    required int compressedBytes,
  }) {
    final saved = originalBytes - compressedBytes;
    if (saved <= 0) return;
    _compressionSavedBytes += saved;
    _compressedPhotosCount += 1;
    notifyListeners();
    _schedulePersist();
  }

  /// Returns byte usage for a specific category across one transport (or all if `null`).
  TrafficBytes bytesForCategory(
    TrafficCategory category, {
    NetworkTransport? transport,
  }) {
    if (transport != null) {
      return _buckets[transport]?[category] ?? const TrafficBytes();
    }
    var sum = const TrafficBytes();
    for (final t in NetworkTransport.values) {
      sum = sum + (_buckets[t]?[category] ?? const TrafficBytes());
    }
    return sum;
  }

  /// Returns total sent/received bytes across one transport (or all if `null`).
  TrafficBytes totalBytes({NetworkTransport? transport}) {
    var sum = const TrafficBytes();
    final transports =
        transport != null ? [transport] : NetworkTransport.values;
    for (final t in transports) {
      final catMap = _buckets[t];
      if (catMap == null) continue;
      for (final val in catMap.values) {
        sum = sum + val;
      }
    }
    return sum;
  }

  /// Resets all network traffic & compression savings counters for the active account.
  Future<void> resetStats() async {
    _persistTimer?.cancel();
    _buckets.clear();
    _compressionSavedBytes = 0;
    _compressedPhotosCount = 0;
    _since = DateTime.now();
    notifyListeners();
    await _persistNow();
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encodedBuckets = <String, Map<String, dynamic>>{};
      _buckets.forEach((transport, catMap) {
        encodedBuckets[transport.name] = {
          for (final e in catMap.entries) e.key.name: e.value.toJson(),
        };
      });
      final payload = jsonEncode({
        'since': _since.millisecondsSinceEpoch,
        'compression_saved': _compressionSavedBytes,
        'compressed_photos': _compressedPhotosCount,
        'buckets': encodedBuckets,
      });
      await prefs.setString(_prefKeyFor(_loadedUserId), payload);
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> flushForTesting() => _persistNow();

  @visibleForTesting
  void resetMemoryForTesting() {
    _persistTimer?.cancel();
    _buckets.clear();
    _compressionSavedBytes = 0;
    _compressedPhotosCount = 0;
    _since = DateTime.now();
    _initialized = false;
    _loadedUserId = null;
  }
}
