import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'account_manager.dart';
import 'browser_data_service.dart';
import 'contacts_service.dart';
import 'database/app_database.dart';
import 'emoji_effect_cache_service.dart';
import 'media_cache_manager.dart';
import 'settings_service.dart';

/// Representation of a single media category in cache
class CacheCategoryInfo {
  final String key;
  final int sizeBytes;
  final int fileCount;

  const CacheCategoryInfo({
    required this.key,
    required this.sizeBytes,
    required this.fileCount,
  });

  String get sizeHuman => CacheService.formatBytes(sizeBytes);
}

/// Local cache usage info for a single chat
class ChatCacheInfo {
  final String chatId;
  final String chatName;
  final int sizeBytes;
  final int fileCount;

  const ChatCacheInfo({
    required this.chatId,
    required this.chatName,
    required this.sizeBytes,
    required this.fileCount,
  });

  String get sizeHuman => CacheService.formatBytes(sizeBytes);
}

/// Comprehensive cache breakdown across all media categories
class CacheBreakdown {
  final int totalBytes;
  final CacheCategoryInfo photos;
  final CacheCategoryInfo videos;
  final CacheCategoryInfo audio;
  final CacheCategoryInfo files;
  final CacheCategoryInfo other;

  const CacheBreakdown({
    required this.totalBytes,
    required this.photos,
    required this.videos,
    required this.audio,
    required this.files,
    required this.other,
  });

  String get totalHuman => CacheService.formatBytes(totalBytes);

  factory CacheBreakdown.empty() {
    return const CacheBreakdown(
      totalBytes: 0,
      photos: CacheCategoryInfo(key: 'photos', sizeBytes: 0, fileCount: 0),
      videos: CacheCategoryInfo(key: 'videos', sizeBytes: 0, fileCount: 0),
      audio: CacheCategoryInfo(key: 'audio', sizeBytes: 0, fileCount: 0),
      files: CacheCategoryInfo(key: 'files', sizeBytes: 0, fileCount: 0),
      other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
    );
  }

  List<CacheCategoryInfo> get categories => [photos, videos, audio, files, other];
}

/// Metadata for a single cached file on disk (used in Large/Media/Docs tabs).
class CachedFileEntry {
  final String path;
  final String fileName;
  final String category; // photos | videos | audio | files | other
  final int sizeBytes;
  final DateTime modifiedAt;
  final String? chatId;
  final String? chatName;

  const CachedFileEntry({
    required this.path,
    required this.fileName,
    required this.category,
    required this.sizeBytes,
    required this.modifiedAt,
    this.chatId,
    this.chatName,
  });

  String get sizeHuman => CacheService.formatBytes(sizeBytes);

  CachedFileEntry withChat(String? chatId, String? chatName) => CachedFileEntry(
        path: path,
        fileName: fileName,
        category: category,
        sizeBytes: sizeBytes,
        modifiedAt: modifiedAt,
        chatId: chatId,
        chatName: chatName,
      );
}

/// Detailed per-chat local cache breakdown across categories.
class ChatCacheDetail {
  final String chatId;
  final String chatName;
  final String chatType;
  final int totalBytes;
  final int fileCount;
  final int photosBytes;
  final int photosCount;
  final int videosBytes;
  final int videosCount;
  final int audioBytes;
  final int audioCount;
  final int filesBytes;
  final int filesCount;
  final int otherBytes;
  final int otherCount;

  const ChatCacheDetail({
    required this.chatId,
    required this.chatName,
    this.chatType = 'private',
    required this.totalBytes,
    required this.fileCount,
    this.photosBytes = 0,
    this.photosCount = 0,
    this.videosBytes = 0,
    this.videosCount = 0,
    this.audioBytes = 0,
    this.audioCount = 0,
    this.filesBytes = 0,
    this.filesCount = 0,
    this.otherBytes = 0,
    this.otherCount = 0,
  });

  String get sizeHuman => CacheService.formatBytes(totalBytes);
}

/// A set of byte-identical cached files detected via size + SHA-256.
class DuplicateGroup {
  final String hash;
  final int sizeBytes;
  final String keepPath;
  final List<String> duplicatePaths;

  const DuplicateGroup({
    required this.hash,
    required this.sizeBytes,
    required this.keepPath,
    required this.duplicatePaths,
  });

  int get reclaimableBytes => sizeBytes * duplicatePaths.length;
}

/// Actionable Smart Cleanup summary categorizing safely reclaimable cache.
class SmartCleanupPlan {
  final List<CachedFileEntry> staleFiles;
  final int staleBytes;
  final List<DuplicateGroup> duplicateGroups;
  final int duplicateBytes;
  final List<CachedFileEntry> staleApks;
  final int staleApksBytes;
  final int stickerEmojiBytes;
  final int browserCacheBytes;

  const SmartCleanupPlan({
    this.staleFiles = const [],
    this.staleBytes = 0,
    this.duplicateGroups = const [],
    this.duplicateBytes = 0,
    this.staleApks = const [],
    this.staleApksBytes = 0,
    this.stickerEmojiBytes = 0,
    this.browserCacheBytes = 0,
  });

  factory SmartCleanupPlan.empty() => const SmartCleanupPlan();

  int get duplicateFileCount =>
      duplicateGroups.fold<int>(0, (acc, g) => acc + g.duplicatePaths.length);

  int get totalReclaimableBytes =>
      staleBytes +
      duplicateBytes +
      staleApksBytes +
      stickerEmojiBytes +
      browserCacheBytes;

  bool get hasAnythingToClean => totalReclaimableBytes > 0;
}

/// Full local storage snapshot for the Storage Usage screen.
class ExtendedStorageStats {
  final CacheBreakdown breakdown;
  final int stickerEmojiBytes;
  final int browserCacheBytes;
  final int databaseBytes;
  final List<CachedFileEntry> allFiles;

  const ExtendedStorageStats({
    required this.breakdown,
    this.stickerEmojiBytes = 0,
    this.browserCacheBytes = 0,
    this.databaseBytes = 0,
    this.allFiles = const [],
  });

  factory ExtendedStorageStats.empty() => ExtendedStorageStats(
        breakdown: CacheBreakdown.empty(),
      );

  int get totalWithDbBytes => breakdown.totalBytes + databaseBytes;
}

/// Service for calculating, categorizing, clearing, and auto-purging local cache.
class CacheService {
  static final CacheService _instance = CacheService._internal();
  factory CacheService() => _instance;
  CacheService._internal();

