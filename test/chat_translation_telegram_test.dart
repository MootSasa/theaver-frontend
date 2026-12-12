import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/chat/controllers/private_chat_translate_controller.dart';
import 'package:theaver/screens/chat/widgets/private_chat_banners.dart';
import 'package:theaver/screens/settings/language_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/dm_parity_service.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/message/message_bubble.dart';

class _TestL10n extends AppLocalizations {
  _TestL10n(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _TestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _TestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_TestL10n(locale));

  @override
  bool shouldReload(_TestL10nDelegate old) => false;
}

Widget _wrapApp(Widget child, {Locale locale = const Locale('ru')}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ProfileThemeProvider>(
        create: (_) => ProfileThemeProvider(),
      ),
      ChangeNotifierProvider<LocaleProvider>(
        create: (_) => LocaleProvider(),
      ),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        _TestL10nDelegate(),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}

Message _msg({
  required String id,
  required String content,
  bool isOwn = false,
  String senderId = 'peer_1',
}) {
  return Message(
    id: id,
    chatId: 'chat_1',
    senderId: senderId,
    content: content,
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-12-12T10:00:00Z',
    senderName: isOwn ? 'Me' : 'Peer',
    isOwn: isOwn,
    sendStatus: 1,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsService().init();
    await AccountManager().init();
    await AccountManager().clearAll();
    final acc = Account(userId: 'u_tr', username: 'utr', token: 'tok');
    await AccountManager().addAccount(acc);
    await AccountManager().setCurrentAccount('u_tr');
    await SettingsService().reloadForUser('u_tr');
  });

  group('SettingsService Telegram translation preferences', () {
    test('defaults are language-agnostic and persist across reload', () async {
      final settings = SettingsService();
      expect(settings.showTranslateButton, isTrue);
      expect(settings.translateEntireChats, isTrue);
      expect(settings.effectiveDoNotTranslateLanguages('ru'), {'ru'});
      expect(settings.effectiveDoNotTranslateLanguages('de'), {'de'});
      expect(settings.effectiveDoNotTranslateLanguages('ja'), {'ja'});

      await settings.setShowTranslateButton(false);
      await settings.setTranslateEntireChats(false);
      await settings.addDoNotTranslateLanguage('en', activeUiLang: 'ru');
      expect(settings.effectiveDoNotTranslateLanguages('ru'), {'ru', 'en'});

      await settings.reloadForUser('u_tr');
      expect(settings.showTranslateButton, isFalse);
      expect(settings.translateEntireChats, isFalse);
      expect(settings.effectiveDoNotTranslateLanguages('ru'), {'ru', 'en'});

      await settings.toggleDoNotTranslateLanguage('ru', activeUiLang: 'ru');
      expect(settings.effectiveDoNotTranslateLanguages('ru'), {'en'});
    });
  });

  group('PrivateChatTranslateController (Telegram language-agnostic flow)', () {
    test(
      'detects languages via server, skips native/excluded/emoji, translates own+incoming foreign, and supports excludeLanguage',
      () async {
        final ctrl = PrivateChatTranslateController();
        addTearDown(ctrl.dispose);

        await ctrl.initForSession(
          chatId: 'chat_1',
          targetLang: 'ru',
          userId: 'u_tr',
          accountEpoch: 1,
        );

        final msgs = [
          _msg(id: '1', content: 'Guten Morgen, wie geht es dir?', isOwn: false),
          _msg(id: '2', content: 'Danke, mir geht es gut!', isOwn: true),
          _msg(id: '3', content: 'Привет, как дела?', isOwn: true),
          _msg(id: '4', content: '👍👍👍', isOwn: false),
          _msg(id: '5', content: 'https://theaver.app', isOwn: false),
        ];

        List<String> detectedIdsSent = [];
        await ctrl.detectLanguagesNow(
          msgs,
          detector: (ids, targetLang, excludeLangs) async {
            detectedIdsSent = ids;
            expect(targetLang, 'ru');
            expect(excludeLangs, ['ru']);
            return const DetectChatLanguagesResult(
              success: true,
              dominantLang: 'de',
              shouldOfferTranslate: true,
              foreignMessageIds: ['1', '2'],
              languages: {
                '1': DetectedMessageLanguage(
                  lang: 'de',
                  confidence: 0.95,
                  translatable: true,
                ),
                '2': DetectedMessageLanguage(
                  lang: 'de',
                  confidence: 0.92,
                  translatable: true,
                ),
                '3': DetectedMessageLanguage(
                  lang: 'ru',
                  confidence: 0.96,
                  translatable: true,
                ),
              },
            );
          },
        );

        // Emoji (4) and pure URL (5) were skipped client-side before hitting server!
        expect(detectedIdsSent, ['1', '2', '3']);
        expect(ctrl.detectedDominantLang, 'de');
        expect(ctrl.shouldOfferBanner(msgs), isTrue);

        // Disabling "Translate Entire Chats" hides offer banner immediately.
        await SettingsService().setTranslateEntireChats(false);
        expect(ctrl.shouldOfferBanner(msgs), isFalse);
        await SettingsService().setTranslateEntireChats(true);
        expect(ctrl.shouldOfferBanner(msgs), isTrue);

        // Enable auto-translate and translate: only German msgs (1 incoming + 2 own) should be sent!
        await ctrl.setAutoTranslateEnabled(true);
        List<String> translatedIdsSent = [];
        await ctrl.requestBatchTranslation(
          msgs,
          batchTranslator: (ids, targetLang) async {
            translatedIdsSent = ids;
            return BatchTranslateResult(
              success: true,
              targetLang: targetLang,
              translations: {
                '1': const TranslationResult(
                  messageId: '1',
                  targetLang: 'ru',
                  sourceLang: 'de',
                  translatedText: 'Доброе утро, как дела?',
                ),
                '2': const TranslationResult(
                  messageId: '2',
                  targetLang: 'ru',
                  sourceLang: 'de',
                  translatedText: 'Спасибо, у меня всё хорошо!',
                ),
              },
            );
          },
        );

        expect(translatedIdsSent, ['1', '2']);
        expect(ctrl.translationFor('1')?.translatedText, 'Доброе утро, как дела?');
        expect(ctrl.translationFor('2')?.translatedText, 'Спасибо, у меня всё хорошо!');
        expect(ctrl.translationFor('3'), isNull);
        expect(ctrl.translationFor('4'), isNull);

        // Selecting "Do not translate German" removes German translations and turns off banner.
        await ctrl.excludeLanguage('de');
        expect(
          SettingsService().effectiveDoNotTranslateLanguages('ru'),
          contains('de'),
        );
        expect(ctrl.translationFor('1'), isNull);
        expect(ctrl.translationFor('2'), isNull);
        expect(ctrl.autoTranslateEnabled, isFalse);
        expect(ctrl.shouldOfferBanner(msgs), isFalse);
      },
    );

    test(
      'suppresses same-language and unchanged translations even if provider returns them',
      () async {
        final ctrl = PrivateChatTranslateController();
        addTearDown(ctrl.dispose);

        await ctrl.initForSession(
          chatId: 'chat_noop',
          targetLang: 'ru',
          userId: 'u_tr',
          accountEpoch: 1,
        );

        final msgs = [
          _msg(id: '10', content: 'Привет мир'),
          _msg(id: '11', content: 'Hello world'),
        ];

        await ctrl.requestBatchTranslation(
          msgs,
          batchTranslator: (ids, targetLang) async => const BatchTranslateResult(
            success: true,
            targetLang: 'ru',
            translations: {
              '10': TranslationResult(
                messageId: '10',
                targetLang: 'ru',
                sourceLang: 'ru',
                translatedText: 'Привет мир',
              ),
              '11': TranslationResult(
                messageId: '11',
                targetLang: 'ru',
                sourceLang: 'en',
                translatedText: 'Привет, мир',
              ),
            },
          ),
        );

        expect(ctrl.translationFor('10'), isNull);
        expect(ctrl.translationFor('11')?.translatedText, 'Привет, мир');
      },
    );

    test('setTargetLang switches target language without clobbering uiLang', () async {
      final ctrl = PrivateChatTranslateController();
      addTearDown(ctrl.dispose);

      await ctrl.initForSession(
        chatId: 'chat_lang_pick',
        targetLang: 'ru',
        userId: 'u_tr',
        accountEpoch: 1,
      );
      expect(ctrl.uiLang, 'ru');
      expect(ctrl.targetLang, 'ru');

      ctrl.setTargetLang('en');
      expect(ctrl.uiLang, 'ru');
      expect(ctrl.targetLang, 'en');
    });
  });

  group('Telegram Translation UI widgets', () {
    testWidgets(
      'MessageBubble replaces text in-place for auto-translation and shows original+block for manual translation',
      (tester) async {
        final message = _msg(id: 'm1', content: 'Guten Morgen!');
        const tr = TranslationResult(
          messageId: 'm1',
          targetLang: 'ru',
          sourceLang: 'de',
          translatedText: 'Доброе утро!',
        );

        // 1. Auto-translation: replaces text in-place, NO "Скрыть перевод" block.
        await tester.pumpWidget(
          _wrapApp(
            MessageBubble(
              message: message,
              isMe: false,
              currentUserId: 'u_tr',
              formatTime: (_) => '12:00',
              translation: tr,
              isAutoTranslation: true,
              onHideTranslation: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Доброе утро!'), findsOneWidget);
        expect(find.text('Guten Morgen!'), findsNothing);
        expect(find.text('Скрыть перевод'), findsNothing);

        // 2. Manual single-message translation: shows BOTH original and translation block.
        await tester.pumpWidget(
          _wrapApp(
            MessageBubble(
              message: message,
              isMe: false,
              currentUserId: 'u_tr',
              formatTime: (_) => '12:00',
              translation: tr,
              isAutoTranslation: false,
              onHideTranslation: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Guten Morgen!'), findsOneWidget);
        expect(find.text('Доброе утро!'), findsOneWidget);
        expect(find.text('Скрыть перевод'), findsOneWidget);
      },
    );

    testWidgets(
      'ChatAutoTranslateBanner menu fires change-language and do-not-translate callbacks without overflow on 320px @ 1.3x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        bool changedLang = false;
        bool excludedLang = false;

        await tester.pumpWidget(
          _wrapApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: ChatAutoTranslateBanner(
                isEnabled: false,
                targetLangCode: 'ru',
                detectedLangCode: 'de',
                uiLocale: 'ru',
                onTranslateTap: () {},
                onDismissTap: () {},
                onSelectTargetLanguageTap: () => changedLang = true,
                onDoNotTranslateLangTap: () => excludedLang = true,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Перевести на русский'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('translate_banner_menu_button')));
        await tester.pumpAndSettle();
        expect(find.text('Перевести на другой язык…'), findsOneWidget);
        expect(find.text('Не переводить немецкий'), findsOneWidget);

        await tester.tap(find.text('Не переводить немецкий'));
        await tester.pumpAndSettle();
        expect(excludedLang, isTrue);

        await tester.tap(find.byKey(const ValueKey<String>('translate_banner_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Перевести на другой язык…'));
        await tester.pumpAndSettle();
        expect(changedLang, isTrue);
      },
    );

    testWidgets(
      'LanguageScreen displays Telegram translation controls and toggles preferences',
      (tester) async {
        await tester.pumpWidget(_wrapApp(const LanguageScreen()));
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('language_show_translate_button_row')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('language_translate_entire_chats_row')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('language_do_not_translate_row')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('language_show_translate_button_row')),
        );
        await tester.pump();
        expect(SettingsService().showTranslateButton, isFalse);

        await tester.tap(
          find.byKey(const ValueKey<String>('language_translate_entire_chats_row')),
        );
        await tester.pump();
        expect(SettingsService().translateEntireChats, isFalse);
      },
    );
  });
}
