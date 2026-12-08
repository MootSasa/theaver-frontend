import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:theaver/models/chat_effect_models.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/services/chat_effects_provider.dart';
import 'package:theaver/widgets/chat/chat_effect_layer.dart';
import 'package:theaver/widgets/chat/chat_effect_particles_painter.dart';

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
