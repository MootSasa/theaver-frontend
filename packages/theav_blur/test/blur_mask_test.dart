import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theav_blur/theav_blur.dart';

void main() {
  group('BlurCurveLut', () {
    test('endpoints match inverted Flutter curves', () {
      for (final Curve curve in <Curve>[
        Curves.linear,
        Curves.easeInQuart,
        Curves.easeInOut,
        Curves.easeOutCubic,
      ]) {
        final BlurCurveLut lut = BlurCurveLut.fromCurve(curve);
        expect(lut.evaluate(0.0), closeTo(1.0, 1e-6));
        expect(lut.evaluate(1.0), closeTo(0.0, 1e-6));
      }
    });

    test('easeInQuart holds strong weight at midpoint and is monotonically decreasing', () {
      final BlurCurveLut lut = BlurCurveLut.fromCurve(Curves.easeInQuart);
      expect(lut.evaluate(0.5), greaterThan(0.90));
      double prev = 1.0;
      for (int i = 1; i <= 20; i++) {
        final double v = lut.evaluate(i / 20.0);
        expect(v, lessThanOrEqualTo(prev + 1e-9));
        prev = v;
      }
    });

    test('caches LUT per Curve instance', () {
      final BlurCurveLut a = BlurCurveLut.fromCurve(Curves.easeInQuart);
      final BlurCurveLut b = BlurCurveLut.fromCurve(Curves.easeInQuart);
      expect(identical(a, b), isTrue);
    });

    test('toLinearGradient aligns correctly for all four BlurEdge directions', () {
      final BlurCurveLut lut = BlurCurveLut.fromCurve(Curves.easeInOut);
      final LinearGradient topG = lut.toLinearGradient(
        edge: BlurEdge.top,
        color: Colors.black,
      );
      expect(topG.begin, Alignment.topCenter);
      expect(topG.end, Alignment.bottomCenter);

      final LinearGradient bottomG = lut.toLinearGradient(
        edge: BlurEdge.bottom,
        color: Colors.black,
      );
      expect(bottomG.begin, Alignment.bottomCenter);
      expect(bottomG.end, Alignment.topCenter);

      final LinearGradient leftG = lut.toLinearGradient(
        edge: BlurEdge.left,
        color: Colors.black,
      );
      expect(leftG.begin, Alignment.centerLeft);
      expect(leftG.end, Alignment.centerRight);

      final LinearGradient rightG = lut.toLinearGradient(
        edge: BlurEdge.right,
        color: Colors.black,
      );
      expect(rightG.begin, Alignment.centerRight);
      expect(rightG.end, Alignment.centerLeft);
    });
  });

  group('BlurConfig', () {
    tearDown(BlurConfig.resetForTest);

    test('shouldUseTwoPass respects fast, balanced, and smooth profiles', () {
      expect(
        BlurConfig.shouldUseTwoPass(
          effectiveSigma: 24.0,
          overrideQuality: BlurQuality.fast,
        ),
        isFalse,
      );
      expect(
        BlurConfig.shouldUseTwoPass(
          effectiveSigma: 4.0,
          overrideQuality: BlurQuality.smooth,
        ),
        isTrue,
      );
      expect(
        BlurConfig.shouldUseTwoPass(
          effectiveSigma: 8.0,
          overrideQuality: BlurQuality.balanced,
        ),
        isFalse,
      );
      expect(
        BlurConfig.shouldUseTwoPass(
          effectiveSigma: 18.0,
          overrideQuality: BlurQuality.balanced,
        ),
        isTrue,
      );
      // Edge prefers 1-pass slightly further up (+2.0 threshold).
      expect(
        BlurConfig.shouldUseTwoPass(
          effectiveSigma: 13.0,
          overrideQuality: BlurQuality.balanced,
          preferSinglePassForEdge: true,
        ),
        isFalse,
      );
    });

    test('revision increments when enabled or quality changes', () {
      final int initial = BlurConfig.revision.value;
      BlurConfig.enabled = false;
      expect(BlurConfig.revision.value, initial + 1);
      BlurConfig.enabled = false; // no-op
      expect(BlurConfig.revision.value, initial + 1);
      BlurConfig.quality = BlurQuality.fast;
      expect(BlurConfig.revision.value, initial + 2);
    });
  });

  group('BlurPassSpec mirrorSplitFraction', () {
    test('participates in value equality and hashCode', () {
      const BlurPassSpec a = BlurPassSpec(
        mode: BlurMaskMode.bottom,
        maxSigma: 22.0,
        mirrorSplitFraction: 0.78,
      );
      const BlurPassSpec b = BlurPassSpec(
        mode: BlurMaskMode.bottom,
        maxSigma: 22.0,
        mirrorSplitFraction: 0.78,
      );
      const BlurPassSpec c = BlurPassSpec(
        mode: BlurMaskMode.bottom,
        maxSigma: 22.0,
        mirrorSplitFraction: 0.0,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('BlurCurveLut.distanceForWeight & saturation matrix', () {
    test('distanceForWeight inverts monotonically decreasing LUTs accurately', () {
      for (final Curve curve in <Curve>[
        Curves.linear,
        Curves.easeInQuart,
        Curves.easeInOut,
        Curves.easeOutCubic,
      ]) {
        final BlurCurveLut lut = BlurCurveLut.fromCurve(curve);
        expect(lut.distanceForWeight(1.0), closeTo(0.0, 0.01));
        expect(lut.distanceForWeight(0.0), closeTo(1.0, 0.01));
        for (final double target in <double>[0.15, 0.35, 0.5, 0.75, 0.9]) {
          final double d = lut.distanceForWeight(target);
          expect(lut.evaluate(d), closeTo(target, 0.02));
        }
      }
    });

    test('buildSaturationColorMatrix produces identity at 1.0 and grayscale at 0.0', () {
      final List<double> identity =
          BlurShaderUniforms.buildSaturationColorMatrix(1.0);
      expect(identity.length, 20);
      expect(identity[0], closeTo(1.0, 1e-6));
      expect(identity[1], closeTo(0.0, 1e-6));
      expect(identity[6], closeTo(1.0, 1e-6));
      expect(identity[12], closeTo(1.0, 1e-6));
      expect(identity[18], closeTo(1.0, 1e-6));

      final List<double> gray =
          BlurShaderUniforms.buildSaturationColorMatrix(0.0);
      expect(gray[0], closeTo(0.299, 1e-6));
      expect(gray[1], closeTo(0.587, 1e-6));
      expect(gray[2], closeTo(0.114, 1e-6));
      expect(gray[5], closeTo(0.299, 1e-6));
      expect(gray[10], closeTo(0.299, 1e-6));
    });
  });
}
