import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theav_blur/theav_blur.dart';

void main() {
  tearDown(() {
    BlurConfig.resetForTest();
    BlurShaders.resetSupportOverridesForTest();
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

    testWidgets('renders cascading progressive BackdropFilter on Skia/Web and zero BackdropFilter in Power Saving', (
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

      // On Skia/Web (Windows, Linux, Web) when enabled -> real cascading progressive blur.
      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsAtLeastNWidgets(3));
      expect(find.byType(DecoratedBox), findsWidgets);

      // Disable globally (Power Saving) -> zero BackdropFilter on Skia/Web.
      BlurConfig.enabled = false;
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(DecoratedBox), findsWidgets);

      // Also verify Impeller disabled globally -> zero backdrop layers.
      BlurShaders.debugBackdropShaderSupportOverride = true;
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

    testWidgets('runs TheavSkiaWidgetBlurLayer on Skia/Web and renders real progressive blur, mirror skirt, and alpha dissolve pixels', (
      WidgetTester tester,
    ) async {
      await BlurShaders.ensureLoaded();
      BlurShaders.debugBackdropShaderSupportOverride = false;
      BlurShaders.debugWidgetShaderSupportOverride = true;

      final GlobalKey boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: const SizedBox(
                width: 120,
                height: 160,
                child: WidgetEdgeBlur(
                  edge: BlurEdge.bottom,
                  blurExtent: 80,
                  dissolveExtent: 40,
                  mirrorExtension: 40,
                  sigma: 16.0,
                  progress: 1.0,
                  blurCurve: Curves.linear,
                  dissolveCurve: Curves.linear,
                  child: Stack(
                    children: <Widget>[
                      // Top half bright red, lower half (above mirror split at y=120) bright blue.
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 60,
                        child: ColoredBox(color: Color(0xFFFF0000)),
                      ),
                      Positioned(
                        top: 60,
                        left: 0,
                        right: 0,
                        height: 60,
                        child: ColoredBox(color: Color(0xFF0000FF)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(TheavWidgetBlurBox), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      final RenderTheavWidgetBlur ro = tester.renderObject<RenderTheavWidgetBlur>(
        find.byType(TheavWidgetBlurBox),
      );
      expect(ro.debugHasActiveSkiaLayer, isTrue);

      // Verify actual rendered RGBA pixels on Skia:
      // - Top sharp region (y=10) stays crisp opaque red.
      // - Mirror skirt upper-middle (y=130) contains mirrored blue pixels (not transparent!).
      // - Very bottom dissolve edge (y=159) dissolves toward alpha ~0.
      final ByteData? rgba = await tester.runAsync<ByteData?>(() async {
        final RenderRepaintBoundary boundary =
            boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final ui.Image img = await boundary.toImage(pixelRatio: 1.0);
        try {
          return await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          img.dispose();
        }
      });

      expect(rgba, isNotNull);
      int pixelOffset(int x, int y) => (y * 120 + x) * 4;

      // Top sharp zone (x=60, y=10): solid red, opaque.
      final int topOff = pixelOffset(60, 10);
      expect(rgba!.getUint8(topOff), greaterThan(240)); // R
      expect(rgba.getUint8(topOff + 2), lessThan(15)); // B
      expect(rgba.getUint8(topOff + 3), greaterThan(245)); // A

      // Mirror skirt zone (x=60, y=130): mirrored blue content is visible & partially translucent.
      final int mirrorOff = pixelOffset(60, 130);
      expect(rgba.getUint8(mirrorOff + 2), greaterThan(80)); // B (mirrored from y=60..120)
      expect(rgba.getUint8(mirrorOff + 3), greaterThan(100)); // A

      // Bottom edge (x=60, y=159): alpha smoothly dissolved near 0.
      final int bottomOff = pixelOffset(60, 159);
      expect(rgba.getUint8(bottomOff + 3), lessThan(40)); // A
    });
  });

  group('FrostedBlurSurface', () {
    testWidgets('uses matte fallback when disabled and BackdropFilter.grouped with saturation on Skia', (
      WidgetTester tester,
    ) async {
      BlurShaders.debugBackdropShaderSupportOverride = false;

      await tester.pumpWidget(
        MaterialApp(
          home: BackdropGroup(
            child: const FrostedBlurSurface(
              sigma: 10.0,
              saturation: 1.35,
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
    testWidgets('renders cascading radial BackdropFilter on Skia/Web and zero BackdropFilter when disabled', (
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

      expect(find.byType(TheavBackdropBlurBox), findsNothing);
      expect(find.byType(BackdropFilter), findsAtLeastNWidgets(3));
      expect(find.text('Focus'), findsOneWidget);

      // Disable globally -> zero BackdropFilter.
      BlurConfig.enabled = false;
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Focus'), findsOneWidget);
    });

    testWidgets('uses TheavWidgetBlurBox on Skia/Web when blurChildDirectly is true', (
      WidgetTester tester,
    ) async {
      await BlurShaders.ensureLoaded();
      BlurShaders.debugBackdropShaderSupportOverride = false;
      BlurShaders.debugWidgetShaderSupportOverride = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 160,
            height: 160,
            child: RadialProgressiveBlur(
              sigma: 10.0,
              progress: 1.0,
              blurChildDirectly: true,
              child: ColoredBox(color: Colors.purple),
            ),
          ),
        ),
      );

      expect(find.byType(TheavWidgetBlurBox), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      final RenderTheavWidgetBlur ro = tester.renderObject<RenderTheavWidgetBlur>(
        find.byType(TheavWidgetBlurBox),
      );
      expect(ro.debugHasActiveSkiaLayer, isTrue);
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

  group('RenderTheavBackdropBlur attach/detach lifecycle', () {
    testWidgets(
      'restores layer renderObject binding across detach and reattach (GlobalKey reparenting)',
      (WidgetTester tester) async {
        await BlurShaders.ensureLoaded();
        BlurShaders.debugBackdropShaderSupportOverride = true;

        final GlobalKey blurKey = GlobalKey();
        Widget buildHost({required bool useSecondSlot}) {
          // Wrapping inside RepaintBoundary keeps the retained layer tree alive
          // across GlobalKey reparenting; without attach() restoring
          // layer.renderObject and scheduling repaint, the blur vanished.
          final Widget blur = RepaintBoundary(
            key: blurKey,
            child: const SizedBox(
              width: 300,
              height: 44,
              child: ProgressiveEdgeBlur(
                edge: BlurEdge.top,
                sigma: 8.0,
                joinLiquidGlassBatch: false,
              ),
            ),
          );
          return MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  SizedBox(
                    height: 60,
                    child: useSecondSlot ? const SizedBox.shrink() : blur,
                  ),
                  SizedBox(
                    height: 60,
                    child: useSecondSlot ? blur : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHost(useSecondSlot: false));
        final RenderTheavBackdropBlur roBefore = tester
            .renderObject<RenderTheavBackdropBlur>(
              find.byType(TheavBackdropBlurBox),
            );
        expect(roBefore.debugHasActiveBackdropLayer, isTrue);
        expect(roBefore.debugHasBoundBackdropLayer, isTrue);

        // Reparenting via GlobalKey invokes detach() -> attach() on the same
        // RenderTheavBackdropBlur instance inside its retained RepaintBoundary.
        await tester.pumpWidget(buildHost(useSecondSlot: true));
        final RenderTheavBackdropBlur roAfter = tester
            .renderObject<RenderTheavBackdropBlur>(
              find.byType(TheavBackdropBlurBox),
            );
        expect(identical(roBefore, roAfter), isTrue);
        expect(roAfter.debugHasActiveBackdropLayer, isTrue);
        expect(roAfter.debugHasBoundBackdropLayer, isTrue);

        // Reparent back to verify repeated detach -> attach cycles stay bound.
        await tester.pumpWidget(buildHost(useSecondSlot: false));
        expect(roAfter.debugHasActiveBackdropLayer, isTrue);
        expect(roAfter.debugHasBoundBackdropLayer, isTrue);
      },
    );
  });
}
