import 'dart:convert';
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
import 'sticker_service.dart';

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

/// Metadata for a single cached file on disk (used in Large/Media/Docs & per-chat tabs).
class CachedFileEntry {
  final String path;
  final String fileName;
  final String category; // photos | videos | audio | files | other
  final int sizeBytes;
  final DateTime modifiedAt;
  final String? chatId;
  final String? chatName;
  final String? displayName;
  final String? messageId;
  final String? messageType;
  final String? mediaUrl;
  final String? thumbBase64;
  final int? durationSeconds;
  final String? senderName;
  final bool isThumbnail;

  const CachedFileEntry({
    required this.path,
    required this.fileName,
    required this.category,
    required this.sizeBytes,
    required this.modifiedAt,
    this.chatId,
    this.chatName,
    this.displayName,
    this.messageId,
    this.messageType,
    this.mediaUrl,
    this.thumbBase64,
    this.durationSeconds,
    this.senderName,
    this.isThumbnail = false,
  });

  String get sizeHuman => CacheService.formatBytes(sizeBytes);

  /// Human-friendly name prioritizing original message filename over hashed cache name.
  String get effectiveName {
    final trimmed = displayName?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return fileName;
  }

  CachedFileEntry withChat(String? chatId, String? chatName) => CachedFileEntry(
        path: path,
        fileName: fileName,
        category: category,
        sizeBytes: sizeBytes,
        modifiedAt: modifiedAt,
        chatId: chatId,
        chatName: chatName,
        displayName: displayName,
        messageId: messageId,
        messageType: messageType,
        mediaUrl: mediaUrl,
        thumbBase64: thumbBase64,
        durationSeconds: durationSeconds,
        senderName: senderName,
        isThumbnail: isThumbnail,
      );
}

/// Detailed per-chat local cache breakdown across categories, including
/// the resolved cached [files] for Telegram-style per-chat browsing & cleanup.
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
  final List<CachedFileEntry> files;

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
    this.files = const [],
  });

  String get sizeHuman => CacheService.formatBytes(totalBytes);

  /// Cached files meant for user browsing (omits auxiliary video/media preview
  /// thumbnails and raw internal cache blobs while keeping exact byte totals).
  List<CachedFileEntry> get userVisibleFiles => files
      .where(
        (f) =>
            !f.isThumbnail &&
            !CacheService.isBrowserCachePath(f.path) &&
            !CacheService.isStickerOrEmojiPath(f.path),
      )
      .toList(growable: false);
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

  /// Files suitable for user-facing Large / Media / Docs explorers
  /// (excludes cryptic internal WebView HTTP chunks, sticker/emoji engine blobs,
  /// and auxiliary video preview thumbnails).
  List<CachedFileEntry> get userVisibleFiles => allFiles
      .where(
        (f) =>
            !f.isThumbnail &&
            !CacheService.isAuxiliaryThumbnailPath(f.path) &&
            !CacheService.isBrowserCachePath(f.path) &&
            !CacheService.isStickerOrEmojiPath(f.path),
      )
      .toList(growable: false);

  int get totalWithDbBytes => breakdown.totalBytes + databaseBytes;
}

