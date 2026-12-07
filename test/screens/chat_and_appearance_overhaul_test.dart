import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/screens/settings/advanced_theme_colors_screen.dart';
import 'package:theaver/screens/settings/appearance_advanced_screen.dart';
import 'package:theaver/screens/settings/appearance_screen.dart';
import 'package:theaver/screens/settings/chat_advanced_settings_screen.dart';
import 'package:theaver/screens/settings/chat_settings_screen.dart';
import 'package:theaver/screens/settings/in_app_browser_settings_screen.dart';
import 'package:theaver/screens/settings/settings_search_index.dart';
import 'package:theaver/services/chat_swipe_service.dart';
import 'package:theaver/services/emoji_haptic_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/wallpaper_provider.dart';
import 'package:theaver/theme/theme_provider.dart';
import 'package:theaver/utils/swipe_back_route.dart';
import 'package:theaver/widgets/chat/chat_list_tile_item.dart';
import 'package:theaver/widgets/chat/chat_selection_header.dart';
import 'package:theaver/widgets/chat/floating_glass_app_bar.dart';
import 'package:theaver/widgets/chat/liquid_glass_input_field.dart';
import 'package:theaver/widgets/common/adaptive_switch.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/message/message_bubble.dart';
import 'package:theaver/widgets/settings/chat_swipe_setting_card.dart';
import 'package:theaver/widgets/theme/real_app_appearance_preview.dart';
import 'package:theaver/widgets/theme/theme_carousel_strip.dart';
import 'package:theaver/widgets/tiling/tile_viewport_scope.dart';
import 'package:theaver/widgets/tiling/trackpad_swipe_back_indicator.dart';

class _TestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations l10n;
  const _TestL10nDelegate(this.l10n);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async => l10n;

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}

class _SupportedLiquidGlassProvider extends LiquidGlassProvider {
  GlassMode _overrideMode;
  double _overrideAngle = 62.0;
  double _overrideBlur = 8.0;
  bool _overrideShaderBlur = true;

  _SupportedLiquidGlassProvider(this._overrideMode);

  @override
  bool get isSupported => true;

  @override
  GlassMode get mode => _overrideMode;

  @override
  double get lightAngle => _overrideAngle;

  @override
  double get manualLightAngle => _overrideAngle;

  @override
  double get blur => _overrideBlur;

  @override
  bool get shaderBlur => _overrideShaderBlur;

  @override
  Future<void> setMode(GlassMode value) async {
    _overrideMode = value;
    notifyListeners();
  }

  @override
  Future<void> setManualLightAngle(double angle, {bool persist = true}) async {
    _overrideAngle = angle.clamp(0.0, 360.0);
    notifyListeners();
  }

  @override
  Future<void> setBlur(double blur, {bool persist = true}) async {
    _overrideBlur = blur.clamp(0.0, 30.0);
    notifyListeners();
  }

  @override
  Future<void> setShaderBlur(bool value) async {
    _overrideShaderBlur = value;
    notifyListeners();
  }
}

