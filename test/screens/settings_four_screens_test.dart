import 'dart:convert';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/config/app_config.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/app_icon_variant.dart';
import 'package:theaver/screens/settings/about_theaver_screen.dart';
import 'package:theaver/screens/settings/bots_and_mini_apps_screen.dart';
import 'package:theaver/screens/settings/language_screen.dart';
import 'package:theaver/screens/settings/power_saving_screen.dart';
import 'package:theaver/services/app_icon_service.dart';
import 'package:theaver/services/bot_service.dart';
import 'package:theaver/services/deep_link_service.dart';
import 'package:theaver/services/glass_toast_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/search_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';

class _MapLocalizations extends AppLocalizations {
  final Map<String, String> map;
  _MapLocalizations(super.locale, this.map);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var out = map[key] ?? key;
    if (params != null) {
      params.forEach((k, v) {
        out = out.replaceAll('{$k}', v);
      });
    }
    return out;
  }
}

class _MapLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> map;
  const _MapLocalizationsDelegate(this.map);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _MapLocalizations(locale, map);

  @override
  bool shouldReload(covariant _MapLocalizationsDelegate old) => false;
}

Map<String, String> _loadStrings(String lang) {
  final raw = jsonDecode(File('assets/l10n/$lang.json').readAsStringSync())
      as Map<String, dynamic>;
  return raw.map((k, v) => MapEntry(k, v.toString()));
}

