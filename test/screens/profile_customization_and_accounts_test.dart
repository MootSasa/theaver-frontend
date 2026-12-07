import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/name_color_preset.dart';
import 'package:theaver/models/profile_customization.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/screens/settings/accounts_screen.dart';
import 'package:theaver/screens/settings/profile_banner_editor_screen.dart';
import 'package:theaver/screens/settings/profile_customization_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/peer_customization_cache.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/profile/reply_message_preview_card.dart';
import 'package:theaver/widgets/settings/settings_floating_header.dart';
import 'package:theaver/widgets/theme/baked_chat_wallpaper.dart';
import 'package:theav_blur/theav_blur.dart';

class _SyncAppL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations l10n;
  const _SyncAppL10nDelegate(this.l10n);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(l10n);

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}

List<LocalizationsDelegate<dynamic>> _testL10nDelegates() => [
      _SyncAppL10nDelegate(AppLocalizations(const Locale('ru'))),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ];

TheavTheme _darkMaroonTheavTheme() {
  return TheavTheme(
    id: 'test_dark_maroon',
    name: 'Test Dark Maroon',
    author: 'Theaver',
    isDark: true,
    bubbleRadius: 16.0,
    palette: const TheavPalette(
      primary: Color(0xFFE58A2F),
      onPrimary: Colors.white,
      background: Color(0xFF1A0A0D),
      surface: Color(0xFF281215),
      onSurface: Colors.white,
      appBarBackground: Color(0xFF241013),
      appBarForeground: Colors.white,
      chatBubbleOutgoing: Color(0xFF6B2D18),
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xB3FFFFFF),
      chatBubbleIncoming: Color(0xFF2B1215),
      chatBubbleIncomingText: Colors.white,
      chatBubbleIncomingSubtext: Color(0x99FFFFFF),
      chatDateBadge: Color(0x99241013),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'gradient4',
      fourCornerGradient: FourCornerGradient.defaultDark,
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().init();
    await AccountManager().init();
    await AccountManager().clearAll();
    PeerCustomizationCache.instance.clearForTesting();
  });

  tearDown(() async {
    PeerCustomizationCache.instance.clearForTesting();
    await AccountManager().clearAll();
  });

  group('Telegram-style adaptive reply & quote contrast', () {
    test(
      'keeps WCAG readable text and accent colors across all presets and extreme custom colors',
      () {
        const darkMaroonBubble = Color(0xFF2B1215);
        const darkGraphiteBubble = Color(0xFF1F222A);
        const lightBubble = Color(0xFFFFFFFF);
        const lightGreenBubble = Color(0xFFE3F5D5);

        final presetsToTest = <NameColorPreset>[
          ...NameColorPresets.defaults,
          const NameColorPreset(
            id: 'extreme_white',
            nameKey: 'extreme_white',
            primaryColor: Color(0xFFFFFFFF),
          ),
          const NameColorPreset(
            id: 'extreme_black',
            nameKey: 'extreme_black',
            primaryColor: Color(0xFF000000),
          ),
          const NameColorPreset(
            id: 'extreme_yellow',
            nameKey: 'extreme_yellow',
            primaryColor: Color(0xFFFFFF00),
          ),
          const NameColorPreset(
            id: 'extreme_navy',
            nameKey: 'extreme_navy',
            primaryColor: Color(0xFF0A1440),
          ),
          const NameColorPreset(
            id: 'coral_peach',
            nameKey: 'coral_peach',
            primaryColor: Color(0xFFE35A3D),
            secondaryColor: Color(0xFF0D6B8E),
          ),
        ];

        for (final preset in presetsToTest) {
          for (final bubble in <Color>[darkMaroonBubble, darkGraphiteBubble]) {
            final tint = preset.getReplyCardBackgroundColor(isDark: true);
            expect(tint.a, lessThan(0.30));

            final effectiveSurface = preset.resolveEffectiveCardSurface(
              isDark: true,
              bubbleSurface: bubble,
            );
            final quoteText = NameColorPreset.resolveReadableTextColor(
              effectiveSurface,
              configuredColor: Colors.white,
            );
            final accent = NameColorPreset.resolveReadableAccentColor(
              effectiveSurface,
              preset.primaryColor,
            );

            expect(
              NameColorPreset.contrastRatio(effectiveSurface, quoteText),
              greaterThanOrEqualTo(4.5),
              reason: 'Dark quote text contrast failed for ${preset.id}',
            );
            expect(
              NameColorPreset.contrastRatio(effectiveSurface, accent),
              greaterThanOrEqualTo(4.2),
              reason: 'Dark accent contrast failed for ${preset.id}',
            );
          }

          for (final bubble in <Color>[lightBubble, lightGreenBubble]) {
            final tint = preset.getReplyCardBackgroundColor(isDark: false);
            expect(tint.a, lessThan(0.25));

            final effectiveSurface = preset.resolveEffectiveCardSurface(
              isDark: false,
              bubbleSurface: bubble,
            );
            final quoteText = NameColorPreset.resolveReadableTextColor(
              effectiveSurface,
              configuredColor: const Color(0xFF1C1C1E),
            );
            final accent = NameColorPreset.resolveReadableAccentColor(
              effectiveSurface,
              preset.primaryColor,
            );

            expect(
              NameColorPreset.contrastRatio(effectiveSurface, quoteText),
              greaterThanOrEqualTo(4.5),
              reason: 'Light quote text contrast failed for ${preset.id}',
            );
            expect(
              NameColorPreset.contrastRatio(effectiveSurface, accent),
              greaterThanOrEqualTo(4.2),
              reason: 'Light accent contrast failed for ${preset.id}',
            );
          }
        }
      },
    );

    testWidgets(
      'ReplyMessagePreviewCard renders over active BakedChatWallpaper with 2-line Theaver link card and readable dark-mode quote text',
      (tester) async {
        final darkBordo = _darkMaroonTheavTheme();
        const coralPreset = NameColorPreset(
          id: 'coral_bicolor',
          nameKey: 'coral_bicolor',
          primaryColor: Color(0xFFE35A3D),
          secondaryColor: Color(0xFF0D6B8E),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: darkBordo.toThemeData(),
            home: const Scaffold(
              body: Center(
                child: ReplyMessagePreviewCard(
                  preset: coralPreset,
                  stripStyle: ReplyStripStyle.dualColor,
                  userName: 'Саша',
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(BakedChatWallpaper), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('preview_link_card')),
          findsOneWidget,
        );
        expect(find.text('Theaver'), findsOneWidget);
        expect(find.textContaining('theaver.app'), findsOneWidget);

        // Regression check for the dark-bubble bright-peach unreadability bug:
        // reply card background is translucent (not opaque peach), and quote body text
        // maintains WCAG >= 4.5 contrast over the composited surface.
        final quoteCard = tester.widget<Container>(
          find.byKey(const ValueKey<String>('preview_reply_quote_card')),
        );
        final cardDecoration = quoteCard.decoration! as BoxDecoration;
        final cardBg = cardDecoration.color!;
        expect(cardBg.a, lessThan(0.30));

        final quoteBody = tester.widget<Text>(
          find.byKey(const ValueKey<String>('preview_reply_quote_body')),
        );
        final effectiveSurface = Color.alphaBlend(
          cardBg,
          darkBordo.palette.chatBubbleIncoming,
        );
        expect(
          NameColorPreset.contrastRatio(
            effectiveSurface,
            quoteBody.style!.color!,
          ),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  });

  group('ProfileCustomizationScreen empty sections cleanup', () {
    testWidgets(
      'hides empty avatar frame and badge sections when catalogs are empty and user has no decoration or badge',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        PeerCustomizationCache.instance.setCatalogsForTesting(
          decorations: const [],
          badges: const [],
        );
        final themeProvider = ProfileThemeProvider()
          ..seedOwnCustomizationForTest(
            const PeerCustomization(),
            userId: 'u_empty_catalogs',
          );
        final glassProvider = LiquidGlassProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ProfileThemeProvider>.value(
                value: themeProvider,
              ),
              ChangeNotifierProvider<LiquidGlassProvider>.value(
                value: glassProvider,
              ),
              ChangeNotifierProvider<PeerCustomizationCache>.value(
                value: PeerCustomizationCache.instance,
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: const ProfileCustomizationScreen(),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('profile_avatar_frame_section')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('profile_badge_section')),
          findsNothing,
        );

        await tester.pump(const Duration(milliseconds: 600));
      },
    );

    testWidgets(
      'omits dead "You don\'t have a badge assigned yet" placeholder while keeping All Platform Badges row when catalog exists',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final themeProvider = ProfileThemeProvider()
          ..seedOwnCustomizationForTest(
            const PeerCustomization(),
            userId: 'u_no_own_badge',
          );
        final glassProvider = LiquidGlassProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ProfileThemeProvider>.value(
                value: themeProvider,
              ),
              ChangeNotifierProvider<LiquidGlassProvider>.value(
                value: glassProvider,
              ),
              ChangeNotifierProvider<PeerCustomizationCache>.value(
                value: PeerCustomizationCache.instance,
              ),
            ],
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: const ProfileCustomizationScreen(),
            ),
          ),
        );
        await tester.pump();

        final profileList = find.byKey(
          const PageStorageKey<String>('profile_customization_tab_profile'),
        );
        await tester.drag(profileList, const Offset(0, -600));
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('profile_badge_section')),
          findsOneWidget,
        );
        expect(find.text('All Platform Badges'), findsOneWidget);
        expect(find.text("You don't have a badge assigned yet"), findsNothing);

        await tester.pump(const Duration(milliseconds: 600));
      },
    );
  });

  group('AccountsScreen unified design system', () {
    testWidgets(
      'renders below SettingsFloatingHeader without Material FAB, uses TheavInsetGroup + TheavCheckCircle + inline add row, and opens Theav context menu',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await AccountManager().addAccount(
          Account(
            userId: 'acc_1',
            token: 'tok_1',
            username: 'sasha',
            displayName: 'Саша',
          ),
        );
        await AccountManager().addAccount(
          Account(
            userId: 'acc_2',
            token: 'tok_2',
            username: 'work_acc',
            displayName: 'Рабочий',
          ),
        );
        await AccountManager().setCurrentAccount('acc_1');

        final glassProvider = LiquidGlassProvider();
        await glassProvider.setMode(GlassMode.disabled);

        await tester.pumpWidget(
          ChangeNotifierProvider<LiquidGlassProvider>.value(
            value: glassProvider,
            child: MaterialApp(
              localizationsDelegates: _testL10nDelegates(),
              supportedLocales: const [Locale('ru'), Locale('en')],
              theme: _darkMaroonTheavTheme().toThemeData(),
              home: const AccountsScreen(),
            ),
          ),
        );
        await tester.pump();

        // No legacy Material FAB or info Card
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.byType(Card), findsNothing);

        // Unified design system group, inline add row, and animated check circles
        expect(
          find.byKey(const ValueKey<String>('accounts_inset_group')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('accounts_add_row')),
          findsOneWidget,
        );

        final activeCheck = tester.widget<TheavCheckCircle>(
          find.byKey(const ValueKey<String>('account_check_acc_1')),
        );
        final inactiveCheck = tester.widget<TheavCheckCircle>(
          find.byKey(const ValueKey<String>('account_check_acc_2')),
        );
        expect(activeCheck.selected, isTrue);
        expect(inactiveCheck.selected, isFalse);

        // Proper top clearance below SettingsFloatingHeader
        final headerRect = tester.getRect(find.byType(SettingsFloatingHeader));
        final groupRect = tester.getRect(
          find.byKey(const ValueKey<String>('accounts_inset_group')),
        );
        expect(groupRect.top, greaterThanOrEqualTo(headerRect.bottom - 2.0));

        // Tapping MoreVert on inactive account opens floating context menu with Switch & Remove
        await tester.tap(
          find.byKey(const ValueKey<String>('account_more_acc_2')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        expect(find.text('accounts_switch'), findsOneWidget);
        expect(find.text('accounts_remove'), findsOneWidget);

        // Dismiss menu cleanly
        Navigator.of(tester.element(find.text('accounts_switch'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reactively updates when AccountManager adds or removes an account and renders clean empty state',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final glassProvider = LiquidGlassProvider();
        await glassProvider.setMode(GlassMode.disabled);

        await tester.pumpWidget(
          ChangeNotifierProvider<LiquidGlassProvider>.value(
            value: glassProvider,
            child: MaterialApp(
              localizationsDelegates: _testL10nDelegates(),
              supportedLocales: const [Locale('ru'), Locale('en')],
              theme: _darkMaroonTheavTheme().toThemeData(),
              home: const AccountsScreen(),
            ),
          ),
        );
        await tester.pump();

        // Starts in empty state with primary TheavFloatingPillButton
        expect(
          find.byKey(const ValueKey<String>('accounts_empty_add_button')),
          findsOneWidget,
        );
        expect(find.byType(FloatingActionButton), findsNothing);

        // Add account via AccountManager -> screen updates automatically via ChangeNotifier
        await AccountManager().addAccount(
          Account(
            userId: 'acc_live',
            token: 'tok_live',
            username: 'live_user',
            displayName: 'Live User',
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('account_row_acc_live')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('accounts_empty_add_button')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ProfileBannerEditorScreen scroll edge blur and fade', () {
    test(
      'buildControlsFeatherShader never throws across all strength, height, and safe-padding combinations',
      () {
        for (final h in <double>[0.0, 1.0, 40.0, 180.0, 471.2, 2000.0]) {
          for (final top in <double>[0.0, 0.001, 0.5, 1.0]) {
            for (final bottom in <double>[0.0, 0.001, 0.5, 1.0]) {
              for (final pad in <double>[0.0, 24.0, 64.0]) {
                expect(
                  () => ProfileBannerEditorScreen.buildControlsFeatherShader(
                    Rect.fromLTWH(0, 0, 353.7, h),
                    topStrength: top,
                    bottomStrength: bottom,
                    bottomSafePadding: pad,
                  ),
                  returnsNormally,
                  reason:
                      'Failed for h=$h, top=$top, bottom=$bottom, pad=$pad',
                );
              }
            }
          }
        }
      },
    );

    testWidgets(
      'smoothly activates top/bottom ProgressiveEdgeBlur and dstIn alpha feathering on scroll without hard clipping',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final themeProvider = ProfileThemeProvider()
          ..seedOwnCustomizationForTest(
            const PeerCustomization(),
            userId: 'u_banner_scroll_fade',
          );
        final glassProvider = LiquidGlassProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ProfileThemeProvider>.value(
                value: themeProvider,
              ),
              ChangeNotifierProvider<LiquidGlassProvider>.value(
                value: glassProvider,
              ),
            ],
            child: MaterialApp(
              theme: _darkMaroonTheavTheme().toThemeData(),
              home: const ProfileBannerEditorScreen(
                displayName: 'Саша',
                initialLayout: ProfileBannerLayout(
                  heightMode: ProfileBannerHeightMode.tall,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final fadeMask = tester.widget<ShaderMask>(
          find.byKey(const ValueKey<String>('banner_controls_fade_mask')),
        );
        expect(fadeMask.blendMode, BlendMode.dstIn);

        final initialTopBlur = tester.widget<ProgressiveEdgeBlur>(
          find.byKey(const ValueKey<String>('banner_controls_top_edge_blur')),
        );
        final initialBottomBlur = tester.widget<ProgressiveEdgeBlur>(
          find.byKey(
            const ValueKey<String>('banner_controls_bottom_edge_blur'),
          ),
        );
        expect(initialTopBlur.progress, equals(0.0));
        expect(initialBottomBlur.progress, greaterThan(0.5));

        // Scroll controls list upward so the card enters the top dissolve zone
        await tester.drag(
          find.byKey(const ValueKey<String>('banner_controls_list_view')),
          const Offset(0, -64),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final scrolledTopBlur = tester.widget<ProgressiveEdgeBlur>(
          find.byKey(const ValueKey<String>('banner_controls_top_edge_blur')),
        );
        expect(scrolledTopBlur.progress, greaterThanOrEqualTo(0.95));
        expect(tester.takeException(), isNull);

        // Scroll all the way to the bottom (topStrength == 1.0, bottomStrength == 0.0)
        // — regression check for clamp(1.0, 0.998) ArgumentError on RenderShaderMask.
        await tester.drag(
          find.byKey(const ValueKey<String>('banner_controls_list_view')),
          const Offset(0, -600),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(milliseconds: 600));
      },
    );
  });
}