  static const _photoExtensions = {
    '.jpg', '.jpeg', '.png', '.webp', '.gif', '.heic', '.heif', '.bmp', '.svg'
  };
  static const _videoExtensions = {
    '.mp4', '.mov', '.webm', '.avi', '.mkv', '.3gp', '.m4v'
  };
  static const _audioExtensions = {
    '.m4a', '.mp3', '.ogg', '.wav', '.aac', '.opus', '.flac', '.amr', '.wma'
  };
  static const _fileExtensions = {
    '.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx',
    '.zip', '.rar', '.7z', '.tar', '.gz', '.txt', '.json', '.csv'
  };

  /// Categorize file by its extension or path
  static String categorizeFile(String filePath) {
    if (filePath.contains('emoji_effects') ||
        filePath.contains('animated_emojis') ||
        filePath.contains('static_emojis')) {
      return 'other';
    }
    final ext = p.extension(filePath).toLowerCase();
    if (_photoExtensions.contains(ext)) return 'photos';
    if (_videoExtensions.contains(ext)) return 'videos';
    if (_audioExtensions.contains(ext)) return 'audio';
    if (_fileExtensions.contains(ext)) return 'files';
    // CachedNetworkImage / DefaultCacheManager stores images in libCachedImageData (often with .bin extension)
    if (filePath.contains('libCachedImageData')) return 'photos';
    return 'other';
  }

