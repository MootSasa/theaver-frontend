import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:theav_blur/theav_blur.dart';

void main() {
  tearDown(() {
    BlurShaders.debugBackdropShaderSupportOverride = null;
  });

  test('theavAllocateBlurBackdropId stays in non-colliding >= (1 << 22) space', () {
    final int a = theavAllocateBlurBackdropId();
    final int b = theavAllocateBlurBackdropId();
    expect(a, greaterThanOrEqualTo(1 << 22));
    expect(b, a + 1);
  });

  testWidgets('BlurBatch shares one ID among siblings and excludes cleanly', (
    WidgetTester tester,
  ) async {
    BlurShaders.debugBackdropShaderSupportOverride = true;
    int? id1;
    int? id2;
    int? excludedId;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: BlurBatch(
          child: Column(
            children: <Widget>[
              Builder(
                builder: (BuildContext ctx) {
                  id1 = BlurBatch.resolveBackdropId(ctx);
                  return const SizedBox.shrink();
                },
              ),
              Builder(
                builder: (BuildContext ctx) {
                  id2 = BlurBatch.resolveBackdropId(ctx);
                  return const SizedBox.shrink();
                },
              ),
              BlurBatch.exclude(
                child: Builder(
                  builder: (BuildContext ctx) {
                    excludedId = BlurBatch.resolveBackdropId(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(id1, isNotNull);
    expect(id1, equals(id2));
    expect(excludedId, isNull);
  });

  testWidgets('automatically joins LiquidGlassBatch unless opted out', (
    WidgetTester tester,
  ) async {
    BlurShaders.debugBackdropShaderSupportOverride = true;
    int? lgId;
    int? joinedId;
    int? optedOutId;
    int? ownBatchId;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LiquidGlassBatch(
          child: Column(
            children: <Widget>[
              Builder(
                builder: (BuildContext ctx) {
                  lgId = LiquidGlassBatch.backdropIdOf(ctx);
                  joinedId = BlurBatch.resolveBackdropId(ctx);
                  optedOutId = BlurBatch.resolveBackdropId(
                    ctx,
                    joinLiquidGlassBatch: false,
                  );
                  return const SizedBox.shrink();
                },
              ),
              BlurBatch(
                child: Builder(
                  builder: (BuildContext ctx) {
                    ownBatchId = BlurBatch.resolveBackdropId(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(lgId, isNotNull);
    expect(joinedId, equals(lgId));
    expect(optedOutId, isNull);
    expect(ownBatchId, isNotNull);
    expect(ownBatchId, isNot(equals(lgId)));
  });

  testWidgets('returns null backdropId when shader filters are unsupported (Web/Skia)', (
    WidgetTester tester,
  ) async {
    BlurShaders.debugBackdropShaderSupportOverride = false;
    int? resolved;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: BlurBatch(
          child: Builder(
            builder: (BuildContext ctx) {
              resolved = BlurBatch.resolveBackdropId(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(resolved, isNull);
  });
}
