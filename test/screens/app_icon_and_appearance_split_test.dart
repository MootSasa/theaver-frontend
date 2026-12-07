import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/app_icon_variant.dart';
import 'package:theaver/screens/auth/splash_screen.dart';
import 'package:theaver/screens/settings/app_icon_screen.dart';
import 'package:theaver/screens/settings/appearance_screen.dart';
import 'package:theaver/screens/settings/chat_settings_screen.dart';
import 'package:theaver/screens/settings/settings_screen.dart';
import 'package:theaver/services/app_icon_service.dart';
import 'package:theaver/services/glass_toast_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/os_shell_detector.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/wallpaper_provider.dart';
import 'package:theaver/theme/app_theme.dart';
import 'package:theaver/theme/theme_provider.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart'
    show TheavFloatingSurface;
import 'package:theaver/widgets/settings/chat_swipe_setting_card.dart';
import 'package:theaver/widgets/settings/os_home_screen_preview.dart';
import 'package:theaver/widgets/settings/os_standard_app_icons.dart';
import 'package:theaver/widgets/theme/theme_carousel_strip.dart';

class _PreloadedL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations l10n;
  const _PreloadedL10nDelegate(this.l10n);

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == l10n.locale.languageCode;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(l10n);

  @override
  bool shouldReload(_PreloadedL10nDelegate old) => false;
}

