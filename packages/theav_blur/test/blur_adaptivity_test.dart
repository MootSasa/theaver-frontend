import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:theav_blur/theav_blur.dart';

void main() {
  group('Perceptual lightness and hysteresis', () {
    test('maps black to 0, white to 1, mid-grey near 0.5', () {
      expect(computePerceptualLightnessFromSrgb8(0, 0, 0), closeTo(0.0, 1e-6));
      expect(
        computePerceptualLightnessFromSrgb8(255, 255, 255),
        closeTo(1.0, 1e-6),
      );
      final double mid = computePerceptualLightnessFromSrgb8(119, 119, 119);
      expect(mid, inInclusiveRange(0.45, 0.55));
    });

    test('computeMeanPerceptualLightnessRgba ignores fully transparent pixels', () {
      final Uint8List bytes = Uint8List.fromList(<int>[
        255, 255, 255, 255, // opaque white
        0, 0, 0, 0, // transparent black (ignored)
      ]);
      expect(computeMeanPerceptualLightnessRgba(bytes), closeTo(1.0, 1e-6));
    });

    test('BlurAdaptivity.classify holds current verdict inside deadband', () {
      const BlurAdaptivity adapt = BlurAdaptivity(
        tintOnDark: Colors.black54,
        tintOnLight: Colors.white54,
        darkThreshold: 0.45,
        lightThreshold: 0.55,
      );
      expect(adapt.classify(0.50, Brightness.dark), Brightness.dark);
      expect(adapt.classify(0.50, Brightness.light), Brightness.light);
      expect(adapt.classify(0.40, Brightness.light), Brightness.dark);
      expect(adapt.classify(0.60, Brightness.dark), Brightness.light);
    });
  });

  testWidgets('ProgressiveEdgeBlur follows LiquidGlassAdaptivityLink updates', (
    WidgetTester tester,
  ) async {
    BlurShaders.debugBackdropShaderSupportOverride = false;
    final LiquidGlassAdaptivityLink link = LiquidGlassAdaptivityLink()
      ..value = Brightness.light;

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 200,
          height: 60,
          child: ProgressiveEdgeBlur(
            edge: BlurEdge.top,
            adaptivity: BlurAdaptivity(
              tintOnDark: const Color(0xAA000000),
              tintOnLight: const Color(0xAAFFFFFF),
              contentOnDark: Colors.white,
              contentOnLight: Colors.black,
              duration: const Duration(milliseconds: 50),
              link: link,
            ),
            child: const Text('Title'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    DefaultTextStyle textStyle = tester.widget(
      find.ancestor(
        of: find.text('Title'),
        matching: find.byType(DefaultTextStyle),
      ).first,
    );
    expect(textStyle.style.color, Colors.black);

    link.value = Brightness.dark;
    await tester.pumpAndSettle();

    textStyle = tester.widget(
      find.ancestor(
        of: find.text('Title'),
        matching: find.byType(DefaultTextStyle),
      ).first,
    );
    expect(textStyle.style.color, Colors.white);

    link.dispose();
  });
}
