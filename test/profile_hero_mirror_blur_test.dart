import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/profile_screen.dart';
import 'package:theaver/services/avatar_color_extractor.dart';
import 'package:theaver/services/display_cutout_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/profile_instant_cache.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/widgets/profile/avatar_gallery_viewer.dart';
import 'package:theaver/widgets/profile/color_palette_picker.dart';
import 'package:theaver/widgets/profile/expandable_avatar.dart';
import 'package:theaver/widgets/profile/liquid_glass_profile_buttons.dart';
import 'package:theaver/widgets/profile/profile_section_pill.dart';
import 'package:theaver/widgets/tiling/trackpad_swipe_back_indicator.dart';

class _TestL10n extends AppLocalizations {
  _TestL10n(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _TestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _TestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_TestL10n(locale));

  @override
  bool shouldReload(_TestL10nDelegate old) => false;
}

Uint8List _makeSolidRgba(
  int width,
  int height, {
  required Color topColor,
  required Color midColor,
  required Color bottomColor,
}) {
  final bytes = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    final Color c = y < (height * 0.25)
        ? topColor
        : (y < (height * 0.65) ? midColor : bottomColor);
    final r = (c.r * 255.0).round().clamp(0, 255);
    final g = (c.g * 255.0).round().clamp(0, 255);
    final b = (c.b * 255.0).round().clamp(0, 255);
    for (int x = 0; x < width; x++) {
      final off = (y * width + x) * 4;
      bytes[off] = r;
      bytes[off + 1] = g;
      bytes[off + 2] = b;
      bytes[off + 3] = 255;
    }
  }
  return bytes;
}

