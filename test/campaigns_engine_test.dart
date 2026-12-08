import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/models/campaign_models.dart';
import 'package:theaver/services/deep_link_service.dart';
import 'package:theaver/widgets/campaigns/campaign_chat_banner.dart';
import 'package:theaver/widgets/campaigns/campaign_editorial_tokens.dart';
import 'package:theaver/widgets/campaigns/campaign_slide_views.dart';
import 'package:theaver/widgets/campaigns/campaign_story_screen.dart';

void main() {
  group('CampaignModels & Forward Compatibility', () {
    test('parses full render bundle, new slide fields, and unknown future slide type cleanly', () {
      final raw = {
        'id': 7,
        'slug': 'year-in-review-2026',
        'schema_version': 2,
        'campaign_kind': 'story',
        'locale': 'en',
        'folio_title': 'THEAVER · 2026',
        'share_enabled': true,
        'audio': {
          'background_url': '/api/stickers/media/campaigns/test/bg.mp3',
          'volume': 0.4,
          'loop': true,
        },
        'slides': [
          {
            'id': 'hero',
            'type': 'hero',
            'theme': 'auto',
            'accent_color': '#C84B31',
            'background_image_url': '/api/stickers/media/campaigns/test/bg1.webp',
            'background_dim': 0.25,
            'title': '2026',
            'subtitle': 'Your year in Theaver',
          },
          {
            'id': 'top_peer_quiz',
            'type': 'quiz_reveal',
            'theme': 'auto',
            'title': 'Who survived you the most?',
            'quiz_correct_msg': 'Spot on — you know your victim.',
            'quiz_wrong_msg': 'Plot twist — it was actually Masha.',
            'quiz_options': [
              {'id': '1', 'label': 'Dev Squad', 'is_correct': false, 'stat_label': '420'},
              {'id': '2', 'label': 'Masha', 'is_correct': true, 'stat_label': '1 500'},
            ],
          },
          {
            'id': 'future_block',
            'type': 'unknown_future_slide_v99',
            'theme': 'ink',
            'title': 'Future Event',
            'subtitle': 'Fallback subtitle works safely',
          },
        ],
      };

      final bundle = CampaignRenderBundle.fromJson(raw);
      expect(bundle.slug, 'year-in-review-2026');
      expect(bundle.slides.length, 3);
      expect(bundle.slides[0].accentColorHex, '#C84B31');
      expect(bundle.slides[0].backgroundImageUrl, '/api/stickers/media/campaigns/test/bg1.webp');
      expect(bundle.slides[0].backgroundDim, closeTo(0.25, 0.001));
      expect(bundle.slides[1].quizCorrectMsg, 'Spot on — you know your victim.');
      expect(bundle.slides[1].quizWrongMsg, 'Plot twist — it was actually Masha.');
      expect(bundle.slides[2].type, 'unknown_future_slide_v99');
      expect(bundle.hasSlideAudio, isTrue);
    });

    test('parses banner action_type and action_target', () {
      final banner = CampaignBannerConfig.fromJson({
        'title': 'Maintenance notice',
        'subtitle': 'Server restarts at 04:00 UTC',
        'action_type': 'banner_only',
        'action_target': '',
        'dismissible': true,
      });
      expect(banner.actionType, 'banner_only');
      expect(banner.dismissible, isTrue);
    });
  });

  group('CampaignEditorialPalette WCAG contrast guarantees', () {
    testWidgets('maintains WCAG AA text & non-text contrast on light and dark themes with extreme server tints', (tester) async {
      late CampaignEditorialPalette lightPal;
      late CampaignEditorialPalette darkPal;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Builder(
            builder: (context) {
              lightPal = CampaignEditorialPalette.fromContext(
                context,
                serverAccentHex: '#FFFFEE',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) {
              darkPal = CampaignEditorialPalette.fromContext(
                context,
                serverAccentHex: '#111111',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      for (final p in [lightPal, darkPal]) {
        expect(CampaignEditorialPalette.contrastRatio(p.textPrimary, p.background), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.textPrimary, p.surface), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.textSecondary, p.surface), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.textMuted, p.surface), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.accent, p.surface), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.onAccent, p.accent), greaterThanOrEqualTo(4.5));
        expect(CampaignEditorialPalette.contrastRatio(p.chartInactiveBar, p.surface), greaterThanOrEqualTo(3.0));
      }
    });
  });

  group('DeepLinkService campaign routing', () {
    test('parses theaver custom scheme and official host links, rejects unrelated domains', () {
      final a = DeepLinkService.parseUri(
        Uri.parse('theaver://campaign/year-in-review-2026'),
      );
      expect(a, isNotNull);
      expect(a!.type, DeepLinkType.campaign);
      expect(a.identifier, 'year-in-review-2026');

      final b = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/campaign/spring-event'),
      );
      expect(b, isNotNull);
      expect(b!.type, DeepLinkType.campaign);
      expect(b.identifier, 'spring-event');

      final c = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/campaigns/autumn-drop'),
      );
      expect(c, isNotNull);
      expect(c!.type, DeepLinkType.campaign);
      expect(c.identifier, 'autumn-drop');

      // Must NOT hijack third-party marketing URLs containing /campaigns/
      final foreign = DeepLinkService.parseUri(
        Uri.parse('https://example.com/campaigns/black-friday'),
      );
      expect(foreign, isNull);
    });
  });

  group('Campaign UI widgets', () {
    testWidgets('CampaignChatBanner renders cleanly and handles open/dismiss', (tester) async {
      bool opened = false;
      bool dismissed = false;
      bool visibleReported = false;

      const summary = CampaignSummary(
        id: 1,
        slug: 'year-in-review-2026',
        status: 'active',
        showBanner: true,
        banner: CampaignBannerConfig(
          title: 'Your 2026 Almanac',
          subtitle: 'Messages and late hours in one short issue',
          ctaLabel: 'Open',
          accentColorHex: '#C84B31',
          iconName: 'book',
          dismissible: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CampaignChatBanner(
              campaign: summary,
              onOpen: () => opened = true,
              onDismiss: () => dismissed = true,
              onVisible: () => visibleReported = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Your 2026 Almanac'), findsOneWidget);
      expect(visibleReported, isTrue);

      await tester.tap(find.text('Your 2026 Almanac'));
      await tester.pump();
      expect(opened, isTrue);

      await tester.tap(find.bySemanticsLabel('Закрыть'));
      await tester.pump();
      expect(dismissed, isTrue);
    });

    testWidgets('CampaignChatBanner banner_only disables body tap but keeps dismiss working', (tester) async {
      bool opened = false;
      bool dismissed = false;

      const summary = CampaignSummary(
        id: 2,
        slug: 'maintenance-notice',
        status: 'active',
        campaignKind: 'banner_only',
        showBanner: true,
        banner: CampaignBannerConfig(
          title: 'Quick update',
          subtitle: 'No tap target here',
          actionType: 'banner_only',
          dismissible: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CampaignChatBanner(
              campaign: summary,
              onOpen: () => opened = true,
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Quick update'));
      await tester.pump();
      expect(opened, isFalse);

      await tester.tap(find.bySemanticsLabel('Закрыть'));
      await tester.pump();
      expect(dismissed, isTrue);
    });

    testWidgets('Quiz slide distinguishes correct vs wrong reveal messages', (tester) async {
      const quizSlide = CampaignSlide(
        id: 'quiz',
        type: 'quiz_reveal',
        theme: 'auto',
        title: 'Who took up most of your year',
        quizOptions: [
          CampaignQuizOption(id: '1', label: 'Dev Squad', isCorrect: false, statLabel: '420 msgs'),
          CampaignQuizOption(id: '2', label: 'Masha', isCorrect: true, statLabel: '1 500 msgs'),
        ],
        quizCorrectMsg: 'Spot on: Masha — 1 500 messages',
        quizWrongMsg: 'Nope! Actually Masha — 1 500 messages',
      );

      // 1) Tap wrong option -> quizWrongMsg
      bool revealedWrong = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: CampaignSlideBody(
                key: const ValueKey('wrong_run'),
                slide: quizSlide,
                palette: CampaignEditorialPalette.resolve('paper'),
                reduceMotion: true,
                onAction: (_) {},
                onQuizRevealed: () => revealedWrong = true,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Dev Squad'));
      await tester.pumpAndSettle();
      expect(revealedWrong, isTrue);
      expect(find.text('Nope! Actually Masha — 1 500 messages'), findsOneWidget);
      expect(find.text('Spot on: Masha — 1 500 messages'), findsNothing);

      // 2) Tap right option -> quizCorrectMsg
      bool revealedCorrect = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: CampaignSlideBody(
                key: const ValueKey('correct_run'),
                slide: quizSlide,
                palette: CampaignEditorialPalette.resolve('paper'),
                reduceMotion: true,
                onAction: (_) {},
                onQuizRevealed: () => revealedCorrect = true,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Masha'));
      await tester.pumpAndSettle();
      expect(revealedCorrect, isTrue);
      expect(find.text('Spot on: Masha — 1 500 messages'), findsOneWidget);
    });

    testWidgets('Archetype slide toggles privacy and renders cleanly over background image mode', (tester) async {
      bool hidePeer = false;

      const summarySlide = CampaignSlide(
        id: 'summary',
        type: 'archetype_summary',
        theme: 'auto',
        backgroundImageUrl: '/api/stickers/media/campaigns/test/bg8.webp',
        kicker: 'Year archetype',
        title: 'Pocket Podcaster',
        shareData: CampaignShareData(
          year: 2026,
          displayName: 'Alex',
          archetypeTitle: 'Pocket Podcaster',
          archetypeDesc: 'Three-minute voice notes over two sentences',
          topPeerLabel: 'Top chat',
          topPeerName: 'Masha',
          stats: [
            CampaignReceiptRow(label: 'Messages', value: '4 210'),
          ],
          footerTag: 'theaver.app · 2026',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(20),
                  child: CampaignSlideBody(
                    slide: summarySlide,
                    palette: CampaignEditorialPalette.resolve('ink'),
                    reduceMotion: true,
                    hideTopPeer: hidePeer,
                    onHideTopPeerChanged: (v) => setState(() => hidePeer = v),
                    onAction: (_) {},
                  ),
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('Masha'), findsOneWidget);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(hidePeer, isTrue);
      expect(find.text('Masha'), findsNothing);
    });

    testWidgets('CampaignStoryScreen navigates on wide viewport and does not auto-close on final slide right tap', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const bundle = CampaignRenderBundle(
        id: 10,
        slug: 'test-almanac',
        folioTitle: 'THEAVER · 2026',
        slides: [
          CampaignSlide(
            id: 's1',
            type: 'hero',
            theme: 'auto',
            title: '2026',
            subtitle: 'Your year in Theaver',
          ),
          CampaignSlide(
            id: 's2',
            type: 'future_unreleased_type',
            theme: 'auto',
            title: 'Fallback Works',
            subtitle: 'Zero crash on older app',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CampaignStoryScreen(bundle: bundle),
                ),
              ),
              child: const Text('Launch'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();

      expect(find.text('01 / 02'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);

      // Tap next slide button on desktop
      await tester.tap(find.bySemanticsLabel('Следующий слайд'));
      await tester.pumpAndSettle();

      expect(find.text('02 / 02'), findsOneWidget);
      expect(find.text('Fallback Works'), findsOneWidget);

      // Tapping right edge of the story card on final slide must NOT pop the screen
      await tester.tapAt(const Offset(760, 450));
      await tester.pumpAndSettle();
      expect(find.text('02 / 02'), findsOneWidget);

      // Close button pops cleanly
      await tester.tap(find.bySemanticsLabel('Закрыть'));
      await tester.pumpAndSettle();
      expect(find.text('Launch'), findsOneWidget);
    });
  });

  group('10-language localization completeness', () {
    test('all 10 l10n json files contain every required campaign & reward key', () {
      const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
      const requiredKeys = [
        'settings_events_hub',
        'campaigns_hub_empty_title',
        'campaigns_hide_top_peer',
        'campaigns_share_to_chat',
        'campaigns_reward_claimed_toast',
        'campaigns_audio_mute',
        'campaigns_audio_unmute',
        'campaigns_prev_slide',
        'campaigns_next_slide',
        'campaigns_slide_progress',
        'campaigns_quiz_correct_badge',
        'campaigns_loading',
        'campaigns_uploading_share',
        'campaigns_got_it',
        'badgeRecap2026Name',
        'decoAlmanac2026',
        'rewardEquipLabel',
        'rewardLockedHint',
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
