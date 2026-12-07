import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/storage_screen.dart';
import 'package:theaver/screens/settings/storage_usage_screen.dart';
import 'package:theaver/services/cache_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/network_usage_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/storage_settings_provider.dart';
import 'package:theaver/widgets/storage/storage_donut_chart.dart';

class _TestAppLocalizations extends AppLocalizations {
  final Map<String, String> translations;
  _TestAppLocalizations(super.locale, this.translations);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var result = translations[key] ?? key;
    if (params != null) {
      params.forEach((k, v) {
        result = result.replaceAll('{$k}', v);
      });
    }
    return result;
  }
}

class _TestAppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> translations;
  const _TestAppLocalizationsDelegate(this.translations);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _TestAppLocalizations(locale, translations);

  @override
  bool shouldReload(_TestAppLocalizationsDelegate old) => false;
}

Map<String, String> _loadRuTranslations() {
  final raw = File('assets/l10n/ru.json').readAsStringSync();
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  return decoded.map((k, v) => MapEntry(k, v.toString()));
}

const CacheBreakdown _kSampleBreakdown = CacheBreakdown(
  totalBytes: 157286400, // 150 MB
  photos: CacheCategoryInfo(key: 'photos', sizeBytes: 52428800, fileCount: 120),
  videos: CacheCategoryInfo(key: 'videos', sizeBytes: 73400320, fileCount: 15),
  audio: CacheCategoryInfo(key: 'audio', sizeBytes: 15728640, fileCount: 40),
  files: CacheCategoryInfo(key: 'files', sizeBytes: 10485760, fileCount: 5),
  other: CacheCategoryInfo(key: 'other', sizeBytes: 5242880, fileCount: 2),
);

Widget _buildStorageTestApp({
  required LiquidGlassProvider glassProvider,
  required Map<String, String> translations,
  StorageSettingsProvider? storageProvider,
  ThemeMode themeMode = ThemeMode.light,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>.value(value: glassProvider),
      ChangeNotifierProvider<NetworkUsageService>.value(
        value: NetworkUsageService.instance,
      ),
      if (storageProvider != null)
        ChangeNotifierProvider<StorageSettingsProvider>.value(
          value: storageProvider,
        ),
    ],
    child: MaterialApp(
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      themeMode: themeMode,
      locale: const Locale('ru'),
      localizationsDelegates: [
        _TestAppLocalizationsDelegate(translations),
      ],
      home: const StorageScreen(
        skipNetworkLoad: true,
        initialBreakdown: _kSampleBreakdown,
      ),
    ),
  );
}

void main() {
  late Map<String, String> ruTranslations;

  setUpAll(() {
    ruTranslations = _loadRuTranslations();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'storage_keep_media': '1month',
      'storage_max_cache_size': 1073741824, // 1 GB
    });
    await SettingsService().init();
    await NetworkUsageService.instance.init();
  });

  group('StorageScreen Redesigned Hub & Drill-Down Tests', () {
    testWidgets('Renders Material 3 hub and drills down into StorageUsageScreen',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.disabled);

      await tester.pumpWidget(
        _buildStorageTestApp(
          glassProvider: glassProvider,
          translations: ruTranslations,
        ),
      );
      await tester.pumpAndSettle();

      // Hub title and core sections
      expect(find.text('Данные и хранилище'), findsWidgets);
      expect(find.text('Использование памяти'), findsOneWidget);
      expect(find.text('Использование сети'), findsOneWidget);
      expect(find.text('150 MB'), findsWidgets);
      expect(find.text('При использовании мобильного интернета'), findsOneWidget);
      expect(find.text('При подключении к Wi-Fi'), findsOneWidget);
      expect(find.text('В роуминге'), findsOneWidget);

      // Drill down to Storage Usage
      await tester.tap(find.text('Использование памяти'));
      await tester.pumpAndSettle();

      expect(find.byType(StorageUsageScreen), findsOneWidget);
      expect(find.byType(StorageDonutChart), findsOneWidget);
      expect(find.text('Фото'), findsOneWidget);
      expect(find.text('Видео'), findsOneWidget);
      expect(find.text('Аудио'), findsOneWidget);
      expect(find.text('Файлы'), findsWidgets);
      expect(find.text('Прочее'), findsOneWidget);
      expect(find.textContaining('Очистить кэш'), findsOneWidget);
    });

    testWidgets(
        'Category checkbox toggles live donut selection and keep-media + cache limit persist',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.disabled);

      final storageProvider = StorageSettingsProvider()
        ..seedForTesting(breakdown: _kSampleBreakdown, notify: false);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>.value(
              value: glassProvider,
            ),
            ChangeNotifierProvider<StorageSettingsProvider>.value(
              value: storageProvider,
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: [
              _TestAppLocalizationsDelegate(ruTranslations),
            ],
            home: StorageUsageScreen(
              provider: storageProvider,
              skipNetworkLoad: true,
              initialBreakdown: _kSampleBreakdown,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially all 150 MB selected
      expect(find.text('150 MB'), findsWidgets);

      // Uncheck Photos (50 MB) -> selected amount updates to 100 MB
      await tester.tap(find.text('Фото'));
      await tester.pumpAndSettle();
      expect(find.text('100 MB'), findsWidgets);

      // Scroll to Auto-remove Private Chats and pick "3 дня"
      await tester.scrollUntilVisible(find.text('Личные чаты'), 200);
      await tester.tap(find.text('Личные чаты'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('3 дня'));
      await tester.pumpAndSettle();

      expect(SettingsService().storageSettings.keepPrivateChats, equals('3days'));
      expect(await CacheService().getKeepMediaPeriod(), equals('3days'));

      // Scroll to cache limit section and update via provider (stepped slider)
      await tester.scrollUntilVisible(find.text('Максимальный размер кэша'), 200);
      expect(find.text('Максимальный размер кэша'), findsOneWidget);
      await storageProvider.setMaxCacheSize(2147483648); // 2 GB
      await tester.pumpAndSettle();

      expect(
        SettingsService().storageSettings.maxCacheSizeBytes,
        equals(2147483648),
      );
      expect(find.text('2 GB'), findsWidgets);
    });

    testWidgets('Renders Liquid Glass design in Dark mode without errors',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.full);

      await tester.pumpWidget(
        _buildStorageTestApp(
          glassProvider: glassProvider,
          translations: ruTranslations,
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Использование памяти'), findsOneWidget);
      expect(find.text('Использование сети'), findsOneWidget);

      await tester.tap(find.text('Использование памяти'));
      await tester.pumpAndSettle();

      expect(find.byType(StorageDonutChart), findsOneWidget);
      expect(find.text('На устройстве'), findsOneWidget);
      expect(find.text('В облаке'), findsOneWidget);
    });
  });
}