typedef _FileChatMeta = ({
  String chatId,
  String chatType,
  String chatName,
  String messageType,
  String? displayName,
  String? messageId,
  String? mediaUrl,
  String? thumbBase64,
  int? durationSeconds,
  String? senderName,
  DateTime? timestamp,
  bool isThumbnail,
});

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

  /// True when [filePath] looks like an auxiliary cached video/media poster
  /// thumbnail (e.g. `obj_thumbnails_<id>.jpg`) rather than a user-sent photo.
  static bool isAuxiliaryThumbnailPath(String filePath) {
    final normalized = filePath.replaceAll('\\', '/').toLowerCase();
    final base = p.basename(normalized);
    return base.startsWith('obj_thumbnails_') ||
        base.contains('_thumbnails_') ||
        normalized.contains('/thumbnails/');
  }

  /// Resolves symlinks (e.g. Android `/data/data` vs `/data/user/0`) so identical
  /// physical files/directories are never double-counted.
  static String _resolveCanonicalPathSync(String rawPath, {bool isDirectory = false}) {
    final normalized = p.canonicalize(rawPath);
    try {
      if (isDirectory) {
        final d = Directory(normalized);
        if (d.existsSync()) {
          return p.canonicalize(d.resolveSymbolicLinksSync());
        }
      } else {
        final f = File(normalized);
        if (f.existsSync()) {
          return p.canonicalize(f.resolveSymbolicLinksSync());
        }
      }
    } catch (_) {}
    return normalized;
  }

  /// True for internal OS/engine/metadata files inside cache directories that
  /// should never be counted as clearable user cache or deleted selectively.
  static bool shouldIgnoreCacheFile(String filePath) {
    final lowerPath = filePath.replaceAll('\\', '/').toLowerCase();
    final fileName = p.basename(lowerPath);

    // Protect SQLite databases, WAL, journals, and lock files
    if (fileName.endsWith('.db') ||
        fileName.endsWith('.sqlite') ||
        fileName.endsWith('.db-wal') ||
        fileName.endsWith('.db-shm') ||
        fileName.endsWith('.db-journal') ||
        fileName.endsWith('-journal') ||
        fileName.endsWith('.lock') ||
        fileName.endsWith('.lck')) {
      return true;
    }

    // Protect MediaCacheManager's own extension-alias index and in-flight partials
    if (fileName == 'local_aliases.json' ||
        fileName.endsWith('.tmp') ||
        fileName.endsWith('.seed_tmp')) {
      return true;
    }

    // Ignore OS / GPU driver / runtime shader caches that Android/Flutter
    // immediately recreates on the next frame (prevents phantom residual cache)
    if (fileName.contains('shaders_cache') ||
        fileName.contains('shader_cache') ||
        fileName.contains('renderscript.cache') ||
        fileName.startsWith('profileinstaller') ||
        fileName.startsWith('persisted_installation') ||
        fileName.startsWith('firebase-heartbeat')) {
      return true;
    }

    if (lowerPath.contains('/code_cache/') ||
        lowerPath.contains('/androidx.work/')) {
      return true;
    }

    return false;
  }

  /// True when [filePath] belongs to sticker, animated emoji, or dice caches.
  static bool isStickerOrEmojiPath(String filePath) {
    final lower = filePath.replaceAll('\\', '/').toLowerCase();
    return lower.contains('emoji_effects') ||
        lower.contains('animated_emojis') ||
        lower.contains('static_emojis') ||
        lower.contains('dice_cache') ||
        lower.contains('sticker_lottie_cache') ||
        lower.contains('sticker_raster_cache');
  }

  /// True when [filePath] belongs to the in-app WebView HTTP/GPU/code cache.
  static bool isBrowserCachePath(String filePath) {
    final lower = filePath.replaceAll('\\', '/').toLowerCase();
    return lower.contains('webview') ||
        lower.contains('org.chromium') ||
        lower.contains('ebwebview') ||
        lower.contains('httpcache') ||
        lower.contains('http cache') ||
        lower.contains('/gpucache/') ||
        lower.contains('/code cache/');
  }

  static bool _isPathWithinAny(String canonicalPath, List<String> roots) {
    for (final root in roots) {
      if (canonicalPath == root || p.isWithin(root, canonicalPath)) {
        return true;
      }
    }
    return false;
  }

  /// Categorize file by its extension or path
  static String categorizeFile(String filePath) {
    if (isStickerOrEmojiPath(filePath) || isBrowserCachePath(filePath)) {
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
  /// Resolves symlinks and prunes nested duplicates so no file is counted twice.
  /// Never touches user Documents or Downloads folders on desktop OSes.
  Future<List<Directory>> _getCacheDirectories() async {
    if (kIsWeb) return <Directory>[];
    final canonicalRoots = <String>[];

    void addCandidate(Directory dir, {bool mustExist = false}) {
      try {
        if (mustExist && !dir.existsSync()) return;
        final resolved = _resolveCanonicalPathSync(dir.path, isDirectory: true);
        // Skip if identical to or already contained inside an existing root
        for (final existing in canonicalRoots) {
          if (resolved == existing || p.isWithin(existing, resolved)) {
            return;
          }
        }
        // Remove any previously added roots that are children of this broader root
        canonicalRoots.removeWhere((existing) => p.isWithin(resolved, existing));
        canonicalRoots.add(resolved);
      } catch (_) {}
    }

    Directory? appCacheDir;
    try {
      final tempDir = await getTemporaryDirectory();
      addCandidate(tempDir);
    } catch (e) {
      debugPrint('CacheService: getTemporaryDirectory error: $e');
    }

    try {
      appCacheDir = await getApplicationCacheDirectory();
      addCandidate(appCacheDir);
    } catch (e) {
      debugPrint('CacheService: getApplicationCacheDirectory error: $e');
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final extCacheDirs = await getExternalCacheDirectories();
        if (extCacheDirs != null) {
          for (final d in extCacheDirs) {
            addCandidate(d, mustExist: true);
          }
        }
      } catch (e) {
        debugPrint('CacheService: getExternalCacheDirectories error: $e');
      }

      // Android WebView caches inside `<dataDir>/app_webview/Default/{Cache,Code Cache,GPUCache}`
      // (strictly cache subdirs only — never Cookies, Local Storage, or Databases).
      if (appCacheDir != null) {
        final appDataDir = appCacheDir.parent;
        for (final rel in const [
          'app_webview/Default/Cache',
          'app_webview/Default/Code Cache',
          'app_webview/Default/GPUCache',
        ]) {
          addCandidate(
            Directory(p.join(appDataDir.path, rel)),
            mustExist: true,
          );
        }
      }
    }

    // StickerService disk caches live in ApplicationSupportDirectory
    try {
      final supportDir = await getApplicationSupportDirectory();
      for (final folder in const [
        'sticker_lottie_cache',
        'sticker_raster_cache_v2',
      ]) {
        addCandidate(
          Directory(p.join(supportDir.path, folder)),
          mustExist: true,
        );
      }
    } catch (_) {}

    // Legacy media cache folder from earlier versions (only `theaver_media` subfolder)
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      addCandidate(
        Directory(p.join(docsDir.path, 'theaver_media')),
        mustExist: true,
      );
    } catch (_) {}

    return [for (final root in canonicalRoots) Directory(root)];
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
            if (shouldIgnoreCacheFile(entity.path)) {
              continue;
            }
            final canonicalPath = _resolveCanonicalPathSync(entity.path);
            if (seenFilePaths.add(canonicalPath)) {
              paths.add(canonicalPath);
            }
          }
        }
      } catch (_) {}
    }

    return paths;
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
  /// Delegates to [getExtendedStorageStats] so all callers see identical numbers.
  Future<CacheBreakdown> getCacheStats() async {
    if (kIsWeb) return CacheBreakdown.empty();
    final extended = await getExtendedStorageStats();
    return extended.breakdown;
  }

  /// Extracts optional thumbnail URLs embedded in [mediaPayload] JSON.
  static List<String> _extractMessageMediaUrls(DbMessage msg) {
    final urls = <String>[];
    final primary = msg.fileUrl?.trim();
    if (primary != null && primary.isNotEmpty) {
      urls.add(primary);
    }
    final payload = msg.mediaPayload;
    if (payload != null && payload.isNotEmpty) {
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          for (final key in const ['thumbnail_url', 'thumb_url', 'preview_url']) {
            final val = decoded[key]?.toString().trim();
            if (val != null && val.isNotEmpty && !urls.contains(val)) {
              urls.add(val);
            }
          }
        }
      } catch (_) {}
    }
    return urls;
  }

  /// Resolves a single media URL to an on-disk cached [File] strictly inside
  /// [cacheRoots] so user Gallery / DCIM paths can never inflate chat cache stats.
  Future<File?> _resolveCachedFileInsideRoots(
    String rawUrl,
    String messageType,
    List<String> cacheRoots,
  ) async {
    if (rawUrl.isEmpty || cacheRoots.isEmpty) return null;
    final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;

    Future<File?> acceptIfInCache(File? candidate) async {
      if (candidate == null) return null;
      try {
        if (!candidate.existsSync()) return null;
        if (shouldIgnoreCacheFile(candidate.path)) return null;
        final canonical = _resolveCanonicalPathSync(candidate.path);
        if (_isPathWithinAny(canonical, cacheRoots) && candidate.lengthSync() > 0) {
          return File(canonical);
        }
      } catch (_) {}
      return null;
    }

    // 1. Primary MediaCacheManager cache (`theaver_media`)
    final mediaFile = await acceptIfInCache(
      await MediaCacheManager.instance.getCachedFile(rawUrl) ??
          (resolvedUrl != rawUrl
              ? await MediaCacheManager.instance.getCachedFile(resolvedUrl)
              : null),
    );
    if (mediaFile != null) return mediaFile;

    // 2. StickerService dedicated disk caches (`sticker_lottie_cache`, `sticker_raster_cache_v2`)
    if (messageType.toLowerCase() == 'sticker') {
      final stickerFile = await acceptIfInCache(
        await StickerService.instance.getCachedStickerDiskFile(rawUrl) ??
            (resolvedUrl != rawUrl
                ? await StickerService.instance.getCachedStickerDiskFile(resolvedUrl)
                : null),
      );
      if (stickerFile != null) return stickerFile;
    }

    // 3. DefaultCacheManager (`CachedNetworkImage` / `libCachedImageData`)
    // Always check `AppConfig.cacheKeyForUrl(resolvedUrl)` first since presigned
    // S3/SeaweedFS query params are stripped when saving cache keys!
    try {
      final stableKey = AppConfig.cacheKeyForUrl(resolvedUrl);
      final keysToTry = <String>{
        if (stableKey != null && stableKey.isNotEmpty) stableKey,
        resolvedUrl,
        rawUrl,
      };
      for (final k in keysToTry) {
        final info = await DefaultCacheManager().getFileFromCache(k);
        final accepted = await acceptIfInCache(info?.file);
        if (accepted != null) return accepted;
      }
    } catch (_) {}

    return null;
  }

  /// Calculate local disk cache breakdown by chat using local SQLite database + disk cache files
  Future<List<ChatCacheInfo>> getLocalChatCacheStats() async {
    final detailed = await getDetailedChatCacheStats();
    return [
      for (final d in detailed)
        ChatCacheInfo(
          chatId: d.chatId,
          chatName: d.chatName,
          sizeBytes: d.totalBytes,
          fileCount: d.fileCount,
        ),
    ];
  }

  /// Clear local cached media files belonging to a specific chat, returning freed bytes.
  /// Preserves messages and cloud media in MinIO so files can be re-downloaded on demand.
  Future<int> clearChatCache(String chatId) async {
    return clearChatCacheCategories(
      chatId,
      photos: true,
      videos: true,
      audio: true,
      files: true,
      other: true,
    );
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
    if (kIsWeb) return 0;
    var freedBytes = 0;

    // Clear memory caches (Flutter ImageCache and MediaCacheManager memory state)
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    MediaCacheManager.instance.clearMemoryCache(keepMediaDir: true);

    final dirs = await _getCacheDirectories();
    final dirPaths = dirs.map((d) => d.path).toList();
    final fileToChat = (photos && videos && audio && files && other)
        ? const <String, _FileChatMeta>{}
        : await _buildFileToChatIndex(cacheRoots: dirPaths);

    // 1. Collect files BEFORE DefaultCacheManager.emptyCache() so freed bytes
    // from `libCachedImageData` are accurately measured instead of under-reported.
    final diskFiles = await _collectCacheFiles();
    final libCachedBefore = <String, int>{};
    if (photos) {
      for (final file in diskFiles) {
        if (file.path.contains('libCachedImageData')) {
          try {
            final len = file.lengthSync();
            if (len > 0) libCachedBefore[file.path] = len;
          } catch (_) {}
        }
      }
      try {
        await DefaultCacheManager().emptyCache();
      } catch (e) {
        debugPrint('CacheService: DefaultCacheManager.emptyCache error: $e');
      }
      for (final entry in libCachedBefore.entries) {
        try {
          if (!File(entry.key).existsSync()) {
            freedBytes += entry.value;
          }
        } catch (_) {}
      }
    }

    // 2. Delete matching files across all managed cache directories
    for (final file in diskFiles) {
      if (!file.existsSync()) continue;
      final canonical = _resolveCanonicalPathSync(file.path);
      final chatInfo = fileToChat[canonical];
      final category = _resolveEffectiveCategory(canonical, chatInfo?.messageType);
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
      StickerService.instance.clearMemoryMediaCaches();
      try {
        await BrowserDataService.instance.clearHistoryAndCookies(
          clearHistory: false,
          clearCookiesAndSiteData: true,
        );
      } catch (_) {}
    }

    if (photos && videos && audio && files && other) {
      await MediaCacheManager.instance.clearDiskCache();
    } else {
      await MediaCacheManager.instance.pruneStaleAliases();
    }

    return freedBytes;
  }

  static String _resolveEffectiveCategory(String filePath, String? messageType) {
    if (isStickerOrEmojiPath(filePath) || isBrowserCachePath(filePath)) {
      return 'other';
    }
    final byExt = categorizeFile(filePath);
    if (messageType != null && messageType.isNotEmpty) {
      final lowerType = messageType.toLowerCase();
      if (lowerType == 'sticker') return 'other';
      if (byExt == 'other') {
        return _categoryForMessageTypeOrPath(lowerType, filePath);
      }
    }
    return byExt;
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
        if (isStickerOrEmojiPath(filePath)) {
          stickerEmojiBytes += len;
        } else if (isBrowserCachePath(filePath)) {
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
  /// Enriches ambiguous/extensionless files using local SQLite message types so
  /// Donut categories, per-chat stats, and file lists stay 100% consistent.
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

    final scanFuture = Isolate.run(() => _scanExtendedSync(dirPaths));
    final chatIndexFuture = _buildFileToChatIndex(cacheRoots: dirPaths);
    final raw = await scanFuture;
    final fileToChat = await chatIndexFuture;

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

    final rawFiles = (raw['files'] as List<dynamic>? ?? const []);
    final entries = <CachedFileEntry>[];
    for (final item in rawFiles) {
      if (item is! Map) continue;
      final pathStr = item['path'] as String;
      final size = item['size'] as int;
      final chatInfo =
          fileToChat[pathStr] ?? fileToChat[_resolveCanonicalPathSync(pathStr)];
      final effectiveCategory =
          _resolveEffectiveCategory(pathStr, chatInfo?.messageType);

      switch (effectiveCategory) {
        case 'photos':
          photosBytes += size;
          photosCount++;
          break;
        case 'videos':
          videosBytes += size;
          videosCount++;
          break;
        case 'audio':
          audioBytes += size;
          audioCount++;
          break;
        case 'files':
          filesBytes += size;
          filesCount++;
          break;
        default:
          otherBytes += size;
          otherCount++;
          break;
      }

      entries.add(
        CachedFileEntry(
          path: pathStr,
          fileName: item['name'] as String,
          category: effectiveCategory,
          sizeBytes: size,
          modifiedAt: chatInfo?.timestamp ??
              DateTime.fromMillisecondsSinceEpoch(
                item['mtime'] as int,
              ),
          chatId: chatInfo?.chatId,
          chatName: chatInfo?.chatName,
          displayName: chatInfo?.displayName,
          messageId: chatInfo?.messageId,
          messageType: chatInfo?.messageType,
          mediaUrl: chatInfo?.mediaUrl,
          thumbBase64: chatInfo?.thumbBase64,
          durationSeconds: chatInfo?.durationSeconds,
          senderName: chatInfo?.senderName,
          isThumbnail: chatInfo?.isThumbnail ?? isAuxiliaryThumbnailPath(pathStr),
        ),
      );
    }

    final total =
        photosBytes + videosBytes + audioBytes + filesBytes + otherBytes;
    final dbBytes = await dbSizeFuture;
    return ExtendedStorageStats(
      breakdown: CacheBreakdown(
        totalBytes: total,
        photos: CacheCategoryInfo(
          key: 'photos',
          sizeBytes: photosBytes,
          fileCount: photosCount,
        ),
        videos: CacheCategoryInfo(
          key: 'videos',
          sizeBytes: videosBytes,
          fileCount: videosCount,
        ),
        audio: CacheCategoryInfo(
          key: 'audio',
          sizeBytes: audioBytes,
          fileCount: audioCount,
        ),
        files: CacheCategoryInfo(
          key: 'files',
          sizeBytes: filesBytes,
          fileCount: filesCount,
        ),
        other: CacheCategoryInfo(
          key: 'other',
          sizeBytes: otherBytes,
          fileCount: otherCount,
        ),
      ),
      stickerEmojiBytes: raw['stickerEmojiBytes'] as int? ?? 0,
      browserCacheBytes: raw['browserCacheBytes'] as int? ?? 0,
      databaseBytes: dbBytes,
      allFiles: entries,
    );
  }

  static ({
    String? displayName,
    String? thumbBase64,
    int? durationSeconds,
    DateTime? timestamp,
  }) _extractMessageFileMeta(DbMessage msg, {required bool isPrimary}) {
    String? displayName = isPrimary ? msg.fileName?.trim() : null;
    String? thumbBase64;
    int? durationSeconds;
    final payload = msg.mediaPayload;
    if (isPrimary && payload != null && payload.isNotEmpty) {
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          if (displayName == null || displayName.isEmpty) {
            final pName = (decoded['file_name'] ?? decoded['fileName'])
                ?.toString()
                .trim();
            if (pName != null && pName.isNotEmpty) {
              displayName = pName;
            }
          }
          final rawThumb =
              (decoded['thumb_base64'] ?? decoded['thumbBase64'])?.toString().trim();
          if (rawThumb != null && rawThumb.isNotEmpty) {
            thumbBase64 = rawThumb;
          }
          final rawDur = decoded['duration'] ?? decoded['duration_seconds'];
          if (rawDur is num && rawDur > 0) {
            durationSeconds = rawDur.round();
          }
        }
      } catch (_) {}
    }
    DateTime? timestamp;
    if (msg.createdAt.isNotEmpty) {
      timestamp = DateTime.tryParse(msg.createdAt);
    }
    return (
      displayName: (displayName != null && displayName.isNotEmpty)
          ? displayName
          : null,
      thumbBase64: thumbBase64,
      durationSeconds: durationSeconds,
      timestamp: timestamp,
    );
  }

  /// Resolves the best navigation message ID from a Drift message row,
  /// preferring a non-empty [DbMessage.serverId] and falling back to [DbMessage.localId].
  static String? resolveMessageId(DbMessage msg) {
    final srv = msg.serverId?.trim();
    if (srv != null && srv.isNotEmpty) return srv;
    final loc = msg.localId.trim();
    return loc.isNotEmpty ? loc : null;
  }

  static bool _hasConfirmedServerMessageId(String? messageId) {
    final clean = messageId?.trim();
    return clean != null && clean.isNotEmpty && !clean.startsWith('local_');
  }

  /// Resolves a map of canonical file path -> [_FileChatMeta]
  /// from local Drift messages so per-chat stats, categories, filenames, and TTL rules map cleanly.
  Future<Map<String, _FileChatMeta>> _buildFileToChatIndex({
    List<String>? cacheRoots,
  }) async {
    final index = <String, _FileChatMeta>{};
    if (kIsWeb) return index;
    try {
      final roots = cacheRoots ??
          (await _getCacheDirectories()).map((d) => d.path).toList();
      if (roots.isEmpty) return index;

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
        final urls = _extractMessageMediaUrls(msg);
        final resolvedMsgId = resolveMessageId(msg);
        final hasServerId = _hasConfirmedServerMessageId(resolvedMsgId);
        for (int i = 0; i < urls.length; i++) {
          final url = urls[i];
          final isPrimary = i == 0;
          final effectiveMsgType = isPrimary ? msg.messageType : 'image';
          final cachedFile = await _resolveCachedFileInsideRoots(
            url,
            effectiveMsgType,
            roots,
          );
          if (cachedFile != null) {
            final canonical = _resolveCanonicalPathSync(cachedFile.path);
            final existingMeta = index[canonical];
            final shouldStore = existingMeta == null ||
                (existingMeta.isThumbnail && isPrimary) ||
                (!_hasConfirmedServerMessageId(existingMeta.messageId) &&
                    hasServerId &&
                    isPrimary == !existingMeta.isThumbnail);
            if (shouldStore) {
              final meta =
                  chatMeta[msg.chatId] ?? (type: 'private', name: 'Чат');
              final fileMeta =
                  _extractMessageFileMeta(msg, isPrimary: isPrimary);
              index[canonical] = (
                chatId: msg.chatId,
                chatType: meta.type,
                chatName: meta.name,
                messageType: effectiveMsgType,
                displayName: fileMeta.displayName,
                messageId: resolvedMsgId,
                mediaUrl: url,
                thumbBase64: fileMeta.thumbBase64,
                durationSeconds: fileMeta.durationSeconds,
                senderName: msg.senderName,
                timestamp: fileMeta.timestamp,
                isThumbnail: !isPrimary,
              );
            }
          }
        }
      }
    } catch (e) {
      debugPrint('CacheService: _buildFileToChatIndex error: $e');
    }
    return index;
  }

  /// Per-chat local cache breakdown across all 5 categories, including resolved
  /// per-chat cached file entries for Telegram-style media & file inspection.
  Future<List<ChatCacheDetail>> getDetailedChatCacheStats() async {
    if (kIsWeb) return const <ChatCacheDetail>[];
    try {
      final roots = (await _getCacheDirectories()).map((d) => d.path).toList();
      if (roots.isEmpty) return const <ChatCacheDetail>[];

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
      final chatFileEntries = <String, Map<String, CachedFileEntry>>{};

      for (final msg in messages) {
        final urls = _extractMessageMediaUrls(msg);
        final resolvedMsgId = resolveMessageId(msg);
        final hasServerId = _hasConfirmedServerMessageId(resolvedMsgId);
        for (int i = 0; i < urls.length; i++) {
          final url = urls[i];
          final isPrimary = i == 0;
          final effectiveMsgType = isPrimary ? msg.messageType : 'image';
          final cachedFile = await _resolveCachedFileInsideRoots(
            url,
            effectiveMsgType,
            roots,
          );
          if (cachedFile == null) continue;
          final canonical = _resolveCanonicalPathSync(cachedFile.path);
          final perChat = chatFileEntries.putIfAbsent(
            msg.chatId,
            () => <String, CachedFileEntry>{},
          );
          final existing = perChat[canonical];
          final shouldStore = existing == null ||
              (existing.isThumbnail && isPrimary) ||
              (!_hasConfirmedServerMessageId(existing.messageId) &&
                  hasServerId &&
                  isPrimary == !existing.isThumbnail);
          if (!shouldStore) continue;

          int len = existing?.sizeBytes ?? 0;
          DateTime mtime = existing?.modifiedAt ?? DateTime.now();
          if (len <= 0) {
            try {
              final st = cachedFile.statSync();
              len = st.size;
              mtime = st.modified;
            } catch (_) {}
          }
          if (len <= 0) continue;

          final cat = _resolveEffectiveCategory(canonical, effectiveMsgType);
          final meta = chatMeta[msg.chatId] ?? (type: 'private', name: 'Чат');
          final fileMeta = _extractMessageFileMeta(msg, isPrimary: isPrimary);
          perChat[canonical] = CachedFileEntry(
            path: canonical,
            fileName: p.basename(canonical),
            category: cat,
            sizeBytes: len,
            modifiedAt: fileMeta.timestamp ?? mtime,
            chatId: msg.chatId,
            chatName: meta.name,
            displayName: fileMeta.displayName,
            messageId: resolvedMsgId,
            messageType: effectiveMsgType,
            mediaUrl: url,
            thumbBase64: fileMeta.thumbBase64,
            durationSeconds: fileMeta.durationSeconds,
            senderName: msg.senderName,
            isThumbnail: !isPrimary,
          );
        }
      }

      final result = <ChatCacheDetail>[];
      for (final entry in chatFileEntries.entries) {
        final filesList = entry.value.values.toList();
        if (filesList.isEmpty) continue;
        var total = 0;
        var photosB = 0;
        var photosC = 0;
        var videosB = 0;
        var videosC = 0;
        var audioB = 0;
        var audioC = 0;
        var filesB = 0;
        var filesC = 0;
        var otherB = 0;
        var otherC = 0;
        for (final f in filesList) {
          total += f.sizeBytes;
          switch (f.category) {
            case 'photos':
              photosB += f.sizeBytes;
              photosC++;
              break;
            case 'videos':
              videosB += f.sizeBytes;
              videosC++;
              break;
            case 'audio':
              audioB += f.sizeBytes;
              audioC++;
              break;
            case 'files':
              filesB += f.sizeBytes;
              filesC++;
              break;
            default:
              otherB += f.sizeBytes;
              otherC++;
              break;
          }
        }
        if (total <= 0) continue;
        final meta = chatMeta[entry.key] ?? (type: 'private', name: 'Чат');
        filesList.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        result.add(
          ChatCacheDetail(
            chatId: entry.key,
            chatName: meta.name,
            chatType: meta.type,
            totalBytes: total,
            fileCount: filesList.length,
            photosBytes: photosB,
            photosCount: photosC,
            videosBytes: videosB,
            videosCount: videosC,
            audioBytes: audioB,
            audioCount: audioC,
            filesBytes: filesB,
            filesCount: filesC,
            otherBytes: otherB,
            otherCount: otherC,
            files: filesList,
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
      case 'round':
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
    var freedBytes = 0;
    try {
      final roots = (await _getCacheDirectories()).map((d) => d.path).toList();
      final db = AppDatabase();
      final messages = await db.getMessagesWithFiles(chatId: chatId);
      final processedUrls = <String>{};
      final deletedPaths = <String>{};

      for (final msg in messages) {
        final urls = _extractMessageMediaUrls(msg);
        for (int i = 0; i < urls.length; i++) {
          final rawUrl = urls[i];
          if (!processedUrls.add(rawUrl)) continue;
          final effectiveMsgType = i == 0 ? msg.messageType : 'image';
          final resolvedUrl = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
          final cachedFile = await _resolveCachedFileInsideRoots(
            rawUrl,
            effectiveMsgType,
            roots,
          );
          final cat = cachedFile != null
              ? _resolveEffectiveCategory(cachedFile.path, effectiveMsgType)
              : _categoryForMessageTypeOrPath(effectiveMsgType, rawUrl);

          final shouldClear = (cat == 'photos' && photos) ||
              (cat == 'videos' && videos) ||
              (cat == 'audio' && audio) ||
              (cat == 'files' && files) ||
              (cat == 'other' && other);
          if (!shouldClear) continue;

          // Delete from MediaCacheManager (`theaver_media`)
          freedBytes += await MediaCacheManager.instance.deleteMedia(rawUrl);

          // Delete from DefaultCacheManager using stable cacheKey + raw/resolved URLs
          try {
            final stableKey = AppConfig.cacheKeyForUrl(resolvedUrl);
            final keysToRemove = <String>{
              if (stableKey != null && stableKey.isNotEmpty) stableKey,
              resolvedUrl,
              rawUrl,
            };
            for (final k in keysToRemove) {
              final info = await DefaultCacheManager().getFileFromCache(k);
              if (info != null && await info.file.exists()) {
                final canonical = _resolveCanonicalPathSync(info.file.path);
                if (deletedPaths.add(canonical)) {
                  freedBytes += await info.file.length();
                }
              }
              await DefaultCacheManager().removeFile(k);
            }
          } catch (_) {}

          // Delete resolved cached file directly if still on disk (e.g. StickerService disk cache)
          if (cachedFile != null && cachedFile.existsSync()) {
            final canonical = _resolveCanonicalPathSync(cachedFile.path);
            if (_isPathWithinAny(canonical, roots) && deletedPaths.add(canonical)) {
              try {
                final len = cachedFile.lengthSync();
                cachedFile.deleteSync();
                freedBytes += len;
              } catch (_) {}
            }
          }
        }
      }
      if (photos) {
        try {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        } catch (_) {}
      }
      if (other) {
        StickerService.instance.clearMemoryMediaCaches();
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
      if (isStickerOrEmojiPath(path) || isBrowserCachePath(path)) continue;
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
        ? const <String, _FileChatMeta>{}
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
      final canonical = _resolveCanonicalPathSync(entry.path);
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

      if (isStickerOrEmojiPath(entry.path) || isBrowserCachePath(entry.path)) {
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
        if (isStickerOrEmojiPath(file.path)) {
          try {
            final len = file.lengthSync();
            file.deleteSync();
            freed += len;
          } catch (_) {}
        }
      }
      EmojiEffectCacheService.instance.clearMemoryCache();
      StickerService.instance.clearMemoryMediaCaches();
    }

    if (clearBrowser) {
      final diskFiles = await _collectCacheFiles();
      for (final file in diskFiles) {
        if (isBrowserCachePath(file.path)) {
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
      MediaCacheManager.instance.clearMemoryCache(keepMediaDir: true);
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
      await MediaCacheManager.instance.pruneStaleAliases();
      MediaCacheManager.instance.clearMemoryCache(keepMediaDir: true);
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
        : const <String, _FileChatMeta>{};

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
      final canonical = _resolveCanonicalPathSync(file.path);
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
      MediaCacheManager.instance.clearMemoryCache(keepMediaDir: true);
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
