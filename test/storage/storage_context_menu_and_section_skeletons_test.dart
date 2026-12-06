import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/storage_screen.dart';
import 'package:theaver/screens/settings/storage_usage_screen.dart';
import 'package:theaver/services/cache_service.dart';
import 'package:theaver/services/device_storage_info_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/storage_settings_provider.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/storage/device_disk_bar.dart';
import 'package:theaver/widgets/storage/storage_donut_chart.dart';
import 'package:theaver/widgets/storage/storage_media_explorer.dart';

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

class _MapLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> map;
  const _MapLocalizationsDelegate(this.map);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _MapLocalizations(locale, map);

  @override
  bool shouldReload(covariant _MapLocalizationsDelegate old) => false;
}

Map<String, String> _loadRuStrings() {
  final raw = jsonDecode(File('assets/l10n/ru.json').readAsStringSync())
      as Map<String, dynamic>;
  return raw.map((k, v) => MapEntry(k, v.toString()));
}

Widget _wrapTestApp(
  Widget child, {
  required Map<String, String> l10nMap,
  StorageSettingsProvider? storageProvider,
}) {
  Widget app = MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('en')],
    localizationsDelegates: [
      _MapLocalizationsDelegate(l10nMap),
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    theme: ThemeData.light(useMaterial3: true),
    home: TheavSkeletonThemeAdapter(child: child),
  );
  final providers = <ChangeNotifierProvider>[
    ChangeNotifierProvider<LiquidGlassProvider>(
      create: (_) => LiquidGlassProvider(),
    ),
    if (storageProvider != null)
      ChangeNotifierProvider<StorageSettingsProvider>.value(
        value: storageProvider,
      ),
  ];
  return MultiProvider(providers: providers, child: app);
}

