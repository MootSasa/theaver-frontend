import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/theme/theme_provider.dart';
import 'package:theaver/widgets/chat/chat_scaffold.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/message/media_spoiler_overlay.dart';
import 'package:theaver/widgets/profile/expandable_avatar.dart';
import 'package:theaver/widgets/profile/profile_floating_top_switcher.dart';
import 'package:theaver/widgets/settings/settings_floating_header.dart';
import 'package:theaver/widgets/theme/real_app_appearance_preview.dart';
import 'package:theaver/widgets/tiling/tile_viewport_scope.dart';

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

class _FakeGlassProvider extends LiquidGlassProvider {
  _FakeGlassProvider({
    this.testMode = GlassMode.full,
    this.testBlur = 8.0,
  });

  final GlassMode testMode;
  final double testBlur;

  @override
  GlassMode get mode => testMode;

  @override
  bool get enabled => testMode != GlassMode.disabled;

  @override
  double get blur => PowerSavingProvider.instance.allowBlur ? testBlur : 0.0;
}

PowerSavingSettings _powerSavingBlurOff() => PowerSavingSettings(
      powerSavingEnabled: true,
      batteryThreshold: 20,
      reduceBackgroundActivity: false,
      lowerScreenBrightness: false,
      limitFrameRate: true,
      disableVibrations: false,
      disableLocationServices: false,
    );

