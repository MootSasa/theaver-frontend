import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/glass_mode.dart';
import 'package:theaver/widgets/theme/demo_showcase_scenes.dart';

class _JsonAssetLocalizations extends AppLocalizations {
  _JsonAssetLocalizations(
    super.locale,
    this._primaryMap,
    this._fallbackMap,
  );

  final Map<String, String> _primaryMap;
  final Map<String, String> _fallbackMap;

  @override
  bool hasKey(String key) =>
      _primaryMap.containsKey(key) || _fallbackMap.containsKey(key);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var str = _primaryMap[key] ?? _fallbackMap[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        str = str.replaceAll('{$k}', v);
      });
    }
    return str;
  }
}

class _FixedL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _FixedL10nDelegate(this.l10n);

  final AppLocalizations l10n;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async => l10n;

  @override
  bool shouldReload(_FixedL10nDelegate old) => old.l10n != l10n;
}

Future<Map<String, String>> _readL10nJson(String code) async {
  final file = File('assets/l10n/$code.json');
  final raw = await file.readAsString();
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  return decoded.map((k, v) => MapEntry(k, v.toString()));
}

Future<void> _loadFontFiles(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var loadedAny = false;
  for (final p in paths) {
    final f = File(p);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      loadedAny = true;
    }
  }
  if (loadedAny) {
    await loader.load();
  }
}

Future<void> _registerShowcaseFonts() async {
  const notoPaths = [
    '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Italic.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-BoldItalic.ttf',
  ];
  for (final family in [
    'Roboto',
    'Noto Sans',
    'FlutterTest',
    'Ahem',
    'sans-serif',
    'Inter',
    '.SF Pro Text',
    '.SF Pro Display',
    'SF Pro Text',
    'SF Pro Display',
  ]) {
    await _loadFontFiles(family, notoPaths);
  }

  await _loadFontFiles('JetBrains Mono', [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
  ]);
  await _loadFontFiles('monospace', [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
  ]);
  await _loadFontFiles('AppleColorEmoji', ['assets/fonts/AppleColorEmoji.ttf']);

  final materialCandidates = <String>[
    '/mnt/wsl/Glinuxhomevhdx/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ];
  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.isNotEmpty) {
    materialCandidates.insert(
      0,
      '$envRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
  }
  await _loadFontFiles('MaterialIcons', materialCandidates);
}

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
    await tester.runAsync(_registerShowcaseFonts);
    final enMap = await tester.runAsync(() => _readL10nJson('en')) ?? const {};
    final ruMap = await tester.runAsync(() => _readL10nJson('ru')) ?? const {};

    try {
      for (var i = 0; i < DemoShowcaseSceneId.values.length; i++) {
        final scene = DemoShowcaseSceneId.values[i];
        final isRu = i.isOdd;
        final locale = Locale(isRu ? 'ru' : 'en');
        final l10n = _JsonAssetLocalizations(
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
              _FixedL10nDelegate(l10n),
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
    'Export all 36 localized @2x marketing scenes to EXPORT_SCENES_DIR',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.runAsync(_registerShowcaseFonts);
      final enMap = await tester.runAsync(() => _readL10nJson('en')) ?? const {};
      final ruMap = await tester.runAsync(() => _readL10nJson('ru')) ?? const {};

      final glassEnv =
          (Platform.environment['EXPORT_GLASS_MODE'] ?? 'lite').toLowerCase();
      final glassMode =
          glassEnv == 'full' ? GlassMode.full : GlassMode.lite;

      debugDisableShadows = false;
      try {
        for (final localeCode in ['en', 'ru']) {
          final primary = localeCode == 'ru' ? ruMap : enMap;
          final locale = Locale(localeCode);
          final l10n = _JsonAssetLocalizations(locale, primary, enMap);
          AppLocalizations.debugCurrent = l10n;

          final outLocaleDir = Directory('$exportDir/$localeCode');
          await tester.runAsync(() => outLocaleDir.create(recursive: true));

          for (final brightness in [Brightness.light, Brightness.dark]) {
            final themeSlug =
                brightness == Brightness.dark ? 'dark' : 'light';

            for (final scene in DemoShowcaseSceneId.values) {
              final boundaryKey = GlobalKey();
              final logicalSize = scene.logicalSize;
              tester.view.devicePixelRatio = 1.0;
              await tester.binding.setSurfaceSize(logicalSize);

              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData(
                    size: logicalSize,
                    devicePixelRatio: 2.0,
                  ),
                  child: MaterialApp(
                    debugShowCheckedModeBanner: false,
                    locale: locale,
                    supportedLocales: const [Locale('en'), Locale('ru')],
                    localizationsDelegates: [
                      _FixedL10nDelegate(l10n),
                      GlobalMaterialLocalizations.delegate,
                      GlobalWidgetsLocalizations.delegate,
                      GlobalCupertinoLocalizations.delegate,
                    ],
                    home: Scaffold(
                      backgroundColor: Colors.transparent,
                      body: Align(
                        alignment: Alignment.topLeft,
                        child: RepaintBoundary(
                          key: boundaryKey,
                          child: DemoShowcaseScene(
                            key: ValueKey(
                              'export_${localeCode}_${themeSlug}_${scene.slug}',
                            ),
                            sceneId: scene,
                            brightness: brightness,
                            glassModeOverride: glassMode,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );

              await tester.pump();
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 140)),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));

              final boundary = boundaryKey.currentContext?.findRenderObject()
                  as RenderRepaintBoundary?;
              expect(boundary, isNotNull, reason: 'Missing boundary for ${scene.slug}');

              final ui.Image? image = await tester.runAsync<ui.Image?>(
                () => boundary!.toImage(pixelRatio: 2.0),
              );
              expect(image, isNotNull, reason: 'Null image for ${scene.slug}');

              final ByteData? pngBytes = await tester.runAsync<ByteData?>(
                () => image!.toByteData(format: ui.ImageByteFormat.png),
              );
              image!.dispose();
              expect(pngBytes, isNotNull);

              final outPath =
                  '${outLocaleDir.path}/${scene.slug}-$themeSlug@2x.png';
              await tester.runAsync(
                () => File(outPath).writeAsBytes(
                  pngBytes!.buffer.asUint8List(),
                  flush: true,
                ),
              );
            }
          }
        }
      } finally {
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
        debugDisableShadows = true;
      }
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