Widget _wrapWithApp({
  required Widget home,
  required AppLocalizations l10n,
  required ThemeProvider themeProvider,
  required NotificationSettingsProvider notifProvider,
  required PowerSavingProvider powerSaving,
  required LocaleProvider localeProvider,
  required WallpaperProvider wallpaperProvider,
  required LiquidGlassProvider glassProvider,
  ThemeMode themeMode = ThemeMode.dark,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
      ChangeNotifierProvider<NotificationSettingsProvider>.value(
        value: notifProvider,
      ),
      ChangeNotifierProvider<PowerSavingProvider>.value(value: powerSaving),
      ChangeNotifierProvider<LocaleProvider>.value(value: localeProvider),
      ChangeNotifierProvider<WallpaperProvider>.value(value: wallpaperProvider),
      ChangeNotifierProvider<LiquidGlassProvider>.value(value: glassProvider),
      ChangeNotifierProvider<AppIconService>.value(
        value: AppIconService.instance,
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: const Locale('ru'),
      localizationsDelegates: [
        _PreloadedL10nDelegate(l10n),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ru'), Locale('en')],
      home: home,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const iconChannel = MethodChannel('app.theaver.messenger/app_icon');
  final List<(String, dynamic)> methodCalls = [];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    methodCalls.clear();
    AppIconService.instance.resetForTesting();
    AppIconService.instance.debugPlatformOverride = TargetPlatform.fuchsia;
    OsShellDetector.clearCacheForTesting();
    AppIconScreen.debugGyroscopeStreamOverride = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(iconChannel, (MethodCall call) async {
      methodCalls.add((call.method, call.arguments));
      return true;
    });
  });

  tearDown(() {
    GlassToastService().hide();
    AppIconScreen.debugGyroscopeStreamOverride = null;
    OsShellDetector.clearCacheForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(iconChannel, null);
    AppIconService.instance.resetForTesting();
  });

  group('OS Shell Auto-Detection Tests', () {
    test('Classifies all Android OEM brands to their matching OS shell', () {
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'Xiaomi',
          brand: 'Redmi',
        ),
        OsHomeShell.hyperOs,
      );
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'Xiaomi',
          brand: 'POCO',
        ),
        OsHomeShell.hyperOs,
      );
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'HUAWEI',
          brand: 'HUAWEI',
        ),
        OsHomeShell.harmonyOs,
      );
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'HONOR',
          brand: 'HONOR',
        ),
        OsHomeShell.harmonyOs,
      );
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'samsung',
          brand: 'samsung',
        ),
        OsHomeShell.oneUi,
      );
      for (final bbk in ['OPPO', 'OnePlus', 'realme', 'vivo', 'iQOO']) {
        expect(
          OsShellDetector.classifyAndroidBrand(
            manufacturer: bbk,
            brand: bbk,
          ),
          OsHomeShell.colorOs,
          reason: '$bbk should map to ColorOS',
        );
      }
      expect(
        OsShellDetector.classifyAndroidBrand(
          manufacturer: 'Google',
          brand: 'google',
        ),
        OsHomeShell.pixel,
      );
    });

    testWidgets(
      'All 10 OS Home Screen previews render cleanly in both Dark and Light mode without overflow',
      (WidgetTester tester) async {
        final gyro = ValueNotifier<Offset>(Offset.zero);
        addTearDown(gyro.dispose);

        for (final shell in OsHomeShell.values) {
          final Size viewport = switch (shell) {
            OsHomeShell.macOs ||
            OsHomeShell.windows11 ||
            OsHomeShell.ubuntu =>
              const Size(1280, 800),
            OsHomeShell.ipadOs => const Size(1024, 768),
            _ => const Size(390, 844),
          };
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          for (final isDark in [true, false]) {
            final slotKey = GlobalKey();
            await tester.pumpWidget(
              MaterialApp(
                locale: const Locale('ru'),
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: const [Locale('ru'), Locale('en')],
                home: Scaffold(
                  body: OsHomeScreenPreview(
                    shell: shell,
                    variant: AppIconVariant.defaultVariant,
                    isDark: isDark,
                    theaverSlotKey: slotKey,
                    showTheaverIcon: true,
                    gyroTiltListenable: gyro,
                    onDismiss: () {},
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow or exception in $shell (isDark=$isDark)',
            );
            expect(
              find.byKey(slotKey),
              findsOneWidget,
              reason: '$shell must render the Theaver slot',
            );
            if (!shell.isDesktop) {
              expect(
                find.byIcon(Icons.signal_cellular_alt_rounded),
                findsNothing,
                reason: '$shell must not draw a duplicate mobile status bar',
              );
              expect(
                find.byIcon(Icons.battery_full_rounded),
                findsNothing,
                reason: '$shell must not draw a duplicate battery status bar',
              );
            }
          }
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });

  group('Settings Appearance Split & Navigation Tests', () {
    testWidgets(
      'SettingsScreen shows separate Appearance and Chat Settings tiles and navigates to distinct screens',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());

        final themeProvider = ThemeProvider();
        final notifProvider = NotificationSettingsProvider();
        final powerSaving = PowerSavingProvider();
        final localeProvider = LocaleProvider();
        final wallpaperProvider = WallpaperProvider();
        final glassProvider = LiquidGlassProvider();
        addTearDown(themeProvider.dispose);
        addTearDown(notifProvider.dispose);
        addTearDown(wallpaperProvider.dispose);
        addTearDown(glassProvider.dispose);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const SettingsScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final appearanceTile =
            find.byKey(const ValueKey<String>('settings_appearance_tile'));
        final chatSettingsTile =
            find.byKey(const ValueKey<String>('settings_chat_settings_tile'));
        expect(appearanceTile, findsOneWidget);
        expect(chatSettingsTile, findsOneWidget);

        await tester.ensureVisible(appearanceTile);
        await tester.tap(appearanceTile);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(AppearanceScreen), findsOneWidget);

        final NavigatorState nav = tester.state(find.byType(Navigator));
        nav.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        await tester.ensureVisible(chatSettingsTile);
        await tester.tap(chatSettingsTile);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(ChatSettingsScreen), findsOneWidget);
      },
    );

    testWidgets(
      'AppearanceScreen and ChatSettingsScreen cleanly separate visual vs behavioral settings',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());

        final themeProvider = ThemeProvider();
        final notifProvider = NotificationSettingsProvider();
        final powerSaving = PowerSavingProvider();
        final localeProvider = LocaleProvider();
        final wallpaperProvider = WallpaperProvider();
        final glassProvider = LiquidGlassProvider();
        addTearDown(themeProvider.dispose);
        addTearDown(notifProvider.dispose);
        addTearDown(wallpaperProvider.dispose);
        addTearDown(glassProvider.dispose);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const AppearanceScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const ValueKey<String>('appearance_app_icon_tile')),
          findsOneWidget,
        );
        expect(find.byType(ThemeCarouselStrip), findsOneWidget);
        expect(find.text('Под иконку'), findsWidgets);
        expect(find.byType(ChatSwipeSettingCard), findsNothing);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const ChatSettingsScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const ValueKey<String>('chat_settings_folders_tile')),
          findsNothing,
        );
        expect(find.byType(ChatSwipeSettingCard), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('chat_settings_quick_reaction_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('chat_settings_advanced_tile')),
          findsOneWidget,
        );
        expect(find.byType(ThemeCarouselStrip), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('appearance_app_icon_tile')),
          findsNothing,
        );
      },
    );
  });

  group('AppIconScreen Gyroscope, Morph Preview & Platform Channels Tests', () {
    testWidgets(
      'AppIconScreen unclipped carousel, full-screen OS morph preview, sync chip & Android/iOS switching',
      (WidgetTester tester) async {
        OsShellDetector.debugShellOverride = OsHomeShell.ios;
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());

        final themeProvider = ThemeProvider();
        final notifProvider = NotificationSettingsProvider();
        final powerSaving = PowerSavingProvider();
        final localeProvider = LocaleProvider();
        final wallpaperProvider = WallpaperProvider();
        final glassProvider = LiquidGlassProvider();
        addTearDown(themeProvider.dispose);
        addTearDown(notifProvider.dispose);
        addTearDown(wallpaperProvider.dispose);
        addTearDown(glassProvider.dispose);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const AppIconScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // Verify screen-level ClipRect prevents carousel icons from bleeding
        // outside during back-slide transitions while PageView stays unclipped
        // vertically so top/bottom glow is never cut off.
        expect(
          find.byKey(const ValueKey<String>('app_icon_screen_clip')),
          findsOneWidget,
        );
        final pageView = tester.widget<PageView>(
          find.byKey(const ValueKey<String>('app_icon_hero_pageview')),
        );
        expect(pageView.clipBehavior, Clip.none);

        // Verify back button uses Liquid Glass surface when GlassMode is enabled.
        final backBtnFinder = find.byKey(
          const ValueKey<String>('app_icon_back_button'),
        );
        expect(
          find.descendant(
            of: backBtnFinder,
            matching: find.byType(TheavFloatingSurface),
          ),
          findsNothing,
        );
        await SettingsService().init();
        await glassProvider.setMode(GlassMode.lite);
        await tester.pump();
        expect(
          find.descendant(
            of: backBtnFinder,
            matching: find.byType(TheavFloatingSurface),
          ),
          findsOneWidget,
        );

        // Initial default is Бордо · Айвори with active "Установлена" state.
        expect(AppIconVariant.all.length, 20);
        expect(find.text('Бордо · Айвори'), findsWidgets);
        expect(find.text('Установлена'), findsOneWidget);
        expect(methodCalls, isEmpty);

        // Quick tap on active hero squircle -> smooth morph into full-screen OS preview.
        await tester.tap(find.byKey(const ValueKey<String>('app_icon_hero_active')));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
          findsOneWidget,
        );
        // Full-screen preview covers entire viewport with zero extra chrome buttons.
        final previewSize = tester.getSize(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
        );
        expect(previewSize, const Size(1080, 2200));

        // Tap anywhere on the full-screen preview -> smoothly morphs back to carousel.
        await tester.tap(find.byKey(const ValueKey<String>('app_icon_home_preview')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 520));
        expect(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('app_icon_hero_carousel')),
          findsOneWidget,
        );

        // Select a non-default icon (royal_crown, index 2), open full-screen
        // preview, and verify returning lands on the exact same icon & position
        // (never resetting PageView back to initialPage 0).
        await tester.tap(
          find.byKey(const ValueKey<String>('app_icon_thumb_royal_crown')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('Королевская'), findsOneWidget);
        final Rect prePreviewHeroRect = tester.getRect(
          find.byKey(const ValueKey<String>('app_icon_hero_active')),
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('app_icon_hero_active')),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final homePreview = tester.widget<OsHomeScreenPreview>(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
        );
        expect(homePreview.variant.id, 'royal_crown');
        expect(homePreview.showTheaverIcon, isTrue);
        expect(
          find.byKey(const ValueKey<String>('app_icon_flying_overlay')),
          findsNothing,
        );

        // Dismiss preview and verify reverse shared-element morph flies the
        // icon back smoothly from the OS home slot to the carousel hero slot.
        await tester.tap(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 210));
        final midReversePreview = tester.widget<OsHomeScreenPreview>(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
        );
        expect(midReversePreview.showTheaverIcon, isFalse);
        final flyingFinder = find.byKey(
          const ValueKey<String>('app_icon_flying_overlay'),
        );
        expect(flyingFinder, findsOneWidget);
        final Rect midReverseRect = tester.getRect(flyingFinder);
        expect(midReverseRect.width, greaterThan(70.0));
        expect(midReverseRect.width, lessThan(175.0));

        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
          findsNothing,
        );
        expect(flyingFinder, findsNothing);
        expect(find.text('Королевская'), findsOneWidget);
        final pageViewAfter = tester.widget<PageView>(
          find.byKey(const ValueKey<String>('app_icon_hero_pageview')),
        );
        expect(pageViewAfter.controller?.page?.round(), 2);
        final Rect postPreviewHeroRect = tester.getRect(
          find.byKey(const ValueKey<String>('app_icon_hero_active')),
        );
        expect(
          (postPreviewHeroRect.center - prePreviewHeroRect.center).distance,
          lessThan(1.0),
        );

        // Test Android platform channel dispatch.
        AppIconService.instance.debugPlatformOverride = TargetPlatform.android;
        final graphiteThumb = find.byKey(
          const ValueKey<String>('app_icon_thumb_graphite_copper'),
        );
        await tester.tap(graphiteThumb);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(find.text('Применить'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey<String>('app_icon_apply_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          methodCalls.any(
            (c) =>
                c.$1 == 'scheduleAppIcon' &&
                (c.$2 as Map?)?['iconId'] == 'graphite_copper',
          ),
          isTrue,
        );
        expect(AppIconService.instance.activeIconId, 'graphite_copper');
        expect(find.text('Установлена'), findsOneWidget);
        GlassToastService().hide();
        await tester.pump();

        // Test iOS alternate icon channel dispatch + reset to primary null.
        methodCalls.clear();
        AppIconService.instance.debugPlatformOverride = TargetPlatform.iOS;

        final royalThumb = find.byKey(
          const ValueKey<String>('app_icon_thumb_royal_crown'),
        );
        await tester.tap(royalThumb);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        await tester.tap(find.byKey(const ValueKey<String>('app_icon_apply_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          methodCalls.any(
            (c) =>
                c.$1 == 'setAlternateIcon' &&
                (c.$2 as Map?)?['iconName'] == 'AppIcon_royal_crown',
          ),
          isTrue,
        );
        GlassToastService().hide();
        await tester.pump();

        methodCalls.clear();
        final defaultThumb = find.byKey(
          const ValueKey<String>('app_icon_thumb_bordo_ivory'),
        );
        await tester.tap(defaultThumb);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        await tester.tap(find.byKey(const ValueKey<String>('app_icon_apply_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          methodCalls.any(
            (c) =>
                c.$1 == 'setAlternateIcon' &&
                (c.$2 as Map?)?.containsKey('iconName') == true &&
                (c.$2 as Map?)?['iconName'] == null,
          ),
          isTrue,
        );
        GlassToastService().hide();
        await tester.pump();

        // Verify horizontal thumbnail strip scrolling reaches last icon and back.
        final thumbStrip = find.byKey(
          const ValueKey<String>('app_icon_thumbnail_strip'),
        );
        await tester.drag(thumbStrip, const Offset(-400, 0));
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey<String>('app_icon_thumb_northern_aurora')),
          findsOneWidget,
        );
        await tester.drag(thumbStrip, const Offset(400, 0));
        await tester.pump(const Duration(milliseconds: 400));

        // Toggle theme-sync chip off and apply -> updates ThemeProvider.
        expect(themeProvider.isSyncWithAppIcon, isTrue);
        await tester.tap(
          find.byKey(const ValueKey<String>('app_icon_sync_theme_chip')),
        );
        await tester.pump();
        expect(find.text('Применить'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('app_icon_apply_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(themeProvider.isSyncWithAppIcon, isFalse);

        GlassToastService().hide();
        await tester.pump();
      },
    );

    testWidgets(
      'AppIconScreen reacts smoothly to gyroscope events and tactile pointer press',
      (WidgetTester tester) async {
        final gyroController = StreamController<GyroscopeEvent>.broadcast();
        AppIconScreen.debugGyroscopeStreamOverride = gyroController.stream;
        addTearDown(gyroController.close);

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());

        final themeProvider = ThemeProvider();
        final notifProvider = NotificationSettingsProvider();
        final powerSaving = PowerSavingProvider();
        final localeProvider = LocaleProvider();
        final wallpaperProvider = WallpaperProvider();
        final glassProvider = LiquidGlassProvider();
        addTearDown(themeProvider.dispose);
        addTearDown(notifProvider.dispose);
        addTearDown(wallpaperProvider.dispose);
        addTearDown(glassProvider.dispose);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const AppIconScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final activeTransformFinder = find.byKey(
          const ValueKey<String>('app_icon_transform_bordo_ivory'),
        );
        final initialMatrix =
            tester.widget<Transform>(activeTransformFinder).transform.clone();

        // Hero icon clip must use the mathematical SquircleBorder.
        final heroClip = tester.widget<ClipPath>(
          find
              .descendant(
                of: activeTransformFinder,
                matching: find.byType(ClipPath),
              )
              .first,
        );
        expect(
          (heroClip.clipper as ShapeBorderClipper).shape,
          isA<SquircleBorder>(),
        );

        // Press down near top-right corner of the active icon -> the touched
        // top-right corner (+x, -y) must push INTO the screen (+z > 0) WITHOUT
        // triggering any full-screen ambient glow flash or jump.
        final glowFinder = find.byKey(
          const ValueKey<String>('app_icon_ambient_glow'),
        );
        final initialGlowPainter = tester.widget<CustomPaint>(glowFinder).painter!;
        final heroRect = tester.getRect(activeTransformFinder);
        final gesture = await tester.startGesture(
          Offset(heroRect.right - 20, heroRect.top + 20),
        );
        await tester.pump();
        final pressedGlowPainter = tester.widget<CustomPaint>(glowFinder).painter!;
        expect(pressedGlowPainter.shouldRepaint(initialGlowPainter), isFalse);
        await tester.pump(const Duration(milliseconds: 120));
        final pressedMatrix =
            tester.widget<Transform>(activeTransformFinder).transform;
        expect(pressedMatrix, isNot(equals(initialMatrix)));
        // In Flutter Matrix4 perspective (m[3][2] > 0), transformed z > 0 recedes into screen.
        final topRightZ = pressedMatrix.entry(2, 0) * 1.0 +
            pressedMatrix.entry(2, 1) * (-1.0);
        expect(topRightZ, greaterThan(0.0));

        // Drag slightly to inspect in 3D without accidentally opening preview.
        await gesture.moveBy(const Offset(0, 24));
        await tester.pump(const Duration(milliseconds: 80));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          find.byKey(const ValueKey<String>('app_icon_home_preview')),
          findsNothing,
        );

        // Emit gyroscope tilt events -> active hero 3D transform updates smoothly.
        final settledMatrix =
            tester.widget<Transform>(activeTransformFinder).transform.clone();
        gyroController.add(GyroscopeEvent(1.8, 2.2, 0.0));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));

        final gyroMatrix =
            tester.widget<Transform>(activeTransformFinder).transform;
        expect(gyroMatrix, isNot(equals(settledMatrix)));
      },
    );

    testWidgets(
      'SplashScreen reacts to AppIconService active icon changes immediately',
      (WidgetTester tester) async {
        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());

        final themeProvider = ThemeProvider();
        final notifProvider = NotificationSettingsProvider();
        final powerSaving = PowerSavingProvider();
        final localeProvider = LocaleProvider();
        final wallpaperProvider = WallpaperProvider();
        final glassProvider = LiquidGlassProvider();
        addTearDown(themeProvider.dispose);
        addTearDown(notifProvider.dispose);
        addTearDown(wallpaperProvider.dispose);
        addTearDown(glassProvider.dispose);

        await tester.pumpWidget(
          _wrapWithApp(
            home: const SplashScreen(),
            l10n: l10n,
            themeProvider: themeProvider,
            notifProvider: notifProvider,
            powerSaving: powerSaving,
            localeProvider: localeProvider,
            wallpaperProvider: wallpaperProvider,
            glassProvider: glassProvider,
          ),
        );

        expect(find.byType(SplashScreen), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage).assetName ==
                    'assets/icons/app_icons/bordo_ivory.png',
          ),
          findsOneWidget,
        );

        unawaited(AppIconService.instance.applyIcon('gta6_vice'));
        await tester.pump();

        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage).assetName ==
                    'assets/icons/app_icons/gta6_vice.png',
          ),
          findsOneWidget,
        );
      },
    );

    test(
      'AppIconService.init reconciles active icon from native Android and iOS channels',
      () async {
        // Android returns raw iconId string.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(iconChannel, (MethodCall call) async {
          if (call.method == 'getCurrentAppIcon') return 'royal_crown';
          return true;
        });
        AppIconService.instance.resetForTesting();
        AppIconService.instance.debugPlatformOverride = TargetPlatform.android;
        await AppIconService.instance.init();
        expect(AppIconService.instance.activeIconId, 'royal_crown');

        // iOS returns AppIcon_<id> or null for primary default.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(iconChannel, (MethodCall call) async {
          if (call.method == 'getCurrentAppIcon') return 'AppIcon_gta6_vice';
          return true;
        });
        AppIconService.instance.resetForTesting();
        AppIconService.instance.debugPlatformOverride = TargetPlatform.iOS;
        await AppIconService.instance.init();
        expect(AppIconService.instance.activeIconId, 'gta6_vice');

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(iconChannel, (MethodCall call) async {
          if (call.method == 'getCurrentAppIcon') return null;
          return true;
        });
        AppIconService.instance.resetForTesting('royal_crown');
        AppIconService.instance.debugPlatformOverride = TargetPlatform.iOS;
        await AppIconService.instance.init();
        expect(AppIconService.instance.activeIconId, AppIconVariant.defaultIconId);
      },
    );
  });
}
