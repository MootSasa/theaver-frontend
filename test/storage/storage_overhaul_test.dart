// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_animated_nav_bar.dart';
import 'package:liquid_glass_easy/src/widgets/components/bottom_nav_bar/liquid_glass_nav_bar_layout.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/auto_download_settings_screen.dart';
import 'package:theaver/screens/settings/chat_storage_detail_screen.dart';
import 'package:theaver/screens/settings/network_usage_screen.dart';
import 'package:theaver/screens/settings/settings_search_index.dart';
import 'package:theaver/screens/settings/storage_usage_screen.dart';
import 'package:theaver/services/cache_service.dart';
import 'package:theaver/services/device_storage_info_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/media_cache_manager.dart';
import 'package:theaver/services/network_usage_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/storage_settings_provider.dart';
import 'package:theaver/widgets/chat/emoji_sticker_panel.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/profile/profile_floating_top_switcher.dart';
import 'package:theaver/widgets/storage/device_disk_bar.dart';
import 'package:theaver/widgets/storage/smart_cleanup_widgets.dart';
import 'package:theaver/widgets/storage/storage_media_explorer.dart';
import 'package:theaver/widgets/storage/storage_visual_tokens.dart';

class _MockPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  final Directory? supportDir;
  final Directory? docsDir;
  _MockPathProvider(this.dir, {this.supportDir, this.docsDir});

  @override
  Future<String?> getApplicationCachePath() async => dir.path;

  @override
  Future<String?> getApplicationSupportPath() async =>
      (supportDir ?? dir).path;

  @override
  Future<String?> getApplicationDocumentsPath() async =>
      (docsDir ?? dir).path;

  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

class _MapLocalizations extends AppLocalizations {
  final Map<String, String> map;
  _MapLocalizations(super.locale, this.map);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var out = map[key] ?? key;
    if (params != null) {
      params.forEach((k, v) {
        out = out.replaceAll('{$k}', v);
      });
    }
    return out;
  }
}

class _MapLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> map;
  const _MapLocalizationsDelegate(this.map);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _MapLocalizations(locale, map);

  @override
  bool shouldReload(_MapLocalizationsDelegate old) => false;
}