Widget _wrapApp({
  required Widget home,
  required AppLocalizations l10n,
  required ThemeProvider themeProvider,
  required LiquidGlassProvider glassProvider,
  LocaleProvider? localeProvider,
  WallpaperProvider? wallpaperProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
      ChangeNotifierProvider<LiquidGlassProvider>.value(value: glassProvider),
      ChangeNotifierProvider<LocaleProvider>.value(
        value: localeProvider ?? LocaleProvider(),
      ),
      ChangeNotifierProvider<WallpaperProvider>.value(
        value: wallpaperProvider ?? WallpaperProvider(),
      ),
    ],
    child: Consumer<ThemeProvider>(
      builder: (context, tp, _) => MaterialApp(
        locale: l10n.locale,
        supportedLocales: const [Locale('ru'), Locale('en')],
        localizationsDelegates: [
          _TestL10nDelegate(l10n),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: tp.lightThemeData,
        darkTheme: tp.darkThemeData,
        themeMode: tp.themeMode,
        home: home,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsService().init();
  });

  group('AppearanceScreen & RealAppAppearancePreview Overhaul', () {
    testWidgets(
      'does not mount duplicate TrackpadBackGestureWrapper inside RealAppAppearancePreview on SwipeBackPageRoute',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        final wp = WallpaperProvider();
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);
        addTearDown(wp.dispose);

        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            wallpaperProvider: wp,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const ValueKey<String>('open_appearance_btn'),
                    onPressed: () {
                      Navigator.of(ctx).push(
                        SwipeBackPageRoute<void>(
                          builder: (_) => const AppearanceScreen(),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('open_appearance_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(find.byType(AppearanceScreen), findsOneWidget);
        expect(find.byType(RealAppAppearancePreview), findsOneWidget);

        // The TileViewportScope inside the preview must have tile gestures off.
        final previewScope = tester.widget<TileViewportScope>(
          find.descendant(
            of: find.byType(RealAppAppearancePreview),
            matching: find.byType(TileViewportScope),
          ),
        );
        expect(previewScope.enableTileGestures, isFalse);

        // Zero TrackpadBackGestureWrapper inside the preview itself.
        expect(
          find.descendant(
            of: find.byType(RealAppAppearancePreview),
            matching: find.byType(TrackpadBackGestureWrapper),
          ),
          findsNothing,
        );

        // Only the host SwipeBackPageRoute's single TrackpadBackGestureWrapper exists.
        expect(find.byType(TrackpadBackGestureWrapper), findsOneWidget);
        expect(navKey.currentState, isNull);
      },
    );

    testWidgets(
      'font size and bubble radius sliders live-update preview ThemeExtension and commit cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        final wp = WallpaperProvider();
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);
        addTearDown(wp.dispose);

        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            wallpaperProvider: wp,
            home: const AppearanceScreen(),
          ),
        );
        await tester.pumpAndSettle();

        // Update font size slider via onChanged (mid-drag) -> preview updates immediately,
        // provider hasn't persisted yet until onChangeEnd / debounce.
        final fontSlider = tester.widget<AdaptiveSlider>(
          find.byKey(const ValueKey<String>('appearance_font_size_slider')),
        );
        fontSlider.onChanged!(21.0);
        await tester.pump();

        final BuildContext previewBubbleCtx = tester.element(
          find
              .descendant(
                of: find.byType(RealAppAppearancePreview),
                matching: find.byType(MessageBubble),
              )
              .first,
        );
        final extAfterDrag =
            Theme.of(previewBubbleCtx).extension<TheavThemeExtension>()!;
        expect(extAfterDrag.messageFontSize, 21.0);
        expect(tp.messageFontSize, isNot(21.0));

        // Commit via onChangeEnd -> ThemeProvider updates immediately.
        fontSlider.onChangeEnd!(21.0);
        await tester.pump();
        expect(tp.messageFontSize, 21.0);

        // Same live preview & commit-on-end check for bubble corner radius.
        final radiusSlider = tester.widget<AdaptiveSlider>(
          find.byKey(const ValueKey<String>('appearance_bubble_radius_slider')),
        );
        radiusSlider.onChanged!(6.0);
        await tester.pump();

        final extAfterRadiusDrag =
            Theme.of(previewBubbleCtx).extension<TheavThemeExtension>()!;
        expect(extAfterRadiusDrag.bubbleRadius, 6.0);

        radiusSlider.onChangeEnd!(6.0);
        await tester.pump();
        final active = Theme.of(previewBubbleCtx).brightness == Brightness.dark
            ? tp.activeDarkTheme
            : tp.activeLightTheme;
        expect(active.bubbleRadius, 6.0);
      },
    );

    testWidgets(
      'AppearanceScreen stays concise and navigates to AppearanceAdvancedScreen with power-user controls',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.full);
        final wp = WallpaperProvider();
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);
        addTearDown(wp.dispose);

        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            wallpaperProvider: wp,
            home: const AppearanceScreen(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Main screen has single segmented Liquid Glass control, "+" trailing card
        // at the end of ThemeCarouselStrip, and NO advanced tuning sliders.
        final carousel = tester.widget<ThemeCarouselStrip>(
          find.byType(ThemeCarouselStrip),
        );
        expect(carousel.trailingCard, isNotNull);
        expect(
          find.byKey(const ValueKey<String>('appearance_glass_mode_segmented')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('appearance_advanced_light_angle_slider'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('settings_glass_shader_blur_switch')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('appearance_advanced_colors_tile')),
          findsNothing,
        );

        // Open Advanced Appearance Settings.
        final advancedTile = find.byKey(
          const ValueKey<String>('appearance_advanced_entry_tile'),
        );
        await tester.ensureVisible(advancedTile);
        await tester.tap(advancedTile);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(find.byType(AppearanceAdvancedScreen), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('appearance_advanced_colors_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('appearance_create_theme_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('appearance_import_theme_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('appearance_export_theme_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('appearance_advanced_light_angle_slider'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('appearance_advanced_blur_slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('settings_glass_shader_blur_switch')),
          findsOneWidget,
        );
        expect(find.text('Шейдерное размытие'), findsOneWidget);
        expect(find.textContaining('5.2'), findsNothing);

        // Clean unmount so liquid glass animations settle cleanly.
        await gp.setMode(GlassMode.disabled);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('ChatSettingsScreen & Scrollable ChatSwipeSettingCard Overhaul', () {
    testWidgets(
      'ChatSwipeSettingCard renders scrollable ListWheelScrollView and selects actions cleanly',
      (WidgetTester tester) async {
        await ChatSwipeService().setAction(ChatSwipeAction.read);
        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);

        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: const Scaffold(
              body: Center(
                child: ChatSwipeSettingCard(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final wheelFinder =
            find.byKey(const ValueKey<String>('chat_swipe_wheel'));
        expect(wheelFinder, findsOneWidget);
        expect(find.byType(ListWheelScrollView), findsOneWidget);

        // Tap "Архивировать" option directly -> updates service immediately.
        final archiveOption =
            find.byKey(const ValueKey<String>('chat_swipe_option_archive'));
        expect(archiveOption, findsOneWidget);
        await tester.tap(archiveOption);
        await tester.pumpAndSettle();
        expect(ChatSwipeService().action, ChatSwipeAction.archive);

        // Drag the wheel vertically to change selection via scroll gesture.
        await tester.drag(wheelFinder, const Offset(0, -40));
        await tester.pumpAndSettle();
        expect(ChatSwipeService().action, ChatSwipeAction.mute);
      },
    );

    testWidgets(
      'ChatSettingsScreen hides Raise-to-Listen on desktop, shows it on mobile, and opens ChatAdvancedSettingsScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          debugDefaultTargetPlatformOverride = null;
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);

        // Desktop (Linux): no duplicate folders tile, no raise-to-listen tile.
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: const ChatSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('chat_settings_folders_tile')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('chat_settings_raise_to_listen_tile')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('chat_settings_send_by_enter_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('chat_settings_quick_reaction_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('chat_settings_advanced_tile')),
          findsOneWidget,
        );

        // Navigate to Advanced Chat Settings -> uniform haptics toggle is there.
        await tester.tap(
          find.byKey(const ValueKey<String>('chat_settings_advanced_tile')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ChatAdvancedSettingsScreen), findsOneWidget);
        final uniformTile = find.byKey(
          const ValueKey<String>('chat_advanced_uniform_haptics_tile'),
        );
        expect(uniformTile, findsOneWidget);
        final beforeHaptic = EmojiHapticService.instance.isUniformHaptics;
        await tester.tap(uniformTile);
        await tester.pumpAndSettle();
        expect(EmojiHapticService.instance.isUniformHaptics, !beforeHaptic);
        await EmojiHapticService.instance.setUniformHaptics(beforeHaptic);

        // Mobile (Android): mount fresh screen -> raise-to-listen tile IS shown.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: const ChatSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('chat_settings_raise_to_listen_tile')),
          findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'InAppBrowserSettingsScreen consolidates toggle, vault, cookies, and clear data',
      (WidgetTester tester) async {
        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);

        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: const InAppBrowserSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('settings_in_app_browser_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('settings_browser_vault_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('settings_browser_cookies_tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('settings_clear_browser_data_tile')),
          findsOneWidget,
        );

        final initial = SettingsService().inAppBrowser;
        await tester.tap(
          find.byKey(const ValueKey<String>('settings_in_app_browser_tile')),
        );
        await tester.pumpAndSettle();
        expect(SettingsService().inAppBrowser, !initial);
        await SettingsService().setInAppBrowser(initial);
      },
    );

    test('SettingsSearchIndex discovers new advanced screens in RU and EN', () {
      final entries = SettingsSearchIndex.defaultEntries();
      expect(
        SettingsSearchIndex.filter(entries, 'угол света').map((e) => e.id),
        contains('appearance_advanced'),
      );
      expect(
        SettingsSearchIndex.filter(entries, 'light angle').map((e) => e.id),
        contains('appearance_advanced'),
      );
      expect(
        SettingsSearchIndex.filter(entries, 'палитра цветов').map((e) => e.id),
        contains('color_palette'),
      );
      expect(
        SettingsSearchIndex.filter(entries, 'color palette').map((e) => e.id),
        contains('color_palette'),
      );
      expect(
        SettingsSearchIndex.filter(entries, 'вибрация').map((e) => e.id),
        contains('chat_advanced'),
      );
      expect(
        SettingsSearchIndex.filter(entries, 'haptic').map((e) => e.id),
        contains('chat_advanced'),
      );
    });
  });

  group('Color Palette Screen & Dark Theme Icon Tinting', () {
    testWidgets(
      'TheavSegmentedControl tints untinted iconoir icons via ColorFiltered in both Matte and Liquid Glass dark modes',
      (WidgetTester tester) async {
        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        await tp.setToDark();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);

        Widget buildSegmented(bool useGlass) => Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: TheavSegmentedControl<GlassMode>(
                    selected: GlassMode.full,
                    expand: true,
                    useGlass: useGlass,
                    onChanged: (_) {},
                    options: const [
                      TheavSegmentOption<GlassMode>(
                        value: GlassMode.disabled,
                        label: 'Выкл',
                        icon: iconoir.Xmark(width: 15, height: 15),
                      ),
                      TheavSegmentOption<GlassMode>(
                        value: GlassMode.lite,
                        label: 'Облегчённый',
                        icon: iconoir.Spark(width: 15, height: 15),
                      ),
                      TheavSegmentOption<GlassMode>(
                        value: GlassMode.full,
                        label: 'Полный',
                        icon: iconoir.Sparks(width: 15, height: 15),
                      ),
                    ],
                  ),
                ),
              ),
            );

        // 1. Material Matte dark mode
        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: buildSegmented(false),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.ancestor(
            of: find.byType(iconoir.Xmark),
            matching: find.byType(ColorFiltered),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: find.byType(iconoir.Sparks),
            matching: find.byType(ColorFiltered),
          ),
          findsWidgets,
        );

        // 2. Liquid Glass dark mode
        await gp.setMode(GlassMode.full);
        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: buildSegmented(true),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.ancestor(
            of: find.byType(iconoir.Xmark),
            matching: find.byType(ColorFiltered),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: find.byType(iconoir.Spark),
            matching: find.byType(ColorFiltered),
          ),
          findsWidgets,
        );
        expect(
          find.ancestor(
            of: find.byType(iconoir.Sparks),
            matching: find.byType(ColorFiltered),
          ),
          findsWidgets,
        );

        await gp.setMode(GlassMode.disabled);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'AdvancedThemeColorsScreen uses Color Palette title and real 1-to-1 app previews across all 4 tabs',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final tp = ThemeProvider();
        final gp = _SupportedLiquidGlassProvider(GlassMode.disabled);
        addTearDown(tp.dispose);
        addTearDown(gp.dispose);

        await tester.pumpWidget(
          _wrapApp(
            l10n: l10n,
            themeProvider: tp,
            glassProvider: gp,
            home: const AdvancedThemeColorsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        // Title is "Палитра цветов" (no tautology with "Расширенные настройки").
        expect(find.text('Палитра цветов'), findsOneWidget);
        expect(find.text('Расширенные настройки'), findsNothing);

        // Zero nested TrackpadBackGestureWrapper inside palette preview scope
        // (only the host route's own single wrapper exists).
        expect(
          find.descendant(
            of: find.byType(TileViewportScope),
            matching: find.byType(TrackpadBackGestureWrapper),
          ),
          findsNothing,
        );
        expect(find.byType(TrackpadBackGestureWrapper), findsOneWidget);

        // Default tab: Messages -> real MessageBubble widgets + HEX codes + selection toggle.
        expect(find.byType(MessageBubble), findsNWidgets(3));
        expect(find.textContaining('#'), findsWidgets);

        final selToggle = find.byKey(
          const ValueKey<String>('palette_preview_selection_toggle'),
        );
        expect(selToggle, findsOneWidget);
        await tester.tap(selToggle);
        await tester.pumpAndSettle();
        final firstBubble = tester.widget<MessageBubble>(
          find.byType(MessageBubble).first,
        );
        expect(firstBubble.isSelected, isTrue);

        // Switch to Chat tab -> real FloatingGlassAppBar + LiquidGlassInputField.
        await tester.tap(find.text('Чат'));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingGlassAppBar), findsOneWidget);
        expect(find.byType(LiquidGlassInputField), findsOneWidget);

        // Switch to List tab -> real ChatListAdaptiveTopBar + ChatListTileItem.
        await tester.tap(find.text('Список'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatListAdaptiveTopBar), findsOneWidget);
        expect(find.byType(ChatListTileItem), findsNWidgets(2));

        // Switch to Interface tab -> real TheavSwitch inside preview TheavInsetGroup.
        await tester.tap(find.text('Интерфейс'));
        await tester.pumpAndSettle();
        expect(find.byType(TheavSwitch), findsOneWidget);
      },
    );
  });
}
