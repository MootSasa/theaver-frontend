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
    test('parses full render bundle and handles unknown future slide type cleanly', () {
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
            'theme': 'paper',
            'title': '2026',
            'subtitle': 'Your year in Theaver',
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
      expect(bundle.slides.length, 2);
      expect(bundle.slides[1].type, 'unknown_future_slide_v99');
      expect(bundle.hasSlideAudio, isTrue);
    });
  });

  group('DeepLinkService campaign routing', () {
    test('parses custom scheme and https campaign links', () {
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

    testWidgets('Quiz slide reveals answer and Archetype slide toggles privacy', (tester) async {
      bool revealed = false;
      bool hidePeer = false;

      const quizSlide = CampaignSlide(
        id: 'quiz',
        type: 'quiz_reveal',
        theme: 'paper',
        title: 'Who took up most of your year',
        quizOptions: [
          CampaignQuizOption(id: '1', label: 'Dev Squad', isCorrect: false, statLabel: '420 msgs'),
          CampaignQuizOption(id: '2', label: 'Masha', isCorrect: true, statLabel: '1 500 msgs'),
        ],
        quizRevealMsg: 'Spot on: Masha — 1 500 messages',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: CampaignSlideBody(
                slide: quizSlide,
                palette: CampaignEditorialPalette.paper,
                reduceMotion: true,
                onAction: (_) {},
                onQuizRevealed: () => revealed = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Masha'), findsOneWidget);
      await tester.tap(find.text('Masha'));
      await tester.pumpAndSettle();
      expect(revealed, isTrue);
      expect(find.text('Spot on: Masha — 1 500 messages'), findsOneWidget);

      const summarySlide = CampaignSlide(
        id: 'summary',
        type: 'archetype_summary',
        theme: 'ink',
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
          footerTag: 'theaver.app · 2026 almanac',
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
                    palette: CampaignEditorialPalette.ink,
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

    testWidgets('CampaignStoryScreen renders unknown slide fallback and navigates pages on wide viewport', (tester) async {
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
            theme: 'paper',
            title: '2026',
            subtitle: 'Your year in Theaver',
          ),
          CampaignSlide(
            id: 's2',
            type: 'future_unreleased_type',
            theme: 'slate',
            title: 'Fallback Works',
            subtitle: 'Zero crash on older app',
          ),
        ],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CampaignStoryScreen(bundle: bundle),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('01 / 02'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);

      // Tap right desktop nav arrow
      await tester.tap(find.byType(InkWell).last);
      await tester.pumpAndSettle();

      expect(find.text('02 / 02'), findsOneWidget);
      expect(find.text('Fallback Works'), findsOneWidget);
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