void main() {
  tearDown(() {
    PowerSavingProvider.instance
        .setSettingsForTest(PowerSavingSettings.defaults());
    BlurConfig.resetForTest();
    BlurShaders.debugBackdropShaderSupportOverride = null;
  });

  group('theav_blur app integration', () {
    testWidgets(
      'ExpandableAvatar uses WidgetEdgeBlur without BackdropFilter when expanded and zero blur layers when collapsed',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 110,
                  height: 110,
                  child: ExpandableAvatar(
                    displayName: 'Alex',
                    expandFactor: 0.0,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(WidgetEdgeBlur), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 360,
                child: ExpandableAvatar(
                  displayName: 'Alex',
                  expandFactor: 1.0,
                ),
              ),
            ),
          ),
        );
        expect(find.byType(WidgetEdgeBlur), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(LiquidGlassScrollEdge), findsNothing);
      },
    );

    testWidgets(
      'MediaSpoilerOverlay uses AnimatedWidgetBlur (zero BackdropFilter), stays hidden under power saving, and reveals on tap',
      (WidgetTester tester) async {
        PowerSavingProvider.instance.setSettingsForTest(
          _powerSavingBlurOff(),
        );
        expect(BlurConfig.enabled, isFalse);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 200,
                  height: 200,
                  child: MediaSpoilerOverlay(
                    messageId: 'm1',
                    hasSpoiler: true,
                    label: 'Spoiler',
                    child: ColoredBox(color: Colors.amber),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.byType(AnimatedWidgetBlur), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.text('Spoiler'), findsOneWidget);

        await tester.tap(find.text('Spoiler'));
        await tester.pumpAndSettle();

        expect(find.text('Spoiler'), findsNothing);
        expect(find.byType(AnimatedWidgetBlur), findsNothing);
      },
    );

    testWidgets(
      'ChatScaffold top and bottom ProgressiveEdgeBlur share one BlurBatch and disable when PowerSaving blocks blur',
      (WidgetTester tester) async {
        BlurShaders.debugBackdropShaderSupportOverride = true;
        final _FakeGlassProvider glass = _FakeGlassProvider(
          testMode: GlassMode.full,
          testBlur: 8.0,
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44, bottom: 24),
              ),
              child: MaterialApp(
                home: ChatScaffold(
                  body: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: Colors.black),
                      ChatBottomScrollEdge(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        final List<ProgressiveEdgeBlur> edges = tester
            .widgetList<ProgressiveEdgeBlur>(find.byType(ProgressiveEdgeBlur))
            .toList();
        expect(edges.length, 2);
        expect(find.byType(LiquidGlassScrollEdge), findsNothing);
        expect(find.byType(BlurBatch), findsOneWidget);

        // Both edges resolve the exact same BlurBatch backdrop ID.
        final List<Element> edgeElements =
            find.byType(ProgressiveEdgeBlur).evaluate().toList();
        final int? topId = BlurBatch.resolveBackdropId(edgeElements[0]);
        final int? bottomId = BlurBatch.resolveBackdropId(edgeElements[1]);
        expect(topId, isNotNull);
        expect(topId, equals(bottomId));

        // Enabling power saving disables both scroll edges cleanly.
        PowerSavingProvider.instance.setSettingsForTest(
          _powerSavingBlurOff(),
        );
        await tester.pump();
        expect(find.byType(ProgressiveEdgeBlur), findsNothing);
      },
    );

    testWidgets(
      'TheavFloatingSurface renders FrostedBlurSurface in Material mode and drops blur under PowerSaving',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          ChangeNotifierProvider<PowerSavingProvider>.value(
            value: PowerSavingProvider.instance,
            child: const MaterialApp(
              home: Scaffold(
                body: Center(
                  child: TheavFloatingSurface(
                    child: Text('HudPill'),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(FrostedBlurSurface), findsOneWidget);
        expect(find.byType(BackdropFilter), findsOneWidget);

        PowerSavingProvider.instance.setSettingsForTest(_powerSavingBlurOff());
        await tester.pump();
        expect(find.byType(FrostedBlurSurface), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'SettingsFloatingScaffold renders top ProgressiveEdgeBlur matching status bar height in both Glass and Classic modes, and hides on desktop/power-saving/tiling/padBodyTop',
      (WidgetTester tester) async {
        for (final mode in <GlassMode>[GlassMode.full, GlassMode.disabled]) {
          final glass = _FakeGlassProvider(testMode: mode, testBlur: 10.0);

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
                ChangeNotifierProvider<PowerSavingProvider>.value(
                  value: PowerSavingProvider.instance,
                ),
              ],
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(400, 800),
                  padding: EdgeInsets.only(top: 48, bottom: 24),
                ),
                child: MaterialApp(
                  home: SettingsFloatingScaffold(
                    title: 'Settings',
                    body: ListView(
                      children: const [SizedBox(height: 1200)],
                    ),
                  ),
                ),
              ),
            ),
          );

          expect(find.byType(TheavStatusBarBlur), findsOneWidget);
          expect(find.byType(ProgressiveEdgeBlur), findsOneWidget);
          final edge = tester.widget<ProgressiveEdgeBlur>(
            find.byType(ProgressiveEdgeBlur),
          );
          expect(edge.edge, BlurEdge.top);
          final rect = tester.getRect(find.byType(ProgressiveEdgeBlur));
          expect(rect.top, closeTo(0.0, 0.1));
          expect(rect.height, closeTo(48.0, 0.1));
        }

        // Desktop / Web (statusBarHeight == 0) renders no blur.
        final glass = _FakeGlassProvider(testMode: GlassMode.full, testBlur: 8.0);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(1280, 800),
                padding: EdgeInsets.zero,
              ),
              child: MaterialApp(
                home: SettingsFloatingScaffold(
                  title: 'Settings',
                  body: ListView(children: const [SizedBox(height: 1200)]),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ProgressiveEdgeBlur), findsNothing);

        // TileViewportScope with a top neighbor suppresses status bar blur.
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44),
              ),
              child: TileViewportScope(
                tileId: 'bottom_settings_tile',
                isChatTile: false,
                hasTopNeighbor: true,
                enableTileGestures: false,
                child: MaterialApp(
                  home: SettingsFloatingScaffold(
                    title: 'Settings',
                    body: ListView(children: const [SizedBox(height: 1200)]),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ProgressiveEdgeBlur), findsNothing);

        // padBodyTop: true disables status bar blur by default.
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44),
              ),
              child: MaterialApp(
                home: SettingsFloatingScaffold(
                  title: 'Static',
                  padBodyTop: true,
                  body: SizedBox.expand(),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ProgressiveEdgeBlur), findsNothing);

        // PowerSaving disables blur cleanly on edge-to-edge scrollable screens.
        PowerSavingProvider.instance.setSettingsForTest(_powerSavingBlurOff());
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44),
              ),
              child: MaterialApp(
                home: SettingsFloatingScaffold(
                  title: 'Settings',
                  body: ListView(children: const [SizedBox(height: 1200)]),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ProgressiveEdgeBlur), findsNothing);
      },
    );

    testWidgets(
      'ProfileFloatingSwitcherScaffold renders top ProgressiveEdgeBlur beneath status bar when top inset > 0',
      (WidgetTester tester) async {
        final glass = _FakeGlassProvider(testMode: GlassMode.disabled);
        final pageController = PageController();
        addTearDown(pageController.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 47),
              ),
              child: MaterialApp(
                home: Scaffold(
                  body: ProfileFloatingSwitcherScaffold(
                    segments: const ['Profile', 'Chat Name'],
                    selectedIndex: 0,
                    pageController: pageController,
                    onTabSelected: (_) {},
                    onBack: () {},
                    glassEnabled: false,
                    topMargin: 55,
                    body: ListView(children: const [SizedBox(height: 1200)]),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.byType(TheavStatusBarBlur), findsOneWidget);
        expect(find.byType(ProgressiveEdgeBlur), findsOneWidget);
        final rect = tester.getRect(find.byType(ProgressiveEdgeBlur));
        expect(rect.height, closeTo(47.0, 0.1));
      },
    );

    testWidgets(
      'TheavStatusBarBlur isolates its Impeller backdrop readback from outer BlurBatch, LiquidGlassBatch, and descendant ChatBottomScrollEdge in SettingsFloatingScaffold',
      (WidgetTester tester) async {
        BlurShaders.debugBackdropShaderSupportOverride = true;
        final glass = _FakeGlassProvider(testMode: GlassMode.full, testBlur: 8.0);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44, bottom: 24),
              ),
              child: MaterialApp(
                home: LiquidGlassBatch(
                  child: BlurBatch(
                    child: SettingsFloatingScaffold(
                      title: 'Settings',
                      body: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: Colors.black),
                          ChatBottomScrollEdge(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final Finder statusBarEdgeFinder = find.descendant(
          of: find.byType(TheavStatusBarBlur),
          matching: find.byType(ProgressiveEdgeBlur),
        );
        expect(statusBarEdgeFinder, findsOneWidget);
        final ProgressiveEdgeBlur statusBarEdge =
            tester.widget<ProgressiveEdgeBlur>(statusBarEdgeFinder);
        expect(statusBarEdge.joinLiquidGlassBatch, isFalse);

        final Element statusBarEdgeElement =
            statusBarEdgeFinder.evaluate().single;
        expect(
          BlurBatch.resolveBackdropId(
            statusBarEdgeElement,
            joinLiquidGlassBatch: statusBarEdge.joinLiquidGlassBatch,
          ),
          isNull,
        );

        // Without an artificial outer BlurBatch, SettingsFloatingScaffold does
        // not put its body and TheavStatusBarBlur into a shared BlurBatch.
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44, bottom: 24),
              ),
              child: MaterialApp(
                home: SettingsFloatingScaffold(
                  title: 'Settings',
                  body: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: Colors.black),
                      ChatBottomScrollEdge(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        final List<Element> allEdges =
            find.byType(ProgressiveEdgeBlur).evaluate().toList();
        expect(allEdges.length, 2);
        for (final Element el in allEdges) {
          expect(BlurBatch.resolveBackdropId(el), isNull);
        }
      },
    );

    testWidgets(
      'RealAppAppearancePreview isolates its internal chat preview from outer BlurBatch, LiquidGlassBatch, and BackdropGroup',
      (WidgetTester tester) async {
        BlurShaders.debugBackdropShaderSupportOverride = true;
        final l10n = AppLocalizations(const Locale('ru'));
        await tester.runAsync(() => l10n.load());
        final glass = _FakeGlassProvider(testMode: GlassMode.full, testBlur: 8.0);
        final themeProvider = ThemeProvider();
        addTearDown(themeProvider.dispose);

        BackdropGroup? outerBackdropGroup;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<LiquidGlassProvider>.value(value: glass),
              ChangeNotifierProvider<PowerSavingProvider>.value(
                value: PowerSavingProvider.instance,
              ),
              ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 44, bottom: 24),
              ),
              child: MaterialApp(
                locale: const Locale('ru'),
                supportedLocales: const [Locale('ru'), Locale('en')],
                localizationsDelegates: [
                  _TestL10nDelegate(l10n),
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: BackdropGroup(
                  child: LiquidGlassBatch(
                    child: BlurBatch(
                      child: Builder(
                        builder: (BuildContext outerCtx) {
                          outerBackdropGroup = BackdropGroup.of(outerCtx);
                          return SettingsFloatingScaffold(
                            title: 'Оформление',
                            body: ListView(
                              children: const [
                                Padding(
                                  padding: EdgeInsets.all(16),
                                  child: RealAppAppearancePreview(height: 312),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(outerBackdropGroup, isNotNull);

        // Preview's internal ChatBottomScrollEdge must not inherit the outer
        // BlurBatch or LiquidGlassBatch or share the host BackdropGroup.
        final Finder previewEdgeFinder = find.descendant(
          of: find.byType(RealAppAppearancePreview),
          matching: find.byType(ProgressiveEdgeBlur),
        );
        expect(previewEdgeFinder, findsOneWidget);
        final Element previewEdgeEl = previewEdgeFinder.evaluate().single;
        expect(BlurBatch.resolveBackdropId(previewEdgeEl), isNull);
        expect(LiquidGlassBatch.backdropIdOf(previewEdgeEl), isNull);
        expect(
          BackdropGroup.of(previewEdgeEl),
          isNot(same(outerBackdropGroup)),
        );

        // Host status bar blur must also remain isolated (backdropId == null).
        final Finder statusEdgeFinder = find.descendant(
          of: find.byType(TheavStatusBarBlur),
          matching: find.byType(ProgressiveEdgeBlur),
        );
        expect(statusEdgeFinder, findsOneWidget);
        expect(
          BlurBatch.resolveBackdropId(
            statusEdgeFinder.evaluate().single,
            joinLiquidGlassBatch: false,
          ),
          isNull,
        );
      },
    );
  });
}