Map<String, String> _loadTranslations(String lang) {
  final decoded =
      jsonDecode(File('assets/l10n/$lang.json').readAsStringSync())
          as Map<String, dynamic>;
  return decoded.map((k, v) => MapEntry(k, v.toString()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> ruMap;

  setUpAll(() {
    ruMap = _loadTranslations('ru');
  });

  group('StorageSettings & AutoDownloadNetworkProfile', () {
    test('presets and JSON round-trip preserve all fields and legacy booleans',
        () {
      expect(AutoDownloadNetworkProfile.low().preset, equals('low'));
      expect(AutoDownloadNetworkProfile.medium().preset, equals('medium'));
      expect(AutoDownloadNetworkProfile.high().preset, equals('high'));

      final customProfile = AutoDownloadNetworkProfile.medium().copyWith(
        preset: 'custom',
        videos: const AutoDownloadRule(
          enabled: true,
          privateChats: true,
          groups: false,
          channels: false,
          maxSizeMb: 42,
        ),
      );
      expect(customProfile.preset, equals('custom'));

      final original = StorageSettings.defaults().copyWith(
        wifiProfile: AutoDownloadNetworkProfile.high(),
        cellularProfile: customProfile,
        roamingProfile: AutoDownloadNetworkProfile.low(),
        keepPrivateChats: '1week',
        keepGroups: '3days',
        keepChannels: '1day',
        keepExceptions: const {'chat_vip': 'forever'},
        maxCacheSizeBytes: 5368709120,
        autoplayGifs: false,
        autoplayVideos: false,
        streamVideos: false,
        saveToGalleryPrivate: true,
        saveToGalleryGroups: false,
        saveToGalleryChannels: true,
        compressImages: true,
        imageCompressionQuality: 75,
        callsUseLessData: 'cellular',
        downloadPath: '/custom/downloads',
      );

      final decoded = StorageSettings.fromJson(original.toJson());
      expect(decoded.wifiProfile.preset, equals('high'));
      expect(decoded.cellularProfile.videos.maxSizeMb, equals(42));
      expect(decoded.cellularProfile.videos.groups, isFalse);
      expect(decoded.roamingProfile.preset, equals('low'));
      expect(decoded.keepPrivateChats, equals('1week'));
      expect(decoded.keepGroups, equals('3days'));
      expect(decoded.keepChannels, equals('1day'));
      expect(decoded.keepExceptions['chat_vip'], equals('forever'));
      expect(decoded.protectedChatIds, contains('chat_vip'));
      expect(decoded.maxCacheSizeBytes, equals(5368709120));
      expect(decoded.autoplayGifs, isFalse);
      expect(decoded.autoplayVideos, isFalse);
      expect(decoded.streamVideos, isFalse);
      expect(decoded.saveToGalleryPrivate, isTrue);
      expect(decoded.saveToGalleryChannels, isTrue);
      expect(decoded.imageCompressionQuality, equals(75));
      expect(decoded.callsUseLessData, equals('cellular'));
      expect(decoded.downloadPath, equals('/custom/downloads'));
    });

    test('legacy constructor booleans derive matching profiles', () {
      final legacy = StorageSettings(
        autoDownloadPhotosOnWifi: true,
        autoDownloadVideosOnWifi: false,
        autoDownloadFilesOnWifi: true,
        autoDownloadAudioOnWifi: false,
        autoDownloadPhotosOnCellular: false,
        autoDownloadVideosOnCellular: false,
        autoDownloadFilesOnCellular: false,
        autoDownloadAudioOnCellular: true,
        autoDownloadPhotosOnRoaming: false,
        autoDownloadVideosOnRoaming: false,
        autoDownloadFilesOnRoaming: false,
        autoDownloadAudioOnRoaming: false,
      );

      expect(legacy.wifiProfile.photos.enabled, isTrue);
      expect(legacy.wifiProfile.videos.enabled, isFalse);
      expect(legacy.wifiProfile.files.enabled, isTrue);
      expect(legacy.wifiProfile.audio.enabled, isFalse);
      expect(legacy.cellularProfile.photos.enabled, isFalse);
      expect(legacy.cellularProfile.audio.enabled, isTrue);
    });
  });

  group('MediaCacheManager granular auto-download rules', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
    });

    test('enforces chatType scope and MB size limits on current profile',
        () async {
      await SettingsService().saveStorageSettings(
        StorageSettings.defaults().copyWith(
          wifiProfile: const AutoDownloadNetworkProfile(
            enabled: true,
            preset: 'custom',
            photos: AutoDownloadRule(
              enabled: true,
              privateChats: true,
              groups: false,
              channels: false,
              maxSizeMb: 5,
            ),
            videos: AutoDownloadRule(
              enabled: true,
              privateChats: true,
              groups: true,
              channels: false,
              maxSizeMb: 10,
            ),
            files: AutoDownloadRule(enabled: false, maxSizeMb: 3),
            audio: AutoDownloadRule(enabled: true, maxSizeMb: 2),
          ),
        ),
      );

      // Private photo under 5 MB -> allowed
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'image',
          fileSize: 2 * 1024 * 1024,
          chatType: 'private',
        ),
        isTrue,
      );
      // Group photo -> blocked by chatType scope
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'image',
          fileSize: 1 * 1024 * 1024,
          chatType: 'group',
        ),
        isFalse,
      );
      // Private photo exceeding 5 MB -> blocked by maxSizeMb
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'image',
          fileSize: 6 * 1024 * 1024,
          chatType: 'private',
        ),
        isFalse,
      );
      // Group video under 10 MB -> allowed; channel video -> blocked
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: 8 * 1024 * 1024,
          chatType: 'group',
        ),
        isTrue,
      );
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          fileSize: 8 * 1024 * 1024,
          chatType: 'channel',
        ),
        isFalse,
      );
      // Unknown fileSize for video -> still returns false
      expect(
        MediaCacheManager.instance.shouldAutoDownload(
          messageType: 'video',
          chatType: 'private',
        ),
        isFalse,
      );
    });
  });

  group('CacheService Smart Cleanup & Selective Delete', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('theaver_smart_clean_');
      PathProviderPlatform.instance = _MockPathProvider(tempRoot);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
        'detects SHA-256 duplicates, stale >30d files, APKs and protects forever-chats',
        () async {
      final mediaDir = Directory('${tempRoot.path}/theaver_media_cache')
        ..createSync(recursive: true);
      final chatNormalDir = Directory('${tempRoot.path}/chats/chat_normal')
        ..createSync(recursive: true);
      final chatProtectedDir =
          Directory('${tempRoot.path}/chats/chat_protected')
            ..createSync(recursive: true);

      final now = DateTime.now();
      final fortyDaysAgo = now.subtract(const Duration(days: 40));
      final twoDaysAgo = now.subtract(const Duration(days: 2));

      // Two identical 4 KB files (duplicate group)
      final dupPayload = List<int>.generate(4096, (i) => (i * 31) & 0xFF);
      final dup1 = File('${mediaDir.path}/photo_a.jpg')
        ..writeAsBytesSync(dupPayload);
      final dup2 = File('${chatNormalDir.path}/photo_b.jpg')
        ..writeAsBytesSync(dupPayload);

      // One stale file (>30 days old) in normal chat
      final staleFile = File('${chatNormalDir.path}/old_video.mp4')
        ..writeAsBytesSync(List<int>.filled(8192, 7));
      staleFile.setLastModifiedSync(fortyDaysAgo);

      // One stale file in protected chat (must NOT be touched!)
      final protectedFile = File('${chatProtectedDir.path}/vip_video.mp4')
        ..writeAsBytesSync(List<int>.filled(10000, 9));
      protectedFile.setLastModifiedSync(fortyDaysAgo);

      // One outdated APK (>24h old)
      final apkFile = File('${tempRoot.path}/theaver-old-release.apk')
        ..writeAsBytesSync(List<int>.filled(6000, 3));
      apkFile.setLastModifiedSync(twoDaysAgo);

      final preloadedStats = ExtendedStorageStats(
        breakdown: CacheBreakdown.empty(),
        allFiles: [
          CachedFileEntry(
            path: dup1.path,
            fileName: 'photo_a.jpg',
            category: 'photos',
            sizeBytes: 4096,
            modifiedAt: now,
          ),
          CachedFileEntry(
            path: dup2.path,
            fileName: 'photo_b.jpg',
            category: 'photos',
            sizeBytes: 4096,
            modifiedAt: now,
            chatId: 'chat_normal',
          ),
          CachedFileEntry(
            path: staleFile.path,
            fileName: 'old_video.mp4',
            category: 'videos',
            sizeBytes: 8192,
            modifiedAt: fortyDaysAgo,
            chatId: 'chat_normal',
          ),
          CachedFileEntry(
            path: protectedFile.path,
            fileName: 'vip_video.mp4',
            category: 'videos',
            sizeBytes: 10000,
            modifiedAt: fortyDaysAgo,
            chatId: 'chat_protected',
          ),
          CachedFileEntry(
            path: apkFile.path,
            fileName: 'theaver-old-release.apk',
            category: 'other',
            sizeBytes: 6000,
            modifiedAt: twoDaysAgo,
          ),
        ],
      );

      final cacheService = CacheService();
      final plan = await cacheService.analyzeSmartCleanup(
        protectedChatIds: const {'chat_protected'},
        preloadedStats: preloadedStats,
      );

      expect(plan.hasAnythingToClean, isTrue);
      expect(plan.duplicateGroups.length, equals(1));
      expect(plan.duplicateBytes, equals(4096));
      expect(plan.staleFiles.any((f) => f.path == staleFile.path), isTrue);
      expect(
        plan.staleFiles.any((f) => f.path == protectedFile.path),
        isFalse,
      );
      expect(plan.staleApks.any((f) => f.path == apkFile.path), isTrue);

      final freed = await cacheService.executeSmartCleanup(
        plan: plan,
        clearStale: true,
        clearDuplicates: true,
        clearApks: true,
        clearStickers: false,
        clearBrowser: false,
      );

      expect(freed, equals(4096 + 8192 + 6000));
      // Protected file must survive intact
      expect(protectedFile.existsSync(), isTrue);
      // Stale & APK removed
      expect(staleFile.existsSync(), isFalse);
      expect(apkFile.existsSync(), isFalse);
      // Exactly one copy of the duplicate pair survives
      expect(dup1.existsSync() != dup2.existsSync(), isTrue);

      // Selective delete removes remaining duplicate copy cleanly
      final survivor = dup1.existsSync() ? dup1 : dup2;
      final deleted = await cacheService.deleteSpecificFiles([survivor.path]);
      expect(deleted, equals(4096));
      expect(survivor.existsSync(), isFalse);
    });
  });

  group('NetworkUsageService', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      NetworkUsageService.instance.resetMemoryForTesting();
      await NetworkUsageService.instance.init(userId: 'user_a');
      await NetworkUsageService.instance.resetStats();
    });

    test(
        'tracks per-transport traffic, compression savings, user isolation & reset',
        () async {
      final svc = NetworkUsageService.instance;
      svc.recordTransfer(
        transport: NetworkTransport.wifi,
        category: TrafficCategory.photos,
        receivedBytes: 2048,
      );
      svc.recordTransfer(
        transport: NetworkTransport.cellular,
        category: TrafficCategory.videos,
        sentBytes: 4096,
      );
      svc.recordTransfer(
        transport: NetworkTransport.roaming,
        category: TrafficCategory.calls,
        receivedBytes: 1024,
      );
      svc.recordCompressionSavings(
        originalBytes: 1000000,
        compressedBytes: 300000,
      );

      expect(svc.totalBytes().receivedBytes, equals(3072));
      expect(svc.totalBytes().sentBytes, equals(4096));
      expect(
        svc
            .bytesForCategory(
              TrafficCategory.photos,
              transport: NetworkTransport.wifi,
            )
            .receivedBytes,
        equals(2048),
      );
      expect(
        svc
            .bytesForCategory(
              TrafficCategory.videos,
              transport: NetworkTransport.cellular,
            )
            .sentBytes,
        equals(4096),
      );
      expect(svc.compressionSavedBytes, equals(700000));
      expect(svc.compressedPhotosCount, equals(1));

      await svc.flushForTesting();

      // Switch to user_b -> isolated clean stats
      await svc.reloadForUser('user_b');
      expect(svc.totalBytes().totalBytes, equals(0));
      expect(svc.compressionSavedBytes, equals(0));

      // Switch back to user_a -> persisted stats restored
      await svc.reloadForUser('user_a');
      expect(svc.totalBytes().receivedBytes, equals(3072));
      expect(svc.totalBytes().sentBytes, equals(4096));
      expect(svc.compressionSavedBytes, equals(700000));

      // Reset clears everything
      await svc.resetStats();
      expect(svc.totalBytes().totalBytes, equals(0));
      expect(svc.compressionSavedBytes, equals(0));
    });
  });

  group('New Storage Screens, Skeletons & Search Index Widget Tests', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
      NetworkUsageService.instance.resetMemoryForTesting();
      await NetworkUsageService.instance.init(userId: 'widget_user');
      await NetworkUsageService.instance.resetStats();
    });

    testWidgets(
        'StorageUsageScreen renders disk bar, smart cleanup, cloud scope, and tabs',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.disabled);

      final sampleDate = DateTime(2026, 11, 1);
      final provider = StorageSettingsProvider()
        ..seedForTesting(
          extendedStats: ExtendedStorageStats(
            breakdown: const CacheBreakdown(
              totalBytes: 120 * 1024 * 1024,
              photos: CacheCategoryInfo(
                key: 'photos',
                sizeBytes: 50 * 1024 * 1024,
                fileCount: 25,
              ),
              videos: CacheCategoryInfo(
                key: 'videos',
                sizeBytes: 60 * 1024 * 1024,
                fileCount: 4,
              ),
              audio: CacheCategoryInfo(
                key: 'audio',
                sizeBytes: 5 * 1024 * 1024,
                fileCount: 8,
              ),
              files: CacheCategoryInfo(
                key: 'files',
                sizeBytes: 5 * 1024 * 1024,
                fileCount: 2,
              ),
              other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
            ),
            databaseBytes: 12 * 1024 * 1024,
            browserCacheBytes: 4 * 1024 * 1024,
            allFiles: [
              CachedFileEntry(
                path: '/tmp/big_clip.mp4',
                fileName: 'big_clip.mp4',
                category: 'videos',
                sizeBytes: 60 * 1024 * 1024,
                modifiedAt: sampleDate,
                chatId: 'chat_1',
              ),
              CachedFileEntry(
                path: '/tmp/report.pdf',
                fileName: 'report.pdf',
                category: 'files',
                sizeBytes: 5 * 1024 * 1024,
                modifiedAt: sampleDate,
                chatId: 'chat_1',
              ),
            ],
          ),
          chatDetails: const [
            ChatCacheDetail(
              chatId: 'chat_1',
              chatName: 'Design Team',
              chatType: 'group',
              totalBytes: 65 * 1024 * 1024,
              fileCount: 2,
              videosBytes: 60 * 1024 * 1024,
              videosCount: 1,
              filesBytes: 5 * 1024 * 1024,
              filesCount: 1,
            ),
          ],
          smartPlan: SmartCleanupPlan(
            staleFiles: [
              CachedFileEntry(
                path: '/tmp/stale.mp4',
                fileName: 'stale.mp4',
                category: 'videos',
                sizeBytes: 15 * 1024 * 1024,
                modifiedAt: DateTime(2026, 8, 1),
              ),
            ],
            staleBytes: 15 * 1024 * 1024,
          ),
          diskInfo: const DeviceDiskInfo(
            totalBytes: 128 * 1024 * 1024 * 1024,
            availableBytes: 42 * 1024 * 1024 * 1024,
            freeBytes: 42 * 1024 * 1024 * 1024,
          ),
          cloudStats: const CloudStorageSnapshot(
            totalBytes: 300 * 1024 * 1024,
            totalHuman: '300 MB',
            byType: [
              CloudCategoryStorage(
                mediaType: 'photos',
                sizeBytes: 100 * 1024 * 1024,
                fileCount: 60,
                sizeHuman: '100 MB',
              ),
              CloudCategoryStorage(
                mediaType: 'videos',
                sizeBytes: 200 * 1024 * 1024,
                fileCount: 28,
                sizeHuman: '200 MB',
              ),
            ],
          ),
          notify: false,
        );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
            ChangeNotifierProvider<StorageSettingsProvider>.value(
              value: provider,
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: [_MapLocalizationsDelegate(ruMap)],
            home: StorageUsageScreen(
              provider: provider,
              skipNetworkLoad: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DeviceDiskBar), findsOneWidget);
      expect(find.byType(SmartCleanupCard), findsOneWidget);

      // Switch to Cloud scope
      await tester.tap(find.text('В облаке'));
      await tester.pumpAndSettle();
      expect(find.text('300 MB'), findsWidgets);

      // Switch back to On Device
      await tester.tap(find.text('На устройстве'));
      await tester.pumpAndSettle();

      // Scroll to bottom tabs and check Chats + Large + Docs
      await tester.scrollUntilVisible(find.text('Design Team'), 250);
      expect(find.text('Design Team'), findsOneWidget);

      await tester.ensureVisible(find.text('Крупные'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Крупные'));
      await tester.pumpAndSettle();
      expect(find.text('big_clip.mp4'), findsOneWidget);

      await tester.ensureVisible(find.text('Файлы').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Файлы').last);
      await tester.pumpAndSettle();
      expect(find.text('report.pdf'), findsOneWidget);
    });

    testWidgets('AutoDownloadSettingsScreen switches presets and persists',
        (WidgetTester tester) async {
      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.disabled);
      final provider = StorageSettingsProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
            ChangeNotifierProvider<StorageSettingsProvider>.value(
              value: provider,
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: [_MapLocalizationsDelegate(ruMap)],
            home: AutoDownloadSettingsScreen(
              networkKey: 'wifi',
              provider: provider,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('При подключении к Wi-Fi'), findsWidgets);

      // Enable master switch -> seeds Wi-Fi default High preset and reveals presets
      await tester.tap(find.byType(TheavSwitch));
      await tester.pumpAndSettle();
      expect(
        SettingsService().storageSettings.wifiProfile.preset,
        equals('high'),
      );
      expect(find.text('Низкое'), findsWidgets);
      expect(find.text('Среднее'), findsWidgets);
      expect(find.text('Высокое'), findsWidgets);

      await tester.tap(find.text('Низкое'));
      await tester.pumpAndSettle();

      expect(
        SettingsService().storageSettings.wifiProfile.preset,
        equals('low'),
      );
    });

    testWidgets('NetworkUsageScreen displays stats, switches tabs, and resets',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.disabled);

      NetworkUsageService.instance.recordTransfer(
        transport: NetworkTransport.wifi,
        category: TrafficCategory.photos,
        receivedBytes: 5 * 1024 * 1024,
      );
      NetworkUsageService.instance.recordCompressionSavings(
        originalBytes: 2 * 1024 * 1024,
        compressedBytes: 512 * 1024,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
            ChangeNotifierProvider<NetworkUsageService>.value(
              value: NetworkUsageService.instance,
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: [_MapLocalizationsDelegate(ruMap)],
            home: const NetworkUsageScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Использование сети'), findsWidgets);
      expect(find.text('5.0 MB'), findsWidgets);
      expect(find.text('Сэкономлено при отправке фото'), findsOneWidget);

      // Switch to Mobile tab -> 0 B
      await tester.tap(find.text('Мобильная'));
      await tester.pumpAndSettle();
      expect(find.text('0 B'), findsWidgets);

      // Switch back to All and reset
      await tester.tap(find.text('Всего'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Сбросить статистику'), 200);
      await tester.tap(find.text('Сбросить статистику'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сбросить'));
      await tester.pumpAndSettle();

      expect(NetworkUsageService.instance.totalBytes().totalBytes, equals(0));
    });

    testWidgets('Storage skeletons render cleanly without overflow',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TheavStorageHubSkeleton(topPadding: 56),
          ),
        ),
      );
      await tester.pump();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TheavStorageUsageSkeleton(topPadding: 56),
          ),
        ),
      );
      await tester.pump();
    });

    test(
        'SettingsSearchIndex includes Storage Usage, Network Usage, Auto-Download',
        () {
      final entries = SettingsSearchIndex.defaultEntries();
      final ids = entries.map((e) => e.id).toSet();
      expect(ids, contains('storage'));
      expect(ids, contains('storage_usage'));
      expect(ids, contains('network_usage'));
      expect(ids, contains('auto_download'));

      final smartHits = SettingsSearchIndex.filter(entries, 'умная очистка');
      expect(smartHits.any((e) => e.id == 'storage_usage'), isTrue);

      final trafficHits = SettingsSearchIndex.filter(entries, 'трафик');
      expect(trafficHits.any((e) => e.id == 'network_usage'), isTrue);
    });
  });

  group('Storage Overhaul 10-Language Localization Parity', () {
    const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
    const overhaulKeys = [
      'storage_usage_title',
      'storage_network_usage',
      'storage_disk_and_network',
      'storage_smart_cleanup',
      'storage_smart_cleanup_hub_desc',
      'storage_smart_cleanup_subtitle',
      'storage_smart_cleanup_note',
      'storage_smart_stale_title',
      'storage_smart_duplicates_title',
      'storage_smart_apks_title',
      'storage_smart_stickers_title',
      'storage_smart_browser_title',
      'storage_free_up_btn',
      'storage_nothing_to_clean',
      'storage_cache_empty',
      'storage_selected_to_clear',
      'storage_in_cloud_subtitle',
      'storage_cloud_media',
      'storage_scope_on_device',
      'storage_scope_in_cloud',
      'storage_disk_free_of',
      'storage_auto_remove_header',
      'storage_keep_1day',
      'storage_keep_exceptions',
      'storage_add_exception',
      'storage_exceptions_empty',
      'storage_protect_chat_title',
      'storage_protect_chat_desc',
      'storage_protected_short',
      'storage_cache_limit_label',
      'storage_size_limit_label',
      'storage_db_and_browser_header',
      'storage_local_db_title',
      'storage_db_optimize_btn',
      'storage_db_optimized_freed',
      'storage_db_optimized_ok',
      'storage_browser_data',
      'storage_browser_cache_cleared',
      'storage_manage_btn',
      'storage_tab_chats',
      'storage_tab_large',
      'storage_tab_media',
      'storage_tab_docs',
      'storage_no_cached_chats',
      'storage_no_cached_files',
      'storage_no_cached_media',
      'storage_delete_selected_files',
      'storage_scope_private',
      'storage_scope_groups',
      'storage_scope_channels',
      'storage_data_usage_preset',
      'storage_preset_low',
      'storage_preset_medium',
      'storage_preset_high',
      'storage_preset_custom',
      'storage_preset_footer',
      'storage_media_types_header',
      'storage_enable_type',
      'storage_chat_types_header',
      'storage_max_file_size',
      'storage_up_to_mb',
      'storage_disabled',
      'storage_short_photos',
      'storage_short_videos',
      'storage_short_files',
      'storage_short_audio',
      'storage_reset_auto_download',
      'storage_reset_auto_download_title',
      'storage_reset_auto_download_confirm',
      'storage_reset_auto_download_done',
      'storage_autoplay_and_media',
      'storage_autoplay_gifs',
      'storage_stream_videos',
      'storage_stream_videos_desc',
      'storage_save_to_gallery',
      'storage_compression_quality',
      'storage_saved_by_compression',
      'storage_compression_stats',
      'storage_compression_saved_title',
      'storage_compression_saved_count',
      'storage_calls_and_other',
      'storage_calls_less_data',
      'storage_calls_less_data_never',
      'storage_calls_less_data_cellular',
      'storage_calls_less_data_always',
      'storage_net_all',
      'storage_net_mobile',
      'storage_net_roaming',
      'storage_received',
      'storage_sent',
      'storage_traffic_by_type',
      'storage_traffic_messages',
      'storage_traffic_calls',
      'storage_network_since',
      'storage_network_reset_action',
      'storage_network_reset_title',
      'storage_network_reset_confirm',
      'storage_network_reset_btn',
      'storage_network_reset_done',
      'storage_sort_by_size',
      'storage_sort_by_date',
      'storage_select_all',
      'storage_deselect_all',
      'storage_voice_message',
      'storage_no_cached_audio',
      'storage_chat_cache_empty',
      'storage_file_not_found',
      'storage_open_file_error',
    ];

    final placeholderRe = RegExp(r'\{[a-z_]+\}');

    test(
        'all 10 locales contain all 99 new storage keys with matching placeholders',
        () {
      final ru = _loadTranslations('ru');
      for (final locale in locales) {
        final data = _loadTranslations(locale);
        for (final key in overhaulKeys) {
          expect(
            data.containsKey(key),
            isTrue,
            reason: 'Missing "$key" in $locale.json',
          );
          expect(
            data[key]!.trim().isNotEmpty,
            isTrue,
            reason: 'Empty "$key" in $locale.json',
          );
          final ruPlaceholders =
              placeholderRe.allMatches(ru[key]!).map((m) => m.group(0)).toSet();
          final locPlaceholders = placeholderRe
              .allMatches(data[key]!)
              .map((m) => m.group(0))
              .toSet();
          expect(
            locPlaceholders,
            equals(ruPlaceholders),
            reason: 'Placeholder mismatch for "$key" in $locale.json',
          );
        }
      }
    });
  });

  group('Cache Accounting Accuracy & Clear Consistency', () {
    late Directory root;
    late Directory cacheDir;
    late Directory supportDir;
    late Directory docsDir;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('theaver_cache_acc_');
      cacheDir = Directory('${root.path}/cache')..createSync(recursive: true);
      supportDir = Directory('${root.path}/support')
        ..createSync(recursive: true);
      docsDir = Directory('${root.path}/docs')..createSync(recursive: true);
      PathProviderPlatform.instance = _MockPathProvider(
        cacheDir,
        supportDir: supportDir,
        docsDir: docsDir,
      );
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
    });

    tearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    test(
        'includes sticker/legacy dirs, excludes OS/internal files, and reports exact freedBytes on clear',
        () async {
      // Real cached media
      final mediaDir = Directory('${cacheDir.path}/theaver_media')
        ..createSync(recursive: true);
      final photo = File('${mediaDir.path}/pic.jpg')
        ..writeAsBytesSync(List<int>.filled(3000, 1));
      final video = File('${mediaDir.path}/vid.mp4')
        ..writeAsBytesSync(List<int>.filled(7000, 2));
      final libImgDir = Directory('${cacheDir.path}/libCachedImageData')
        ..createSync(recursive: true);
      File('${libImgDir.path}/avatar_blob.bin')
          .writeAsBytesSync(List<int>.filled(2500, 3));

      // Sticker caches in ApplicationSupportDirectory (previously missed!)
      final lottieDir = Directory('${supportDir.path}/sticker_lottie_cache')
        ..createSync(recursive: true);
      final lottieFile = File('${lottieDir.path}/abc.json')
        ..writeAsBytesSync(List<int>.filled(1800, 4));
      final rasterDir = Directory('${supportDir.path}/sticker_raster_cache_v2')
        ..createSync(recursive: true);
      final rasterFile = File('${rasterDir.path}/def.webp')
        ..writeAsBytesSync(List<int>.filled(2200, 5));

      // Legacy Documents/theaver_media file (previously missed!)
      final legacyMediaDir = Directory('${docsDir.path}/theaver_media')
        ..createSync(recursive: true);
      File('${legacyMediaDir.path}/old_doc.pdf')
          .writeAsBytesSync(List<int>.filled(4100, 6));

      // Ignored internal/OS/0-byte files that MUST NOT be counted or deleted.
      // Valid alias pointing to surviving video.mp4 stays intact while stale
      // aliases get pruned cleanly during selective cache cleanup.
      final aliasFile = File('${mediaDir.path}/local_aliases.json')
        ..writeAsStringSync(
          '{"obj:video":"${video.uri.pathSegments.last}","obj:stale":"gone.jpg"}',
        );
      final tmpFile = File('${mediaDir.path}/partial.mp4.tmp')
        ..writeAsBytesSync(List<int>.filled(9999, 8));
      final shaderFile = File('${cacheDir.path}/com.android.opengl.shaders_cache')
        ..writeAsBytesSync(List<int>.filled(50000, 9));
      final zeroByte = File('${mediaDir.path}/empty.jpg')..writeAsBytesSync([]);
      final supportUnrelated = File('${supportDir.path}/outbox_files/keep.mp4')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(12345, 7));

      // Check categorization rules directly
      expect(CacheService.shouldIgnoreCacheFile(aliasFile.path), isTrue);
      expect(CacheService.shouldIgnoreCacheFile(tmpFile.path), isTrue);
      expect(CacheService.shouldIgnoreCacheFile(shaderFile.path), isTrue);
      expect(CacheService.categorizeFile(lottieFile.path), equals('other'));
      expect(CacheService.categorizeFile(rasterFile.path), equals('other'));

      final svc = CacheService();
      final extended = await svc.getExtendedStorageStats();
      final basic = await svc.getCacheStats();

      // Exact totals:
      // photos = 3000 + 2500 = 5500
      // videos = 7000
      // files = 4100 (legacy pdf only — NOT local_aliases.json or lottie .json!)
      // other = 1800 + 2200 = 4000 (stickers only — NOT shader/tmp/outbox!)
      expect(extended.breakdown.photos.sizeBytes, equals(5500));
      expect(extended.breakdown.photos.fileCount, equals(2)); // 0-byte empty.jpg excluded from count
      expect(extended.breakdown.videos.sizeBytes, equals(7000));
      expect(extended.breakdown.files.sizeBytes, equals(4100));
      expect(extended.breakdown.other.sizeBytes, equals(4000));
      expect(extended.breakdown.totalBytes, equals(5500 + 7000 + 4100 + 4000));
      expect(extended.stickerEmojiBytes, equals(4000));

      // getCacheStats() and getExtendedStorageStats() must match identically
      expect(basic.totalBytes, equals(extended.breakdown.totalBytes));
      expect(basic.photos.sizeBytes, equals(extended.breakdown.photos.sizeBytes));

      // userVisibleFiles excludes sticker/browser internals
      expect(
        extended.userVisibleFiles.any((f) => f.path == lottieFile.path),
        isFalse,
      );
      expect(
        extended.userVisibleFiles.any((f) => f.path == video.path),
        isTrue,
      );

      // Selective clear of Photos only -> frees 5500 (including libCachedImageData!)
      // and preserves local_aliases.json, video, stickers, and outbox file
      final freedPhotos = await svc.clearCache(
        photos: true,
        videos: false,
        audio: false,
        files: false,
        other: false,
      );
      expect(freedPhotos, equals(5500));
      expect(photo.existsSync(), isFalse);
      expect(video.existsSync(), isTrue);
      expect(aliasFile.existsSync(), isTrue);
      expect(shaderFile.existsSync(), isTrue);
      expect(zeroByte.existsSync(), isFalse); // corrupt 0-byte photo cleaned up
      expect(supportUnrelated.existsSync(), isTrue);

      // Full clear brings total counted cache strictly to 0 B
      final freedRest = await svc.clearCache(
        photos: true,
        videos: true,
        audio: true,
        files: true,
        other: true,
      );
      expect(freedRest, equals(7000 + 4100 + 4000));
      final afterAll = await svc.getExtendedStorageStats();
      expect(afterAll.breakdown.totalBytes, equals(0));
      expect(supportUnrelated.existsSync(), isTrue);
    });
  });

  group('Adaptive Variable-Width Segmented Pill Geometry & Widget Tests', () {
    test('LiquidGlassTabBarLayout partitions variable widths with exact hit-testing and morphing',
        () {
      const layout = LiquidGlassTabBarLayout(
        itemCount: 4,
        width: 346,
        height: 38,
        padding: 3,
        itemWidths: [68.0, 114.0, 66.0, 92.0],
      );

      expect(layout.hasVariableWidths, isTrue);
      // Inner row width = 340 = 68 + 114 + 66 + 92
      expect(layout.itemLeft(0), closeTo(0.0, 1e-6));
      expect(layout.itemWidth(0), closeTo(68.0, 1e-6));
      expect(layout.itemLeft(1), closeTo(68.0, 1e-6));
      expect(layout.itemWidth(1), closeTo(114.0, 1e-6));
      expect(layout.itemLeft(2), closeTo(182.0, 1e-6));
      expect(layout.itemWidth(2), closeTo(66.0, 1e-6));
      expect(layout.itemLeft(3), closeTo(248.0, 1e-6));
      expect(layout.itemWidth(3), closeTo(92.0, 1e-6));

      // Pill width & offset match exact slot bounds at every integer tab
      for (int i = 0; i < 4; i++) {
        expect(layout.pillWidthAt(i.toDouble()), closeTo(layout.itemWidth(i), 1e-6));
        expect(layout.pillOffset(i.toDouble()), closeTo(layout.itemLeft(i), 1e-6));
        expect(layout.fracAt(layout.itemCenter(i)), closeTo(i.toDouble(), 1e-6));
      }

      // Midpoint morph between tab 0 (68) and tab 1 (114) => 91
      expect(layout.pillWidthAt(0.5), closeTo(91.0, 1e-6));

      // Exact slot hit-testing (no overlap between neighbors!)
      expect(layout.indexAt(67.0), equals(0));
      expect(layout.indexAt(69.0), equals(1));
      expect(layout.indexAt(181.0), equals(1));
      expect(layout.indexAt(183.0), equals(2));
      expect(layout.indexAt(247.0), equals(2));
      expect(layout.indexAt(249.0), equals(3));
    });

    testWidgets(
        'TheavSegmentedControl gives wider slot to Мобильная than Всего/Wi-Fi in Glass & M3',
        (WidgetTester tester) async {
      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.full);

      String current = 'all';
      Widget buildBar() {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: StatefulBuilder(
                    builder: (context, setState) => TheavSegmentedControl<String>(
                      expand: true,
                      selected: current,
                      options: const [
                        TheavSegmentOption(value: 'all', label: 'Всего'),
                        TheavSegmentOption(value: 'cellular', label: 'Мобильная'),
                        TheavSegmentOption(value: 'wifi', label: 'Wi-Fi'),
                        TheavSegmentOption(value: 'roaming', label: 'Роуминг'),
                      ],
                      onChanged: (v) => setState(() => current = v),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildBar());
      await tester.pumpAndSettle();

      // Verify animated glass bar received proportional itemWidths where Мобильная > Всего and > Wi-Fi
      final animNav = tester.widget<LiquidGlassAnimatedNavBar>(
        find.byType(LiquidGlassAnimatedNavBar),
      );
      expect(animNav.layout.hasVariableWidths, isTrue);
      expect(animNav.layout.itemWidth(1), greaterThan(animNav.layout.itemWidth(0)));
      expect(animNav.layout.itemWidth(1), greaterThan(animNav.layout.itemWidth(2)));
      // Rest pill at index 0 must NOT extend past index 1's left edge
      expect(
        animNav.layout.pillOffset(0) + animNav.layout.pillWidthAt(0),
        lessThanOrEqualTo(animNav.layout.itemLeft(1) + 0.01),
      );

      // Material 3 mode also renders cleanly and switches accurately on tap
      await glass.setMode(GlassMode.disabled);
      await tester.pumpWidget(buildBar());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Мобильная'));
      await tester.pumpAndSettle();
      expect(current, equals('cellular'));

      await tester.tap(find.text('Wi-Fi'));
      await tester.pumpAndSettle();
      expect(current, equals('wifi'));
    });

    testWidgets(
        'ProfileFloatingSwitcherScaffold gives wider slot to Имя в чатах than Профиль in Glass & Classic',
        (WidgetTester tester) async {
      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.full);
      final pageController = PageController();
      addTearDown(pageController.dispose);

      int selected = 0;
      Widget buildSwitcher(bool glassEnabled) {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 390,
                height: 600,
                child: StatefulBuilder(
                  builder: (context, setState) =>
                      ProfileFloatingSwitcherScaffold(
                    segments: const ['Профиль', 'Имя в чатах'],
                    selectedIndex: selected,
                    pageController: pageController,
                    onTabSelected: (i) => setState(() => selected = i),
                    onBack: () {},
                    glassEnabled: glassEnabled,
                    topMargin: 12,
                    body: PageView(
                      controller: pageController,
                      children: const [SizedBox(), SizedBox()],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildSwitcher(true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final animNav = tester.widget<LiquidGlassAnimatedNavBar>(
        find.byType(LiquidGlassAnimatedNavBar),
      );
      expect(animNav.layout.hasVariableWidths, isTrue);
      expect(animNav.confineToBar, isTrue);
      expect(
        animNav.layout.itemWidth(1),
        greaterThan(animNav.layout.itemWidth(0)),
      );
      expect(
        animNav.layout.pillOffset(0) + animNav.layout.pillWidthAt(0),
        lessThanOrEqualTo(animNav.layout.itemLeft(1) + 0.01),
      );
      expect(tester.takeException(), isNull);

      // Classic mode renders cleanly without overflow and switches tabs
      await glass.setMode(GlassMode.disabled);
      await tester.pumpWidget(buildSwitcher(false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Имя в чатах'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(selected, equals(1));
    });

    testWidgets(
        'EmojiStickerPanel gives proportional widths to Эмодзи / GIF / Стикеры without pill overlap',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final glass = LiquidGlassProvider();
      await glass.setMode(GlassMode.full);

      Widget buildPanel() {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 390,
                height: 360,
                child: EmojiStickerPanel(
                  expandToAvailableHeight: true,
                  onEmojiSelected: (_) {},
                  onStickerSelected: (_) {},
                  onGifSelected: (_) {},
                  onBackspace: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildPanel());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final animNav = tester.widget<LiquidGlassAnimatedNavBar>(
        find.byType(LiquidGlassAnimatedNavBar),
      );
      expect(animNav.layout.hasVariableWidths, isTrue);
      expect(animNav.confineToBar, isTrue);
      // PanelTab order: emoji ('Эмодзи'), gif ('GIF'), sticker ('Стикеры')
      expect(
        animNav.layout.itemWidth(PanelTab.emoji.index),
        greaterThan(animNav.layout.itemWidth(PanelTab.gif.index)),
      );
      expect(
        animNav.layout.itemWidth(PanelTab.sticker.index),
        greaterThan(animNav.layout.itemWidth(PanelTab.gif.index)),
      );
      expect(
        animNav.layout.pillOffset(0) + animNav.layout.pillWidthAt(0),
        lessThanOrEqualTo(animNav.layout.itemLeft(1) + 0.01),
      );

      // Classic mode renders cleanly with proportional slots and no overflow
      await glass.setMode(GlassMode.disabled);
      await tester.pumpWidget(buildPanel());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });

  group('TheavScrollBehavior Glass Overscroll Blackening Protection', () {
    testWidgets(
      'suppresses Android StretchingOverscrollIndicator in Liquid Glass mode and preserves it in Material 3',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (WidgetTester tester) async {
        final glass = LiquidGlassProvider();
        await glass.setMode(GlassMode.full);

        ScrollPhysics? capturedPhysics;
        Widget buildApp() {
          return ChangeNotifierProvider<LiquidGlassProvider>.value(
            value: glass,
            child: MaterialApp(
              scrollBehavior: const TheavScrollBehavior(),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    capturedPhysics =
                        TheavScrollBehavior.settingsPhysicsOf(context);
                    return ListView.builder(
                      physics: capturedPhysics,
                      itemCount: 30,
                      itemBuilder: (_, i) => ListTile(title: Text('Row $i')),
                    );
                  },
                ),
              ),
            ),
          );
        }

        // Liquid Glass full -> NO StretchingOverscrollIndicator + BouncingScrollPhysics
        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();
        expect(find.byType(StretchingOverscrollIndicator), findsNothing);
        expect(capturedPhysics, isA<BouncingScrollPhysics>());

        // Liquid Glass lite -> still NO StretchingOverscrollIndicator
        await glass.setMode(GlassMode.lite);
        await tester.pumpAndSettle();
        expect(find.byType(StretchingOverscrollIndicator), findsNothing);
        expect(capturedPhysics, isA<BouncingScrollPhysics>());

        // Standard Material 3 -> native ClampingScrollPhysics & Android overscroll indicator restored
        await glass.setMode(GlassMode.disabled);
        await tester.pumpAndSettle();
        expect(find.byType(StretchingOverscrollIndicator), findsOneWidget);
        expect(capturedPhysics, isA<ClampingScrollPhysics>());
      },
    );
  });

  group('Animated TheavCheckCircle & Per-Chat Storage Explorer Tests', () {
    testWidgets(
      'TheavCheckCircle animates smoothly on check/uncheck via CustomPaint and supports numbered badges',
      (WidgetTester tester) async {
        bool selected = false;
        int? badgeIndex;

        Widget buildCheck() {
          return MaterialApp(
            home: Scaffold(
              body: Center(
                child: TheavCheckCircle(
                  selected: selected,
                  index: badgeIndex,
                  size: 24,
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildCheck());
        expect(
          find.descendant(
            of: find.byType(TheavCheckCircle),
            matching: find.byType(CustomPaint),
          ),
          findsOneWidget,
        );

        // Toggle selected -> animation runs smoothly over 260ms
        selected = true;
        await tester.pumpWidget(buildCheck());
        await tester.pump(const Duration(milliseconds: 110));
        expect(tester.binding.hasScheduledFrame, isTrue);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Numbered multi-select badge renders cleanly
        badgeIndex = 3;
        await tester.pumpWidget(buildCheck());
        await tester.pumpAndSettle();
        expect(find.text('3'), findsOneWidget);

        // Reverse animation on uncheck settles cleanly with zero exceptions
        selected = false;
        await tester.pumpWidget(buildCheck());
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.binding.hasScheduledFrame, isTrue);
        await tester.pumpAndSettle();
        expect(find.text('3'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ChatStorageDetailScreen browses per-chat media/files/audio, sorts, and multi-selects cleanly',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await SettingsService().init();
        final provider = StorageSettingsProvider();
        final now = DateTime.now();

        final photoEntry = CachedFileEntry(
          path: '/tmp/chat_photo_1.jpg',
          fileName: 'a91f0c.jpg',
          displayName: 'Отпуск.jpg',
          category: 'photos',
          sizeBytes: 3 * 1024 * 1024,
          modifiedAt: now.subtract(const Duration(hours: 2)),
          chatId: 'chat_1',
          chatName: 'Дизайн-команда',
          messageType: 'image',
        );
        final videoEntry = CachedFileEntry(
          path: '/tmp/chat_video_1.mp4',
          fileName: 'b22d1a.mp4',
          displayName: 'Демо.mp4',
          category: 'videos',
          sizeBytes: 8 * 1024 * 1024,
          modifiedAt: now.subtract(const Duration(days: 1)),
          chatId: 'chat_1',
          chatName: 'Дизайн-команда',
          messageType: 'video',
          durationSeconds: 42,
        );
        final docEntry = CachedFileEntry(
          path: '/tmp/chat_doc_1.pdf',
          fileName: 'c33e2b.pdf',
          displayName: 'Отчёт_2026.pdf',
          category: 'files',
          sizeBytes: 5 * 1024 * 1024,
          modifiedAt: now.subtract(const Duration(hours: 5)),
          chatId: 'chat_1',
          chatName: 'Дизайн-команда',
          messageType: 'file',
        );
        final audioEntry = CachedFileEntry(
          path: '/tmp/chat_voice_1.ogg',
          fileName: 'd44f3c.ogg',
          category: 'audio',
          sizeBytes: 512 * 1024,
          modifiedAt: now.subtract(const Duration(minutes: 30)),
          chatId: 'chat_1',
          chatName: 'Дизайн-команда',
          messageType: 'voice',
          durationSeconds: 18,
        );

        final detail = ChatCacheDetail(
          chatId: 'chat_1',
          chatName: 'Дизайн-команда',
          chatType: 'group',
          totalBytes: 16 * 1024 * 1024 + 512 * 1024,
          fileCount: 4,
          photosBytes: 3 * 1024 * 1024,
          photosCount: 1,
          videosBytes: 8 * 1024 * 1024,
          videosCount: 1,
          filesBytes: 5 * 1024 * 1024,
          filesCount: 1,
          audioBytes: 512 * 1024,
          audioCount: 1,
          files: [videoEntry, docEntry, photoEntry, audioEntry],
        );

        provider.seedForTesting(
          breakdown: const CacheBreakdown(
            totalBytes: 16 * 1024 * 1024 + 512 * 1024,
            photos: CacheCategoryInfo(
              key: 'photos',
              sizeBytes: 3 * 1024 * 1024,
              fileCount: 1,
            ),
            videos: CacheCategoryInfo(
              key: 'videos',
              sizeBytes: 8 * 1024 * 1024,
              fileCount: 1,
            ),
            audio: CacheCategoryInfo(
              key: 'audio',
              sizeBytes: 512 * 1024,
              fileCount: 1,
            ),
            files: CacheCategoryInfo(
              key: 'files',
              sizeBytes: 5 * 1024 * 1024,
              fileCount: 1,
            ),
            other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
          ),
          extendedStats: ExtendedStorageStats(
            breakdown: const CacheBreakdown(
              totalBytes: 16 * 1024 * 1024 + 512 * 1024,
              photos: CacheCategoryInfo(
                key: 'photos',
                sizeBytes: 3 * 1024 * 1024,
                fileCount: 1,
              ),
              videos: CacheCategoryInfo(
                key: 'videos',
                sizeBytes: 8 * 1024 * 1024,
                fileCount: 1,
              ),
              audio: CacheCategoryInfo(
                key: 'audio',
                sizeBytes: 512 * 1024,
                fileCount: 1,
              ),
              files: CacheCategoryInfo(
                key: 'files',
                sizeBytes: 5 * 1024 * 1024,
                fileCount: 1,
              ),
              other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
            ),
            allFiles: [videoEntry, docEntry, photoEntry, audioEntry],
          ),
          chatDetails: [detail],
        );

        final glass = LiquidGlassProvider();
        await glass.setMode(GlassMode.disabled);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<StorageSettingsProvider>.value(
                value: provider,
              ),
            ],
            child: MaterialApp(
              locale: const Locale('ru'),
              localizationsDelegates: [
                _MapLocalizationsDelegate(ruMap),
              ],
              home: ChatStorageDetailScreen(
                provider: provider,
                initialChat: detail,
                resolvedName: 'Дизайн-команда',
                isPrivate: false,
                isPrivateHuman: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Media tab is active by default; scroll down to the explorer grid
        expect(find.text('Дизайн-команда'), findsWidgets);
        await tester.drag(find.byType(ListView), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.text('0:42'), findsOneWidget);
        expect(find.text('По размеру'), findsOneWidget);

        // Toggle sort to By Date
        await tester.ensureVisible(find.text('По размеру'));
        await tester.tap(find.text('По размеру'));
        await tester.pumpAndSettle();
        expect(find.text('По дате'), findsOneWidget);

        // Switch to Files tab and verify original displayName is shown
        final filesTab = find.descendant(
          of: find.byType(TheavSegmentedControl<String>),
          matching: find.text('Файлы'),
        );
        await tester.ensureVisible(filesTab);
        await tester.tap(filesTab);
        await tester.pumpAndSettle();
        expect(find.text('Отчёт_2026.pdf'), findsOneWidget);
        expect(find.text('PDF'), findsOneWidget);

        // Select all files -> floating delete button shows count + size
        await tester.ensureVisible(find.text('Выбрать все'));
        await tester.tap(find.text('Выбрать все'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Удалить выбранные (1)'), findsOneWidget);
        expect(find.text('Снять'), findsOneWidget);

        // Switch to Audio tab and verify voice message row renders cleanly
        final audioTab = find.descendant(
          of: find.byType(TheavSegmentedControl<String>),
          matching: find.text('Аудио'),
        );
        await tester.ensureVisible(audioTab);
        await tester.tap(audioTab);
        await tester.pumpAndSettle();
        expect(find.text('Голосовое сообщение'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TheavSteppedSlider has zero RenderFlex overflow at 320px width and 1.4x text scale with long Russian labels',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        int selectedIdx = 6;
        final fullLabels = [
          '500 МБ',
          '1 ГБ',
          '2 ГБ',
          '5 ГБ',
          '16 ГБ',
          '32 ГБ',
          'Без ограничений',
        ];
        final compactTicks = [
          for (final mb in const [500, 1024, 2048, 5120, 16384, 32768, 0])
            StorageVisualTokens.formatMaxCacheTick(mb),
        ];

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(1.4),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    TheavSteppedSlider(
                      title: 'Максимальный размер кэша',
                      labels: fullLabels,
                      tickLabels: compactTicks,
                      selectedIndex: selectedIdx,
                      onChanged: (idx) => selectedIdx = idx,
                    ),
                    // Also test extreme crowding without compact ticks (full Russian labels)
                    TheavSteppedSlider(
                      title: 'Лимит размера файла',
                      labels: const [
                        '1 МБ',
                        '3 МБ',
                        '5 МБ',
                        '10 МБ',
                        '25 МБ',
                        '50 МБ',
                        '100 МБ',
                        'Без ограничений',
                      ],
                      selectedIndex: 7,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Без ограничений'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CachedMediaThumbnailGrid enforces EdgeInsets.zero padding under MediaQuery top inset (zero blank gap)',
      (WidgetTester tester) async {
        final now = DateTime.now();
        final entry = CachedFileEntry(
          path: '/tmp/gap_check_photo.jpg',
          fileName: 'gap_check_photo.jpg',
          category: 'photos',
          sizeBytes: 1024 * 1024,
          modifiedAt: now,
        );

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 64, bottom: 34),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    const SizedBox(key: ValueKey('toolbar_anchor'), height: 36),
                    CachedMediaThumbnailGrid(
                      files: [entry],
                      selectedPaths: const <String>{},
                      onToggleSelect: (_) {},
                      emptyMessage: 'empty',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final grid = tester.widget<GridView>(find.byType(GridView));
        expect(grid.padding, equals(EdgeInsets.zero));

        final toolbarBottom =
            tester.getBottomLeft(find.byKey(const ValueKey('toolbar_anchor'))).dy;
        final gridTop = tester.getTopLeft(find.byType(GridView)).dy;
        expect(
          (gridTop - toolbarBottom).abs(),
          lessThanOrEqualTo(1.0),
          reason: 'GridView must not inherit MediaQuery.padding.top gap',
        );
      },
    );

    test(
      'CacheService filters orphaned obj_thumbnails_* files from userVisibleFiles',
      () {
        expect(
          CacheService.isAuxiliaryThumbnailPath(
            '/data/user/0/app.theaver/cache/theaver_media/obj_thumbnails_video123.jpg',
          ),
          isTrue,
        );
        expect(
          CacheService.isAuxiliaryThumbnailPath(
            '/data/user/0/app.theaver/cache/theaver_media/obj_photos_vacation.jpg',
          ),
          isFalse,
        );

        final now = DateTime.now();
        final stats = ExtendedStorageStats(
          breakdown: CacheBreakdown.empty(),
          allFiles: [
            CachedFileEntry(
              path: '/cache/theaver_media/obj_thumbnails_clip.jpg',
              fileName: 'obj_thumbnails_clip.jpg',
              category: 'photos',
              sizeBytes: 12000,
              modifiedAt: now,
            ),
            CachedFileEntry(
              path: '/cache/theaver_media/obj_photos_real.jpg',
              fileName: 'obj_photos_real.jpg',
              category: 'photos',
              sizeBytes: 500000,
              modifiedAt: now,
            ),
          ],
        );

        expect(stats.userVisibleFiles.length, equals(1));
        expect(stats.userVisibleFiles.single.fileName, equals('obj_photos_real.jpg'));
      },
    );
  });
}
