import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier, debugPrint, kIsWeb;

import '../config/app_config.dart';
import 'auth_service.dart';
import 'browser_data_service.dart';
import 'cache_service.dart';
import 'database/app_database.dart';
import 'device_storage_info_service.dart';
import 'settings_service.dart';

/// Cloud media category breakdown returned by read-only `GET /api/settings/storage`.
class CloudCategoryStorage {
  final String mediaType;
  final int sizeBytes;
  final int fileCount;
  final String sizeHuman;

  const CloudCategoryStorage({
    required this.mediaType,
    required this.sizeBytes,
    required this.fileCount,
    required this.sizeHuman,
  });

  factory CloudCategoryStorage.fromJson(Map<String, dynamic> json) =>
      CloudCategoryStorage(
        mediaType: (json['media_type'] as String?) ?? '',
        sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
        fileCount: (json['file_count'] as num?)?.toInt() ?? 0,
        sizeHuman: (json['size_human'] as String?) ?? '0 B',
      );
}

/// Cloud per-chat storage entry returned by read-only `GET /api/settings/storage`.
class CloudChatStorage {
  final String chatId;
  final String chatName;
  final int sizeBytes;
  final int fileCount;
  final String sizeHuman;

  const CloudChatStorage({
    required this.chatId,
    required this.chatName,
    required this.sizeBytes,
    required this.fileCount,
    required this.sizeHuman,
  });

  factory CloudChatStorage.fromJson(Map<String, dynamic> json) =>
      CloudChatStorage(
        chatId: (json['chat_id'] as String?) ?? '',
        chatName: (json['chat_name'] as String?) ?? '',
        sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
        fileCount: (json['file_count'] as num?)?.toInt() ?? 0,
        sizeHuman: (json['size_human'] as String?) ?? '0 B',
      );
}

/// Aggregated read-only cloud storage snapshot.
class CloudStorageSnapshot {
  final int totalBytes;
  final String totalHuman;
  final List<CloudCategoryStorage> byType;
  final List<CloudChatStorage> byChat;

  const CloudStorageSnapshot({
    this.totalBytes = 0,
    this.totalHuman = '0 B',
    this.byType = const [],
    this.byChat = const [],
  });

  static bool _matchesMediaType(String itemType, String query) {
    if (itemType == query) return true;
    if (query == 'photos' && (itemType == 'image' || itemType == 'photo')) {
      return true;
    }
    if (query == 'videos' && itemType == 'video') return true;
    if (query == 'audio' && itemType == 'voice') return true;
    if (query == 'files' && (itemType == 'file' || itemType == 'document')) {
      return true;
    }
    if (query == 'other' && itemType == 'stickers') return true;
    return false;
  }

  int bytesFor(String mediaType) {
    var sum = 0;
    for (final item in byType) {
      if (_matchesMediaType(item.mediaType, mediaType)) {
        sum += item.sizeBytes;
      }
    }
    return sum;
  }

  int countFor(String mediaType) {
    var sum = 0;
    for (final item in byType) {
      if (_matchesMediaType(item.mediaType, mediaType)) {
        sum += item.fileCount;
      }
    }
    return sum;
  }
}

/// Unified per-device state controller for the «Данные и память» hub and
/// its sub-screens (`StorageUsageScreen`, `AutoDownloadSettingsScreen`).
class StorageSettingsProvider extends ChangeNotifier {
  final SettingsService _settingsService;
  final CacheService _cacheService;

  StorageSettingsProvider({
    SettingsService? settingsService,
    CacheService? cacheService,
  })  : _settingsService = settingsService ?? SettingsService(),
        _cacheService = cacheService ?? CacheService();

  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isClearing = false;
  bool _isOptimizingDb = false;
  bool _skipDiskIoForTesting = false;

  ExtendedStorageStats _localStats = ExtendedStorageStats.empty();
  List<ChatCacheDetail> _chatCacheDetails = const [];
  SmartCleanupPlan _smartCleanupPlan = SmartCleanupPlan.empty();
  DeviceDiskInfo? _diskInfo;
  CloudStorageSnapshot _cloudStats = const CloudStorageSnapshot();
  Map<String, DbChat> _dbChatsById = const {};

  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  bool get isClearing => _isClearing;
  bool get isOptimizingDb => _isOptimizingDb;

  StorageSettings get settings => _settingsService.storageSettings;
  ExtendedStorageStats get localStats => _localStats;
  CacheBreakdown get cacheBreakdown => _localStats.breakdown;
  List<ChatCacheDetail> get chatCacheDetails => _chatCacheDetails;
  SmartCleanupPlan get smartCleanupPlan => _smartCleanupPlan;
  DeviceDiskInfo? get diskInfo => _diskInfo;
  CloudStorageSnapshot get cloudStats => _cloudStats;
  Map<String, DbChat> get dbChatsById => _dbChatsById;

