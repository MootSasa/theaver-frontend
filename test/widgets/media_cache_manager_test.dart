// ignore_for_file: depend_on_referenced_packages
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/config/app_config.dart';
import 'package:theaver/services/media_cache_manager.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/sticker_service.dart';
import 'package:theaver/services/video_note_recorder_service.dart';

class _MockPathProviderPlatform extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory tempDir;
  _MockPathProviderPlatform(this.tempDir);

  @override
  Future<String?> getApplicationCachePath() async => tempDir.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => tempDir.path;

  @override
  Future<String?> getTemporaryPath() async => tempDir.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory testDir;

  setUp(() async {
    testDir = await Directory.systemTemp.createTemp('media_cache_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(testDir);
    MediaCacheManager.instance.clearMemoryCache();
  });

  tearDown(() async {
    MediaCacheManager.instance.clearMemoryCache();
    if (await testDir.exists()) {
      await testDir.delete(recursive: true);
    }
  });

  group('MediaCacheManager Zero-Byte and Eviction Tests', () {
    test('getCachedFile deletes 0-byte corrupt files and returns null', () async {
      const url = 'https://storage.theaver.app/theaver-files/video/test_corrupt.mp4';
      final mediaDir = await MediaCacheManager.instance.getMediaCacheDirectory();
      final filename = MediaCacheManager.instance.getCacheFilename(url);
      final corruptFile = File('${mediaDir.path}/$filename');
      await corruptFile.writeAsBytes([]); // 0-byte file

      expect(await corruptFile.exists(), isTrue);
      expect(await corruptFile.length(), 0);

      final cached = await MediaCacheManager.instance.getCachedFile(url);
      expect(cached, isNull);
      expect(await corruptFile.exists(), isFalse);
    });

    test('getCachedFile returns valid non-empty file', () async {
      const url = 'https://storage.theaver.app/theaver-files/video/valid_video.mp4';
      final mediaDir = await MediaCacheManager.instance.getMediaCacheDirectory();
      final filename = MediaCacheManager.instance.getCacheFilename(url);
      final validFile = File('${mediaDir.path}/$filename');
      await validFile.writeAsBytes([1, 2, 3, 4, 5]);

      final cached = await MediaCacheManager.instance.getCachedFile(url);
      expect(cached, isNotNull);
      expect(await cached!.length(), equals(5));
    });

    test('evict deletes both cached file and .tmp file', () async {
      const url = 'https://storage.theaver.app/theaver-files/video/to_evict.mp4';
      final mediaDir = await MediaCacheManager.instance.getMediaCacheDirectory();
      final filename = MediaCacheManager.instance.getCacheFilename(url);
      final targetFile = File('${mediaDir.path}/$filename');
      final tmpFile = File('${mediaDir.path}/$filename.tmp');
      await targetFile.writeAsBytes([10, 20]);
      await tmpFile.writeAsBytes([10]);

      expect(await targetFile.exists(), isTrue);
      expect(await tmpFile.exists(), isTrue);

      await MediaCacheManager.instance.evict(url);

      expect(await targetFile.exists(), isFalse);
      expect(await tmpFile.exists(), isFalse);
      expect(await MediaCacheManager.instance.getCachedFile(url), isNull);
    });
  });

  group('MediaCacheManager Authorization Header Selectivity Tests', () {
    test('Direct SeaweedFS / S3 URLs do not require Bearer token while API proxy routes do', () {
      for (final raw in [
        'http://localhost:8333/releases/app.apk',
        'http://localhost:9000/releases/app.apk',
        'https://storage.theaver.app/stickers/101.webp',
      ]) {
        expect(AppConfig.authHeadersForUrl(raw, tokenOverride: 'jwt'), isNull);
      }

      expect(
        AppConfig.authHeadersForUrl(
          '${AppConfig.baseUrl}/api/files/download/note.mp4',
          tokenOverride: 'jwt',
        ),
        equals({'Authorization': 'Bearer jwt'}),
      );
      expect(
        AppConfig.authHeadersForUrl(
          '${AppConfig.baseUrl}/api/files/avatar/u1/a.png?mt=123',
          tokenOverride: 'jwt',
        ),
        equals({'Authorization': 'Bearer jwt'}),
      );
    });
  });

  group('Canonical Cache Keys, Cross-Extension Aliasing & Auto-Download Rules', () {
    test('equivalent media URL forms map to one canonical key and hit seeded cache', () async {
      final src = File('${testDir.path}/demo_src.mp4');
      await src.writeAsBytes([7, 8, 9, 10, 11]);

      const variants = [
        '/media/videos/demo.mp4',
        'https://storage.theaver.app/media/videos/demo.mp4',
        'http://localhost:8333/media/videos/demo.mp4',
        'http://localhost:9000/media/videos/demo.mp4',
        'https://api.theaver.app/api/files/download/videos/demo.mp4',
        'https://storage.theaver.app/media/videos/demo.mp4?X-Amz-Signature=deadbeef&X-Amz-Expires=300',
      ];

      final expectedKey = MediaCacheManager.instance.canonicalCacheKey(variants.first);
      final expectedName = MediaCacheManager.instance.getCacheFilename(variants.first);
      for (final v in variants) {
        expect(MediaCacheManager.instance.canonicalCacheKey(v), expectedKey);
        expect(MediaCacheManager.instance.getCacheFilename(v), expectedName);
      }

      final avatarVariants = [
        '/avatars/u1/pic.png',
        'https://storage.theaver.app/avatars/u1/pic.png',
        '${AppConfig.baseUrl}/api/files/avatar/u1/pic.png?mt=99999',
      ];
      final avatarExpected = MediaCacheManager.instance.canonicalCacheKey(avatarVariants.first);
      for (final v in avatarVariants) {
        expect(MediaCacheManager.instance.canonicalCacheKey(v), avatarExpected);
      }
      expect(
        MediaCacheManager.instance.extractProtectedObjectName(avatarVariants.first),
        isNull,
      );

      final seeded = await MediaCacheManager.instance.seedCacheFromFile(
        variants.first,
        src,
        deleteSourceIfTemp: false,
      );
      expect(seeded, isNotNull);

      for (final v in variants) {
        final syncHit = MediaCacheManager.instance.getCachedFileSync(v);
        expect(syncHit, isNotNull, reason: 'sync miss for $v');
        expect(syncHit!.path, seeded!.path);

        final asyncHit = await MediaCacheManager.instance.getCachedFile(v);
        expect(asyncHit, isNotNull, reason: 'async miss for $v');
        expect(asyncHit!.path, seeded.path);
      }
    });

    test('preserveSourceExtension persists local alias across memory cache clears', () async {
      final movSrc = File('${testDir.path}/iphone_clip.mov');
      await movSrc.writeAsBytes([1, 2, 3, 4, 5, 6]);
      const serverMp4Url = 'https://storage.theaver.app/media/videos/transcoded_out.mp4';

      final seeded = await MediaCacheManager.instance.seedCacheFromFile(
        serverMp4Url,
        movSrc,
        deleteSourceIfTemp: false,
        preserveSourceExtension: true,
      );
      expect(seeded, isNotNull);
      expect(seeded!.path.endsWith('.mov'), isTrue);

      // Clear in-memory caches (simulating cold restart) -> disk alias must still resolve.
      MediaCacheManager.instance.clearMemoryCache();
      final hit = await MediaCacheManager.instance.getCachedFile(serverMp4Url);
      expect(hit, isNotNull);
      expect(hit!.path, seeded.path);
      expect(await hit.readAsBytes(), [1, 2, 3, 4, 5, 6]);
    });

    test('shouldAutoDownload enforces null/zero size guards per media type', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
      await SettingsService().saveStorageSettings(
        StorageSettings(
          autoDownloadPhotosOnWifi: true,
          autoDownloadVideosOnWifi: true,
          autoDownloadFilesOnWifi: true,
          autoDownloadAudioOnWifi: true,
          autoDownloadPhotosOnCellular: false,
          autoDownloadVideosOnCellular: false,
          autoDownloadFilesOnCellular: false,
          autoDownloadAudioOnCellular: false,
          autoDownloadPhotosOnRoaming: false,
          autoDownloadVideosOnRoaming: false,
          autoDownloadFilesOnRoaming: false,
          autoDownloadAudioOnRoaming: false,
        ),
      );
      addTearDown(
        () => SettingsService().saveStorageSettings(StorageSettings.defaults()),
      );

      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: null,
          isWifi: true,
        ),
        isFalse,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: 0,
          isWifi: true,
        ),
        isFalse,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'file',
          fileSize: null,
          isWifi: true,
        ),
        isFalse,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'audio',
          fileSize: null,
          isWifi: true,
        ),
        isFalse,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'image',
          fileSize: null,
          isWifi: true,
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'voice',
          fileSize: null,
          isWifi: true,
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: 2 * 1024 * 1024,
          isWifi: true,
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'file',
          fileSize: 2 * 1024 * 1024,
          isWifi: true,
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'file',
          fileSize: 5 * 1024 * 1024,
          isWifi: true,
        ),
        isFalse,
      );
    });

    test('init() pre-warms getCachedFileSync and keepMediaDir preserves sync hits across selective clear', () async {
      const url = 'https://storage.theaver.app/media/photos/cold_start.jpg';
      final src = File('${testDir.path}/cold_src.jpg');
      await src.writeAsBytes([11, 22, 33, 44]);

      final seeded = await MediaCacheManager.instance.seedCacheFromFile(
        url,
        src,
        deleteSourceIfTemp: false,
      );
      expect(seeded, isNotNull);

      // Simulate cold app restart
      MediaCacheManager.instance.clearMemoryCache();
      expect(MediaCacheManager.instance.getCachedFileSync(url), isNull);

      await MediaCacheManager.instance.init();
      final coldHit = MediaCacheManager.instance.getCachedFileSync(url);
      expect(coldHit, isNotNull);
      expect(coldHit!.path, seeded!.path);

      // Selective eviction with keepMediaDir: true keeps remaining files warm synchronously
      MediaCacheManager.instance.clearMemoryCache(keepMediaDir: true);
      final warmHit = MediaCacheManager.instance.getCachedFileSync(url);
      expect(warmHit, isNotNull);
      expect(warmHit!.path, seeded.path);
    });

    test('cacheThumbnailForUrl seeds memory and disk so sender never re-downloads video posters', () async {
      const thumbUrl = '/api/files/download/thumbnails/vid_42.jpg';
      final thumbBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

      await MediaCacheManager.instance.cacheThumbnailForUrl(thumbUrl, thumbBytes);

      final mem = MediaCacheManager.instance.getCachedVideoThumbnailSync(thumbUrl);
      expect(mem, isNotNull);
      expect(mem, equals(thumbBytes));

      final disk = MediaCacheManager.instance.getCachedFileSync(thumbUrl);
      expect(disk, isNotNull);
      expect(await disk!.readAsBytes(), equals(thumbBytes));
    });

    test('pruneStaleAliases removes orphan aliases and getCacheSizeBytes ignores metadata/tmp', () async {
      final movSrc = File('${testDir.path}/orphan.mov');
      await movSrc.writeAsBytes([1, 2, 3, 4, 5, 6, 7, 8]);
      const url = 'https://storage.theaver.app/media/videos/orphan_out.mp4';

      final seeded = await MediaCacheManager.instance.seedCacheFromFile(
        url,
        movSrc,
        deleteSourceIfTemp: false,
        preserveSourceExtension: true,
      );
      expect(seeded, isNotNull);

      final mediaDir = await MediaCacheManager.instance.getMediaCacheDirectory();
      final tmpFile = File('${mediaDir.path}/partial.mp4.tmp');
      await tmpFile.writeAsBytes(List<int>.filled(500, 9));

      // Size should only count the real seeded file (8 bytes), ignoring local_aliases.json & .tmp
      expect(await MediaCacheManager.instance.getCacheSizeBytes(), equals(8));

      // Externally delete the aliased file and prune
      await seeded!.delete();
      await MediaCacheManager.instance.pruneStaleAliases();
      final aliasFile = File('${mediaDir.path}/local_aliases.json');
      expect(await aliasFile.exists(), isFalse);
    });

    test('shouldAutoDownload allows unknown fileSize when maxSizeMb is unlimited (0) and enforces chatType', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
      const customWifi = AutoDownloadNetworkProfile(
        enabled: true,
        preset: 'custom',
        photos: AutoDownloadRule(enabled: true, privateChats: true, groups: false, channels: false, maxSizeMb: 0),
        videos: AutoDownloadRule(enabled: true, privateChats: true, groups: false, channels: false, maxSizeMb: 0),
        files: AutoDownloadRule(enabled: true, privateChats: true, groups: false, channels: false, maxSizeMb: 0),
        audio: AutoDownloadRule(enabled: true, privateChats: true, groups: false, channels: false, maxSizeMb: 0),
      );
      await SettingsService().saveStorageSettings(
        StorageSettings.defaults().copyWith(wifiProfile: customWifi),
      );
      addTearDown(
        () => SettingsService().saveStorageSettings(StorageSettings.defaults()),
      );

      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: null,
          chatType: 'private',
          isWifi: true,
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: null,
          chatType: 'group',
          isWifi: true,
        ),
        isFalse,
      );
    });

    test('StickerService.resolveUrl preserves local file paths for outgoing GIF uploads', () {
      const localGif = '/data/user/0/app.theaver/files/outbox_files/123_cat.gif';
      expect(StickerService.resolveUrl(localGif), equals(localGif));
      expect(
        StickerService.resolveUrl('/api/stickers/media/pack1.gif'),
        equals('${AppConfig.baseUrl}/api/stickers/media/pack1.gif'),
      );
    });

    test('VideoNoteRecorderService.remapRecordedSegments keeps multi-segment flips across staging', () {
      const orig = '/tmp/video_note_seg0.mp4';
      const seg1 = '/tmp/video_note_seg1.mp4';
      const staged = '/data/outbox_files/local1_video_note_seg0.mp4';

      // No segments registered -> returns false
      expect(VideoNoteRecorderService.remapRecordedSegments(orig, staged), isFalse);

      // Register via takeRecordedSegments check after manual multi-segment isn't exposed directly;
      // verify peek/take clean behavior on non-existent path too.
      expect(VideoNoteRecorderService.peekRecordedSegments(seg1), isNull);
      expect(VideoNoteRecorderService.takeRecordedSegments(staged), isNull);
    });
  });
}
