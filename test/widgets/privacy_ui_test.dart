import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/app_lock_service.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/privacy/passcode_pin_pad.dart';
import 'package:theaver/widgets/privacy/privacy_live_preview_card.dart';
import 'package:theaver/widgets/privacy/privacy_protection_header.dart';
import 'package:theaver/widgets/privacy/privacy_state_emblem.dart';

class _TestAppLocalizations extends AppLocalizations {
  final Map<String, String> translations;
  _TestAppLocalizations(super.locale, this.translations);

  @override
  String translate(String key, [Map<String, String>? params]) =>
      translations[key] ?? key;
}

class _TestDelegate extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> map;
  const _TestDelegate(this.map);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _TestAppLocalizations(locale, map);

  @override
  bool shouldReload(_TestDelegate old) => false;
}

const Map<String, String> _kTranslations = {
  'privacy_header_progress': 'Защита: {count} из 3',
  'privacy_header_all_set': 'Аккаунт защищён',
  'privacy_header_all_set_subtitle': 'Почта, облачный пароль и блокировка активны',
  'privacy_header_improve_subtitle': 'Нажмите на шаг ниже, чтобы усилить защиту входа',
  'privacy_header_action_2fa': 'Включить облачный пароль',
  'privacy_header_action_email': 'Подтвердить почту аккаунта',
  'privacy_header_action_passcode': 'Поставить код-пароль на вход',
  'privacy_pill_2fa': 'Облачный пароль',
  'privacy_pill_email': 'Почта',
  'privacy_pill_passcode': 'Код-пароль',
  'privacy_preview_as_others_see': 'Как видят другие',
  'privacy_preview_visible': 'Видно всем',
  'privacy_preview_non_contacts_hidden': 'Скрыто от чужих',
  'privacy_preview_hidden': 'Скрыто',
  'privacy_preview_forwarded_from': 'Переслано от',
  'privacy_preview_forwarded_sample': 'Встретимся в 19:00 у входа?',
  'privacy_preview_link_active': 'Нажатие открывает ваш профиль',
  'privacy_preview_link_hidden': 'Ссылка на профиль скрыта',
  'online': 'в сети',
  'last_seen_recently': 'был(а) недавно',
  'privacy_preview_photo_shown': 'Видна ваша фотография профиля',
  'privacy_preview_photo_placeholder': 'Вместо фото показываются инициалы',
  'privacy_preview_phone_hidden': 'Номер скрыт',
  'privacy_preview_discovery_contacts': 'Поиск по номеру: только контакты',
  'privacy_preview_discovery_everybody': 'Поиск по номеру: все',
  'privacy_phone_number': 'Номер телефона',
  'privacy_preview_bio_sample': 'Дизайн и музыка',
  'privacy_preview_bio_hidden': 'Раздел «О себе» скрыт',
  'privacy_preview_birthday_sample': '30 февраля',
  'privacy_preview_birthday_hidden': 'Дата рождения скрыта',
  'profile_month_5': 'мая',
};

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light(),
    localizationsDelegates: const [_TestDelegate(_kTranslations)],
    supportedLocales: const [Locale('en')],
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Privacy & 2FA models', () {
    test('PrivacySettings parses new fields and exception counts', () {
      final parsed = PrivacySettings.fromJson({
        'last_seen_visibility': 'contacts',
        'phone_number_visibility': 'nobody',
        'phone_discovery': 'contacts',
        'call_privacy': 'contacts',
        'forwarded_messages': 'nobody',
        'default_message_auto_delete_time': 604800,
        'exception_counts': {
          'last_seen': {'always': 2, 'never': 1},
          'call': {'always': 0, 'never': 3},
        },
      });

      expect(parsed.lastSeenVisibility, PrivacyVisibility.contacts);
      expect(parsed.phoneNumberVisibility, PrivacyVisibility.nobody);
      expect(parsed.phoneDiscovery, PrivacyVisibility.contacts);
      expect(parsed.callPrivacy, PrivacyVisibility.contacts);
      expect(parsed.phoneCallPrivacy, PrivacyVisibility.contacts);
      expect(parsed.forwardedMessages, PrivacyVisibility.nobody);
      expect(parsed.defaultMessageAutoDeleteTime, 604800);
      expect(parsed.exceptionCounts['last_seen']?.always, 2);
      expect(parsed.exceptionCounts['last_seen']?.never, 1);
      expect(parsed.exceptionCounts['call']?.never, 3);

      final out = parsed.toJson();
      expect(out['phone_discovery'], 'contacts');
      expect(out['default_message_auto_delete_time'], 604800);
      expect(out['phone_call_privacy'], out['call_privacy']);
    });

    test('TwoFactorAuthSettings parses password_hint and recovery count', () {
      final tfa = TwoFactorAuthSettings.fromJson({
        'enabled': true,
        'has_password': true,
        'password_hint': 'Cat name',
        'recovery_email': 'me@example.com',
        'recovery_codes_remaining': 7,
      });
      expect(tfa.enabled, isTrue);
      expect(tfa.passwordHint, 'Cat name');
      expect(tfa.recoveryEmail, 'me@example.com');
      expect(tfa.recoveryCodesRemaining, 7);
    });
  });

  group('PrivacyProtectionHeader', () {
    testWidgets('shows progressive status and invokes next action callback',
        (tester) async {
      int twoFaTaps = 0;
      int passcodeTaps = 0;

      await tester.pumpWidget(
        _wrap(
          PrivacyProtectionHeader(
            emailVerified: false,
            twoFactorEnabled: false,
            passcodeEnabled: false,
            onSetupEmail: () {},
            onSetupTwoFactor: () => twoFaTaps++,
            onSetupPasscode: () => passcodeTaps++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Защита: 0 из 3'), findsOneWidget);
      expect(find.text('Включить облачный пароль'), findsOneWidget);
      await tester.tap(find.text('Включить облачный пароль'));
      expect(twoFaTaps, 1);

      // 2 of 3 configured -> next action is passcode
      await tester.pumpWidget(
        _wrap(
          PrivacyProtectionHeader(
            emailVerified: true,
            twoFactorEnabled: true,
            passcodeEnabled: false,
            onSetupEmail: () {},
            onSetupTwoFactor: () => twoFaTaps++,
            onSetupPasscode: () => passcodeTaps++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Защита: 2 из 3'), findsOneWidget);
      await tester.tap(find.text('Поставить код-пароль на вход'));
      expect(passcodeTaps, 1);

      // All 3 configured -> compact completed state
      await tester.pumpWidget(
        _wrap(
          PrivacyProtectionHeader(
            emailVerified: true,
            twoFactorEnabled: true,
            passcodeEnabled: true,
            onSetupEmail: () {},
            onSetupTwoFactor: () {},
            onSetupPasscode: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Аккаунт защищён'), findsOneWidget);
      expect(find.text('Поставить код-пароль на вход'), findsNothing);
    });
  });

  group('PrivacyLivePreviewCard & PrivacyStateEmblem', () {
    for (final rule in const [
      'forwarded_messages',
      'last_seen',
      'profile_photo',
      'phone_number',
      'bio',
      'birthday',
    ]) {
      testWidgets('renders $rule preview cleanly across states and dark mode',
          (tester) async {
        await tester.pumpWidget(
          _wrap(
            PrivacyLivePreviewCard(
              ruleType: rule,
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
            ),
            brightness: Brightness.light,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Видно всем'), findsOneWidget);

        await tester.pumpWidget(
          _wrap(
            PrivacyLivePreviewCard(
              ruleType: rule,
              visibility: PrivacyVisibility.nobody,
              phoneDiscovery: PrivacyVisibility.contacts,
              displayName: 'Alex',
            ),
            brightness: Brightness.dark,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Скрыто'), findsOneWidget);
      });
    }

    testWidgets(
      'displays real bio, birthday, and phone or fun placeholders when empty',
      (tester) async {
        // Real bio
        await tester.pumpWidget(
          _wrap(
            const PrivacyLivePreviewCard(
              ruleType: 'bio',
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
              bio: 'Строю мессенджер мечты',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Строю мессенджер мечты'), findsOneWidget);

        // Empty bio -> sample fallback
        await tester.pumpWidget(
          _wrap(
            const PrivacyLivePreviewCard(
              ruleType: 'bio',
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
              bio: '   ',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Дизайн и музыка'), findsOneWidget);

        // Empty phone -> non-existent +888 placeholder
        await tester.pumpWidget(
          _wrap(
            const PrivacyLivePreviewCard(
              ruleType: 'phone_number',
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('+888 000 000 000'), findsOneWidget);

        // Real birthday -> formatted date
        await tester.pumpWidget(
          _wrap(
            PrivacyLivePreviewCard(
              ruleType: 'birthday',
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
              birthday: DateTime(1998, 5, 14),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('14 мая 1998'), findsOneWidget);

        // Empty birthday -> Feb 30 placeholder
        await tester.pumpWidget(
          _wrap(
            const PrivacyLivePreviewCard(
              ruleType: 'birthday',
              visibility: PrivacyVisibility.everybody,
              displayName: 'Alex',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('30 февраля'), findsOneWidget);
      },
    );

    testWidgets('renders all PrivacyStateEmblem variants without errors',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Wrap(
            spacing: 8,
            children: [
              PrivacyStateEmblem(kind: PrivacyEmblemKind.lock, progress: 0.5),
              PrivacyStateEmblem(kind: PrivacyEmblemKind.twoFactor, progress: 1),
              PrivacyStateEmblem(kind: PrivacyEmblemKind.autoDelete, progress: 0.67),
              PrivacyStateEmblem(kind: PrivacyEmblemKind.email, progress: 1),
              PrivacyStateEmblem(kind: PrivacyEmblemKind.blockedEmpty, progress: 1),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PrivacyStateEmblem), findsNWidgets(5));
    });
  });

  group('PasscodePinPad', () {
    testWidgets('accepts digit taps, keyboard input, and error state',
        (tester) async {
      String buffer = '';
      bool err = false;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _wrap(
            PasscodePinPad(
              length: 4,
              value: buffer,
              hasError: err,
              onDigit: (d) => setState(() => buffer += d),
              onBackspace: () => setState(() {
                if (buffer.isNotEmpty) {
                  buffer = buffer.substring(0, buffer.length - 1);
                }
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('1'));
      await tester.tap(find.text('2'));
      await tester.tap(find.text('3'));
      await tester.pump();
      expect(buffer, '123');

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(buffer, '12');

      err = true;
      await tester.pumpWidget(
        _wrap(
          PasscodePinPad(
            length: 4,
            value: buffer,
            hasError: err,
            onDigit: (_) {},
            onBackspace: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(PasscodePinPad), findsOneWidget);
    });
  });

  group('AppLockService privacy toggles', () {
    test('persists hideInRecents and blockScreenshots flags', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = AppLockService.forTesting();
      await svc.init(lockOnInitIfConfigured: false);

      expect(svc.hideInRecents, isTrue);
      expect(svc.blockScreenshots, isFalse);

      await svc.setHideInRecents(false);
      await svc.setBlockScreenshots(true);

      final svc2 = AppLockService.forTesting();
      await svc2.init(lockOnInitIfConfigured: false);
      expect(svc2.hideInRecents, isFalse);
      expect(svc2.blockScreenshots, isTrue);
    });
  });

  group('Localization completeness', () {
    test('all 10 locale files contain required new Privacy & Security keys', () {
      const requiredKeys = [
        'privacy_and_security_title',
        'privacy_voice_messages',
        'privacy_messages',
        'privacy_phone_discovery_title',
        'privacy_auto_delete_title',
        'security_2fa_hint_title',
        'passcode_block_screenshots',
        'auth_2fa_hint_line',
        'blocked_empty',
        'last_seen_recently',
      ];
      final l10nDir = Directory('assets/l10n');
      final files = l10nDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(files.length, 10);
      for (final file in files) {
        final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        for (final key in requiredKeys) {
          expect(
            data[key],
            isA<String>().having((s) => s.trim().isNotEmpty, 'non-empty', isTrue),
            reason: 'Missing or empty "$key" in ${file.path}',
          );
        }
      }
    });
  });

  group('TheavSkeleton adapter & Privacy/Security presets', () {
    testWidgets(
      'renders PrivacyHub, Devices, UserList, and ChatList skeletons in light & dark themes',
      (tester) async {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? ThemeData.dark()
                  : ThemeData.light(),
              supportedLocales: const [Locale('en')],
              home: const TheavSkeletonThemeAdapter(
                child: Scaffold(
                  body: TheavSkeleton(
                    loading: true,
                    skeleton: TheavPrivacyHubSkeleton(topPadding: 12),
                    child: SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(TheavPrivacyHubSkeleton), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? ThemeData.dark()
                  : ThemeData.light(),
              supportedLocales: const [Locale('en')],
              home: const TheavSkeletonThemeAdapter(
                child: Scaffold(
                  body: TheavSkeleton(
                    loading: true,
                    skeleton: TheavDevicesSkeleton(topPadding: 12),
                    child: SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(TheavDevicesSkeleton), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? ThemeData.dark()
                  : ThemeData.light(),
              supportedLocales: const [Locale('en')],
              home: const TheavSkeletonThemeAdapter(
                child: Scaffold(
                  body: Column(
                    children: [
                      Expanded(
                        child: TheavSkeleton(
                          loading: true,
                          skeleton: TheavUserListSkeleton(
                            itemCount: 3,
                            showTrailingPill: true,
                          ),
                          child: SizedBox.shrink(),
                        ),
                      ),
                      Expanded(
                        child: TheavSkeleton(
                          loading: true,
                          skeleton: TheavChatListSkeleton(itemCount: 3),
                          child: SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(TheavUserListSkeleton), findsOneWidget);
          expect(find.byType(TheavChatListSkeleton), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'TheavSkeletonThemeAdapter switches skeletons to static mode under PowerSavingProvider',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await SettingsService().init();
        await PowerSavingProvider.instance.updateSettings(
          powerSavingEnabled: false,
          limitFrameRate: false,
        );
        addTearDown(() async {
          await PowerSavingProvider.instance.updateSettings(
            powerSavingEnabled: false,
            limitFrameRate: false,
          );
        });

        SkeletonThemeData? capturedTheme;

        await tester.pumpWidget(
          MaterialApp(
            supportedLocales: const [Locale('en')],
            home: TheavSkeletonThemeAdapter(
              child: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    capturedTheme = SkeletonTheme.of(ctx);
                    return const TheavSkeleton(
                      loading: true,
                      skeleton: TheavUserListSkeleton(
                        itemCount: 2,
                        inInsetGroup: false,
                      ),
                      child: SizedBox.shrink(),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(capturedTheme?.animate, isTrue);

        await PowerSavingProvider.instance.updateSettings(
          powerSavingEnabled: true,
          limitFrameRate: true,
        );
        await tester.pump();
        expect(capturedTheme?.animate, isFalse);

        // Drain any remaining scheduled frame; static mode must hold zero tickers.
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );
  });
}
