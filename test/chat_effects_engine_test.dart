import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theaver/models/chat_effect_models.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/services/chat_effects_provider.dart';
import 'package:theaver/widgets/chat/chat_effect_layer.dart';
import 'package:theaver/widgets/chat/chat_effect_particles_painter.dart';
import 'package:theaver/widgets/chat/chat_snow_shelf.dart';

void main() {
  group('ChatEffectModels & ScheduledMomentEvaluation', () {
    test('parses particles & lottie configs and ignores unknown future renderer cleanly', () {
      final particlesModel = ChatEffectModel.fromJson({
        'id': 1,
        'slug': 'winter-ambient',
        'mode': 'ambient',
        'renderer': 'particles',
        'surfaces': ['chat', 'chat_list'],
        'layer': 'behind_messages',
        'priority': 200,
        'revision': 2,
        'trigger': {'type': 'always', 'chat_types': ['private', 'group']},
        'config': {
          'particles': {
            'emitter': 'fall',
            'shape': 'circle',
            'count': 42,
            'colors_light': ['#93C5FD'],
            'colors_dark': ['#FFFFFF'],
          },
          'respect_wallpaper_contrast': true,
        },
      });
      expect(particlesModel.isAmbient, isTrue);
      expect(particlesModel.isKnownRenderer, isTrue);
      expect(particlesModel.supportsSurface('chat'), isTrue);
      expect(particlesModel.supportsSurface('chat_list'), isTrue);
      expect(particlesModel.matchesChatType('private'), isTrue);
      expect(particlesModel.matchesChatType('channel'), isFalse);
      expect(particlesModel.config.particles?.count, 42);

      final futureModel = ChatEffectModel.fromJson({
        'id': 2,
        'slug': 'future-shader',
        'mode': 'ambient',
        'renderer': 'shader_v99',
        'surfaces': ['chat'],
        'layer': 'behind_messages',
      });
      expect(futureModel.isKnownRenderer, isFalse);
    });

    test('parses snowflake shape and returns tuned ice palettes when colors omitted', () {
      final snowModel = ChatEffectModel.fromJson({
        'id': 3,
        'slug': 'telegram-snow',
        'mode': 'ambient',
        'renderer': 'particles',
        'surfaces': ['chat'],
        'layer': 'behind_messages',
        'config': {
          'particles': {
            'emitter': 'fall',
            'shape': 'snowflake',
            'count': 46,
          },
        },
      });
      final cfg = snowModel.config.particles!;
      expect(cfg.shape, 'snowflake');
      expect(cfg.resolvedColors(isDark: true), const [
        Color(0xFFFFFFFF),
        Color(0xFFE2EFFA),
      ]);
      expect(cfg.resolvedColors(isDark: false), const [
        Color(0xFF5B7898),
        Color(0xFF7592B2),
      ]);
    });

    test('evaluates user_local and utc scheduled moments with catchup windows', () {
      const localTrigger = ChatEffectTriggerConfig(
        type: 'scheduled_moment',
        frequency: 'once_ever',
        timezoneMode: 'user_local',
        moment: '2027-01-01T00:00:00',
        catchupWindowMinutes: 30,
      );

      final before = localTrigger.evaluateScheduledMoment(DateTime(2026, 12, 31, 23, 55));
      expect(before.shouldFireNow, isFalse);
      expect(before.fireAtLocal, DateTime(2027, 1, 1, 0, 0));

      final inside = localTrigger.evaluateScheduledMoment(DateTime(2027, 1, 1, 0, 12));
      expect(inside.shouldFireNow, isTrue);

      final after = localTrigger.evaluateScheduledMoment(DateTime(2027, 1, 1, 0, 45));
      expect(after.shouldFireNow, isFalse);

      const utcTrigger = ChatEffectTriggerConfig(
        type: 'scheduled_moment',
        frequency: 'once_ever',
        timezoneMode: 'utc',
        moment: '2027-01-01T00:00:00Z',
        catchupWindowMinutes: 15,
      );
      final targetLocal = DateTime.utc(2027, 1, 1, 0, 5).toLocal();
      final utcInside = utcTrigger.evaluateScheduledMoment(targetLocal);
      expect(utcInside.shouldFireNow, isTrue);
    });
  });

  group('ChatEffectsProvider frequency, caps, and user toggle', () {
    test('enforces once_ever, revision bumps, once_per_day, cooldown_minutes, and ambient cap', () async {
      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);

      const burstOnce = ChatEffectModel(
        id: 10,
        slug: 'holiday-burst',
        mode: 'burst',
        renderer: 'particles',
        surfaces: ['chat'],
        layer: 'above_messages',
        revision: 1,
        trigger: ChatEffectTriggerConfig(type: 'chat_open', frequency: 'once_ever'),
        config: ChatEffectConfig(particles: ChatEffectParticleConfig(emitter: 'firework')),
      );

      final firedEvents = <ChatEffectBurstEvent>[];
      final sub = prov.burstStream.listen(firedEvents.add);
      addTearDown(sub.cancel);

      prov.debugSetEffects([burstOnce]);
      final t0 = DateTime(2027, 1, 1, 10, 0);
      prov.evaluateSurfaceTriggers('chat', chatType: 'private', nowLocalOverride: t0);
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 1);

      // Second open with same revision must NOT refire
      prov.evaluateSurfaceTriggers('chat', chatType: 'private', nowLocalOverride: t0.add(const Duration(minutes: 5)));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 1);

      // Bumping revision allows firing again
      const burstRev2 = ChatEffectModel(
        id: 10,
        slug: 'holiday-burst',
        mode: 'burst',
        renderer: 'particles',
        surfaces: ['chat'],
        layer: 'above_messages',
        revision: 2,
        trigger: ChatEffectTriggerConfig(type: 'chat_open', frequency: 'once_ever'),
        config: ChatEffectConfig(particles: ChatEffectParticleConfig(emitter: 'firework')),
      );
      prov.debugSetEffects([burstRev2]);
      prov.evaluateSurfaceTriggers('chat', chatType: 'private', nowLocalOverride: t0.add(const Duration(minutes: 6)));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 2);

      // once_per_day check
      const burstDaily = ChatEffectModel(
        id: 12,
        slug: 'daily-burst',
        mode: 'burst',
        renderer: 'particles',
        surfaces: ['chat'],
        layer: 'above_messages',
        trigger: ChatEffectTriggerConfig(type: 'chat_open', frequency: 'once_per_day'),
        config: ChatEffectConfig(particles: ChatEffectParticleConfig(emitter: 'fall')),
      );
      prov.debugSetEffects([burstDaily]);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: t0);
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 3);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: t0.add(const Duration(hours: 3)));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 3);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: DateTime(2027, 1, 2, 9, 0));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 4);

      // Cooldown check
      const burstCooldown = ChatEffectModel(
        id: 11,
        slug: 'cooldown-burst',
        mode: 'burst',
        renderer: 'particles',
        surfaces: ['chat'],
        layer: 'above_messages',
        trigger: ChatEffectTriggerConfig(
          type: 'chat_open',
          frequency: 'cooldown_minutes',
          cooldownMinutes: 30,
        ),
        config: ChatEffectConfig(particles: ChatEffectParticleConfig(emitter: 'fountain')),
      );
      prov.debugSetEffects([burstCooldown]);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: t0);
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 5);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: t0.add(const Duration(minutes: 10)));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 5);
      prov.evaluateSurfaceTriggers('chat', nowLocalOverride: t0.add(const Duration(minutes: 31)));
      await Future<void>.delayed(Duration.zero);
      expect(firedEvents.length, 6);

      // Ambient concurrency cap (max 2) and user toggle disable
      prov.debugSetEffects([
        const ChatEffectModel(id: 1, slug: 'a1', mode: 'ambient', renderer: 'particles', config: ChatEffectConfig(particles: ChatEffectParticleConfig())),
        const ChatEffectModel(id: 2, slug: 'a2', mode: 'ambient', renderer: 'particles', config: ChatEffectConfig(particles: ChatEffectParticleConfig())),
        const ChatEffectModel(id: 3, slug: 'a3', mode: 'ambient', renderer: 'particles', config: ChatEffectConfig(particles: ChatEffectParticleConfig())),
      ]);
      expect(prov.ambientEffectsFor(surface: 'chat', layer: 'behind_messages').length, 2);

      prov.debugSetEffects(prov.activeEffects, userEnabled: false);
      expect(prov.ambientEffectsFor(surface: 'chat', layer: 'behind_messages'), isEmpty);
    });
  });

  group('ChatEffectLayer widget behavior', () {
    testWidgets('renders ambient particles under IgnorePointer and hides on Reduce Motion or toggle off', (tester) async {
      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);
      prov.debugSetEffects([
        const ChatEffectModel(
          id: 1,
          slug: 'test-ambient',
          mode: 'ambient',
          renderer: 'particles',
          surfaces: ['chat'],
          layer: 'behind_messages',
          config: ChatEffectConfig(
            particles: ChatEffectParticleConfig(emitter: 'fall', shape: 'circle', count: 12),
          ),
        ),
      ]);

      await tester.pumpWidget(
        ChangeNotifierProvider<ChatEffectsProvider>.value(
          value: prov,
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(
                child: ChatEffectLayer(
                  surface: 'chat',
                  layer: 'behind_messages',
                  registerHost: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(ChatEffectParticlesView), findsOneWidget);
      expect(find.byType(IgnorePointer), findsWidgets);

      // Turning off user toggle removes renderer immediately
      prov.debugSetEffects(prov.activeEffects, userEnabled: false);
      await tester.pump();
      expect(find.byType(ChatEffectParticlesView), findsNothing);

      // Turning back on with OS Reduce Motion still hides animations
      prov.debugSetEffects(prov.activeEffects, userEnabled: true);
      await tester.pumpWidget(
        ChangeNotifierProvider<ChatEffectsProvider>.value(
          value: prov,
          child: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox.expand(
                  child: ChatEffectLayer(
                    surface: 'chat',
                    layer: 'behind_messages',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(ChatEffectParticlesView), findsNothing);
    });

    testWidgets('triggers chat_open burst on sibling layer and auto-cleans after duration', (tester) async {
      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);
      prov.debugSetEffects([
        const ChatEffectModel(
          id: 5,
          slug: 'open-burst',
          mode: 'burst',
          renderer: 'particles',
          surfaces: ['chat'],
          layer: 'above_messages',
          trigger: ChatEffectTriggerConfig(type: 'chat_open', frequency: 'once_ever'),
          config: ChatEffectConfig(
            particles: ChatEffectParticleConfig(
              emitter: 'firework',
              shape: 'spark',
              count: 16,
              durationMs: 450,
              burstWaves: 1,
            ),
          ),
        ),
      ]);

      await tester.pumpWidget(
        ChangeNotifierProvider<ChatEffectsProvider>.value(
          value: prov,
          child: const MaterialApp(
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  ChatEffectLayer(
                    surface: 'chat',
                    layer: 'behind_messages',
                    chatType: 'private',
                    registerHost: true,
                  ),
                  ChatEffectLayer(
                    surface: 'chat',
                    layer: 'above_messages',
                    chatType: 'private',
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // Post-frame callback fires the burst on the sibling above_messages layer
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byType(ChatEffectParticlesView), findsOneWidget);

      // Advance past burst duration so particles finish and widget unmounts cleanly
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ChatEffectParticlesView), findsNothing);
    });

    testWidgets('renders snowflake ambient animation smoothly and resolves contrast from wallpaper luminance', (tester) async {
      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);
      prov.debugSetEffects([
        const ChatEffectModel(
          id: 7,
          slug: 'winter-snow-telegram',
          mode: 'ambient',
          renderer: 'particles',
          surfaces: ['chat'],
          layer: 'behind_messages',
          config: ChatEffectConfig(
            particles: ChatEffectParticleConfig(
              emitter: 'fall',
              shape: 'snowflake',
              count: 46,
              speedMin: 20,
              speedMax: 52,
              sizeMin: 2.2,
              sizeMax: 6.8,
              opacityMin: 0.24,
              opacityMax: 0.68,
              wind: 6,
              swayAmplitude: 11,
              swayFrequency: 0.28,
              rotationSpeed: 0.35,
            ),
            respectWallpaperContrast: true,
          ),
        ),
      ]);

      late bool oceanDarkInLightTheme;
      late bool classicDarkInDarkTheme;
      final palette = TheavPalette.fromJson(const {});

      await tester.pumpWidget(
        ChangeNotifierProvider<ChatEffectsProvider>.value(
          value: prov,
          child: MaterialApp(
            theme: ThemeData.light().copyWith(
              extensions: [
                TheavThemeExtension(
                  palette: palette,
                  wallpaper: TheavWallpaper(
                    type: 'gradient4',
                    fourCornerGradient: FourCornerGradient.defaultOcean,
                  ),
                  bubbleRadius: 16,
                ),
              ],
            ),
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  Builder(
                    builder: (ctx) {
                      oceanDarkInLightTheme = ChatEffectLayer.resolveEffectiveIsDark(
                        ctx,
                        surface: 'chat',
                        respectWallpaperContrast: true,
                      );
                      return const SizedBox.shrink();
                    },
                  ),
                  Theme(
                    data: ThemeData.dark().copyWith(
                      extensions: [
                        TheavThemeExtension(
                          palette: palette,
                          wallpaper: TheavWallpaper(
                            type: 'gradient4',
                            fourCornerGradient: FourCornerGradient.defaultClassic,
                          ),
                          bubbleRadius: 16,
                        ),
                      ],
                    ),
                    child: Builder(
                      builder: (ctx) {
                        classicDarkInDarkTheme = ChatEffectLayer.resolveEffectiveIsDark(
                          ctx,
                          surface: 'chat',
                          respectWallpaperContrast: true,
                        );
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                  const ChatEffectLayer(
                    surface: 'chat',
                    layer: 'behind_messages',
                    registerHost: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(oceanDarkInLightTheme, isTrue);
      expect(classicDarkInDarkTheme, isFalse);

      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ChatEffectParticlesView), findsOneWidget);
      expect(find.byType(IgnorePointer), findsWidgets);
      expect(find.byType(ExcludeSemantics), findsWidgets);
      expect(find.byType(RepaintBoundary), findsWidgets);
    });
  });

  group('Surface snow accumulation engine (ChatSnowShelf)', () {
    test('ChatEffectParticleConfig parses, clamps, and serializes accumulation fields', () {
      final defaults = ChatEffectParticleConfig.fromJson(const {});
      expect(defaults.surfaceAccumulation, isFalse);
      expect(defaults.accumulationMaxHeight, closeTo(3.2, 0.001));
      expect(defaults.accumulationShake, isTrue);

      final custom = ChatEffectParticleConfig.fromJson(const {
        'emitter': 'fall',
        'shape': 'snowflake',
        'surface_accumulation': true,
        'accumulation_max_height': 42.0,
        'accumulation_shake': false,
      });
      expect(custom.surfaceAccumulation, isTrue);
      expect(custom.accumulationMaxHeight, closeTo(6.5, 0.001));
      expect(custom.accumulationShake, isFalse);

      final roundTrip = custom.toJson();
      expect(roundTrip['surface_accumulation'], isTrue);
      expect(roundTrip['accumulation_max_height'], closeTo(6.5, 0.001));
      expect(roundTrip['accumulation_shake'], isFalse);
    });

    test('ChatSnowShelfController respects curved corners, overlap shadowing, warmth, and cascade shake-off', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 4.0,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFF5FAFF)],
      );
      controller.registerShelfForTest(
        'upper_banner',
        rect: const Rect.fromLTWH(40, 100, 200, 44),
        cornerRadius: 22.0,
      );
      controller.registerShelfForTest(
        'lower_input',
        rect: const Rect.fromLTWH(20, 220, 240, 48),
        cornerRadius: 24.0,
      );

      // Center landings stick on the upper shelf and shield the shelf directly below.
      for (int i = 0; i < 12; i++) {
        final caught = controller.tryCatchSnowflake(
          x: 140.0 + ((i % 5) - 2) * 1.5,
          prevY: 90.0,
          nextY: 230.0,
          size: 5.0,
          snowKind: i % 3,
          color: const Color(0xFFF5FAFF),
        );
        expect(caught, isTrue);
      }
      expect(controller.shelfHeightAt('upper_banner', 140.0), greaterThan(0.0));
      expect(controller.shelfHeightAt('lower_input', 140.0), equals(0.0));

      // Steep rounded corner (near x = 42, only 2dp from left edge with r = 22) stays snow-free.
      final cornerCaught = controller.tryCatchSnowflake(
        x: 42.0,
        prevY: 90.0,
        nextY: 105.0,
        size: 3.5,
        snowKind: 0,
        color: const Color(0xFFF5FAFF),
      );
      expect(cornerCaught, isFalse);
      expect(controller.shelfHeightAt('upper_banner', 42.0), equals(0.0));

      // Flakes outside upper banner width reach lower_input.
      for (int i = 0; i < 6; i++) {
        final caughtLower = controller.tryCatchSnowflake(
          x: 252.0, // >240 (outside upper banner [40..240]), inside lower_input flat/shoulder [20..260]
          prevY: 214.0,
          nextY: 229.0,
          size: 4.0,
          snowKind: 1,
          color: const Color(0xFFF5FAFF),
        );
        expect(caughtLower, isTrue);
      }
      final beforeWarmth = controller.shelfHeightAt('lower_input', 252.0);
      expect(beforeWarmth, greaterThan(0.0));

      // Typing warmth accelerates melt on the target capsule.
      controller.notifyWarmth('lower_input', amount: 0.9);
      controller.stepSimulation(0.25);
      final afterWarmth = controller.shelfHeightAt('lower_input', 252.0);
      expect(afterWarmth, lessThan(beforeWarmth));

      // Collapsing the upper banner shakes snow loose into live dislodged crystals.
      controller.deactivateShelf('upper_banner');
      expect(controller.aliveDislodgedCount, greaterThan(0));

      // Sending / tapping triggers an impulse on remaining snow without errors.
      controller.triggerImpulse('lower_input', intensity: 0.85, localX: 0.5);
      for (int i = 0; i < 12; i++) {
        controller.stepSimulation(0.04);
      }
      expect(controller.activeShelfCount, greaterThanOrEqualTo(1));
    });

    test('ChatEffectModel.matchesLayer maps behind_messages and above_messages across chat and chat_list', () {
      const snowModel = ChatEffectModel(
        id: 1,
        slug: 'snow',
        surfaces: ['chat', 'chat_list'],
        layer: 'behind_messages',
      );
      expect(snowModel.matchesLayer('behind_messages', surface: 'chat'), isTrue);
      expect(snowModel.matchesLayer('background', surface: 'chat_list'), isTrue);
      expect(snowModel.matchesLayer('foreground', surface: 'chat_list'), isFalse);

      const aboveModel = ChatEffectModel(
        id: 2,
        slug: 'spark',
        surfaces: ['chat', 'chat_list'],
        layer: 'above_messages',
      );
      expect(aboveModel.matchesLayer('foreground', surface: 'chat_list'), isTrue);
      expect(aboveModel.matchesLayer('background', surface: 'chat_list'), isFalse);

      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);
      prov.debugSetEffects(const [snowModel]);
      expect(
        prov.ambientEffectsFor(surface: 'chat_list', layer: 'background').length,
        equals(1),
      );
    });

    test('ChatSnowShelfController snow cap grows monotonically across 15s of snowfall under continuous melt', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 3.6,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFFFFFFF)],
      );
      controller.registerShelfForTest(
        'input_pill',
        rect: const Rect.fromLTWH(20, 400, 240, 44),
        cornerRadius: 22.0,
      );

      double measurePeak() {
        double p = 0.0;
        for (double x = 56.0; x <= 224.0; x += 3.0) {
          final h = controller.shelfHeightAt('input_pill', x);
          if (h > p) p = h;
        }
        return p;
      }

      double peakAt5s = 0.0;
      for (int frame = 0; frame < 300; frame++) {
        if (frame % 6 == 0) {
          final x = 60.0 + ((frame * 37) % 160);
          controller.tryCatchSnowflake(
            x: x,
            prevY: 394.0,
            nextY: 404.0,
            size: 4.0,
            snowKind: frame % 3,
            color: const Color(0xFFFFFFFF),
          );
        }
        controller.stepSimulation(0.05);
        if (frame == 99) {
          peakAt5s = measurePeak();
        }
      }
      final peakAt15s = measurePeak();

      expect(peakAt5s, greaterThan(0.15));
      expect(peakAt15s, greaterThan(peakAt5s));
      expect(peakAt15s, greaterThan(0.4));
    });

    test('grazing catchProbability lets snowflakes pass upper bars so bottom capsules accumulate evenly', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 3.6,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFFFFFFF)],
      );
      controller.registerShelfForTest(
        'top_appbar',
        rect: const Rect.fromLTWH(20, 14, 240, 38),
        cornerRadius: 19.0,
      );
      controller.registerShelfForTest(
        'top_pinned',
        rect: const Rect.fromLTWH(20, 60, 240, 34),
        cornerRadius: 17.0,
      );
      controller.registerShelfForTest(
        'bottom_input',
        rect: const Rect.fromLTWH(20, 540, 240, 44),
        cornerRadius: 22.0,
      );

      for (int flake = 0; flake < 120; flake++) {
        final x = 44.0 + ((flake * 29) % 192);
        for (double prevY = 0.0; prevY < 600.0; prevY += 8.0) {
          final caught = controller.tryCatchSnowflake(
            x: x,
            prevY: prevY,
            nextY: prevY + 8.0,
            size: 4.0,
            snowKind: flake % 3,
            color: const Color(0xFFFFFFFF),
            catchProbability: 0.22,
          );
          if (caught) break;
        }
        if (flake % 4 == 0) {
          controller.stepSimulation(0.04);
        }
      }

      double peakFor(String id) {
        double p = 0.0;
        for (double x = 44.0; x <= 236.0; x += 3.0) {
          final h = controller.shelfHeightAt(id, x);
          if (h > p) p = h;
        }
        return p;
      }

      final topPeak = peakFor('top_appbar');
      final bottomPeak = peakFor('bottom_input');
      expect(bottomPeak, greaterThan(0.6));
      expect(bottomPeak, greaterThan(topPeak * 0.45));
    });

    test('local snow islands swell gradually without full-width pop-in', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 3.6,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFFFFFFF)],
      );
      controller.registerShelfForTest(
        'test_pill',
        rect: const Rect.fromLTWH(20, 200, 240, 44),
        cornerRadius: 22.0,
      );

      final caught = controller.tryCatchSnowflake(
        x: 140.0,
        prevY: 190.0,
        nextY: 205.0,
        size: 4.5,
        snowKind: 1,
        color: const Color(0xFFFFFFFF),
      );
      expect(caught, isTrue);

      final targetCenter = controller.shelfHeightAt('test_pill', 140.0);
      expect(targetCenter, greaterThan(0.0));
      expect(controller.shelfDisplayHeightAt('test_pill', 140.0), equals(0.0));
      expect(controller.shelfHeightAt('test_pill', 70.0), equals(0.0));
      expect(controller.shelfHeightAt('test_pill', 210.0), equals(0.0));

      controller.stepSimulation(0.08);
      final dispCenter = controller.shelfDisplayHeightAt('test_pill', 140.0);
      expect(dispCenter, greaterThan(0.0));
      expect(dispCenter, lessThan(targetCenter));
      expect(controller.activeSnowIslandCount('test_pill'), equals(1));
      expect(controller.shelfDisplayHeightAt('test_pill', 70.0), equals(0.0));
      expect(controller.shelfDisplayHeightAt('test_pill', 210.0), equals(0.0));
    });

    test('morphing shelf width preserves world-X without rubber-stretching and enforces post-menu morphCooldown', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 3.6,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFFFFFFF)],
      );
      controller.registerShelfForTest(
        'morph_pill',
        rect: const Rect.fromLTWH(20, 100, 60, 44),
        cornerRadius: 22.0,
      );

      for (int i = 0; i < 4; i++) {
        controller.tryCatchSnowflake(
          x: 50.0,
          prevY: 90.0,
          nextY: 105.0,
          size: 4.0,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        );
      }
      controller.stepSimulation(0.2);
      expect(controller.shelfDisplayHeightAt('morph_pill', 50.0), greaterThan(0.0));

      // Expand width — newly revealed area [80..240] must remain snow-free (no rubber stretch).
      controller.updateShelfGeometry(
        'morph_pill',
        rect: const Rect.fromLTWH(20, 100, 220, 44),
        cornerRadius: 22.0,
      );
      expect(controller.shelfHeightAt('morph_pill', 160.0), equals(0.0));
      expect(controller.shelfDisplayHeightAt('morph_pill', 160.0), equals(0.0));

      // Menu opens -> shelf deactivates; menu closes -> post-menu settle cooldown blocks catches briefly.
      controller.deactivateShelf('morph_pill');
      controller.updateShelfGeometry(
        'morph_pill',
        rect: const Rect.fromLTWH(20, 100, 60, 44),
        cornerRadius: 22.0,
      );
      expect(
        controller.tryCatchSnowflake(
          x: 50.0,
          prevY: 90.0,
          nextY: 105.0,
          size: 4.0,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        ),
        isFalse,
      );

      controller.stepSimulation(0.5);
      expect(
        controller.tryCatchSnowflake(
          x: 50.0,
          prevY: 90.0,
          nextY: 105.0,
          size: 4.0,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        ),
        isTrue,
      );
    });

    testWidgets('ChatSnowShelfScope & Overlay accumulate falling snowflakes cleanly over 45 frames', (tester) async {
      final prov = ChatEffectsProvider();
      addTearDown(prov.dispose);
      prov.debugSetEffects(const [
        ChatEffectModel(
          id: 11,
          slug: 'winter-shelf-snow',
          mode: 'ambient',
          renderer: 'particles',
          surfaces: ['chat'],
          layer: 'behind_messages',
          priority: 100,
          config: ChatEffectConfig(
            particles: ChatEffectParticleConfig(
              emitter: 'fall',
              shape: 'snowflake',
              count: 52,
              speedMin: 120,
              speedMax: 165,
              sizeMin: 2.5,
              sizeMax: 6.0,
              opacityMin: 0.35,
              opacityMax: 0.85,
              swayAmplitude: 8,
              swayFrequency: 0.5,
              colorsLight: ['#94A8BD', '#DCE8F5'],
              colorsDark: ['#FFFFFF', '#DCE8F5'],
              surfaceAccumulation: true,
              accumulationMaxHeight: 3.6,
              accumulationShake: true,
            ),
          ),
        ),
      ]);

      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      Widget buildScene({bool disableAnimations = false}) {
        return MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(390, 640),
              disableAnimations: disableAnimations,
            ),
            child: ChangeNotifierProvider<ChatEffectsProvider>.value(
              value: prov,
              child: Scaffold(
                body: ChatSnowShelfScope(
                  surface: 'chat',
                  controller: controller,
                  child: const Stack(
                    fit: StackFit.expand,
                    children: [
                      ChatEffectLayer(
                        surface: 'chat',
                        layer: 'behind_messages',
                        registerHost: true,
                      ),
                      Align(
                        alignment: Alignment.topCenter,
                        child: Padding(
                          padding: EdgeInsets.only(top: 120),
                          child: ChatSnowShelf(
                            shelfId: 'test_top_pill',
                            cornerRadius: 20,
                            child: SizedBox(width: 240, height: 40),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: 40),
                          child: ChatSnowShelf(
                            shelfId: 'test_bottom_pill',
                            cornerRadius: 24,
                            child: SizedBox(width: 260, height: 48),
                          ),
                        ),
                      ),
                      ChatSnowShelfOverlay(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildScene());
      for (int i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ChatSnowShelfOverlay), findsOneWidget);
      expect(controller.activeShelfCount, equals(2));
      expect(controller.totalAccumulatedMass, greaterThan(0.0));

      // Reduced motion disables particle simulation & clears cleanly.
      await tester.pumpWidget(buildScene(disableAnimations: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'foreground morph occluder blocks snow catch under overlapped region and paints cleanly',
      (tester) async {
        final controller = ChatSnowShelfController();
        addTearDown(controller.dispose);
        controller.configureFromEffect(
          active: true,
          maxHeight: 3.6,
          shakeEnabled: true,
          isDark: true,
          colors: const [Color(0xFFFFFFFF)],
        );

        controller.registerShelfForTest(
          'main_tab_pill',
          rect: const Rect.fromLTWH(16, 740, 290, 58),
          cornerRadius: 29.0,
          zIndex: 1,
        );
        for (int i = 0; i < 10; i++) {
          controller.stepSimulation(0.05);
        }

        // Pre-seed snow on both halves before occluder opens so the painter tests cutout clipping.
        for (int i = 0; i < 4; i++) {
          controller.tryCatchSnowflake(
            x: 60.0,
            prevY: 734.0,
            nextY: 746.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
          controller.tryCatchSnowflake(
            x: 220.0,
            prevY: 734.0,
            nextY: 746.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
        }
        expect(controller.shelfHeightAt('main_tab_pill', 220.0), greaterThan(0.5));

        // Reset shelf & activate foreground occluder covering right half (x: 130..340).
        controller.registerShelfForTest(
          'main_tab_pill',
          rect: const Rect.fromLTWH(16, 740, 290, 58),
          cornerRadius: 29.0,
          zIndex: 1,
        );
        for (int i = 0; i < 10; i++) {
          controller.stepSimulation(0.05);
        }
        controller.triggerImpulse('main_tab_pill', intensity: 1.0);
        for (int i = 0; i < 60; i++) {
          controller.stepSimulation(0.05);
        }
        // Clear any remainder cleanly via re-activation
        controller.deactivateShelf('main_tab_pill');
        controller.registerShelfForTest(
          'main_tab_pill',
          rect: const Rect.fromLTWH(16, 740, 290, 58),
          cornerRadius: 29.0,
          zIndex: 1,
        );
        for (int i = 0; i < 10; i++) {
          controller.stepSimulation(0.05);
        }

        controller.updateOccluder(
          'main_create_panel_occ',
          rrect: RRect.fromRectAndRadius(
            const Rect.fromLTWH(130, 540, 210, 265),
            const Radius.circular(26.0),
          ),
          zIndex: 10,
        );

        controller.tryCatchSnowflake(
          x: 60.0,
          prevY: 734.0,
          nextY: 746.0,
          size: 4.5,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        );
        controller.tryCatchSnowflake(
          x: 220.0,
          prevY: 734.0,
          nextY: 746.0,
          size: 4.5,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        );

        expect(controller.shelfHeightAt('main_tab_pill', 60.0), greaterThan(0.4));
        expect(controller.shelfHeightAt('main_tab_pill', 220.0), equals(0.0));

        Widget buildOverlayScene({required bool menuOpen}) => MaterialApp(
              home: Directionality(
                textDirection: TextDirection.ltr,
                child: ChatSnowShelfScope(
                  surface: 'chat_list',
                  enabled: true,
                  controller: controller,
                  child: SizedBox(
                    width: 400,
                    height: 820,
                    child: Stack(
                      children: [
                        const Positioned(
                          left: 16,
                          bottom: 22,
                          width: 290,
                          height: 58,
                          child: ChatSnowShelf(
                            shelfId: 'main_tab_pill',
                            cornerRadius: 29.0,
                            zIndex: 1,
                            child: SizedBox.expand(),
                          ),
                        ),
                        Positioned(
                          right: 16,
                          bottom: 22,
                          width: 210,
                          height: 265,
                          child: ChatSnowMorphOccluder(
                            occluderId: 'main_create_panel_occ_widget',
                            isOpen: menuOpen,
                            alignment: Alignment.bottomRight,
                            collapsedSize: const Size(58, 58),
                            expandedSize: const Size(210, 265),
                            collapsedRadius: 29.0,
                            expandedRadius: 26.0,
                            zIndex: 10,
                          ),
                        ),
                        const ChatSnowShelfOverlay(),
                      ],
                    ),
                  ),
                ),
              ),
            );

        await tester.pumpWidget(buildOverlayScene(menuOpen: true));
        await tester.pump(const Duration(milliseconds: 120));
        controller.tryCatchSnowflake(
          x: 60.0,
          prevY: 734.0,
          nextY: 746.0,
          size: 4.5,
          snowKind: 1,
          color: const Color(0xFFFFFFFF),
        );
        controller.stepSimulation(0.05);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpWidget(buildOverlayScene(menuOpen: false));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
      },
    );

    test('winter accumulation builds lush caps under normal snowfall and retains >90% over 10s idle', () {
      final controller = ChatSnowShelfController();
      addTearDown(controller.dispose);

      controller.configureFromEffect(
        active: true,
        maxHeight: 3.6,
        shakeEnabled: true,
        isDark: true,
        colors: const [Color(0xFFFFFFFF)],
      );
      controller.registerShelfForTest(
        'winter_capsule',
        rect: const Rect.fromLTWH(20, 400, 240, 44),
        cornerRadius: 22.0,
      );

      // Simulate 20s of normal 1x snowfall (~3 hits/s across the 240px capsule).
      for (int step = 0; step < 200; step++) {
        if (step % 3 == 0) {
          final x = 52.0 + ((step * 29) % 176);
          controller.tryCatchSnowflake(
            x: x,
            prevY: 394.0,
            nextY: 406.0,
            size: 4.5,
            snowKind: step % 3,
            color: const Color(0xFFFFFFFF),
          );
        }
        controller.stepSimulation(0.1);
      }

      double displayPeak = 0.0;
      for (double x = 50.0; x <= 230.0; x += 3.0) {
        final h = controller.shelfDisplayHeightAt('winter_capsule', x);
        if (h > displayPeak) displayPeak = h;
      }
      expect(displayPeak, greaterThan(1.8));

      final massBeforeIdle = controller.totalAccumulatedMass;
      expect(massBeforeIdle, greaterThan(0.0));

      // Over 10s of calm winter air with zero new snowflakes, snow retains >90% of its mass.
      for (int step = 0; step < 100; step++) {
        controller.stepSimulation(0.1);
      }
      final massAfterIdle = controller.totalAccumulatedMass;
      expect(massAfterIdle, greaterThan(massBeforeIdle * 0.90));

      // Typing warmth actively melts snow down cleanly (0.26 dp/s at warmth=1.0).
      for (int step = 0; step < 90; step++) {
        controller.notifyWarmth('winter_capsule', amount: 1.0);
        controller.stepSimulation(0.1);
      }
      expect(controller.totalAccumulatedMass, lessThan(massAfterIdle * 0.40));
    });

    testWidgets(
      'switching widget tree modes (Classic -> Liquid Glass) preserves active snow shelf controller without post-frame dispose race',
      (tester) async {
        final prov = ChatEffectsProvider();
        addTearDown(prov.dispose);
        prov.debugSetEffects(const [
          ChatEffectModel(
            id: 1,
            slug: 'snow',
            mode: 'ambient',
            renderer: 'particles',
            surfaces: ['chat', 'chat_list'],
            layer: 'behind_messages',
            config: ChatEffectConfig(
              particles: ChatEffectParticleConfig(
                emitter: 'fall',
                shape: 'snowflake',
                count: 48,
                speedMin: 34,
                speedMax: 78,
                surfaceAccumulation: true,
                accumulationMaxHeight: 3.6,
                accumulationShake: true,
              ),
            ),
          ),
        ]);

        final controller = ChatSnowShelfController();
        addTearDown(controller.dispose);
        final tabAnim = AnimationController(
          vsync: const TestVSync(),
          duration: const Duration(milliseconds: 250),
        );
        addTearDown(tabAnim.dispose);

        bool glassEnabled = false;
        late StateSetter hostSetState;

        Widget buildModeTree() {
          return MaterialApp(
            home: ChangeNotifierProvider<ChatEffectsProvider>.value(
              value: prov,
              child: StatefulBuilder(
                builder: (context, setState) {
                  hostSetState = setState;
                  const effectsBody = Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: ChatEffectLayer(
                          surface: 'chat_list',
                          layer: 'background',
                          registerHost: true,
                        ),
                      ),
                      Center(child: Text('Body')),
                    ],
                  );

                  final Widget activeRoot = glassEnabled
                      ? AnimatedBuilder(
                          animation: tabAnim,
                          builder: (context, _) => Stack(
                            fit: StackFit.expand,
                            children: [
                              LiquidGlassScaffold(
                                pixelRatio: 1.0,
                                useSync: true,
                                batch: false,
                                backgroundColor: Colors.black,
                                body: const Scaffold(
                                  backgroundColor: Colors.transparent,
                                  body: effectsBody,
                                ),
                                bottomNavigationBar: LiquidGlassTabBar(
                                  items: const [
                                    LiquidGlassTabBarItem(
                                      iconBuilder: _buildDummyGlassIcon,
                                    ),
                                    LiquidGlassTabBarItem(
                                      iconBuilder: _buildDummyGlassIcon,
                                    ),
                                    LiquidGlassTabBarItem(
                                      iconBuilder: _buildDummyGlassIcon,
                                    ),
                                  ],
                                  selectedIndex: 1,
                                  onChanged: (_) {},
                                  width: 280,
                                  height: 60,
                                  pillStyle: const LiquidGlassTabPillStyle(
                                    mode: LiquidGlassPillMode.both,
                                    show: true,
                                    animated: true,
                                    rest: LiquidGlassStyle(
                                      color: Color(0x38FFFFFF),
                                    ),
                                  ),
                                ),
                              ),
                              const Positioned(
                                left: 16,
                                bottom: 12,
                                width: 280,
                                height: 60,
                                child: IgnorePointer(
                                  child: ChatSnowShelf(
                                    shelfId: 'main_tab_pill',
                                    cornerRadius: 30.0,
                                    zIndex: 1,
                                    child: SizedBox.expand(),
                                  ),
                                ),
                              ),
                              const ChatSnowShelfOverlay(),
                            ],
                          ),
                        )
                      : const Stack(
                          fit: StackFit.expand,
                          children: [
                            Scaffold(
                              backgroundColor: Colors.black,
                              body: effectsBody,
                            ),
                            Positioned(
                              left: 16,
                              bottom: 12,
                              width: 280,
                              height: 60,
                              child: IgnorePointer(
                                child: ChatSnowShelf(
                                  shelfId: 'main_tab_pill',
                                  cornerRadius: 30.0,
                                  zIndex: 1,
                                  child: SizedBox.expand(),
                                ),
                              ),
                            ),
                            ChatSnowShelfOverlay(),
                          ],
                        );

                  return ChatSnowShelfScope(
                    surface: 'chat_list',
                    enabled: true,
                    controller: controller,
                    child: activeRoot,
                  );
                },
              ),
            ),
          );
        }

        await tester.pumpWidget(buildModeTree());
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.activeListenable.value, isTrue);

        // Switch from Classic -> Liquid Glass mode in the same frame and advance several frames.
        hostSetState(() => glassEnabled = true);
        await tester.pump();
        for (int i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(tester.takeException(), isNull);
        expect(controller.activeListenable.value, isTrue);
        expect(controller.activeShelfCount, greaterThanOrEqualTo(1));

        // Verify snow lands and accumulates on Liquid Glass main_tab_pill.
        for (int i = 0; i < 10; i++) {
          controller.stepSimulation(0.05);
        }
        final RenderBox scopeBox = controller.scopeRenderBox!;
        final double targetY = scopeBox.size.height - 72.0;
        for (int i = 0; i < 6; i++) {
          controller.tryCatchSnowflake(
            x: 80.0 + i * 24.0,
            prevY: targetY - 6.0,
            nextY: targetY + 6.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.totalAccumulatedMass, greaterThan(0.0));
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'elastic LiquidGlassFlexDeform stretches snow cap with volume conservation and sheds flakes on fast snap-back',
      () {
        final controller = ChatSnowShelfController();
        addTearDown(controller.dispose);
        controller.configureFromEffect(
          active: true,
          maxHeight: 3.8,
          shakeEnabled: true,
          isDark: true,
          colors: const [Color(0xFFFFFFFF)],
        );
        controller.registerShelfForTest(
          'flex_pill',
          rect: const Rect.fromLTWH(40, 200, 180, 44),
          cornerRadius: 22.0,
        );

        for (int i = 0; i < 6; i++) {
          final caught = controller.tryCatchSnowflake(
            x: 118.0 + i * 4.5,
            prevY: 194.0,
            nextY: 206.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
          expect(caught, isTrue);
        }
        for (int i = 0; i < 30; i++) {
          controller.stepSimulation(0.05);
        }

        final restPaintedH =
            controller.shelfEffectivePaintedHeightAtForTest('flex_pill', 130.0);
        final massBeforeStretch = controller.totalAccumulatedMass;
        expect(restPaintedH, greaterThan(0.5));
        expect(massBeforeStretch, greaterThan(0.0));

        // Slow finger stretch (< 95 px/s): cap widens and thins via volume conservation without shaking off snow.
        for (int step = 1; step <= 15; step++) {
          final dx = step * 0.9;
          final dy = -step * 0.2;
          controller.updateShelfDeform(
            'flex_pill',
            LiquidGlassFlexDeform(
              left: dx,
              right: dx,
              top: dy,
              bottom: dy,
              childScaleX: 1.0,
              childScaleY: 1.0,
              childTranslateX: 0.0,
              childTranslateY: 0.0,
              pressAmount: 0.4,
            ),
          );
          controller.stepSimulation(0.02);
        }

        final deformedRect = controller.shelfDeformedRectForTest('flex_pill')!;
        expect(deformedRect.width, closeTo(207.0, 0.5));
        final stretchedPaintedH =
            controller.shelfEffectivePaintedHeightAtForTest('flex_pill', 130.0);
        expect(stretchedPaintedH, lessThan(restPaintedH));
        final massAfterStretch = controller.totalAccumulatedMass;
        expect(massAfterStretch, greaterThan(massBeforeStretch * 0.98));

        // Sudden spring snap-back recoil sheds snow into dislodged crystals.
        controller.updateShelfDeform('flex_pill', LiquidGlassFlexDeform.none);
        controller.stepSimulation(0.016);
        expect(controller.totalAccumulatedMass, lessThan(massAfterStretch * 0.92));
        expect(controller.aliveDislodgedCount, greaterThan(0));
      },
    );

    testWidgets(
      'live ChatSnowMorphTracker avoids early hard-cut, plows overlapped snow bins, bevels contact rim, and keeps swept area clear on close',
      (tester) async {
        final controller = ChatSnowShelfController();
        addTearDown(controller.dispose);
        controller.configureFromEffect(
          active: true,
          maxHeight: 3.8,
          shakeEnabled: true,
          isDark: true,
          colors: const [Color(0xFFFFFFFF)],
        );

        final tracker = ChatSnowMorphTracker();
        addTearDown(tracker.dispose);

        bool menuOpen = false;
        late StateSetter setHostState;

        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.ltr,
              child: ChatSnowShelfScope(
                surface: 'chat',
                enabled: true,
                controller: controller,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setHostState = setState;
                    return SizedBox(
                      width: 400,
                      height: 300,
                      child: Stack(
                        children: [
                          const Positioned(
                            left: 60,
                            top: 20,
                            width: 220,
                            height: 44,
                            child: ChatSnowShelf(
                              shelfId: 'appbar_center_pill',
                              cornerRadius: 22.0,
                              zIndex: 2,
                              child: SizedBox.expand(),
                            ),
                          ),
                          Positioned(
                            left: 160,
                            top: 20,
                            width: 200,
                            height: 180,
                            child: ChatSnowMorphOccluder(
                              occluderId: 'right_menu_occ',
                              isOpen: menuOpen,
                              alignment: Alignment.topRight,
                              collapsedSize: const Size(60, 44),
                              expandedSize: const Size(180, 160),
                              zIndex: 10,
                              morphTracker: tracker,
                            ),
                          ),
                          const ChatSnowShelfOverlay(),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Seed snow across left half (x=110), rounded-corner bevel zone (x=190, ~3px from r=22 corner), and right half (x=230).
        for (int i = 0; i < 6; i++) {
          controller.tryCatchSnowflake(
            x: 110.0,
            prevY: 14.0,
            nextY: 26.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
          controller.tryCatchSnowflake(
            x: 190.0,
            prevY: 14.0,
            nextY: 26.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
          controller.tryCatchSnowflake(
            x: 230.0,
            prevY: 14.0,
            nextY: 26.0,
            size: 4.5,
            snowKind: 1,
            color: const Color(0xFFFFFFFF),
          );
        }
        for (int i = 0; i < 6; i++) {
          controller.stepSimulation(0.05);
        }
        expect(controller.shelfHeightAt('appbar_center_pill', 230.0), greaterThan(0.5));

        // Frame 1 with menuOpen=true while glass blob is still inside collapsed button (global x: 300..360): zero premature cutoff!
        setHostState(() => menuOpen = true);
        tracker.onMorphFrame(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(140, 0, 60, 44),
            const Radius.circular(22),
          ),
          null,
          false,
        );
        await tester.pump(const Duration(milliseconds: 16));
        expect(controller.shelfHeightAt('appbar_center_pill', 230.0), greaterThan(0.5));

        // Frame 2: real spring primary blob expands over right half (global x: 180..360) with trailing source blob.
        tracker.onMorphFrame(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(20, 0, 180, 160),
            const Radius.circular(22),
          ),
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(140, 0, 56, 42),
            const Radius.circular(21),
          ),
          false,
        );
        await tester.pump(const Duration(milliseconds: 16));

        expect(controller.shelfHeightAt('appbar_center_pill', 230.0), equals(0.0));
        expect(controller.aliveDislodgedCount, greaterThan(0));
        expect(controller.shelfHeightAt('appbar_center_pill', 110.0), greaterThan(0.5));

        final fullBevelSide =
            controller.shelfDisplayHeightAt('appbar_center_pill', 190.0);
        final beveledH = controller.shelfEffectivePaintedHeightAtForTest(
          'appbar_center_pill',
          190.0,
        );
        expect(beveledH, greaterThan(0.0));
        expect(beveledH, lessThan(fullBevelSide));

        // Close menu: swept right half remains naturally plowed rather than popping untouched snow back.
        setHostState(() => menuOpen = false);
        tracker.onMorphFrame(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(140, 0, 60, 44),
            const Radius.circular(22),
          ),
          null,
          true,
        );
        await tester.pump(const Duration(milliseconds: 32));
        expect(controller.shelfHeightAt('appbar_center_pill', 230.0), equals(0.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LiquidGlassDeformObserver automatically couples LiquidGlassLens touch drag to enclosing ChatSnowShelf',
      (tester) async {
        final controller = ChatSnowShelfController();
        addTearDown(controller.dispose);
        controller.configureFromEffect(
          active: true,
          maxHeight: 3.6,
          shakeEnabled: true,
          isDark: true,
          colors: const [Color(0xFFFFFFFF)],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.ltr,
              child: ChatSnowShelfScope(
                surface: 'chat',
                enabled: true,
                controller: controller,
                child: const Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: ChatSnowShelf(
                        shelfId: 'drag_lens_pill',
                        cornerRadius: 22.0,
                        child: SizedBox(
                          width: 160,
                          height: 44,
                          child: LiquidGlassLens(
                            style: LiquidGlassStyle(liteGlass: true),
                            touch: LiquidGlassTouch.flexing(
                              LiquidGlassFlex(stretch: 10),
                            ),
                            child: SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                    ChatSnowShelfOverlay(),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final center = tester.getCenter(find.byType(LiquidGlassLens));
        final gesture = await tester.startGesture(center);
        for (int i = 0; i < 6; i++) {
          await gesture.moveBy(const Offset(8, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }

        final stretched = controller.shelfDeformedRectForTest('drag_lens_pill')!;
        expect(stretched.width, greaterThan(161.0));

        await gesture.up();
        for (int i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final settled = controller.shelfDeformedRectForTest('drag_lens_pill')!;
        expect(settled.width, closeTo(160.0, 0.2));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('10-language localization completeness for seasonal effects toggle', () {
    test('all 10 l10n json files include seasonal effects settings keys', () {
      const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
      const requiredKeys = [
        'settings_seasonal_effects_section',
        'settings_seasonal_effects_title',
        'settings_seasonal_effects_subtitle',
      ];
      for (final code in locales) {
        final file = File('assets/l10n/$code.json');
        expect(file.existsSync(), isTrue, reason: 'Missing assets/l10n/$code.json');
        final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        for (final key in requiredKeys) {
          expect(
            (map[key] ?? '').toString().trim().isNotEmpty,
            isTrue,
            reason: 'Missing or empty key "$key" in $code.json',
          );
        }
      }
    });
  });
}

Widget _buildDummyGlassIcon(BuildContext context, LiquidGlassGlyph glyph) =>
    Icon(Icons.circle, size: glyph.size, color: glyph.color);