void main() {
  late Map<String, String> ruStrings;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().init();
    ruStrings = _loadRuStrings();
  });

  group('TheavContextMenu & Storage Media/Files Context Menus', () {
    testWidgets('showTheavContextMenu clamps inside viewport and returns picked action',
        (tester) async {
      String? picked;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    picked = await showTheavContextMenu<String>(
                      context: ctx,
                      // Near bottom-right corner to verify viewport clamping
                      anchorPosition: const Offset(790, 590),
                      headerTitle: 'photo_01.jpg',
                      headerSubtitle: '4.2 MB',
                      items: const [
                        TheavContextMenuItem(
                          value: 'show',
                          label: 'Показать в чате',
                        ),
                        TheavContextMenuItem(
                          value: 'delete',
                          label: 'Удалить из кэша',
                          isDestructive: true,
                          dividerBefore: true,
                        ),
                      ],
                    );
                  },
                  child: const Text('Open Menu'),
                ),
              ),
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Menu'));
      await tester.pumpAndSettle();

      expect(find.text('photo_01.jpg'), findsOneWidget);
      expect(find.text('Показать в чате'), findsOneWidget);
      expect(find.text('Удалить из кэша'), findsOneWidget);

      final rect = tester.getRect(find.text('Удалить из кэша'));
      expect(rect.right, lessThanOrEqualTo(800.0));
      expect(rect.bottom, lessThanOrEqualTo(600.0));

      await tester.tap(find.text('Удалить из кэша'));
      await tester.pumpAndSettle();
      expect(picked, 'delete');
    });

    testWidgets(
        'CachedMediaThumbnailGrid opens context menu on long-press and right-click with Show in Chat, Select, Delete',
        (tester) async {
      final toggled = <String>[];
      final deleted = <String>[];
      final entry = CachedFileEntry(
        path: '/tmp/nonexistent_photo.jpg',
        fileName: 'photo_1.jpg',
        displayName: 'sunset.jpg',
        category: 'photos',
        sizeBytes: 2 * 1024 * 1024,
        modifiedAt: DateTime(2026, 12, 1),
        chatId: 'chat_42',
        chatName: 'Friends',
        messageId: 'msg_99',
        messageType: 'image',
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: CachedMediaThumbnailGrid(
              files: [entry],
              selectedPaths: const <String>{},
              onToggleSelect: (e) => toggled.add(e.path),
              onDeleteEntry: (e) async {
                deleted.add(e.path);
                return true;
              },
              emptyMessage: 'Empty',
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pump();

      // 1. Mobile long-press opens compact context menu
      await tester.longPress(find.text(entry.sizeHuman));
      await tester.pumpAndSettle();

      expect(find.text('Показать в чате'), findsOneWidget);
      expect(find.text('Открыть'), findsOneWidget);
      expect(find.text('Переслать'), findsOneWidget);
      expect(find.text('Выбрать'), findsOneWidget);
      expect(find.text('Удалить из кэша'), findsOneWidget);

      await tester.tap(find.text('Выбрать'));
      await tester.pumpAndSettle();
      expect(toggled, [entry.path]);

      // 2. Desktop right-click (secondary mouse button) also opens menu
      final center = tester.getCenter(find.text(entry.sizeHuman));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Удалить из кэша'), findsOneWidget);
      await tester.tap(find.text('Удалить из кэша'));
      await tester.pumpAndSettle();
      expect(deleted, [entry.path]);
    });

    testWidgets(
        'CachedFilesListSection hides Show in Chat & Forward when entry has no chatId/messageId',
        (tester) async {
      final orphanDoc = CachedFileEntry(
        path: '/tmp/orphan.pdf',
        fileName: 'orphan.pdf',
        displayName: 'orphan.pdf',
        category: 'files',
        sizeBytes: 512 * 1024,
        modifiedAt: DateTime(2026, 12, 1),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: CachedFilesListSection(
              files: [orphanDoc],
              selectedPaths: const <String>{},
              onToggleSelect: (_) {},
              onDeleteEntry: (_) async => true,
              emptyMessage: 'Empty',
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pump();

      final center = tester.getCenter(find.text('orphan.pdf'));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Показать в чате'), findsNothing);
      expect(find.text('Переслать'), findsNothing);
      expect(find.text('Открыть'), findsOneWidget);
      expect(find.text('Выбрать'), findsOneWidget);
      expect(find.text('Удалить из кэша'), findsOneWidget);
    });

    testWidgets(
        'StorageUsageScreen Chats tab opens context menu on right-click and toggles Keep Forever',
        (tester) async {
      final provider = StorageSettingsProvider();
      provider.seedForTesting(
        breakdown: const CacheBreakdown(
          photos: CacheCategoryInfo(
            key: 'photos',
            sizeBytes: 1024 * 1024,
            fileCount: 1,
          ),
          videos: CacheCategoryInfo(key: 'videos', sizeBytes: 0, fileCount: 0),
          audio: CacheCategoryInfo(key: 'audio', sizeBytes: 0, fileCount: 0),
          files: CacheCategoryInfo(key: 'files', sizeBytes: 0, fileCount: 0),
          other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
          totalBytes: 1024 * 1024,
        ),
        chatDetails: const [
          ChatCacheDetail(
            chatId: 'chat_1',
            chatName: 'Design Team',
            chatType: 'group',
            totalBytes: 1024 * 1024,
            fileCount: 1,
            photosBytes: 1024 * 1024,
            photosCount: 1,
          ),
        ],
        notify: false,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          StorageUsageScreen(provider: provider, skipNetworkLoad: true),
          l10nMap: ruStrings,
          storageProvider: provider,
        ),
      );
      await tester.pumpAndSettle();

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Design Team'),
        260,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.text('Design Team'));
      final gesture = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Открыть чат'), findsOneWidget);
      expect(find.text('Хранить кэш всегда'), findsOneWidget);
      expect(find.text('Очистить кэш чата'), findsOneWidget);

      await tester.tap(find.text('Хранить кэш всегда'));
      await tester.pumpAndSettle();
      expect(provider.settings.keepExceptions['chat_1'], 'forever');
    });
  });

  group('Progressive Per-Section Skeletons', () {
    testWidgets(
        'StorageUsageScreen shows independent section skeletons while keeping static settings visible',
        (tester) async {
      final provider = StorageSettingsProvider();
      provider.seedForTesting(
        isLocalSummaryLoading: true,
        isDiskInfoLoading: true,
        isChatsLoading: true,
        isCloudLoading: true,
        notify: false,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          StorageUsageScreen(provider: provider, skipNetworkLoad: true),
          l10nMap: ruStrings,
          storageProvider: provider,
        ),
      );
      await tester.pump();

      // Static controls & category titles are visible immediately (NO full-screen skeleton)
      expect(find.byType(TheavStorageUsageSkeleton), findsNothing);
      expect(find.text('На устройстве'), findsOneWidget);
      expect(find.text('В облаке'), findsOneWidget);
      expect(find.byType(TheavStorageDonutSectionSkeleton), findsOneWidget);
      expect(find.byType(TheavStorageDiskBarSkeleton), findsOneWidget);
      expect(find.byType(TheavInlineValueSkeleton), findsWidgets);

      // Scroll down to verify static settings & Chats section skeleton are mounted independently
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Автоудаление кэшированных медиа'),
        240,
        scrollable: scrollable,
      );
      await tester.pump();
      expect(find.text('Автоудаление кэшированных медиа'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byType(TheavStorageChatsListSkeleton),
        240,
        scrollable: scrollable,
      );
      await tester.pump();
      expect(find.byType(TheavStorageChatsListSkeleton), findsOneWidget);

      // Switching bottom tab to 'Медиа' swaps to 3-column media grid skeleton
      await tester.tap(find.text('Медиа'));
      await tester.pump();
      expect(find.byType(TheavStorageMediaGridSkeleton), findsOneWidget);

      // Switching to 'Крупные' swaps to files list skeleton
      await tester.tap(find.text('Крупные'));
      await tester.pump();
      expect(find.byType(TheavStorageFilesListSkeleton), findsOneWidget);

      // Now resolve local summary & disk info while chats & cloud are STILL loading!
      provider.seedForTesting(
        breakdown: const CacheBreakdown(
          photos: CacheCategoryInfo(
            key: 'photos',
            sizeBytes: 5 * 1024 * 1024,
            fileCount: 3,
          ),
          videos: CacheCategoryInfo(key: 'videos', sizeBytes: 0, fileCount: 0),
          audio: CacheCategoryInfo(key: 'audio', sizeBytes: 0, fileCount: 0),
          files: CacheCategoryInfo(key: 'files', sizeBytes: 0, fileCount: 0),
          other: CacheCategoryInfo(key: 'other', sizeBytes: 0, fileCount: 0),
          totalBytes: 5 * 1024 * 1024,
        ),
        diskInfo: const DeviceDiskInfo(
          totalBytes: 128 * 1024 * 1024 * 1024,
          freeBytes: 64 * 1024 * 1024 * 1024,
          availableBytes: 64 * 1024 * 1024 * 1024,
        ),
        isLocalSummaryLoading: false,
        isDiskInfoLoading: false,
        isChatsLoading: true,
        isCloudLoading: true,
        notify: true,
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Switch back to 'Чаты': chats skeleton is STILL active independently
      await tester.tap(find.text('Чаты'));
      await tester.pump();
      expect(find.byType(TheavStorageChatsListSkeleton), findsOneWidget);

      // Scroll back to top: donut & disk bar are already resolved!
      await tester.drag(scrollable, const Offset(0, 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StorageDonutChart), findsOneWidget);
      expect(find.byType(DeviceDiskBar), findsOneWidget);
    });

    testWidgets(
        'StorageScreen keeps Auto-Download settings visible while only hub summary shows skeleton',
        (tester) async {
      final provider = StorageSettingsProvider();
      provider.seedForTesting(
        isLocalSummaryLoading: true,
        isDiskInfoLoading: true,
        isChatsLoading: true,
        notify: false,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const StorageScreen(skipNetworkLoad: true),
          l10nMap: ruStrings,
          storageProvider: provider,
        ),
      );
      await tester.pump();

      expect(find.byType(TheavStorageHubSkeleton), findsNothing);
      expect(find.byType(TheavHeaderBannerSkeleton), findsOneWidget);
      expect(find.byType(TheavInlineValueSkeleton), findsOneWidget);
      expect(find.text('Использование памяти'), findsOneWidget);
      expect(find.text('Использование сети'), findsOneWidget);
    });
  });

  group('Storage Context Menu Localization (All 10 Locales)', () {
    const locales = [
      'ru',
      'en',
      'de',
      'es',
      'fr',
      'it',
      'ja',
      'ko',
      'pt',
      'zh',
    ];
    const newKeys = [
      'storage_menu_show_in_chat',
      'storage_menu_open',
      'storage_menu_play',
      'storage_menu_pause',
      'storage_menu_show_in_folder',
      'storage_menu_select',
      'storage_menu_deselect',
      'storage_menu_delete_from_cache',
      'storage_menu_open_chat',
      'storage_menu_unprotect_chat',
      'storage_menu_clear_chat_cache',
      'storage_open_folder_error',
      'storage_chat_protected_toast',
      'storage_chat_unprotected_toast',
    ];

    for (final loc in locales) {
      test('Locale $loc.json contains all storage context menu keys', () {
        final data = jsonDecode(
          File('assets/l10n/$loc.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        for (final key in newKeys) {
          expect(data[key], isA<String>(), reason: '$loc missing $key');
          expect((data[key] as String).trim(), isNotEmpty);
        }
      });
    }
  });
}
