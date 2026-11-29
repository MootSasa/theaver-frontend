import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/glass_mode.dart';
import 'package:theaver/widgets/theme/demo_showcase_scenes.dart';

import 'real_marketing_scenes_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  Directory? tempCacheDir;

  setUpAll(() {
    tempCacheDir = Directory.systemTemp.createTempSync('theaver_scene_cache_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempCacheDir!.path;
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (tempCacheDir != null && tempCacheDir!.existsSync()) {
      tempCacheDir!.deleteSync(recursive: true);
    }
  });

  testWidgets('DemoShowcaseScene builds cleanly across locales and themes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(registerRealAppFonts);
    final enMap = await tester.runAsync(() => readL10nJson('en')) ?? const {};
    final ruMap = await tester.runAsync(() => readL10nJson('ru')) ?? const {};

    try {
      for (var i = 0; i < DemoShowcaseSceneId.values.length; i++) {
        final scene = DemoShowcaseSceneId.values[i];
        final isRu = i.isOdd;
        final locale = Locale(isRu ? 'ru' : 'en');
        final l10n = JsonAssetLocalizations(
          locale,
          isRu ? ruMap : enMap,
          enMap,
        );
        AppLocalizations.debugCurrent = l10n;
        await tester.binding.setSurfaceSize(scene.logicalSize);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: const [Locale('en'), Locale('ru')],
            localizationsDelegates: [
              FixedL10nDelegate(l10n),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: DemoShowcaseScene(
              key: ValueKey('smoke_${scene.slug}'),
              sceneId: scene,
              brightness: i.isEven ? Brightness.light : Brightness.dark,
              glassModeOverride: GlassMode.lite,
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(DemoShowcaseScene), findsOneWidget);
      }
    } finally {
      await tester.binding.setSurfaceSize(null);
    }
  });

  final exportDir = Platform.environment['EXPORT_SCENES_DIR'] ?? '';
  if (exportDir.trim().isEmpty) {
    return;
  }

  testWidgets(
    'Export real production @2x marketing scenes to EXPORT_SCENES_DIR',
    (tester) async {
      final sceneAssetsDir = Platform.environment['EXPORT_SCENE_ASSETS_DIR'] ??
          '../website/scripts/scene-assets';
      final miniAppRendersDir =
          Platform.environment['EXPORT_MINIAPP_RENDERS_DIR'] ??
              '$exportDir/_miniapp';
      final glassEnv =
          (Platform.environment['EXPORT_GLASS_MODE'] ?? 'full').toLowerCase();
      final glassMode =
          glassEnv == 'lite' ? GlassMode.lite : GlassMode.full;

      await exportRealMarketingScenes(
        tester,
        exportDir: exportDir,
        sceneAssetsDir: sceneAssetsDir,
        miniAppRendersDir: miniAppRendersDir,
        glassMode: glassMode,
      );
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