  /// Seeds breakdown synchronously in widget tests without hitting disk/network.
  void seedForTesting({
    CacheBreakdown? breakdown,
    ExtendedStorageStats? extendedStats,
    List<ChatCacheDetail>? chatDetails,
    SmartCleanupPlan? smartPlan,
    DeviceDiskInfo? diskInfo,
    CloudStorageSnapshot? cloudStats,
    bool notify = true,
  }) {
    if (extendedStats != null) {
      _localStats = extendedStats;
    } else if (breakdown != null) {
      _localStats = ExtendedStorageStats(breakdown: breakdown);
    }
    if (chatDetails != null) _chatCacheDetails = chatDetails;
    if (smartPlan != null) _smartCleanupPlan = smartPlan;
    if (diskInfo != null) _diskInfo = diskInfo;
    if (cloudStats != null) _cloudStats = cloudStats;
    _skipDiskIoForTesting = true;
    _hasLoaded = true;
    _isLoading = false;
    if (notify) {
      notifyListeners();
    }
  }

  /// Loads local cache breakdown, per-chat stats, disk capacity, smart cleanup
  /// analysis, and (optionally) read-only cloud storage stats.
  Future<void> loadAll({
    bool skipNetworkLoad = false,
    CacheBreakdown? initialBreakdown,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      // Load local SQLite chat metadata for avatar/contact resolution
      try {
        final chats = await AppDatabase().getChats();
        _dbChatsById = {for (final c in chats) c.chatId: c};
      } catch (_) {}

      // Sync legacy SharedPreferences keep/max keys into StorageSettings once if needed
      try {
        final legacyMax = await _cacheService.getMaxCacheSize();
        final current = _settingsService.storageSettings;
        if (current.maxCacheSizeBytes == 0 && legacyMax > 0) {
          await _settingsService.saveStorageSettings(
            current.copyWith(maxCacheSizeBytes: legacyMax),
          );
        }
      } catch (_) {}

      if (initialBreakdown != null) {
        _localStats = ExtendedStorageStats(breakdown: initialBreakdown);
      } else if (!kIsWeb) {
        _localStats = await _cacheService.getExtendedStorageStats();
      }

      if (!kIsWeb && initialBreakdown == null) {
        final results = await Future.wait<dynamic>([
          _cacheService.getDetailedChatCacheStats(),
          DeviceStorageInfoService.instance.getDiskInfo(),
          _cacheService.analyzeSmartCleanup(
            protectedChatIds: settings.protectedChatIds,
            preloadedStats: _localStats,
          ),
        ]);
        _chatCacheDetails = results[0] as List<ChatCacheDetail>;
        _diskInfo = results[1] as DeviceDiskInfo?;
        _smartCleanupPlan = results[2] as SmartCleanupPlan;
      }

      if (!skipNetworkLoad) {
        await _loadCloudStorageInfo();
      }
    } catch (e) {
      debugPrint('StorageSettingsProvider.loadAll error: $e');
    } finally {
      _hasLoaded = true;
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadCloudStorageInfo() async {
    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return;
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
      ));
      final response = await dio.get<dynamic>(
        '${AppConfig.baseUrl}/api/settings/storage',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final data = response.data;
      if (data is Map) {
        final byType = (data['by_type'] as List?)
                ?.whereType<Map>()
                .map((e) => CloudCategoryStorage.fromJson(
                      Map<String, dynamic>.from(e),
                    ))
                .toList() ??
            const <CloudCategoryStorage>[];
        final byChat = (data['by_chat'] as List?)
                ?.whereType<Map>()
                .map((e) => CloudChatStorage.fromJson(
                      Map<String, dynamic>.from(e),
                    ))
                .toList() ??
            const <CloudChatStorage>[];
        _cloudStats = CloudStorageSnapshot(
          totalBytes: (data['total_used'] as num?)?.toInt() ?? 0,
          totalHuman: (data['total_human'] as String?) ?? '0 B',
          byType: byType,
          byChat: byChat,
        );
      }
    } catch (e) {
      debugPrint('StorageSettingsProvider._loadCloudStorageInfo: $e');
    }
  }