Widget _wrapProfileApp({
  required Widget child,
  required Brightness brightness,
  LiquidGlassProvider? glassProvider,
  ProfileThemeProvider? themeProvider,
}) {
  final gp = glassProvider ?? LiquidGlassProvider();
  final tp = themeProvider ?? ProfileThemeProvider();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>.value(value: gp),
      ChangeNotifierProvider<ProfileThemeProvider>.value(value: tp),
    ],
    child: MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        _TestL10nDelegate(),
      ],
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(393, 852),
          padding: EdgeInsets.only(top: 54),
        ),
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    DisplayCutoutService.instance.debugOverrideSpec = null;
    BlurConfig.resetForTest();
  });

  group('AvatarVisualMetrics & ProfileColorPresets photo-adaptive palettes', () {
    test('extracts rich theme-consistent dominant tones from chromatic photo via hue clustering', () {
      final rgba = _makeSolidRgba(
        32,
        32,
        topColor: const Color(0xFFEAF4FF), // bright top sky
        midColor: const Color(0xFF2E6B8A), // teal midtone
        bottomColor: const Color(0xFF184A66), // deep slate-blue bottom
      );

      final metrics = AvatarVisualMetrics.fromRgbaBytes(rgba, 32, 32);

      expect(metrics.topLuminance, greaterThan(0.85));
      expect(metrics.bottomLuminance, lessThan(0.30));

      final darkHsl = HSLColor.fromColor(metrics.solidDark);
      expect(darkHsl.lightness, inInclusiveRange(0.15, 0.25));
      expect(darkHsl.saturation, inInclusiveRange(0.22, 0.56));
      // Preserves blue/teal hue (~195-215 deg) without turning muddy.
      expect(darkHsl.hue, inInclusiveRange(180.0, 225.0));

      // Light theme stays rich mid-dark (no near-white bleaching!) for crisp white text.
      final lightHsl = HSLColor.fromColor(metrics.solidLight);
      expect(lightHsl.lightness, inInclusiveRange(0.24, 0.36));
      expect(lightHsl.saturation, inInclusiveRange(0.26, 0.60));
      expect(lightHsl.lightness, greaterThan(darkHsl.lightness));

      expect(metrics.gradientDark, hasLength(2));
      expect(metrics.gradientLight, hasLength(2));
      expect(
        HSLColor.fromColor(metrics.gradientDark.first).lightness,
        greaterThan(HSLColor.fromColor(metrics.gradientDark.last).lightness),
      );
      expect(
        HSLColor.fromColor(metrics.gradientLight.first).lightness,
        greaterThan(HSLColor.fromColor(metrics.gradientLight.last).lightness),
      );
    });

    test('hue clustering picks dominant crimson over neutral beige instead of averaging to mud', () {
      final bytes = Uint8List(32 * 32 * 4);
      for (int y = 0; y < 32; y++) {
        for (int x = 0; x < 32; x++) {
          // 60% rich crimson table/plush, 40% dull neutral tan wood.
          final bool isCrimson = (x + y) % 5 != 0 && (x % 2 == 0 || y >= 18);
          final off = (y * 32 + x) * 4;
          bytes[off] = isCrimson ? 185 : 155;
          bytes[off + 1] = isCrimson ? 36 : 140;
          bytes[off + 2] = isCrimson ? 48 : 128;
          bytes[off + 3] = 255;
        }
      }
      final metrics = AvatarVisualMetrics.fromRgbaBytes(bytes, 32, 32);
      final hsl = HSLColor.fromColor(metrics.solidDark);
      expect(hsl.saturation, greaterThan(0.30));
      // Crimson/red hue sits near 0° / 360°.
      expect(hsl.hue < 25.0 || hsl.hue > 335.0, isTrue);
    });

    testWidgets('AvatarColorExtractor.extract handles ResizeImage-wrapped constructor PNGs in debug mode', (
      WidgetTester tester,
    ) async {
      final Uint8List? pngBytes = await tester.runAsync<Uint8List?>(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 128, 128));
        final shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(128, 128),
          const <Color>[Color(0xFF4FACFE), Color(0xFF00F2FE)],
        );
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 128, 128),
          Paint()..shader = shader,
        );
        final picture = recorder.endRecording();
        final img = await picture.toImage(128, 128);
        final bd = await img.toByteData(format: ui.ImageByteFormat.png);
        picture.dispose();
        img.dispose();
        return bd?.buffer.asUint8List();
      });

      expect(pngBytes, isNotNull);

      // Mirrors what avatarImageProvider returns for constructor avatars (already ResizeImage 200x200).
      final provider = ResizeImage(
        MemoryImage(pngBytes!),
        width: 200,
        height: 200,
        policy: ResizeImagePolicy.fit,
      );

      final metrics = await tester.runAsync<AvatarVisualMetrics?>(
        () => AvatarColorExtractor.extract(
          provider,
          cacheKey: 'constructor_cyan_png_test',
        ),
      );

      expect(metrics, isNotNull);
      final darkHsl = HSLColor.fromColor(metrics!.solidDark);
      expect(darkHsl.hue, inInclusiveRange(175.0, 225.0));
      expect(darkHsl.saturation, greaterThan(0.24));
      expect(
        AvatarColorExtractor.getCachedSync('constructor_cyan_png_test'),
        equals(metrics),
      );
    });

    test('keeps monochrome photos neutral charcoal/off-white without false tint', () {
      final rgba = _makeSolidRgba(
        32,
        32,
        topColor: const Color(0xFF808080),
        midColor: const Color(0xFF555555),
        bottomColor: const Color(0xFF2A2A2A),
      );

      final metrics = AvatarVisualMetrics.fromRgbaBytes(rgba, 32, 32);
      expect(HSLColor.fromColor(metrics.solidDark).saturation, lessThan(0.08));
      expect(HSLColor.fromColor(metrics.solidLight).saturation, lessThan(0.08));
    });

    test('ProfileColorPresets.getById resolves auto_photo and auto_photo_grad', () {
      final solid = ProfileColorPresets.getById(ProfileColorPresets.autoPhotoId);
      final grad =
          ProfileColorPresets.getById(ProfileColorPresets.autoPhotoGradId);

      expect(solid.id, ProfileColorPresets.autoPhotoId);
      expect(solid.isPhotoAdaptive, isTrue);
      expect(solid.isGradient, isFalse);

      expect(grad.id, ProfileColorPresets.autoPhotoGradId);
      expect(grad.isPhotoAdaptive, isTrue);
      expect(grad.isGradient, isTrue);

      const sampleMetrics = AvatarVisualMetrics(
        topLuminance: 0.4,
        bottomLuminance: 0.2,
        solidDark: Color(0xFF16222B),
        gradientDark: <Color>[Color(0xFF223442), Color(0xFF101920)],
        solidLight: Color(0xFFE3EDF5),
        gradientLight: <Color>[Color(0xFFD9E6F2), Color(0xFFEDF3F8)],
      );

      final resolvedDark = solid.resolveForDisplay(
        metrics: sampleMetrics,
        isDark: true,
      );
      final resolvedLight = solid.resolveForDisplay(
        metrics: sampleMetrics,
        isDark: false,
      );
      expect(resolvedDark.backgroundColor, const Color(0xFF16222B));
      expect(resolvedLight.backgroundColor, const Color(0xFFE3EDF5));

      // Non-adaptive presets remain untouched.
      expect(
        ProfileColorPresets.purple.resolveForDisplay(
          metrics: sampleMetrics,
          isDark: false,
        ),
        same(ProfileColorPresets.purple),
      );
    });
  });

  group('ColorPalettePicker photo-adaptive options', () {
    testWidgets('shows solid and gradient Match Photo buttons and selects them', (
      WidgetTester tester,
    ) async {
      ProfileColorPreset? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ColorPalettePicker(
              selectedPreset: ProfileColorPresets.blue,
              onSelect: (p) => selected = p,
              photoPreviewSolid: const Color(0xFF1B2B38),
              photoPreviewGradient: const <Color>[
                Color(0xFF284052),
                Color(0xFF111B24),
              ],
            ),
          ),
        ),
      );

      final solidBtn = find.byKey(const ValueKey<String>('palette_auto_photo_solid'));
      final gradBtn = find.byKey(const ValueKey<String>('palette_auto_photo_grad'));
      expect(solidBtn, findsOneWidget);
      expect(gradBtn, findsOneWidget);

      await tester.tap(solidBtn);
      expect(selected?.id, ProfileColorPresets.autoPhotoId);

      await tester.tap(gradBtn);
      expect(selected?.id, ProfileColorPresets.autoPhotoGradId);
    });
  });

  group('ExpandableAvatar mirror skirt & WidgetEdgeBlur integration', () {
    testWidgets('extends height with mirror skirt and smooth 2-pass curve when expanded with photo', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: MediaQuery(
                data: MediaQueryData(size: Size(393, 852)),
                child: ExpandableAvatar(
                  avatarUrls: <String>['https://example.com/photo.jpg'],
                  expandFactor: 1.0,
                  mirrorSkirtHeight: 104.0,
                  bottomDissolveTintColor: Color(0xFF141E26),
                  bottomDissolveTintOpacity: 0.45,
                  displayName: 'Helena',
                ),
              ),
            ),
          ),
        ),
      );

      final size = tester.getSize(find.byType(ExpandableAvatar));
      expect(size.width, closeTo(393.0, 0.5));
      expect(size.height, closeTo(497.0, 0.5));

      final edgeBlur =
          tester.widget<WidgetEdgeBlur>(find.byType(WidgetEdgeBlur));
      expect(edgeBlur.mirrorExtension, closeTo(104.0, 0.5));
      expect(edgeBlur.sigma, closeTo(26.0, 0.1));
      expect(edgeBlur.blurCurve, Curves.easeInOutCubic);
      expect(edgeBlur.dissolveCurve, Curves.easeInOutQuad);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('does not add mirror skirt when collapsed or without real photo', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: MediaQuery(
                data: MediaQueryData(size: Size(393, 852)),
                child: ExpandableAvatar(
                  avatarUrls: <String>[],
                  expandFactor: 1.0,
                  mirrorSkirtHeight: 104.0,
                  displayName: 'No Photo',
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.getSize(find.byType(ExpandableAvatar)), const Size(393.0, 393.0));
    });
  });

  group('ProfileScreen expanded hero overlap, hit-testing, and light/dark auto_photo', () {
    testWidgets('overlays name, status, and action buttons over blurred mirror skirt and keeps buttons tappable', (
      WidgetTester tester,
    ) async {
      DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;
      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.disabled);

      const avatarUrl = 'https://example.com/helena.jpg';
      ProfileInstantCache.instance.setAvatarMetrics(
        avatarUrl,
        const AvatarVisualMetrics(
          topLuminance: 0.25,
          bottomLuminance: 0.18,
          solidDark: Color(0xFF141E26),
          gradientDark: <Color>[Color(0xFF1F2E3A), Color(0xFF0E161C)],
          solidLight: Color(0xFFE2ECF4),
          gradientLight: <Color>[Color(0xFFD8E6F2), Color(0xFFECF2F7)],
        ),
      );

      bool voiceCallTapped = false;

      await tester.pumpWidget(
        _wrapProfileApp(
          brightness: Brightness.dark,
          glassProvider: glassProvider,
          child: ProfileScreen(
            userId: 'helena_peer',
            initialName: 'Helena',
            initialAvatarUrl: avatarUrl,
            initialIsOnline: true,
            heroTag: 'helena_peer',
            onVoiceCall: () => voiceCallTapped = true,
          ),
        ),
      );
      await tester.pump();

      // Expand avatar to full square + mirror skirt via downward pull.
      final gestureDown = await tester.startGesture(const Offset(196.0, 220.0));
      await gestureDown.moveBy(const Offset(0.0, 175.0));
      await tester.pump();
      await gestureDown.up();
      await tester.pumpAndSettle();

      final avatarRect = tester.getRect(find.byType(ExpandableAvatar));
      final nameRect = tester.getRect(find.text('Helena'));
      final buttonsRect = tester.getRect(find.byType(LiquidGlassProfileButtons));

      // Mirror skirt extends below the 1:1 width (393dp -> ~497dp).
      expect(avatarRect.width, closeTo(393.0, 0.5));
      expect(avatarRect.height, greaterThan(475.0));

      // Name uses 26sp bold typography and sits OVER the blurred region of the avatar.
      final nameText = tester.widget<Text>(find.text('Helena'));
      expect(nameText.style?.fontSize, 26.0);
      expect(nameRect.top, lessThan(avatarRect.bottom));
      expect(nameRect.top, greaterThan(avatarRect.top + 300.0));
      expect(buttonsRect.bottom, lessThanOrEqualTo(avatarRect.bottom + 2.0));
      expect(buttonsRect.top, greaterThan(nameRect.bottom));

      // Clean progressive dissolve without milky wash or darkened horizontal band.
      final edgeBlur =
          tester.widget<WidgetEdgeBlur>(find.byType(WidgetEdgeBlur));
      expect(edgeBlur.tintColor.a, closeTo(0.0, 0.001));
      expect(
        find.byKey(const ValueKey<String>('expandable_avatar_readability_scrim')),
        findsNothing,
      );

      // Status bar blur stays strictly within statusBarHeight (54dp, no extra pixels).
      final statusBarBlurRect =
          tester.getRect(find.byType(ProgressiveEdgeBlur));
      expect(statusBarBlurRect.height, closeTo(54.0, 0.5));

      // Tapping the Phone action button over the blurred skirt works cleanly.
      await tester.tap(find.byType(iconoir.Phone));
      await tester.pump();
      expect(voiceCallTapped, isTrue);

      // Tapping the exposed upper portion of the expanded avatar passes through
      // SingleChildScrollView(hitTestBehavior: deferToChild) to open the viewer.
      await tester.tapAt(const Offset(196.0, 180.0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      expect(find.byType(AvatarGalleryViewer), findsOneWidget);
    });

    testWidgets('uses rich photo-derived colored backdrop and crisp white text in light theme', (
      WidgetTester tester,
    ) async {
      DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;
      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.disabled);

      const groupAvatarUrl = 'https://example.com/group_rich_crimson.jpg';
      ProfileInstantCache.instance.setAvatarMetrics(
        groupAvatarUrl,
        const AvatarVisualMetrics(
          topLuminance: 0.25,
          bottomLuminance: 0.25,
          solidDark: Color(0xFF471821),
          gradientDark: <Color>[Color(0xFF62232F), Color(0xFF331118)],
          solidLight: Color(0xFF6B2835),
          gradientLight: <Color>[Color(0xFF823443), Color(0xFF521E28)],
        ),
      );

      await tester.pumpWidget(
        _wrapProfileApp(
          brightness: Brightness.light,
          glassProvider: glassProvider,
          child: const ProfileScreen(
            entityType: ProfileEntityType.group,
            chatId: 'group_auto_color_light',
            initialName: 'Design Squad',
            initialAvatarUrl: groupAvatarUrl,
            heroTag: 'group_auto_color_light',
          ),
        ),
      );
      await tester.pump();

      // Scaffold background adopts the rich light-theme tone (not near-white pastel!).
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, const Color(0xFF6B2835));

      // Name uses crisp white foreground over the rich colored backdrop.
      final nameWidget = tester.widget<Text>(find.text('Design Squad'));
      expect(nameWidget.style?.color, Colors.white);
    });

    testWidgets('Liquid Glass mode preserves LiquidGlassMorph state across open/close for "..." and section pill and enables flexing stretch on glass buttons', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await SettingsService().init();
      DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;
      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.full);

      await tester.pumpWidget(
        _wrapProfileApp(
          brightness: Brightness.dark,
          glassProvider: glassProvider,
          child: const ProfileScreen(
            userId: 'glass_morph_peer',
            initialName: 'Helena',
            initialIsOnline: true,
            heroTag: 'glass_morph_peer',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 1. Verify flexing touch stretch is enabled on <, •••, section pill, and quick action buttons.
      final headerMenuMorphFinder = find.byKey(
        const ValueKey<String>('profile_header_menu_morph'),
      );
      final sectionPillMorphFinder = find.byKey(
        const ValueKey<String>('profile_section_pill_morph'),
      );
      expect(headerMenuMorphFinder, findsOneWidget);
      expect(sectionPillMorphFinder, findsOneWidget);

      final headerMorphBefore =
          tester.widget<LiquidGlassMorph>(headerMenuMorphFinder);
      final sectionMorphBefore =
          tester.widget<LiquidGlassMorph>(sectionPillMorphFinder);
      expect(headerMorphBefore.touch?.flex, isNotNull);
      expect(sectionMorphBefore.touch?.flex, isNotNull);

      final backLens = tester.widget<LiquidGlassLens>(
        find.ancestor(
          of: find.byType(iconoir.NavArrowLeft),
          matching: find.byType(LiquidGlassLens),
        ).first,
      );
      expect(backLens.touch?.flex, isNotNull);

      final actionLenses = tester
          .widgetList<LiquidGlassLens>(
            find.descendant(
              of: find.byType(LiquidGlassProfileButtons),
              matching: find.byType(LiquidGlassLens),
            ),
          )
          .toList();
      expect(actionLenses, isNotEmpty);
      expect(actionLenses.every((l) => l.touch?.flex != null), isTrue);

      // 2. Capture exact State instances of both LiquidGlassMorph widgets before opening.
      final State headerMorphStateBefore = tester.state(headerMenuMorphFinder);
      final State sectionMorphStateBefore = tester.state(sectionPillMorphFinder);

      // Tap "..." button to open header menu -> State MUST stay identical (never unmounted!).
      await tester.tap(find.byKey(const ValueKey<String>('profile_glyph')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        identical(tester.state(headerMenuMorphFinder), headerMorphStateBefore),
        isTrue,
      );
      expect(
        find.byKey(const ValueKey<String>('profile_menu')),
        findsOneWidget,
      );

      // Tap outside barrier to close header menu -> State MUST stay identical!
      await tester.tapAt(const Offset(40, 420));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      expect(
        identical(tester.state(headerMenuMorphFinder), headerMorphStateBefore),
        isTrue,
      );

      // Tap section pill ("Стена / ...") to open -> State MUST stay identical!
      expect(find.byType(ProfileSectionPill), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('section_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        identical(tester.state(sectionPillMorphFinder), sectionMorphStateBefore),
        isTrue,
      );
      expect(
        find.byKey(const ValueKey<String>('section_menu')),
        findsOneWidget,
      );
    });

    testWidgets('Material mode batches all FrostedBlurSurface layers into shared BlurBatches using native downsampled blur', (
      WidgetTester tester,
    ) async {
      DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;
      BlurShaders.debugBackdropShaderSupportOverride = true;
      addTearDown(() => BlurShaders.debugBackdropShaderSupportOverride = null);

      final glassProvider = LiquidGlassProvider();
      await glassProvider.setMode(GlassMode.disabled);

      await tester.pumpWidget(
        _wrapProfileApp(
          brightness: Brightness.dark,
          glassProvider: glassProvider,
          child: const ProfileScreen(
            userId: 'material_batch_peer',
            initialName: 'Helena',
            initialIsOnline: true,
            heroTag: 'material_batch_peer',
          ),
        ),
      );
      await tester.pump();

      final List<RenderTheavBackdropBlur> backdropBlurs = tester
          .renderObjectList<RenderTheavBackdropBlur>(
            find.byType(TheavBackdropBlurBox),
          )
          .toList();
      expect(backdropBlurs.length, greaterThanOrEqualTo(4));

      // Every Material FrostedBlurSurface must take the native downsampled fast path.
      expect(
        backdropBlurs.every((b) => b.debugUsesNativeUniformBlur),
        isTrue,
      );

      // All surfaces must belong to at most 2 shared BlurBatches (body + chrome), NEVER unbatched nulls!
      final Set<int?> uniqueBackdropIds =
          backdropBlurs.map((b) => b.backdropId).toSet();
      expect(uniqueBackdropIds.contains(null), isFalse);
      expect(uniqueBackdropIds.length, lessThanOrEqualTo(2));
    });

    testWidgets(
      'ExpandableAvatar notifies onPageChanged(0) when collapsing back from another carousel page',
      (WidgetTester tester) async {
        const urls = <String>[
          'https://example.com/collapse_a0.jpg',
          'https://example.com/collapse_a1.jpg',
        ];
        final reportedPages = <int>[];

        Widget buildHarness(double expandFactor, {int initialPage = 0}) {
          return MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(393, 852)),
              child: Scaffold(
                body: Center(
                  child: ExpandableAvatar(
                    avatarUrls: urls,
                    expandFactor: expandFactor,
                    initialPage: initialPage,
                    onPageChanged: reportedPages.add,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHarness(1.0, initialPage: 1));
        await tester.pump();
        expect(reportedPages, isEmpty);

        // Begin collapsing from expanded square toward circle: carousel resets to page 0 and notifies parent.
        await tester.pumpWidget(buildHarness(0.92, initialPage: 1));
        await tester.pump();
        expect(reportedPages, contains(0));
        expect(reportedPages.last, 0);
      },
    );

    testWidgets(
      'Adaptive photo background resets to first avatar palette when collapsing back to circle',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await SettingsService().init();
        DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;

        final glassProvider = LiquidGlassProvider();
        await glassProvider.setMode(GlassMode.disabled);

        const avatar0Url = 'https://example.com/peer_adaptive_blue.jpg';
        const avatar1Url = 'https://example.com/peer_adaptive_crimson.jpg';
        const blueMetrics = AvatarVisualMetrics(
          topLuminance: 0.30,
          bottomLuminance: 0.30,
          solidDark: Color(0xFF162C47),
          gradientDark: <Color>[Color(0xFF1E3B5E), Color(0xFF0E1D30)],
          solidLight: Color(0xFF234266),
          gradientLight: <Color>[Color(0xFF2D5380), Color(0xFF1A3350)],
        );
        const crimsonMetrics = AvatarVisualMetrics(
          topLuminance: 0.25,
          bottomLuminance: 0.25,
          solidDark: Color(0xFF471821),
          gradientDark: <Color>[Color(0xFF62232F), Color(0xFF331118)],
          solidLight: Color(0xFF6B2835),
          gradientLight: <Color>[Color(0xFF823443), Color(0xFF521E28)],
        );

        ProfileInstantCache.instance.setAvatarMetrics(avatar0Url, blueMetrics);
        ProfileInstantCache.instance.setAvatarMetrics(avatar1Url, crimsonMetrics);
        ProfileInstantCache.instance.putUserSnapshot(
          const CachedUserProfileSnapshot(
            userId: 'adaptive_collapse_peer',
            name: 'Helena',
            avatarUrl: avatar0Url,
            avatarUrls: <String>[avatar0Url, avatar1Url],
            isOnline: true,
            colorPresetId: ProfileColorPresets.autoPhotoId,
          ),
        );

        await tester.pumpWidget(
          _wrapProfileApp(
            brightness: Brightness.dark,
            glassProvider: glassProvider,
            child: const ProfileScreen(
              userId: 'adaptive_collapse_peer',
              initialName: 'Helena',
              initialAvatarUrl: avatar0Url,
              initialIsOnline: true,
              heroTag: 'adaptive_collapse_peer',
            ),
          ),
        );
        await tester.pump();

        // 1. Collapsed initial state uses avatar #0's adaptive color.
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          blueMetrics.solidDark,
        );

        // 2. Pull down to expand the avatar into the full-width 1:1 carousel.
        await tester.dragFrom(const Offset(196, 260), const Offset(0, 260));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(PageView), findsOneWidget);

        // 3. Tap the right third of the expanded photo to advance to avatar #1.
        await tester.tapAt(const Offset(340, 200));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );

        // 4. Drag upward past collapse trigger to return the avatar back to circle.
        await tester.dragFrom(const Offset(196, 420), const Offset(0, -260));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));

        // Both avatar and adaptive background MUST be back on avatar #0!
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          blueMetrics.solidDark,
        );
      },
    );

    testWidgets(
      'Desktop: edge clicks, mouse drag, horizontal/Shift scroll, and arrow keys flip expanded profile photos without switching sections or triggering trackpad back',
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      }),
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        await SettingsService().init();
        DisplayCutoutService.instance.debugOverrideSpec = DisplayCutoutSpec.none;
        final glassProvider = LiquidGlassProvider();
        await glassProvider.setMode(GlassMode.disabled);

        const avatar0Url = 'https://example.com/desktop_avatar_0.jpg';
        const avatar1Url = 'https://example.com/desktop_avatar_1.jpg';
        const avatar2Url = 'https://example.com/desktop_avatar_2.jpg';

        const blueMetrics = AvatarVisualMetrics(
          topLuminance: 0.28,
          bottomLuminance: 0.28,
          solidDark: Color(0xFF142840),
          gradientDark: <Color>[Color(0xFF1E3A5C), Color(0xFF0E1D30)],
          solidLight: Color(0xFF234266),
          gradientLight: <Color>[Color(0xFF2D5380), Color(0xFF1A3350)],
        );
        const crimsonMetrics = AvatarVisualMetrics(
          topLuminance: 0.25,
          bottomLuminance: 0.25,
          solidDark: Color(0xFF471821),
          gradientDark: <Color>[Color(0xFF62232F), Color(0xFF331118)],
          solidLight: Color(0xFF6B2835),
          gradientLight: <Color>[Color(0xFF823443), Color(0xFF521E28)],
        );
        const emeraldMetrics = AvatarVisualMetrics(
          topLuminance: 0.26,
          bottomLuminance: 0.26,
          solidDark: Color(0xFF123828),
          gradientDark: <Color>[Color(0xFF1A523B), Color(0xFF0B241A)],
          solidLight: Color(0xFF1D5940),
          gradientLight: <Color>[Color(0xFF267353), Color(0xFF143E2D)],
        );

        ProfileInstantCache.instance.setAvatarMetrics(avatar0Url, blueMetrics);
        ProfileInstantCache.instance.setAvatarMetrics(avatar1Url, crimsonMetrics);
        ProfileInstantCache.instance.setAvatarMetrics(avatar2Url, emeraldMetrics);
        ProfileInstantCache.instance.putUserSnapshot(
          const CachedUserProfileSnapshot(
            userId: 'desktop_carousel_peer',
            name: 'Helena',
            avatarUrl: avatar0Url,
            avatarUrls: <String>[avatar0Url, avatar1Url, avatar2Url],
            isOnline: true,
            colorPresetId: ProfileColorPresets.autoPhotoId,
          ),
        );

        int backTriggeredCount = 0;

        await tester.pumpWidget(
          _wrapProfileApp(
            brightness: Brightness.dark,
            glassProvider: glassProvider,
            child: TrackpadBackGestureWrapper(
              onTriggerBack: () => backTriggeredCount++,
              child: const ProfileScreen(
                userId: 'desktop_carousel_peer',
                initialName: 'Helena',
                initialAvatarUrl: avatar0Url,
                initialIsOnline: true,
                heroTag: 'desktop_carousel_peer',
              ),
            ),
          ),
        );
        await tester.pump();

        // Expand avatar to full width (non-fullscreen hero) by pulling down.
        await tester.dragFrom(const Offset(196, 260), const Offset(0, 260));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(PageView), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          blueMetrics.solidDark,
        );

        final int initialSectionIndex = tester
            .widget<ProfileSectionPill>(find.byType(ProfileSectionPill))
            .selectedIndex;

        // 1. Mouse click on right edge (dx > 70%) -> flips photo 0 -> 1.
        final mouseTapRight =
            await tester.startGesture(const Offset(350, 200), kind: PointerDeviceKind.mouse);
        await mouseTapRight.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );

        // 2. Mouse click on left edge (dx < 30%) -> flips photo 1 -> 0.
        final mouseTapLeft =
            await tester.startGesture(const Offset(40, 200), kind: PointerDeviceKind.mouse);
        await mouseTapLeft.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          blueMetrics.solidDark,
        );

        // 3. Horizontal mouse drag left across expanded photo -> flips photo 0 -> 1.
        final mouseDrag = await tester.startGesture(
          const Offset(320, 200),
          kind: PointerDeviceKind.mouse,
        );
        for (int i = 0; i < 7; i++) {
          await mouseDrag.moveBy(const Offset(-40, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await mouseDrag.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );

        // 4. Horizontal scroll event (wheel / Web/WSLg trackpad) over photo -> flips photo 1 -> 2.
        const Offset photoCenter = Offset(196, 200);
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: photoCenter,
            scrollDelta: Offset(60, 0),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          emeraldMetrics.solidDark,
        );

        // 4b. Shift + vertical mouse wheel over photo -> flips photo 2 -> 1 -> 2 without collapsing avatar.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: photoCenter,
            scrollDelta: Offset(0, -60),
          ),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendEventToBinding(
          const PointerScrollEvent(
            position: photoCenter,
            scrollDelta: Offset(0, 60),
          ),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          emeraldMetrics.solidDark,
        );

        // 5. Keyboard ArrowLeft & ArrowRight flip photos, NOT profile sections!
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );
        expect(
          tester
              .widget<ProfileSectionPill>(find.byType(ProfileSectionPill))
              .selectedIndex,
          initialSectionIndex,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          emeraldMetrics.solidDark,
        );
        expect(
          tester
              .widget<ProfileSectionPill>(find.byType(ProfileSectionPill))
              .selectedIndex,
          initialSectionIndex,
        );

        // 6. Native trackpad two-finger PanZoom swipe RIGHT over expanded photo:
        // MUST NOT trigger TrackpadBackGestureWrapper, and MUST flip photo 2 -> 1!
        const int panPointerPhoto = 77;
        await tester.sendEventToBinding(
          const PointerPanZoomStartEvent(
            pointer: panPointerPhoto,
            device: panPointerPhoto,
            position: photoCenter,
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
        Offset panTotal = Offset.zero;
        for (int i = 0; i < 8; i++) {
          const step = Offset(34, 0);
          panTotal += step;
          await tester.sendEventToBinding(
            PointerPanZoomUpdateEvent(
              pointer: panPointerPhoto,
              device: panPointerPhoto,
              position: photoCenter,
              pan: panTotal,
              panDelta: step,
            ),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.sendEventToBinding(
          const PointerPanZoomEndEvent(
            pointer: panPointerPhoto,
            device: panPointerPhoto,
            position: photoCenter,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 50));
        expect(backTriggeredCount, 0);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
          crimsonMetrics.solidDark,
        );

        // 7. Native trackpad two-finger PanZoom swipe RIGHT over the lower blurred
        // mirror skirt of the expanded avatar MUST ALSO NOT trigger back navigation!
        const Offset mirrorSkirtPoint = Offset(196, 420);
        const int panPointerSkirt = 78;
        await tester.sendEventToBinding(
          const PointerPanZoomStartEvent(
            pointer: panPointerSkirt,
            device: panPointerSkirt,
            position: mirrorSkirtPoint,
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
        Offset skirtPanTotal = Offset.zero;
        for (int i = 0; i < 5; i++) {
          const step = Offset(28, 0);
          skirtPanTotal += step;
          await tester.sendEventToBinding(
            PointerPanZoomUpdateEvent(
              pointer: panPointerSkirt,
              device: panPointerSkirt,
              position: mirrorSkirtPoint,
              pan: skirtPanTotal,
              panDelta: step,
            ),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.sendEventToBinding(
          const PointerPanZoomEndEvent(
            pointer: panPointerSkirt,
            device: panPointerSkirt,
            position: mirrorSkirtPoint,
          ),
        );
        await tester.pumpAndSettle();
        expect(backTriggeredCount, 0);

        // 8. Native trackpad two-finger PanZoom swipe RIGHT BELOW the expanded avatar
        // MUST still trigger TrackpadBackGestureWrapper cleanly!
        const Offset belowAvatar = Offset(196, 700);
        const int panPointerBelow = 79;
        await tester.sendEventToBinding(
          const PointerPanZoomStartEvent(
            pointer: panPointerBelow,
            device: panPointerBelow,
            position: belowAvatar,
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
        Offset belowPanTotal = Offset.zero;
        for (int i = 0; i < 5; i++) {
          const step = Offset(28, 0);
          belowPanTotal += step;
          await tester.sendEventToBinding(
            PointerPanZoomUpdateEvent(
              pointer: panPointerBelow,
              device: panPointerBelow,
              position: belowAvatar,
              pan: belowPanTotal,
              panDelta: step,
            ),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.sendEventToBinding(
          const PointerPanZoomEndEvent(
            pointer: panPointerBelow,
            device: panPointerBelow,
            position: belowAvatar,
          ),
        );
        await tester.pumpAndSettle();
        expect(backTriggeredCount, 1);
      },
    );
  });
}