  /// Format bytes into human-readable representation
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    double d = bytes.toDouble();
    while (d >= 1024 && i < suffixes.length - 1) {
      d /= 1024;
      i++;
    }
    return '${d.toStringAsFixed(d < 10 && i > 0 ? 1 : 0)} ${suffixes[i]}';
  }

  /// Get directories that contain temporary / app-private cache data.
  /// Never touches user Documents or Downloads folders on desktop OSes.
  Future<List<Directory>> _getCacheDirectories() async {
    if (kIsWeb) return <Directory>[];
    final dirs = <Directory>[];
    final seenDirPaths = <String>{};

    void addUniqueDir(Directory dir) {
      final norm = p.canonicalize(dir.path);
      if (seenDirPaths.add(norm)) {
        dirs.add(dir);
      }
    }

    try {
      final tempDir = await getTemporaryDirectory();
      addUniqueDir(tempDir);
    } catch (e) {
      debugPrint('CacheService: getTemporaryDirectory error: $e');
    }

    try {
      final appCacheDir = await getApplicationCacheDirectory();
      addUniqueDir(appCacheDir);
    } catch (e) {
      debugPrint('CacheService: getApplicationCacheDirectory error: $e');
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final extCacheDirs = await getExternalCacheDirectories();
        if (extCacheDirs != null) {
          for (final d in extCacheDirs) {
            if (await d.exists()) {
              addUniqueDir(d);
            }
          }
        }
      } catch (e) {
        debugPrint('CacheService: getExternalCacheDirectories error: $e');
      }
    }

    return dirs;
  }

  static List<String> _collectCacheFilePathsSync(List<String> dirPaths) {
    final paths = <String>[];
    final seenFilePaths = <String>{};

    for (final dirPath in dirPaths) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      try {
        final entities = dir.listSync(recursive: true, followLinks: false);
        for (final entity in entities) {
          if (entity is File) {
            final fileName = p.basename(entity.path);
            // Protect critical app databases, WAL, and preferences
            if (fileName.endsWith('.db') ||
                fileName.endsWith('.sqlite') ||
                fileName.endsWith('.db-wal') ||
                fileName.endsWith('.db-shm') ||
                fileName.endsWith('.db-journal')) {
              continue;
            }
            final canonicalPath = p.canonicalize(entity.path);
            if (seenFilePaths.add(canonicalPath)) {
              paths.add(canonicalPath);
            }
          }
        }
      } catch (_) {}
    }

    return paths;
  }

  static Map<String, int> _computeCacheStatsSync(List<String> dirPaths) {
    var photosBytes = 0;
    var photosCount = 0;
    var videosBytes = 0;
    var videosCount = 0;
    var audioBytes = 0;
    var audioCount = 0;
    var filesBytes = 0;
    var filesCount = 0;
    var otherBytes = 0;
    var otherCount = 0;

    final filePaths = _collectCacheFilePathsSync(dirPaths);
    for (final filePath in filePaths) {
      try {
        final len = File(filePath).lengthSync();
        final category = categorizeFile(filePath);
        switch (category) {
          case 'photos':
            photosBytes += len;
            photosCount++;
            break;
          case 'videos':
            videosBytes += len;
            videosCount++;
            break;
          case 'audio':
            audioBytes += len;
            audioCount++;
            break;
          case 'files':
            filesBytes += len;
            filesCount++;
            break;
          default:
            otherBytes += len;
            otherCount++;
            break;
        }
      } catch (_) {}
    }

    return {
      'photosBytes': photosBytes,
      'photosCount': photosCount,
      'videosBytes': videosBytes,
      'videosCount': videosCount,
      'audioBytes': audioBytes,
      'audioCount': audioCount,
      'filesBytes': filesBytes,
      'filesCount': filesCount,
      'otherBytes': otherBytes,
      'otherCount': otherCount,
    };
  }

  /// Recursively collect all unique regular files from cache directories
  Future<List<File>> _collectCacheFiles() async {
    if (kIsWeb) return <File>[];
    final dirs = await _getCacheDirectories();
    final dirPaths = dirs.map((d) => d.path).toList();
    if (dirPaths.isEmpty) return <File>[];

    final paths = await Isolate.run(() => _collectCacheFilePathsSync(dirPaths));
    return paths.map(File.new).toList();
  }

  /// Calculate live device cache breakdown inside a background isolate.
  Future<CacheBreakdown> getCacheStats() async {
    if (kIsWeb) return CacheBreakdown.empty();

    final dirs = await _getCacheDirectories();
    final dirPaths = dirs.map((d) => d.path).toList();
    if (dirPaths.isEmpty) return CacheBreakdown.empty();

    final raw = await Isolate.run(() => _computeCacheStatsSync(dirPaths));
    final photosBytes = raw['photosBytes'] ?? 0;
    final videosBytes = raw['videosBytes'] ?? 0;
    final audioBytes = raw['audioBytes'] ?? 0;
    final filesBytes = raw['filesBytes'] ?? 0;
    final otherBytes = raw['otherBytes'] ?? 0;
    final total =
        photosBytes + videosBytes + audioBytes + filesBytes + otherBytes;

    return CacheBreakdown(
      totalBytes: total,
      photos: CacheCategoryInfo(
        key: 'photos',
        sizeBytes: photosBytes,
        fileCount: raw['photosCount'] ?? 0,
      ),
      videos: CacheCategoryInfo(
        key: 'videos',
        sizeBytes: videosBytes,
        fileCount: raw['videosCount'] ?? 0,
      ),
      audio: CacheCategoryInfo(
        key: 'audio',
        sizeBytes: audioBytes,
        fileCount: raw['audioCount'] ?? 0,
      ),
      files: CacheCategoryInfo(
        key: 'files',
        sizeBytes: filesBytes,
        fileCount: raw['filesCount'] ?? 0,
      ),
      other: CacheCategoryInfo(
        key: 'other',
        sizeBytes: otherBytes,
        fileCount: raw['otherCount'] ?? 0,
      ),
    );
  }

  /// Calculate local disk cache breakdown by chat using local SQLite database + disk cache files
  Future<List<ChatCacheInfo>> getLocalChatCacheStats() async {
    if (kIsWeb) return <ChatCacheInfo>[];
    try {
      final db = AppDatabase();
      final chats = await db.getChats();
      final chatNames = <String, String>{};
      for (final c in chats) {
        chatNames[c.chatId] = c.chatType == 'saved'
            ? (c.name.isNotEmpty ? c.name : 'Избранное')
            : (c.name.isNotEmpty ? c.name : 'Чат');
      }

      final messages = await db.getMessagesWithFiles();
      final byChatSize = <String, int>{};
      final byChatCount = <String, int>{};
      final seenChatFiles = <String, Set<String>>{};

      for (final msg in messages) {
        final rawUrl = msg.fileUrl;
        if (rawUrl == null || rawUrl.isEmpty) continue;

        final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
        File? cachedFile = await MediaCacheManager.instance.getCachedFile(rawUrl) ??
            await MediaCacheManager.instance.getCachedFile(resolvedUrl);
        if (cachedFile == null &&
            (msg.messageType == 'image' || msg.messageType == 'sticker')) {
          try {
            final info = await DefaultCacheManager().getFileFromCache(resolvedUrl) ??
                await DefaultCacheManager().getFileFromCache(rawUrl);
            cachedFile = info?.file;
          } catch (_) {}
        }

        if (cachedFile != null && cachedFile.existsSync()) {
          final canonical = p.canonicalize(cachedFile.path);
          final seen = seenChatFiles.putIfAbsent(msg.chatId, () => <String>{});
          if (seen.add(canonical)) {
            try {
              final len = cachedFile.lengthSync();
              if (len > 0) {
                byChatSize[msg.chatId] = (byChatSize[msg.chatId] ?? 0) + len;
                byChatCount[msg.chatId] = (byChatCount[msg.chatId] ?? 0) + 1;
              }
            } catch (_) {}
          }
        }
      }

      final result = <ChatCacheInfo>[];
      for (final entry in byChatSize.entries) {
        if (entry.value <= 0) continue;
        result.add(ChatCacheInfo(
          chatId: entry.key,
          chatName: chatNames[entry.key] ?? 'Чат',
          sizeBytes: entry.value,
          fileCount: byChatCount[entry.key] ?? 1,
        ));
      }
      result.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      return result;
    } catch (e) {
      debugPrint('CacheService: getLocalChatCacheStats error: $e');
      return <ChatCacheInfo>[];
    }
  }

  /// Clear local cached media files belonging to a specific chat, returning freed bytes.
  /// Preserves messages and cloud media in MinIO so files can be re-downloaded on demand.
  Future<int> clearChatCache(String chatId) async {
    if (kIsWeb || chatId.isEmpty) return 0;
    var freedBytes = 0;
    try {
      final db = AppDatabase();
      final messages = await db.getMessagesWithFiles(chatId: chatId);
      final processedUrls = <String>{};

      for (final msg in messages) {
        final rawUrl = msg.fileUrl;
        if (rawUrl == null || rawUrl.isEmpty) continue;
        if (!processedUrls.add(rawUrl)) continue;

        freedBytes += await MediaCacheManager.instance.deleteMedia(rawUrl);

        try {
          final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
          final cachedInfo = await DefaultCacheManager().getFileFromCache(resolvedUrl);
          if (cachedInfo != null && await cachedInfo.file.exists()) {
            freedBytes += await cachedInfo.file.length();
          }
          await DefaultCacheManager().removeFile(resolvedUrl);
          if (resolvedUrl != rawUrl) {
            await DefaultCacheManager().removeFile(rawUrl);
          }
        } catch (_) {}
      }

      try {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      } catch (_) {}
    } catch (e) {
      debugPrint('CacheService: clearChatCache error: $e');
    }
    return freedBytes;
  }

  /// Clear local device cache by selective categories.
  /// Does NOT touch server cloud storage or chat messages.
  Future<int> clearCache({
    bool photos = true,
    bool videos = true,
    bool audio = true,
    bool files = true,
    bool other = true,
  }) async {
    var freedBytes = 0;

    // Clear memory caches (Flutter ImageCache and MediaCacheManager memory state)
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    MediaCacheManager.instance.clearMemoryCache();

    // 1. Clear DefaultCacheManager if photos are selected
    if (photos) {
      try {
        await DefaultCacheManager().emptyCache();
      } catch (e) {
        debugPrint('CacheService: DefaultCacheManager.emptyCache error: $e');
      }
    }

    // 2. Clear individual files from temp/cache directories
    final diskFiles = await _collectCacheFiles();

    for (final file in diskFiles) {
      final category = categorizeFile(file.path);
      final shouldDelete = (category == 'photos' && photos) ||
          (category == 'videos' && videos) ||
          (category == 'audio' && audio) ||
          (category == 'files' && files) ||
          (category == 'other' && other);

      if (shouldDelete) {
        try {
          final size = file.lengthSync();
          file.deleteSync();
          freedBytes += size;
        } catch (_) {
          // File may be locked or already deleted
        }
      }
    }

    if (other) {
      EmojiEffectCacheService.instance.clearMemoryCache();
    }

    if (photos && videos && audio && files && other) {
      await MediaCacheManager.instance.clearDiskCache();
    }

    return freedBytes;
  }

  static bool _isStickerOrEmojiPath(String filePath) {
    final lower = filePath.toLowerCase();
    return lower.contains('emoji_effects') ||
        lower.contains('animated_emojis') ||
        lower.contains('static_emojis') ||
        lower.contains('dice_cache');
  }

  static bool _isBrowserCachePath(String filePath) {
    final lower = filePath.toLowerCase();
    return lower.contains('webview') ||
        lower.contains('org.chromium') ||
        lower.contains('ebwebview') ||
        lower.contains('httpcache');
  }

  static Map<String, dynamic> _scanExtendedSync(List<String> dirPaths) {
    var photosBytes = 0;
    var photosCount = 0;
    var videosBytes = 0;
    var videosCount = 0;
    var audioBytes = 0;
    var audioCount = 0;
    var filesBytes = 0;
    var filesCount = 0;
    var otherBytes = 0;
    var otherCount = 0;
    var stickerEmojiBytes = 0;
    var browserCacheBytes = 0;

    final rawFiles = <Map<String, dynamic>>[];
    final filePaths = _collectCacheFilePathsSync(dirPaths);

    for (final filePath in filePaths) {
      try {
        final f = File(filePath);
        final stat = f.statSync();
        final len = stat.size;
        if (len <= 0) continue;

        final category = categorizeFile(filePath);
        switch (category) {
          case 'photos':
            photosBytes += len;
            photosCount++;
            break;
          case 'videos':
            videosBytes += len;
            videosCount++;
            break;
          case 'audio':
            audioBytes += len;
            audioCount++;
            break;
          case 'files':
            filesBytes += len;
            filesCount++;
            break;
          default:
            otherBytes += len;
            otherCount++;
            break;
        }
        if (_isStickerOrEmojiPath(filePath)) {
          stickerEmojiBytes += len;
        }
        if (_isBrowserCachePath(filePath)) {
          browserCacheBytes += len;
        }
        rawFiles.add({
          'path': filePath,
          'name': p.basename(filePath),
          'cat': category,
          'size': len,
          'mtime': stat.modified.millisecondsSinceEpoch,
        });
      } catch (_) {}
    }

    rawFiles.sort((a, b) => (b['size'] as int).compareTo(a['size'] as int));

    return {
      'photosBytes': photosBytes,
      'photosCount': photosCount,
      'videosBytes': videosBytes,
      'videosCount': videosCount,
      'audioBytes': audioBytes,
      'audioCount': audioCount,
      'filesBytes': filesBytes,
      'filesCount': filesCount,
      'otherBytes': otherBytes,
      'otherCount': otherCount,
      'stickerEmojiBytes': stickerEmojiBytes,
      'browserCacheBytes': browserCacheBytes,
      'files': rawFiles,
    };
  }

  /// Collects full local cache stats, SQLite DB size, browser/sticker sub-sizes,
  /// and sorted cached file entries inside a background isolate.
  Future<ExtendedStorageStats> getExtendedStorageStats() async {
    if (kIsWeb) return ExtendedStorageStats.empty();

    final dirs = await _getCacheDirectories();
    final dirPaths = dirs.map((d) => d.path).toList();
    final dbSizeFuture = AppDatabase().getDatabaseSizeBytes();

    if (dirPaths.isEmpty) {
      return ExtendedStorageStats(
        breakdown: CacheBreakdown.empty(),
        databaseBytes: await dbSizeFuture,
      );
    }

    final raw = await Isolate.run(() => _scanExtendedSync(dirPaths));
    final photosBytes = raw['photosBytes'] as int? ?? 0;
    final videosBytes = raw['videosBytes'] as int? ?? 0;
    final audioBytes = raw['audioBytes'] as int? ?? 0;
    final filesBytes = raw['filesBytes'] as int? ?? 0;
    final otherBytes = raw['otherBytes'] as int? ?? 0;
    final total =
        photosBytes + videosBytes + audioBytes + filesBytes + otherBytes;

    final rawFiles = (raw['files'] as List<dynamic>? ?? const []);
    final entries = <CachedFileEntry>[
      for (final item in rawFiles)
        if (item is Map)
          CachedFileEntry(
            path: item['path'] as String,
            fileName: item['name'] as String,
            category: item['cat'] as String,
            sizeBytes: item['size'] as int,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(
              item['mtime'] as int,
            ),
          ),
    ];

    final dbBytes = await dbSizeFuture;
    return ExtendedStorageStats(
      breakdown: CacheBreakdown(
        totalBytes: total,
        photos: CacheCategoryInfo(
          key: 'photos',
          sizeBytes: photosBytes,
          fileCount: raw['photosCount'] as int? ?? 0,
        ),
        videos: CacheCategoryInfo(
          key: 'videos',
          sizeBytes: videosBytes,
          fileCount: raw['videosCount'] as int? ?? 0,
        ),
        audio: CacheCategoryInfo(
          key: 'audio',
          sizeBytes: audioBytes,
          fileCount: raw['audioCount'] as int? ?? 0,
        ),
        files: CacheCategoryInfo(
          key: 'files',
          sizeBytes: filesBytes,
          fileCount: raw['filesCount'] as int? ?? 0,
        ),
        other: CacheCategoryInfo(
          key: 'other',
          sizeBytes: otherBytes,
          fileCount: raw['otherCount'] as int? ?? 0,
        ),
      ),
      stickerEmojiBytes: raw['stickerEmojiBytes'] as int? ?? 0,
      browserCacheBytes: raw['browserCacheBytes'] as int? ?? 0,
      databaseBytes: dbBytes,
      allFiles: entries,
    );
  }

  /// Resolves a map of canonical file path -> `(chatId, chatType, chatName)`
  /// from local Drift messages so per-chat stats and TTL rules map cleanly.
  Future<Map<String, ({String chatId, String chatType, String chatName})>>
      _buildFileToChatIndex() async {
    final index = <String, ({String chatId, String chatType, String chatName})>{};
    if (kIsWeb) return index;
    try {
      final db = AppDatabase();
      final chats = await db.getChats();
      final chatMeta = <String, ({String type, String name})>{};
      for (final c in chats) {
        final name = c.chatType == 'saved'
            ? (c.name.isNotEmpty ? c.name : 'Избранное')
            : (c.name.isNotEmpty ? c.name : 'Чат');
        chatMeta[c.chatId] = (type: c.chatType, name: name);
      }

      final messages = await db.getMessagesWithFiles();
      for (final msg in messages) {
        final rawUrl = msg.fileUrl;
        if (rawUrl == null || rawUrl.isEmpty) continue;
        final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
        File? cachedFile =
            await MediaCacheManager.instance.getCachedFile(rawUrl) ??
                await MediaCacheManager.instance.getCachedFile(resolvedUrl);
        if (cachedFile == null &&
            (msg.messageType == 'image' || msg.messageType == 'sticker')) {
          try {
            final info =
                await DefaultCacheManager().getFileFromCache(resolvedUrl) ??
                    await DefaultCacheManager().getFileFromCache(rawUrl);
            cachedFile = info?.file;
          } catch (_) {}
        }
        if (cachedFile != null && cachedFile.existsSync()) {
          final canonical = p.canonicalize(cachedFile.path);
          final meta = chatMeta[msg.chatId] ?? (type: 'private', name: 'Чат');
          index.putIfAbsent(
            canonical,
            () => (chatId: msg.chatId, chatType: meta.type, chatName: meta.name),
          );
        }
      }
    } catch (e) {
      debugPrint('CacheService: _buildFileToChatIndex error: $e');
    }
    return index;
  }

  /// Per-chat local cache breakdown across all 5 categories.
  Future<List<ChatCacheDetail>> getDetailedChatCacheStats() async {
    if (kIsWeb) return const <ChatCacheDetail>[];
    try {
      final db = AppDatabase();
      final chats = await db.getChats();
      final chatMeta = <String, ({String type, String name})>{};
      for (final c in chats) {
        final name = c.chatType == 'saved'
            ? (c.name.isNotEmpty ? c.name : 'Избранное')
            : (c.name.isNotEmpty ? c.name : 'Чат');
        chatMeta[c.chatId] = (type: c.chatType, name: name);
      }

      final messages = await db.getMessagesWithFiles();
      final seenChatFiles = <String, Set<String>>{};
      final acc = <String, Map<String, int>>{};

      for (final msg in messages) {
        final rawUrl = msg.fileUrl;
        if (rawUrl == null || rawUrl.isEmpty) continue;
        final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
        File? cachedFile =
            await MediaCacheManager.instance.getCachedFile(rawUrl) ??
                await MediaCacheManager.instance.getCachedFile(resolvedUrl);
        if (cachedFile == null &&
            (msg.messageType == 'image' || msg.messageType == 'sticker')) {
          try {
            final info =
                await DefaultCacheManager().getFileFromCache(resolvedUrl) ??
                    await DefaultCacheManager().getFileFromCache(rawUrl);
            cachedFile = info?.file;
          } catch (_) {}
        }
        if (cachedFile == null || !cachedFile.existsSync()) continue;
        final canonical = p.canonicalize(cachedFile.path);
        final seen = seenChatFiles.putIfAbsent(msg.chatId, () => <String>{});
        if (!seen.add(canonical)) continue;

        int len = 0;
        try {
          len = cachedFile.lengthSync();
        } catch (_) {}
        if (len <= 0) continue;

        final cat = _categoryForMessageTypeOrPath(msg.messageType, canonical);
        final bucket = acc.putIfAbsent(
          msg.chatId,
          () => {
            'total': 0,
            'count': 0,
            'photosB': 0,
            'photosC': 0,
            'videosB': 0,
            'videosC': 0,
            'audioB': 0,
            'audioC': 0,
            'filesB': 0,
            'filesC': 0,
            'otherB': 0,
            'otherC': 0,
          },
        );
        bucket['total'] = bucket['total']! + len;
        bucket['count'] = bucket['count']! + 1;
        bucket['${cat}B'] = bucket['${cat}B']! + len;
        bucket['${cat}C'] = bucket['${cat}C']! + 1;
      }

      final result = <ChatCacheDetail>[];
      for (final entry in acc.entries) {
        final b = entry.value;
        if ((b['total'] ?? 0) <= 0) continue;
        final meta = chatMeta[entry.key] ?? (type: 'private', name: 'Чат');
        result.add(
          ChatCacheDetail(
            chatId: entry.key,
            chatName: meta.name,
            chatType: meta.type,
            totalBytes: b['total']!,
            fileCount: b['count']!,
            photosBytes: b['photosB']!,
            photosCount: b['photosC']!,
            videosBytes: b['videosB']!,
            videosCount: b['videosC']!,
            audioBytes: b['audioB']!,
            audioCount: b['audioC']!,
            filesBytes: b['filesB']!,
            filesCount: b['filesC']!,
            otherBytes: b['otherB']!,
            otherCount: b['otherC']!,
          ),
        );
      }
      result.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
      return result;
    } catch (e) {
      debugPrint('CacheService: getDetailedChatCacheStats error: $e');
      return const <ChatCacheDetail>[];
    }
  }

  static String _categoryForMessageTypeOrPath(String messageType, String path) {
    switch (messageType.toLowerCase()) {
      case 'image':
      case 'photo':
      case 'gif':
        return 'photos';
      case 'video':
      case 'video_note':
        return 'videos';
      case 'voice':
      case 'audio':
        return 'audio';
      case 'file':
      case 'document':
        return 'files';
      case 'sticker':
        return 'other';
      default:
        return categorizeFile(path);
    }
  }

  /// Selectively clears chosen media categories cached for a specific [chatId].
  Future<int> clearChatCacheCategories(
    String chatId, {
    bool photos = true,
    bool videos = true,
    bool audio = true,
    bool files = true,
    bool other = true,
  }) async {
    if (kIsWeb || chatId.isEmpty) return 0;
    if (photos && videos && audio && files && other) {
      return clearChatCache(chatId);
    }
    var freedBytes = 0;
    try {
      final db = AppDatabase();
      final messages = await db.getMessagesWithFiles(chatId: chatId);
      final processedUrls = <String>{};

      for (final msg in messages) {
        final rawUrl = msg.fileUrl;
        if (rawUrl == null || rawUrl.isEmpty) continue;
        if (!processedUrls.add(rawUrl)) continue;

        final cat = _categoryForMessageTypeOrPath(msg.messageType, rawUrl);
        final shouldClear = (cat == 'photos' && photos) ||
            (cat == 'videos' && videos) ||
            (cat == 'audio' && audio) ||
            (cat == 'files' && files) ||
            (cat == 'other' && other);
        if (!shouldClear) continue;

        freedBytes += await MediaCacheManager.instance.deleteMedia(rawUrl);
        try {
          final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
          final cachedInfo =
              await DefaultCacheManager().getFileFromCache(resolvedUrl);
          if (cachedInfo != null && await cachedInfo.file.exists()) {
            freedBytes += await cachedInfo.file.length();
          }
          await DefaultCacheManager().removeFile(resolvedUrl);
          if (resolvedUrl != rawUrl) {
            await DefaultCacheManager().removeFile(rawUrl);
          }
        } catch (_) {}
      }
      if (photos) {
        try {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('CacheService: clearChatCacheCategories error: $e');
    }
    return freedBytes;
  }

  static List<Map<String, dynamic>> _findDuplicatesSync(
    List<Map<String, dynamic>> entries,
  ) {
    // Phase 1: group by exact byte size (> 4 KB) so we only hash real collisions.
    final bySize = <int, List<Map<String, dynamic>>>{};
    for (final e in entries) {
      final size = e['size'] as int;
      if (size < 4096) continue;
      final path = e['path'] as String;
      if (_isStickerOrEmojiPath(path) || _isBrowserCachePath(path)) continue;
      bySize.putIfAbsent(size, () => []).add(e);
    }

    final result = <Map<String, dynamic>>[];
    for (final group in bySize.values) {
      if (group.length < 2) continue;
      final byHash = <String, List<Map<String, dynamic>>>{};
      for (final item in group) {
        final filePath = item['path'] as String;
        try {
          final bytes = File(filePath).readAsBytesSync();
          final digest = sha256.convert(bytes).toString();
          byHash.putIfAbsent(digest, () => []).add(item);
        } catch (_) {}
      }
      for (final hEntry in byHash.entries) {
        final dupList = hEntry.value;
        if (dupList.length < 2) continue;
        // Keep the most recently modified copy, mark older copies as duplicates
        dupList.sort((a, b) => (b['mtime'] as int).compareTo(a['mtime'] as int));
        result.add({
          'hash': hEntry.key,
          'size': dupList.first['size'] as int,
          'keep': dupList.first['path'] as String,
          'dups': [
            for (int i = 1; i < dupList.length; i++) dupList[i]['path'] as String,
          ],
        });
      }
    }
    return result;
  }

  /// Analyzes local cache for safe one-tap Smart Cleanup items:
  /// stale files (>30 days outside [protectedChatIds]), byte-identical
  /// duplicates (SHA-256), stale APK installers (>24h), sticker/emoji cache,
  /// and in-app browser cache.
  Future<SmartCleanupPlan> analyzeSmartCleanup({
    Set<String> protectedChatIds = const <String>{},
    Duration staleAge = const Duration(days: 30),
    ExtendedStorageStats? preloadedStats,
    List<String>? dirPathsOverride,
  }) async {
    if (kIsWeb) return SmartCleanupPlan.empty();

    ExtendedStorageStats stats;
    if (dirPathsOverride != null) {
      final raw = await Isolate.run(() => _scanExtendedSync(dirPathsOverride));
      final rawFiles = (raw['files'] as List<dynamic>? ?? const []);
      stats = ExtendedStorageStats(
        breakdown: CacheBreakdown.empty(),
        stickerEmojiBytes: raw['stickerEmojiBytes'] as int? ?? 0,
        browserCacheBytes: raw['browserCacheBytes'] as int? ?? 0,
        allFiles: [
          for (final item in rawFiles)
            if (item is Map)
              CachedFileEntry(
                path: item['path'] as String,
                fileName: item['name'] as String,
                category: item['cat'] as String,
                sizeBytes: item['size'] as int,
                modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                  item['mtime'] as int,
                ),
              ),
        ],
      );
    } else {
      stats = preloadedStats ?? await getExtendedStorageStats();
    }

    final fileToChat = dirPathsOverride != null
        ? const <String, ({String chatId, String chatType, String chatName})>{}
        : await _buildFileToChatIndex();

    final now = DateTime.now();
    final staleCutoff = now.subtract(staleAge);
    final apkCutoff = now.subtract(const Duration(hours: 24));

    final staleFiles = <CachedFileEntry>[];
    var staleBytes = 0;
    final staleApks = <CachedFileEntry>[];
    var staleApksBytes = 0;
    final dupCandidates = <Map<String, dynamic>>[];

    for (final entry in stats.allFiles) {
      final canonical = p.canonicalize(entry.path);
      final chatInfo = fileToChat[canonical];
      final effectiveChatId = chatInfo?.chatId ?? entry.chatId;
      final isProtected =
          effectiveChatId != null && protectedChatIds.contains(effectiveChatId);
      final baseLower = entry.fileName.toLowerCase();

      if (baseLower.endsWith('.apk') && entry.modifiedAt.isBefore(apkCutoff)) {
        staleApks.add(entry);
        staleApksBytes += entry.sizeBytes;
        continue;
      }

      if (_isStickerOrEmojiPath(entry.path) || _isBrowserCachePath(entry.path)) {
        continue;
      }

      if (!isProtected && entry.modifiedAt.isBefore(staleCutoff)) {
        staleFiles.add(
          chatInfo != null
              ? entry.withChat(chatInfo.chatId, chatInfo.chatName)
              : entry,
        );
        staleBytes += entry.sizeBytes;
      }

      if (!isProtected) {
        dupCandidates.add({
          'path': entry.path,
          'size': entry.sizeBytes,
          'mtime': entry.modifiedAt.millisecondsSinceEpoch,
        });
      }
    }

    final rawDupGroups = dupCandidates.length >= 2
        ? await Isolate.run(() => _findDuplicatesSync(dupCandidates))
        : const <Map<String, dynamic>>[];

    final stalePathSet = staleFiles.map((e) => p.canonicalize(e.path)).toSet();
    final duplicateGroups = <DuplicateGroup>[];
    var duplicateBytes = 0;

    for (final rawGroup in rawDupGroups) {
      final size = rawGroup['size'] as int;
      final keep = rawGroup['keep'] as String;
      // Avoid double-counting files already counted in staleFiles
      final dups = (rawGroup['dups'] as List<dynamic>)
          .cast<String>()
          .where((dp) => !stalePathSet.contains(p.canonicalize(dp)))
          .toList();
      if (dups.isEmpty) continue;
      final grp = DuplicateGroup(
        hash: rawGroup['hash'] as String,
        sizeBytes: size,
        keepPath: keep,
        duplicatePaths: dups,
      );
      duplicateGroups.add(grp);
      duplicateBytes += grp.reclaimableBytes;
    }

    return SmartCleanupPlan(
      staleFiles: staleFiles,
      staleBytes: staleBytes,
      duplicateGroups: duplicateGroups,
      duplicateBytes: duplicateBytes,
      staleApks: staleApks,
      staleApksBytes: staleApksBytes,
      stickerEmojiBytes: stats.stickerEmojiBytes,
      browserCacheBytes: stats.browserCacheBytes,
    );
  }

  /// Executes selected sections of a [SmartCleanupPlan] and returns freed bytes.
  Future<int> executeSmartCleanup({
    required SmartCleanupPlan plan,
    bool clearStale = true,
    bool clearDuplicates = true,
    bool clearApks = true,
    bool clearStickers = true,
    bool clearBrowser = true,
  }) async {
    if (kIsWeb) return 0;
    final pathsToDelete = <String>{};

    if (clearStale) {
      for (final f in plan.staleFiles) {
        pathsToDelete.add(f.path);
      }
    }
    if (clearDuplicates) {
      for (final g in plan.duplicateGroups) {
        pathsToDelete.addAll(g.duplicatePaths);
      }
    }
    if (clearApks) {
      for (final f in plan.staleApks) {
        pathsToDelete.add(f.path);
      }
    }

    var freed = await deleteSpecificFiles(pathsToDelete.toList());

    if (clearStickers && plan.stickerEmojiBytes > 0) {
      final diskFiles = await _collectCacheFiles();
      for (final file in diskFiles) {
        if (_isStickerOrEmojiPath(file.path)) {
          try {
            final len = file.lengthSync();
            file.deleteSync();
            freed += len;
          } catch (_) {}
        }
      }
      EmojiEffectCacheService.instance.clearMemoryCache();
    }

    if (clearBrowser) {
      final diskFiles = await _collectCacheFiles();
      for (final file in diskFiles) {
        if (_isBrowserCachePath(file.path)) {
          try {
            final len = file.lengthSync();
            file.deleteSync();
            freed += len;
          } catch (_) {}
        }
      }
      try {
        await BrowserDataService.instance.clearHistoryAndCookies(
          clearHistory: false,
          clearCookiesAndSiteData: true,
        );
      } catch (_) {}
    }

    if (freed > 0) {
      MediaCacheManager.instance.clearMemoryCache();
    }
    return freed;
  }

  /// Deletes specific cached files by absolute path and returns total freed bytes.
  Future<int> deleteSpecificFiles(List<String> paths) async {
    if (kIsWeb || paths.isEmpty) return 0;
    var freed = 0;
    for (final rawPath in paths) {
      try {
        final f = File(rawPath);
        if (f.existsSync()) {
          final len = f.lengthSync();
          f.deleteSync();
          freed += len;
        }
      } catch (_) {}
    }
    if (freed > 0) {
      MediaCacheManager.instance.clearMemoryCache();
      try {
        PaintingBinding.instance.imageCache.clear();
      } catch (_) {}
    }
    return freed;
  }

  /// Cleans up permanent files and SharedPreferences keys scoped to a specific [userId] on logout.
  Future<void> clearUserPermanentData(String userId) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final localWallpaperPath = prefs.getString('${userId}_chat_wallpaper_path');
      await prefs.remove('instant_profile_user_v1_$userId');
      await prefs.remove('local_avatar_history_$userId');
      await prefs.remove('pending_avatars_$userId');
      await prefs.remove('${userId}_chat_wallpaper_path');
      await prefs.remove('${userId}_chat_wallpaper_url');
      await prefs.remove('${userId}_cached_custom_themes');
      await prefs.remove('${userId}_theme_overrides');
      await prefs.remove('chat_drafts_v2_$userId');
      await ContactsService.clearCache(clearDisk: true, userId: userId);

      if (!kIsWeb) {
        if (localWallpaperPath != null &&
            localWallpaperPath.isNotEmpty &&
            localWallpaperPath.contains('/wallpapers/')) {
          try {
            final wf = File(localWallpaperPath);
            if (await wf.exists()) await wf.delete();
          } catch (_) {}
        }

        final docDir = await getApplicationDocumentsDirectory();
        final avatarsDir = Directory(p.join(docDir.path, 'avatars'));
        if (await avatarsDir.exists()) {
          await for (final entity in avatarsDir.list()) {
            if (entity is File && p.basename(entity.path).startsWith('avatar_${userId}_')) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      }
    } catch (e) {
      debugPrint('CacheService: clearUserPermanentData error: $e');
    }
  }

  /// Deletes all permanent user asset directories (avatars, wallpapers, imported_wallpapers, legacy media)
  /// when all accounts are logged out or when the user performs a full data reset.
  Future<void> clearAllPermanentUserDirs() async {
    if (kIsWeb) return;
    try {
      final docDir = await getApplicationDocumentsDirectory();
      for (final folder in ['avatars', 'wallpapers', 'imported_wallpapers', 'theaver_media']) {
        try {
          final d = Directory(p.join(docDir.path, folder));
          if (await d.exists()) {
            await d.delete(recursive: true);
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('CacheService: clearAllPermanentUserDirs error: $e');
    }
  }

  static Duration? _durationForKeepPeriod(String period) {
    return switch (period) {
      '1day' => const Duration(days: 1),
      '3days' => const Duration(days: 3),
      '1week' => const Duration(days: 7),
      '1month' => const Duration(days: 30),
      _ => null, // 'forever' or unsupported
    };
  }

  /// Execute automatic cache cleanup based on per-chat-type Keep Media periods,
  /// per-chat exceptions, and Max Cache Size limit.
  /// Safe to invoke on app start and in background.
  Future<int> runAutoCleanup({
    String keepMediaPeriod = 'forever',
    int maxCacheSizeBytes = 0,
    String? keepPrivateChats,
    String? keepGroups,
    String? keepChannels,
    Map<String, String> keepExceptions = const <String, String>{},
  }) async {
    if (kIsWeb) return 0;
    var freedBytes = 0;

    final bool hasGranularRules = keepPrivateChats != null ||
        keepGroups != null ||
        keepChannels != null ||
        keepExceptions.isNotEmpty;

    final fileToChat = hasGranularRules
        ? await _buildFileToChatIndex()
        : const <String, ({String chatId, String chatType, String chatName})>{};

    final files = await _collectCacheFiles();
    final now = DateTime.now();
    final apkStaleCutoff = now.subtract(const Duration(hours: 24));
    final apkActiveCutoff = now.subtract(const Duration(hours: 1));

    // 0. Always clean up stale APK update installers older than 24 hours
    for (final file in List<File>.from(files)) {
      final base = p.basename(file.path).toLowerCase();
      if (base.endsWith('.apk')) {
        try {
          final stat = file.statSync();
          if (stat.modified.isBefore(apkStaleCutoff)) {
            final size = stat.size;
            file.deleteSync();
            files.remove(file);
            freedBytes += size;
          }
        } catch (_) {}
      }
    }

    // 1. Age-based eviction honoring per-chat exceptions and per-chat-type TTLs
    final protectedPaths = <String>{};
    for (final file in List<File>.from(files)) {
      final canonical = p.canonicalize(file.path);
      final chatInfo = fileToChat[canonical];
      String effectivePeriod = keepMediaPeriod;

      if (chatInfo != null) {
        final ex = keepExceptions[chatInfo.chatId];
        if (ex != null) {
          effectivePeriod = ex;
          if (ex == 'forever') {
            protectedPaths.add(canonical);
          }
        } else if (hasGranularRules) {
          switch (chatInfo.chatType) {
            case 'group':
            case 'supergroup':
              effectivePeriod = keepGroups ?? keepMediaPeriod;
              break;
            case 'channel':
              effectivePeriod = keepChannels ?? keepMediaPeriod;
              break;
            default:
              effectivePeriod = keepPrivateChats ?? keepMediaPeriod;
              break;
          }
        }
      } else if (hasGranularRules && keepPrivateChats != null) {
        effectivePeriod = keepPrivateChats;
      }

      final maxAge = _durationForKeepPeriod(effectivePeriod);
      if (maxAge == null) continue;
      final cutoff = now.subtract(maxAge);
      try {
        final stat = file.statSync();
        if (stat.modified.isBefore(cutoff)) {
          final size = stat.size;
          file.deleteSync();
          files.remove(file);
          freedBytes += size;
        }
      } catch (_) {}
    }

    // 2. Size-based LRU eviction if maxCacheSizeBytes > 0 (respects 'forever' exceptions)
    if (maxCacheSizeBytes > 0) {
      var currentTotal = 0;
      final fileEntries = <({File file, DateTime modified, int size})>[];

      for (final file in files) {
        try {
          final canonical = p.canonicalize(file.path);
          final base = p.basename(file.path).toLowerCase();
          final stat = file.statSync();
          if (base.endsWith('.apk') &&
              stat.modified.isAfter(apkActiveCutoff)) {
            continue;
          }
          currentTotal += stat.size;
          if (!protectedPaths.contains(canonical)) {
            fileEntries.add((file: file, modified: stat.modified, size: stat.size));
          }
        } catch (_) {}
      }

      if (currentTotal > maxCacheSizeBytes) {
        fileEntries.sort((a, b) => a.modified.compareTo(b.modified));

        for (final entry in fileEntries) {
          if (currentTotal <= maxCacheSizeBytes) break;
          try {
            entry.file.deleteSync();
            currentTotal -= entry.size;
            freedBytes += entry.size;
          } catch (_) {}
        }
      }
    }

    if (freedBytes > 0) {
      MediaCacheManager.instance.clearMemoryCache();
    }

    return freedBytes;
  }

  static const String keyKeepMedia = 'storage_keep_media';
  static const String keyMaxCacheSize = 'storage_max_cache_size';

  static String _scopedPrefKey(String baseKey) {
    final uid = AccountManager().currentAccount?.userId;
    if (uid != null && uid.isNotEmpty) {
      return 'user_${uid}_$baseKey';
    }
    return baseKey;
  }

  /// Get configured keep media period ('3days', '1week', '1month', 'forever')
  Future<String> getKeepMediaPeriod() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_scopedPrefKey(keyKeepMedia)) ??
          prefs.getString(keyKeepMedia) ??
          'forever';
    } catch (_) {
      return 'forever';
    }
  }

  /// Set keep media period and optionally run auto-cleanup
  Future<void> setKeepMediaPeriod(String value, {bool runCleanup = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scopedPrefKey(keyKeepMedia), value);
      if (runCleanup) {
        final maxSizeBytes = await getMaxCacheSize();
        await runAutoCleanup(
          keepMediaPeriod: value,
          maxCacheSizeBytes: maxSizeBytes,
        );
      }
    } catch (e) {
      debugPrint('CacheService: setKeepMediaPeriod error: $e');
    }
  }

  /// Get configured max cache size in bytes (0 = no limit)
  Future<int> getMaxCacheSize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_scopedPrefKey(keyMaxCacheSize)) ??
          prefs.getInt(keyMaxCacheSize) ??
          0;
    } catch (_) {
      return 0;
    }
  }

  /// Set max cache size in bytes and optionally run auto-cleanup
  Future<void> setMaxCacheSize(int bytes, {bool runCleanup = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_scopedPrefKey(keyMaxCacheSize), bytes);
      if (runCleanup) {
        final period = await getKeepMediaPeriod();
        await runAutoCleanup(keepMediaPeriod: period, maxCacheSizeBytes: bytes);
      }
    } catch (e) {
      debugPrint('CacheService: setMaxCacheSize error: $e');
    }
  }

  /// Initialize cache service and run background auto-cleanup
  Future<void> init() async {
    try {
      final local = SettingsService().storageSettings;
      final legacyPeriod = await getKeepMediaPeriod();
      final legacyMaxSize = await getMaxCacheSize();
      final effectiveMaxSize =
          local.maxCacheSizeBytes > 0 ? local.maxCacheSizeBytes : legacyMaxSize;
      await runAutoCleanup(
        keepMediaPeriod: legacyPeriod,
        maxCacheSizeBytes: effectiveMaxSize,
        keepPrivateChats: local.keepPrivateChats,
        keepGroups: local.keepGroups,
        keepChannels: local.keepChannels,
        keepExceptions: local.keepExceptions,
      );
    } catch (e) {
      debugPrint('CacheService: init error: $e');
    }
  }
}
