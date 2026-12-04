import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theav_skeleton/theav_skeleton.dart';

Widget _app(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  SkeletonThemeData? skeletonTheme,
}) {
  Widget body = Scaffold(body: child);
  if (skeletonTheme != null) {
    body = SkeletonTheme(data: skeletonTheme, child: body);
  }
  return MaterialApp(
    theme: brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light(),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        disableAnimations: disableAnimations,
      ),
      child: body,
    ),
  );
}

void main() {
  group('SkeletonScope ticker management', () {
    testWidgets('runs a single ticker for shimmer and stops when static/disabled',
        (tester) async {
      final scopeKey = GlobalKey<SkeletonScopeState>();

      await tester.pumpWidget(
        _app(
          SkeletonScope(
            key: scopeKey,
            child: const Column(
              children: [
                SkeletonBox(width: 120, height: 16),
                SkeletonCircle(size: 32),
                SkeletonText(lines: 3),
              ],
            ),
          ),
        ),
      );
      expect(scopeKey.currentState!.isAnimating, isTrue);
      await tester.pump(const Duration(milliseconds: 400));

      // Disable animations via MediaQuery -> ticker must stop cleanly.
      await tester.pumpWidget(
        _app(
          SkeletonScope(
            key: scopeKey,
            child: const SkeletonBox(width: 120, height: 16),
          ),
          disableAnimations: true,
        ),
      );
      expect(scopeKey.currentState!.isAnimating, isFalse);

      // SkeletonEffect.none -> zero ticker.
      await tester.pumpWidget(
        _app(
          SkeletonScope(
            key: scopeKey,
            theme: const SkeletonThemeData(
              baseColor: Colors.grey,
              highlightColor: Colors.white,
              effect: SkeletonEffect.none,
            ),
            child: const SkeletonBox(width: 120, height: 16),
          ),
        ),
      );
      expect(scopeKey.currentState!.isAnimating, isFalse);
    });

    testWidgets('supports pulse mode cleanly in light and dark themes',
        (tester) async {
      await tester.pumpWidget(
        _app(
          const SkeletonScope(
            theme: SkeletonThemeData(
              baseColor: Color(0x22FFFFFF),
              highlightColor: Color(0x44FFFFFF),
              effect: SkeletonEffect.pulse,
            ),
            child: Column(
              children: [
                SkeletonBox(width: 160, height: 18),
                SkeletonPill(width: 90, height: 28),
              ],
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SkeletonBox), findsOneWidget);
      expect(find.byType(SkeletonPill), findsOneWidget);
    });
  });

  group('TheavSkeleton anti-flash & transitions', () {
    testWidgets('shows immediately on initial load when skipInitialDelay=true',
        (tester) async {
      await tester.pumpWidget(
        _app(
          const TheavSkeleton(
            loading: true,
            skeleton: SkeletonBox(
              key: ValueKey('sk'),
              width: 100,
              height: 20,
            ),
            child: Text('Loaded'),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('sk')), findsOneWidget);
      expect(find.text('Loaded'), findsNothing);
    });

    testWidgets(
        'anti-flash showDelay prevents skeleton flash on fast false->true->false reload',
        (tester) async {
      await tester.pumpWidget(
        _app(
          const TheavSkeleton(
            loading: false,
            showDelay: Duration(milliseconds: 120),
            skeleton: SkeletonBox(key: ValueKey('sk'), width: 100, height: 20),
            child: Text('Loaded'),
          ),
        ),
      );
      expect(find.text('Loaded'), findsOneWidget);

      // Start fast reload (60ms < 120ms grace delay)
      await tester.pumpWidget(
        _app(
          const TheavSkeleton(
            loading: true,
            showDelay: Duration(milliseconds: 120),
            skeleton: SkeletonBox(key: ValueKey('sk'), width: 100, height: 20),
            child: Text('Loaded'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('sk')), findsNothing);
      expect(find.text('Loaded'), findsOneWidget);

      // Finish reload before delay expires -> never flashed
      await tester.pumpWidget(
        _app(
          const TheavSkeleton(
            loading: false,
            showDelay: Duration(milliseconds: 120),
            skeleton: SkeletonBox(key: ValueKey('sk'), width: 100, height: 20),
            child: Text('Loaded'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('sk')), findsNothing);

      // Slow reload (> 120ms) -> skeleton appears cleanly
      await tester.pumpWidget(
        _app(
          const TheavSkeleton(
            loading: true,
            showDelay: Duration(milliseconds: 120),
            skeleton: SkeletonBox(key: ValueKey('sk'), width: 100, height: 20),
            child: Text('Loaded'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 140));
      expect(find.byKey(const ValueKey('sk')), findsOneWidget);
    });

    testWidgets('auto-mode switches SkeletonLeaf, SkeletonIgnore, SkeletonSwap',
        (tester) async {
      Widget buildTree(bool loading) => _app(
            TheavSkeleton(
              loading: loading,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SkeletonLeaf(child: Text('Title')),
                  SkeletonIgnore(maintainSize: false, child: Text('Chevron')),
                  SkeletonSwap(
                    skeleton: SkeletonCircle(key: ValueKey('swap_sk'), size: 40),
                    child: Text('RealRing'),
                  ),
                ],
              ),
            ),
          );

      await tester.pumpWidget(buildTree(true));
      expect(find.byType(SkeletonBoneRenderWidget), findsNWidgets(2));
      expect(find.text('Chevron'), findsNothing);
      expect(find.byKey(const ValueKey('swap_sk')), findsOneWidget);
      expect(find.text('RealRing'), findsNothing);

      await tester.pumpWidget(buildTree(false));
      await tester.pump();
      expect(find.byType(SkeletonBoneRenderWidget), findsNothing);
      expect(find.text('Chevron'), findsOneWidget);
      expect(find.text('RealRing'), findsOneWidget);
    });
  });

  group('Presets render cleanly without overflow', () {
    testWidgets('renders CardGroup, ProfileHeader, and MediaGrid in dark & light',
        (tester) async {
      for (final b in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          _app(
            const SkeletonScope(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    SkeletonProfileHeader(),
                    SkeletonCardGroup(itemCount: 4, showSubtitle: true),
                    SkeletonMediaGrid(itemCount: 6),
                  ],
                ),
              ),
            ),
            brightness: b,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(SkeletonCardGroup), findsOneWidget);
        expect(find.byType(SkeletonProfileHeader), findsOneWidget);
        expect(find.byType(SkeletonMediaGrid), findsOneWidget);
      }
    });
  });
}