Widget _wrapApp(
  Widget child, {
  required Map<String, String> l10nMap,
  LocaleProvider? localeProvider,
  PowerSavingProvider? powerSavingProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => LiquidGlassProvider(),
      ),
      if (localeProvider != null)
        ChangeNotifierProvider<LocaleProvider>.value(value: localeProvider)
      else
        ChangeNotifierProvider<LocaleProvider>(
          create: (_) => LocaleProvider(),
        ),
      ChangeNotifierProvider<PowerSavingProvider>.value(
        value: powerSavingProvider ?? PowerSavingProvider.instance,
      ),
    ],
    child: MaterialApp(
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: [
        _MapLocalizationsDelegate(l10nMap),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, inner) =>
          TheavSkeletonThemeAdapter(child: inner ?? const SizedBox.shrink()),
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> ruStrings;

  setUpAll(() {
    PowerSavingProvider.disableBatteryPluginForTest = true;
    ruStrings = _loadStrings('ru');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().init();
    PowerSavingProvider.instance.setSettingsForTest(
      PowerSavingSettings.defaults(),
    );
    PowerSavingProvider.instance.setBatteryStateForTest(
      clearLevel: true,
      state: BatteryState.unknown,
    );
    GlassToastService().hide();
  });

  tearDown(() {
    GlassToastService().hide();
  });

  group('PowerSavingSettings & PowerSavingProvider', () {
    test('migrates legacy JSON and round-trips new mode & independent flags', () {
      final migrated = PowerSavingSettings.fromJson({
        'powerSavingEnabled': true,
        'batteryThreshold': 15,
        'limitFrameRate': true,
        'reduceBackgroundActivity': false,
        'disableVibrations': true,
        'lowerScreenBrightness': true,
      });

      expect(migrated.mode, PowerSavingMode.always);
      expect(migrated.batteryThreshold, 10);
      expect(migrated.disableBlur, isTrue);
      expect(migrated.disableAnimations, isTrue);
      expect(migrated.disableAutoplayMedia, isFalse);
      expect(migrated.disableVibrations, isTrue);
      expect(migrated.lowerScreenBrightness, isTrue);

      final custom = PowerSavingSettings(
        mode: PowerSavingMode.auto,
        batteryThreshold: 30,
        disableBlur: true,
        disableAnimations: false,
        disableAutoplayMedia: true,
        disableVibrations: false,
        lowerScreenBrightness: false,
      );
      final roundTrip = PowerSavingSettings.fromJson(custom.toJson());
      expect(roundTrip.mode, PowerSavingMode.auto);
      expect(roundTrip.batteryThreshold, 30);
      expect(roundTrip.sliderStepIndex, 3);
      expect(roundTrip.disableBlur, isTrue);
      expect(roundTrip.disableAnimations, isFalse);
      expect(roundTrip.disableAutoplayMedia, isTrue);
      expect(roundTrip.disableVibrations, isFalse);
    });

    test('auto mode activates only when discharging at or below threshold', () {
      final provider = PowerSavingProvider.instance;
      provider.setSettingsForTest(
        PowerSavingSettings(
          mode: PowerSavingMode.auto,
          batteryThreshold: 20,
          disableBlur: true,
          disableAnimations: false,
          disableAutoplayMedia: true,
          disableVibrations: true,
        ),
      );

      // Sensor unavailable -> inactive
      provider.setBatteryStateForTest(clearLevel: true);
      expect(provider.isActive, isFalse);
      expect(provider.allowBlur, isTrue);

      // Above threshold while discharging -> inactive
      provider.setBatteryStateForTest(
        level: 45,
        state: BatteryState.discharging,
      );
      expect(provider.isActive, isFalse);
      expect(provider.allowBlur, isTrue);

      // At/below threshold while discharging -> active, granular flags honored
      provider.setBatteryStateForTest(
        level: 18,
        state: BatteryState.discharging,
      );
      expect(provider.isActive, isTrue);
      expect(provider.allowBlur, isFalse);
      expect(provider.allowAnimations, isTrue);
      expect(provider.allowAutoplayGif, isFalse);
      expect(provider.allowAutoplayVideo, isFalse);
      expect(provider.allowHaptics, isFalse);

      // Plugged in & charging -> auto mode pauses
      provider.setBatteryStateForTest(
        level: 18,
        state: BatteryState.charging,
      );
      expect(provider.isActive, isFalse);
      expect(provider.allowBlur, isTrue);

      // Always mode -> active even while charging
      provider.setSettingsForTest(
        provider.settings.copyWith(mode: PowerSavingMode.always),
      );
      expect(provider.isActive, isTrue);
      expect(provider.allowBlur, isFalse);
    });

    testWidgets(
        'PowerSavingScreen renders hero, battery pill, stepped slider, real toggles, and no dead location stub',
        (tester) async {
      final provider = PowerSavingProvider.instance;
      provider.setBatteryStateForTest(
        level: 18,
        state: BatteryState.discharging,
      );

      await tester.pumpWidget(
        _wrapApp(
          const PowerSavingScreen(showMobileBrightnessForTest: true),
          l10nMap: ruStrings,
          powerSavingProvider: provider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('power_saving_battery_pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_mode_slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_row_blur')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_row_animations')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_row_autoplay')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_row_vibrations')), findsOneWidget);
      expect(find.byKey(const ValueKey('power_saving_row_brightness')), findsOneWidget);
      expect(find.text(ruStrings['power_saving_disable_location']!), findsNothing);

      // Tap "20%" tick on the stepped slider -> enters auto mode and activates at 18%
      await tester.tap(find.text('20%'));
      await tester.pumpAndSettle();
      expect(provider.settings.mode, PowerSavingMode.auto);
      expect(provider.settings.batteryThreshold, 20);
      expect(provider.isActive, isTrue);

      // Tap blur row to toggle disableBlur off
      final blurRow = find.byKey(const ValueKey('power_saving_row_blur'));
      await tester.ensureVisible(blurRow);
      await tester.pumpAndSettle();
      await tester.tap(blurRow);
      await tester.pumpAndSettle();
      expect(provider.settings.disableBlur, isFalse);
      expect(provider.allowBlur, isTrue);
    });
  });

  group('LanguageScreen & LocaleProvider', () {
    testWidgets(
        'renders System default + 10 languages with animated TheavCheckCircle and zero RadioListTiles',
        (tester) async {
      final localeProvider = LocaleProvider();
      await localeProvider.ready;
      await localeProvider.setLocaleByCode('ru');

      await tester.pumpWidget(
        _wrapApp(
          const LanguageScreen(),
          l10nMap: ruStrings,
          localeProvider: localeProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(RadioListTile<String>), findsNothing);
      expect(find.byKey(const ValueKey('language_option_system')), findsOneWidget);
      expect(find.byKey(const ValueKey('language_option_ru')), findsOneWidget);
      expect(find.byKey(const ValueKey('language_option_en')), findsOneWidget);

      // Explicit Russian selected initially
      expect(
        tester
            .widget<TheavCheckCircle>(
              find.byKey(const ValueKey('language_check_ru')),
            )
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<TheavCheckCircle>(
              find.byKey(const ValueKey('language_check_system')),
            )
            .selected,
        isFalse,
      );

      // Tap Deutsch -> selects explicit 'de'
      final deRow = find.byKey(const ValueKey('language_option_de'));
      await tester.scrollUntilVisible(
        deRow,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(deRow);
      await tester.pumpAndSettle();

      expect(localeProvider.hasExplicitSelection, isTrue);
      expect(localeProvider.locale.languageCode, 'de');
      expect(
        tester
            .widget<TheavCheckCircle>(
              find.byKey(const ValueKey('language_check_de')),
            )
            .selected,
        isTrue,
      );

      // Scroll all the way back to top so floating header doesn't cover row 0, then tap "System Default"
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      final sysRow = find.byKey(const ValueKey('language_option_system'));
      await tester.tap(sysRow);
      await tester.pumpAndSettle();

      expect(localeProvider.hasExplicitSelection, isFalse);
      expect(
        tester
            .widget<TheavCheckCircle>(
              find.byKey(const ValueKey('language_check_system')),
            )
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<TheavCheckCircle>(
              find.byKey(const ValueKey('language_check_de')),
            )
            .selected,
        isFalse,
      );
    });
  });

  group('BotsAndMiniAppsScreen', () {
    testWidgets(
        'renders clean catalog without RefreshIndicator or legacy forms, delegates create to Bot Studio, and opens context menu',
        (tester) async {
      int studioCalls = 0;
      BotInfo? openedChatBot;

      final mother = BotInfo.fromJson({
        'id': '1',
        'username': 'BotMother',
        'display_name': 'BotMother',
        'has_main_web_app': true,
        'main_app_url': 'https://api.theaver.app/api/miniapps/studio',
      });
      final walt = BotInfo.fromJson({
        'id': '2',
        'username': 'walt',
        'display_name': 'Walt',
        'has_main_web_app': true,
        'main_app_url': 'https://api.theaver.app/api/miniapps/wallet',
      });
      final dirBot = BotInfo.fromJson({
        'id': '3',
        'username': 'weather_bot',
        'display_name': 'Weather Helper',
        'supports_inline_queries': true,
      });
      final myBot = BotInfo.fromJson({
        'id': '4',
        'username': 'my_shop_bot',
        'display_name': 'My Shop',
        'token': '12345:SECRET',
        'has_main_web_app': true,
        'main_app_url': 'https://shop.example.com',
      });

      await tester.pumpWidget(
        _wrapApp(
          BotsAndMiniAppsScreen(
            initialDirectory: [mother, walt, dirBot],
            initialMyBots: [myBot],
            skipLoad: true,
            onLaunchStudioOverride: () => studioCalls++,
            onOpenBotChatOverride: (b) => openedChatBot = b,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byKey(const ValueKey('bots_row_botmother')), findsOneWidget);
      expect(find.byKey(const ValueKey('bots_row_studio')), findsOneWidget);
      expect(find.byKey(const ValueKey('bots_row_walt')), findsOneWidget);

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('bots_dir_3')),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bots_dir_3')), findsOneWidget);

      // Tapping Create Bot delegates directly to Bot Studio (no bottom sheet form)
      final createRow = find.byKey(const ValueKey('bots_create_row'));
      await tester.scrollUntilVisible(
        createRow,
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bots_my_4')), findsOneWidget);
      await tester.tap(createRow);
      await tester.pumpAndSettle();
      expect(studioCalls, 1);

      // Long-pressing owned bot opens TheavContextMenu with Studio, Chat, App & Copy Token
      final myBotRow = find.byKey(const ValueKey('bots_my_4'));
      await tester.ensureVisible(myBotRow);
      await tester.pumpAndSettle();
      await tester.longPress(myBotRow);
      await tester.pumpAndSettle();

      expect(find.text(ruStrings['bots_action_manage_studio']!), findsOneWidget);
      expect(find.text(ruStrings['bots_action_open_chat']!), findsOneWidget);
      expect(find.text(ruStrings['bots_action_launch_app']!), findsOneWidget);
      expect(find.text(ruStrings['bots_action_copy_token']!), findsOneWidget);

      // Choose "Open chat" from context menu
      await tester.tap(find.text(ruStrings['bots_action_open_chat']!));
      await tester.pumpAndSettle();
      expect(openedChatBot?.userId, '4');
    });
  });

  group('AboutTheaverScreen & DeepLinkService public channel/group resolution', () {
    test('extractPublicHandle parses /c/<slug> and findExactPublicChatPeer matches both channels and groups strictly',
        () {
      expect(
        AppConfig.extractPublicHandle(AppConfig.newsChannelUrl),
        '@theaver_news',
      );
      expect(
        AppConfig.extractPublicHandle(AppConfig.betaChannelUrl),
        '@theaver_beta',
      );
      expect(
        AppConfig.extractPublicHandle(AppConfig.officialChatUrl),
        '@theaver_chat',
      );
      expect(
        AppConfig.extractPublicHandle(AppConfig.floodChatUrl),
        '@theaver_offtop',
      );

      const result = UnifiedSearchResult(
        myPeers: [],
        globalPeers: [
          SearchPeer(
            peerType: 'channel',
            id: '10',
            name: 'Theaver News',
            username: 'theaver_news',
            isPublic: true,
          ),
          SearchPeer(
            peerType: 'group',
            id: '20',
            name: 'Theaver Official Chat',
            username: 'theaver_chat',
            isPublic: true,
          ),
          SearchPeer(
            peerType: 'user',
            id: '30',
            name: 'Random User',
            username: 'theaver_offtop',
          ),
        ],
      );

      // Exact channel match
      final news = DeepLinkService.findExactPublicChatPeer(result, 'theaver_news');
      expect(news?.id, '10');
      expect(news?.peerType, 'channel');

      // Exact public group match (previously missed by searchChannels!)
      final chat = DeepLinkService.findExactPublicChatPeer(result, '@THEAVER_CHAT');
      expect(chat?.id, '20');
      expect(chat?.peerType, 'group');

      // Non-existent channel/chat returns null (never picks fuzzy first result or user!)
      expect(
        DeepLinkService.findExactPublicChatPeer(result, 'theaver_beta'),
        isNull,
      );
      expect(
        DeepLinkService.findExactPublicChatPeer(result, 'theaver_offtop'),
        isNull,
      );
    });

    testWidgets(
        'AboutTheaverScreen shows selected AppIcon, hides 5-tap hint and @handles, and dispatches exact URLs',
        (tester) async {
      final openedUrls = <String>[];
      AppIconService.instance.resetForTesting('royal_crown');
      addTearDown(
        () => AppIconService.instance
            .resetForTesting(AppIconVariant.defaultIconId),
      );

      await tester.pumpWidget(
        _wrapApp(
          AboutTheaverScreen(
            onOpenLinkOverride: (url) async => openedUrls.add(url),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Icon), findsNothing);
      expect(find.byKey(const ValueKey('about_app_icon_royal_crown')), findsOneWidget);
      expect(find.textContaining('5 раз'), findsNothing);
      expect(find.text('@theaver_news'), findsNothing);
      expect(find.text('@theaver_beta'), findsNothing);
      expect(find.text('@theaver_chat'), findsNothing);
      expect(find.text('@theaver_offtop'), findsNothing);

      for (final key in [
        'about_link_news',
        'about_link_beta',
        'about_link_chat',
        'about_link_discussion',
      ]) {
        final row = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          row,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pump();
      }

      expect(openedUrls, [
        AppConfig.newsChannelUrl,
        AppConfig.betaChannelUrl,
        AppConfig.officialChatUrl,
        AppConfig.floodChatUrl,
      ]);
    });

    testWidgets(
        'Tapping an uncreated channel/chat link on AboutTheaverScreen shows a visible GlassToast notification',
        (tester) async {
      DeepLinkService.debugChannelSearchOverrideForTest = (_) async =>
          const UnifiedSearchResult(myPeers: [], globalPeers: []);
      addTearDown(() {
        DeepLinkService.debugChannelSearchOverrideForTest = null;
        GlassToastService().hide();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<LiquidGlassProvider>(
              create: (_) => LiquidGlassProvider(),
            ),
            ChangeNotifierProvider<LocaleProvider>(
              create: (_) => LocaleProvider(),
            ),
            ChangeNotifierProvider<PowerSavingProvider>.value(
              value: PowerSavingProvider.instance,
            ),
          ],
          child: MaterialApp(
            navigatorKey: DeepLinkService().navigatorKey,
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru'), Locale('en')],
            localizationsDelegates: [
              _MapLocalizationsDelegate(ruStrings),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: ThemeData.dark(useMaterial3: true),
            home: const AboutTheaverScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Direct tap on the screen button (goes through LinkOpener -> DeepLinkService with screen context)
      await tester.tap(find.byKey(const ValueKey('about_link_news')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Канал или чат @theaver_news пока недоступен'),
        findsOneWidget,
      );

      GlassToastService().hide();
      await tester.pump();

      // 2. External deep link invocation without caller context (uses navigatorKey overlay fallback)
      await DeepLinkService().handleLink(Uri.parse(AppConfig.officialChatUrl));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Канал или чат @theaver_chat пока недоступен'),
        findsOneWidget,
      );

      GlassToastService().hide();
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('4-Screens Localization Parity (All 10 Locales)', () {
    const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
    const requiredKeys = [
      'settings_bots_mini_apps',
      'settings_bots_mini_apps_subtitle',
      'bots_hero_description',
      'bots_section_system',
      'bots_section_wallet',
      'bots_section_directory',
      'bots_section_my_bots',
      'bots_studio_title',
      'bots_create_bot',
      'bots_action_manage_studio',
      'power_saving_hero_active',
      'power_saving_hero_auto',
      'power_saving_hero_off',
      'power_saving_mode_header',
      'power_saving_mode_off',
      'power_saving_mode_always',
      'power_saving_disable_blur',
      'power_saving_disable_animations',
      'power_saving_disable_autoplay',
      'power_saving_status_below',
      'language_system',
      'language_system_desc',
      'language_interface_header',
      'about_community_section',
      'about_project_section',
      'about_link_not_ready',
    ];

    for (final lang in locales) {
      test('Locale $lang.json contains all new 4-screen keys', () {
        final strings = _loadStrings(lang);
        for (final key in requiredKeys) {
          expect(
            strings[key]?.trim().isNotEmpty,
            isTrue,
            reason: 'Missing key "$key" in $lang.json',
          );
        }
      });
    }
  });
}
