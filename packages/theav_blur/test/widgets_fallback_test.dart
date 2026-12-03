import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theav_blur/theav_blur.dart';

void main() {
  tearDown(() {
    BlurConfig.resetForTest();
    BlurShaders.debugBackdropShaderSupportOverride = null;
  });

  test('BlurShaders.ensureLoaded compiles and loads all 4 package shaders', () async {
    await BlurShaders.ensureLoaded();
    expect(BlurShaders.isLoaded, isTrue);
    expect(BlurShaders.isImageEdgeLoaded, isTrue);
  });

  group('ProgressiveEdgeBlur', () {
    testWidgets('pushes zero backdrop layers when progress is 0', (
      WidgetTester tester,
    ) async {
      await BlurShaders.ensureLoaded();
      BlurShaders.debugBackdropShaderSupportOverride = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 300,
            height: 60,
            child: ProgressiveEdgeBlur(
              edge: BlurEdge.top,
              sigma: 8.0,
              progress: 0.0,
              tintColor: Colors.black54,
            ),
          ),
        ),
      );

      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('degrades to scrim with zero BackdropFilter on Web/Skia and Power Saving', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 300,
            height: 60,
            child: ProgressiveEdgeBlur(
              edge: BlurEdge.bottom,
              sigma: 8.0,
              tintColor: Colors.black54,
            ),
          ),
        ),
      );

      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(DecoratedBox), findsWidgets);

      // Now simulate Impeller but disable globally via BlurConfig.enabled.
      BlurShaders.debugBackdropShaderSupportOverride = true;
      BlurConfig.enabled = false;
      await tester.pump();

      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('keeps child hit-testable while blur band ignores pointers', (
      WidgetTester tester,
    ) async {
      bool tapped = false;
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 64,
              child: ProgressiveEdgeBlur(
                edge: BlurEdge.top,
                tintColor: Colors.black26,
                child: GestureDetector(
                  onTap: () => tapped = true,
                  child: const Center(child: Text('TapMe')),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('TapMe'));
      expect(tapped, isTrue);
    });
  });

  group('WidgetEdgeBlur', () {
    testWidgets('returns bare child at progress 0 with zero extra layers', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: WidgetEdgeBlur(
            progress: 0.0,
            child: SizedBox(width: 200, height: 200, child: Text('Avatar')),
          ),
        ),
      );

      expect(find.byType(TheavWidgetBlurBox), findsNothing);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.text('Avatar'), findsOneWidget);
    });

    testWidgets('preserves alpha dissolve ShaderMask fallback when blur is off', (
      WidgetTester tester,
    ) async {
      BlurConfig.enabled = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 200,
            height: 200,
            child: WidgetEdgeBlur(
              blurExtent: 36,
              dissolveExtent: 44,
              sigma: 6.0,
              progress: 1.0,
              child: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      );

      expect(find.byType(TheavWidgetBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ShaderMask), findsOneWidget);
    });
  });

  group('FrostedBlurSurface', () {
    testWidgets('uses matte fallback when disabled and BackdropFilter.grouped on Skia', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        MaterialApp(
          home: BackdropGroup(
            child: const FrostedBlurSurface(
              sigma: 10.0,
              tintColor: Color(0xCC202025),
              matteFallbackColor: Color(0xFF202025),
              borderRadius: BorderRadius.all(Radius.circular(16)),
              child: Text('HUD'),
            ),
          ),
        ),
      );

      // On Skia/Web when enabled -> BackdropFilter.grouped fallback.
      expect(find.byType(BackdropFilter), findsOneWidget);

      // Disable globally -> zero BackdropFilter, matte surface only.
      BlurConfig.enabled = false;
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('HUD'), findsOneWidget);
    });
  });

  group('AnimatedWidgetBlur (spoiler safety)', () {
    testWidgets('never uses BackdropFilter and keeps spoiler covered when blur is disabled', (
      WidgetTester tester,
    ) async {
      BlurConfig.enabled = false;
      const Color coverColor = Color(0xF51A1A20);

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 200,
            height: 200,
            child: AnimatedWidgetBlur(
              sigma: 24.0,
              progress: 1.0,
              disabledCoverColor: coverColor,
              overlayChild: Center(child: Text('Hidden')),
              child: ColoredBox(color: Colors.red),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Hidden'), findsOneWidget);
      final Iterable<ColoredBox> boxes =
          tester.widgetList<ColoredBox>(find.byType(ColoredBox));
      expect(
        boxes.any((ColoredBox b) => b.color.a > 0.9 && b.color != Colors.red),
        isTrue,
      );
    });

    testWidgets('returns bare child when fully revealed (progress == 0)', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AnimatedWidgetBlur(
            sigma: 24.0,
            progress: 0.0,
            overlayChild: Text('Hidden'),
            child: Text('RevealedMedia'),
          ),
        ),
      );

      expect(find.text('RevealedMedia'), findsOneWidget);
      expect(find.text('Hidden'), findsNothing);
      expect(find.byType(TheavWidgetBlurBox), findsNothing);
      expect(find.byType(ImageFiltered), findsNothing);
    });

    testWidgets('uses ImageFiltered (zero BackdropFilter) on Web/Skia when enabled', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 160,
            height: 160,
            child: AnimatedWidgetBlur(
              sigma: 24.0,
              progress: 1.0,
              child: ColoredBox(color: Colors.green),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ImageFiltered), findsOneWidget);
    });
  });

  group('RadialProgressiveBlur', () {
    testWidgets('renders radial scrim fallback on Skia/Web without BackdropFilter', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 240,
            height: 240,
            child: RadialProgressiveBlur(
              sigma: 10.0,
              progress: 1.0,
              tintColor: Colors.black54,
              child: Center(child: Text('Focus')),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.text('Focus'), findsOneWidget);
    });
  });

  group('WidgetEdgeBlur mirrorExtension & tint fallback', () {
    testWidgets('preserves smooth tint + alpha dissolve fallback when blur disabled', (
      WidgetTester tester,
    ) async {
      BlurConfig.enabled = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 393,
            height: 497,
            child: WidgetEdgeBlur(
              edge: BlurEdge.bottom,
              blurExtent: 210.0,
              dissolveExtent: 146.0,
              mirrorExtension: 104.0,
              sigma: 22.0,
              blurCurve: Curves.easeInOutCubic,
              dissolveCurve: Curves.easeInOutSine,
              tintColor: Color(0x80121A20),
              child: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(TheavWidgetBlurBox), findsNothing);
      expect(find.byType(ShaderMask), findsOneWidget);
      expect(find.byType(DecoratedBox), findsAtLeastNWidgets(1));
    });
  });

  group('FrostedBlurSurface Impeller native downsampled batch fast path', () {
    testWidgets('uses native uniform blur and shares BlurBatch backdropId across siblings', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BlurBatch(
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 60,
                    height: 60,
                    child: FrostedBlurSurface(
                      sigma: 14.0,
                      tintColor: Color(0xCC202025),
                      child: SizedBox.expand(),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    height: 60,
                    child: FrostedBlurSurface(
                      sigma: 14.0,
                      tintColor: Color(0xCC202025),
                      child: SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final List<RenderTheavBackdropBlur> boxes = tester
          .renderObjectList<RenderTheavBackdropBlur>(
            find.byType(TheavBackdropBlurBox),
          )
          .toList();
      expect(boxes.length, 2);
      expect(boxes[0].debugUsesNativeUniformBlur, isTrue);
      expect(boxes[1].debugUsesNativeUniformBlur, isTrue);
      expect(boxes[0].backdropId, isNotNull);
      expect(boxes[0].backdropId, equals(boxes[1].backdropId));
    });
  });
}