  /// Silently refreshes local cache breakdown + per-chat stats + disk space
  /// when returning to Storage screens after browsing chats (never flashes a skeleton
  /// and is a no-op when seeded for unit/widget tests).
  Future<void> refreshIfLoaded({bool refreshCloud = false}) async {
    if (!_hasLoaded || _isLoading || _skipDiskIoForTesting) return;
    await refreshLocalStats();
    if (refreshCloud) {
      await _loadCloudStorageInfo();
      notifyListeners();
    }
  }

  /// Refreshes local stats after cleanup or setting changes.
  Future<void> refreshLocalStats() async {
    if (kIsWeb || _skipDiskIoForTesting) return;
    try {
      _localStats = await _cacheService.getExtendedStorageStats();
      final results = await Future.wait<dynamic>([
        _cacheService.getDetailedChatCacheStats(),
        DeviceStorageInfoService.instance.getDiskInfo(forceRefresh: true),
        _cacheService.analyzeSmartCleanup(
          protectedChatIds: settings.protectedChatIds,
          preloadedStats: _localStats,
        ),
      ]);
      _chatCacheDetails = results[0] as List<ChatCacheDetail>;
      _diskInfo = results[1] as DeviceDiskInfo?;
      _smartCleanupPlan = results[2] as SmartCleanupPlan;
    } catch (e) {
      debugPrint('StorageSettingsProvider.refreshLocalStats error: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Saves updated device-local [StorageSettings] and optionally runs auto-cleanup.
  Future<void> updateSettings(
    StorageSettings updated, {
    bool runCleanup = false,
  }) async {
    await _settingsService.saveStorageSettings(updated);
    // Keep legacy SharedPreferences keys synced for backward compatibility
    await _cacheService.setMaxCacheSize(
      updated.maxCacheSizeBytes,
      runCleanup: false,
    );
    notifyListeners();
    if (runCleanup && !kIsWeb && !_skipDiskIoForTesting) {
      await _cacheService.runAutoCleanup(
        keepMediaPeriod: updated.keepPrivateChats,
        maxCacheSizeBytes: updated.maxCacheSizeBytes,
        keepPrivateChats: updated.keepPrivateChats,
        keepGroups: updated.keepGroups,
        keepChannels: updated.keepChannels,
        keepExceptions: updated.keepExceptions,
      );
      await refreshLocalStats();
    }
  }

  Future<void> updateNetworkProfile(
    String networkKey,
    AutoDownloadNetworkProfile profile,
  ) async {
    final cur = settings;
    final next = switch (networkKey) {
      'cellular' => cur.copyWith(cellularProfile: profile),
      'roaming' => cur.copyWith(roamingProfile: profile),
      _ => cur.copyWith(wifiProfile: profile),
    };
    await _settingsService.saveStorageSettings(next);
    notifyListeners();
  }

  Future<void> resetAutoDownload() async {
    await _settingsService.resetAutoDownloadSettings();
    notifyListeners();
  }

  Future<void> setDownloadPath(String? path) async {
    await _settingsService.updateDownloadPath(path);
    notifyListeners();
  }

  Future<void> setKeepPeriod({
    String? privateChats,
    String? groups,
    String? channels,
  }) async {
    final updated = settings.copyWith(
      keepPrivateChats: privateChats,
      keepGroups: groups,
      keepChannels: channels,
    );
    await _settingsService.saveStorageSettings(updated);
    if (privateChats != null) {
      await _cacheService.setKeepMediaPeriod(privateChats, runCleanup: false);
    }
    notifyListeners();
    if (!kIsWeb && !_skipDiskIoForTesting) {
      await _cacheService.runAutoCleanup(
        keepMediaPeriod: updated.keepPrivateChats,
        maxCacheSizeBytes: updated.maxCacheSizeBytes,
        keepPrivateChats: updated.keepPrivateChats,
        keepGroups: updated.keepGroups,
        keepChannels: updated.keepChannels,
        keepExceptions: updated.keepExceptions,
      );
      await refreshLocalStats();
    }
  }

  Future<void> setKeepException(String chatId, String? period) async {
    final nextMap = Map<String, String>.from(settings.keepExceptions);
    if (period == null || period.isEmpty) {
      nextMap.remove(chatId);
    } else {
      nextMap[chatId] = period;
    }
    final updated = settings.copyWith(keepExceptions: nextMap);
    await _settingsService.saveStorageSettings(updated);
    notifyListeners();
    if (!kIsWeb && !_skipDiskIoForTesting) {
      _smartCleanupPlan = await _cacheService.analyzeSmartCleanup(
        protectedChatIds: updated.protectedChatIds,
        preloadedStats: _localStats,
      );
      notifyListeners();
    }
  }

  Future<void> setMaxCacheSize(int bytes) async {
    final updated = settings.copyWith(maxCacheSizeBytes: bytes);
    await _settingsService.saveStorageSettings(updated);
    await _cacheService.setMaxCacheSize(bytes, runCleanup: false);
    notifyListeners();
    if (!kIsWeb && !_skipDiskIoForTesting) {
      await _cacheService.runAutoCleanup(
        keepMediaPeriod: updated.keepPrivateChats,
        maxCacheSizeBytes: updated.maxCacheSizeBytes,
        keepPrivateChats: updated.keepPrivateChats,
        keepGroups: updated.keepGroups,
        keepChannels: updated.keepChannels,
        keepExceptions: updated.keepExceptions,
      );
      await refreshLocalStats();
    }
  }

  /// Clears selected device cache categories and refreshes stats.
  Future<int> clearSelectedCategories({
    required bool photos,
    required bool videos,
    required bool audio,
    required bool files,
    required bool other,
  }) async {
    _isClearing = true;
    notifyListeners();
    try {
      final freed = await _cacheService.clearCache(
        photos: photos,
        videos: videos,
        audio: audio,
        files: files,
        other: other,
      );
      await refreshLocalStats();
      return freed;
    } finally {
      _isClearing = false;
      notifyListeners();
    }
  }

  /// Selectively clears cache for a single chat.
  Future<int> clearChatCategories(
    String chatId, {
    bool photos = true,
    bool videos = true,
    bool audio = true,
    bool files = true,
    bool other = true,
  }) async {
    _isClearing = true;
    notifyListeners();
    try {
      final freed = await _cacheService.clearChatCacheCategories(
        chatId,
        photos: photos,
        videos: videos,
        audio: audio,
        files: files,
        other: other,
      );
      await refreshLocalStats();
      return freed;
    } finally {
      _isClearing = false;
      notifyListeners();
    }
  }

  /// Executes Smart Cleanup selections and refreshes stats.
  Future<int> executeSmartCleanup({
    bool clearStale = true,
    bool clearDuplicates = true,
    bool clearApks = true,
    bool clearStickers = true,
    bool clearBrowser = true,
  }) async {
    _isClearing = true;
    notifyListeners();
    try {
      final freed = await _cacheService.executeSmartCleanup(
        plan: _smartCleanupPlan,
        clearStale: clearStale,
        clearDuplicates: clearDuplicates,
        clearApks: clearApks,
        clearStickers: clearStickers,
        clearBrowser: clearBrowser,
      );
      await refreshLocalStats();
      return freed;
    } finally {
      _isClearing = false;
      notifyListeners();
    }
  }

  /// Deletes specific cached files selected in Large / Media / Docs tabs.
  Future<int> deleteFiles(List<String> paths) async {
    if (paths.isEmpty) return 0;
    _isClearing = true;
    notifyListeners();
    try {
      final freed = await _cacheService.deleteSpecificFiles(paths);
      await refreshLocalStats();
      return freed;
    } finally {
      _isClearing = false;
      notifyListeners();
    }
  }

  /// Safely optimizes SQLite database (`PRAGMA wal_checkpoint` + `VACUUM`).
  Future<({int beforeBytes, int afterBytes})> optimizeDatabase() async {
    _isOptimizingDb = true;
    notifyListeners();
    try {
      final result = await AppDatabase().optimizeDatabase();
      await refreshLocalStats();
      return result;
    } finally {
      _isOptimizingDb = false;
      notifyListeners();
    }
  }

  /// Clears in-app WebView browser cache & site data.
  Future<int> clearBrowserCache() async {
    _isClearing = true;
    notifyListeners();
    try {
      final before = _localStats.browserCacheBytes;
      await BrowserDataService.instance.clearHistoryAndCookies(
        clearHistory: false,
        clearCookiesAndSiteData: true,
      );
      await _cacheService.executeSmartCleanup(
        plan: _smartCleanupPlan,
        clearStale: false,
        clearDuplicates: false,
        clearApks: false,
        clearStickers: false,
        clearBrowser: true,
      );
      await refreshLocalStats();
      final after = _localStats.browserCacheBytes;
      return (before - after).clamp(0, before);
    } finally {
      _isClearing = false;
      notifyListeners();
    }
  }

  /// Resets in-memory snapshots on account switch.
  void clearForAccountSwitch() {
    _hasLoaded = false;
    _localStats = ExtendedStorageStats.empty();
    _chatCacheDetails = const [];
    _smartCleanupPlan = SmartCleanupPlan.empty();
    _cloudStats = const CloudStorageSnapshot();
    _dbChatsById = const {};
    notifyListeners();
  }
}
