import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/chat/chat_scaffold.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/message/media_spoiler_overlay.dart';
import 'package:theaver/widgets/profile/expandable_avatar.dart';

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
  });
}
