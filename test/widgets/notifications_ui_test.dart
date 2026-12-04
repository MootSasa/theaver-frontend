import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/badge_settings_screen.dart';
import 'package:theaver/screens/settings/widgets/sound_picker_sheet.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/push_service_detector.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/notifications/in_app_notification_banner.dart';
import 'package:theaver/widgets/notifications/notification_exception_tile.dart';
import 'package:theaver/widgets/notifications/notification_keywords_card.dart';
import 'package:theaver/widgets/notifications/notification_status_header.dart';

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
  'common_done': 'Готово',
  'chat_notif_use_global': 'Использовать глобальный',
  'chat_notif_keyword_hint': 'Добавить слово...',
  'chat_notif_mentions_only': 'Только упоминания',
  'notif_status_os_denied_title': 'Уведомления запрещены в системе',
  'notif_status_os_denied_desc': 'Разрешите их в настройках устройства',
  'notif_status_os_denied_cta': 'Включить в системе',
  'notif_status_off_title': 'Уведомления выключены',
  'notif_status_off_desc': 'Новые сообщения приходят без оповещений',
  'notif_status_dnd_title': 'Тихие часы',
  'notif_status_dnd_until': 'Активны сейчас, до {time}',
  'notif_status_active_title': 'Уведомления активны',
  'notif_status_active_desc': 'Сообщения и звонки приходят сразу',
  'notif_channel_local_short': 'Локально',
  'notif_sound_default': 'По умолчанию',
  'notif_sound_crystal': 'Кристалл',
  'notif_sound_aurora': 'Аврора',
  'notif_sound_pulse': 'Импульс',
  'notif_sound_bamboo': 'Бамбук',
  'notif_sound_chime': 'Перезвон',
  'notif_sound_none': 'Без звука',
  'notif_ringtone_classic': 'Классический',
  'notif_ringtone_none': 'Без мелодии',
  'notif_sound_preview_tooltip': 'Прослушать',
  'notif_badge_screen_title': 'Значок на иконке',
  'notif_badge_section': 'Значок приложения',
  'notif_badge_show': 'Показывать значок',
  'notifications_badge_desc': 'Показывать количество непрочитанных на иконке',
  'notif_badge_mode_section': 'Как считать непрочитанные',
  'notif_badge_mode_messages': 'Количество сообщений',
  'notif_badge_mode_messages_desc': 'Считать каждое новое сообщение',
  'notif_badge_mode_chats': 'Количество чатов',
  'notif_badge_mode_chats_desc': 'Считать только число чатов',
  'notif_badge_muted_section': 'Беззвучные чаты',
  'notifications_include_muted': 'Включать беззвучные',
  'notifications_include_muted_desc': 'Учитывать беззвучные чаты в счётчике',
  'notif_ex_muted': 'Без звука',
  'notif_ex_unmuted': 'Со звуком',
  'notif_ex_muted_hours': 'Без звука ещё {hours} ч',
  'notif_ex_muted_days': 'Без звука ещё {days} дн.',
  'notif_ex_no_preview': 'Без текста',
  'notif_ex_preview_on': 'С текстом',
  'notif_ex_sound_off': 'Звук выкл',
  'notif_ex_keywords_count': 'Слова ({count})',
  'notif_ex_custom': 'Особые настройки',
};

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light(),
    localizationsDelegates: const [_TestDelegate(_kTranslations)],
    supportedLocales: const [Locale('en')],
    home: TheavSkeletonThemeAdapter(
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationStatusHeader', () {
    testWidgets(
      'renders active, DND, disabled, and OS-denied states across light & dark',
      (tester) async {
        bool toggledTo = true;
        int osPermissionRequests = 0;

        // 1. Active with FCM channel pill
        await tester.pumpWidget(
          _wrap(
            NotificationStatusHeader(
              notificationsEnabled: true,
              osPermissionGranted: true,
              isDndActive: false,
              pushServiceType: PushServiceType.gms,
              pushTokenReady: true,
              onToggleEnabled: (v) => toggledTo = v,
            ),
            brightness: Brightness.light,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Уведомления активны'), findsOneWidget);
        expect(find.text('FCM'), findsOneWidget);

        await tester.tap(find.byType(TheavSwitch));
        await tester.pumpAndSettle();
        expect(toggledTo, isFalse);

        // 2. Quiet Hours active
        await tester.pumpWidget(
          _wrap(
            NotificationStatusHeader(
              notificationsEnabled: true,
              osPermissionGranted: true,
              isDndActive: true,
              dndUntilLabel: '08:00',
              pushServiceType: PushServiceType.hms,
              pushTokenReady: true,
              onToggleEnabled: (_) {},
            ),
            brightness: Brightness.dark,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Тихие часы'), findsOneWidget);
        expect(find.text('Активны сейчас, до 08:00'), findsOneWidget);
        expect(find.text('HMS'), findsOneWidget);

        // 3. Globally off
        await tester.pumpWidget(
          _wrap(
            NotificationStatusHeader(
              notificationsEnabled: false,
              osPermissionGranted: true,
              isDndActive: false,
              pushServiceType: PushServiceType.none,
              pushTokenReady: false,
              onToggleEnabled: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Уведомления выключены'), findsOneWidget);
        expect(find.text('Локально'), findsNothing);

        // 4. OS permission revoked -> CTA button invokes callback
        await tester.pumpWidget(
          _wrap(
            NotificationStatusHeader(
              notificationsEnabled: true,
              osPermissionGranted: false,
              isDndActive: false,
              pushServiceType: PushServiceType.gms,
              pushTokenReady: false,
              onToggleEnabled: (_) {},
              onRequestOsPermission: () => osPermissionRequests++,
            ),
            brightness: Brightness.dark,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Уведомления запрещены в системе'), findsOneWidget);
        await tester.tap(find.text('Включить в системе'));
        await tester.pumpAndSettle();
        expect(osPermissionRequests, 1);
      },
    );
  });

  group('SoundPickerSheet', () {
    testWidgets(
      'selects and compares multiple tones without auto-closing, supports allowUseGlobal',
      (tester) async {
        final selected = <String>[];
        int useGlobalClicks = 0;

        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: SoundPickerSheet(
                currentSoundId: 'crystal',
                options: kAvailableNotificationSounds,
                title: 'Звук',
                allowUseGlobal: true,
                useGlobalInitially: false,
                onSelectUseGlobal: () => useGlobalClicks++,
                onSelected: selected.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Использовать глобальный'), findsOneWidget);
        expect(find.text('Аврора'), findsOneWidget);
        expect(find.text('Импульс'), findsOneWidget);

        await tester.tap(find.text('Аврора'));
        await tester.pump();
        await tester.tap(find.text('Импульс'));
        await tester.pump();
        await tester.tap(find.text('Использовать глобальный'));
        await tester.pump();

        expect(selected, ['aurora', 'pulse']);
        expect(useGlobalClicks, 1);
        // Sheet widget stays mounted until Done is tapped
        expect(find.byType(SoundPickerSheet), findsOneWidget);
      },
    );
  });

  group('NotificationKeywordsCard', () {
    testWidgets('adds new keywords, ignores duplicates, removes on chip tap',
        (tester) async {
      final words = <String>['срочно'];

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => TheavInsetGroup(
              children: [
                NotificationKeywordsCard(
                  keywords: List<String>.from(words),
                  onAdd: (w) => setState(() => words.add(w)),
                  onRemove: (w) => setState(() => words.remove(w)),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('срочно'), findsOneWidget);

      // Duplicate (case-insensitive) should be ignored
      await tester.enterText(find.byType(TextField), 'СРОЧНО');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(words, ['срочно']);

      // New keyword added
      await tester.enterText(find.byType(TextField), 'релиз');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(words, ['срочно', 'релиз']);
      expect(find.text('релиз'), findsOneWidget);

      // Tap chip to remove
      await tester.tap(find.text('срочно'));
      await tester.pumpAndSettle();
      expect(words, ['релиз']);
    });
  });

  group('BadgeSettingsScreen & exception formatting', () {
    testWidgets('toggles badge mode and includeMutedChats via Theav controls',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().init();
      final provider = NotificationSettingsProvider();

      await tester.pumpWidget(
        ChangeNotifierProvider<NotificationSettingsProvider>.value(
          value: provider,
          child: const MaterialApp(
            localizationsDelegates: [_TestDelegate(_kTranslations)],
            supportedLocales: [Locale('en')],
            home: BadgeSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(provider.globalSettings.badgeMode, BadgeMode.messages);
      await tester.tap(find.text('Количество чатов'));
      await tester.pumpAndSettle();
      expect(provider.globalSettings.badgeMode, BadgeMode.chats);

      expect(provider.globalSettings.includeMutedChats, isFalse);
      await tester.tap(find.byType(TheavSwitch).last);
      await tester.pumpAndSettle();
      expect(provider.globalSettings.includeMutedChats, isTrue);
    });

    test('formatNotificationExceptionSummary formats mute, preview, keywords',
        () {
      final l10n = _TestAppLocalizations(const Locale('ru'), _kTranslations);
      final summary = formatNotificationExceptionSummary(
        l10n,
        const ChatNotificationSettings(
          chatId: 'c1',
          muteState: MuteState.muted,
          previewEnabled: false,
          mentionsOnly: true,
          keywords: ['deploy', 'alert'],
        ),
      );
      expect(summary, contains('Без звука'));
      expect(summary, contains('Без текста'));
      expect(summary, contains('Только упоминания'));
      expect(summary, contains('Слова (2)'));
    });

    test('NotificationSettingsProvider clears exceptions on WS exceptions_cleared',
        () async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService().init();
      final provider = NotificationSettingsProvider();

      await provider.saveChatSettings(
        'chat-42',
        const ChatNotificationSettings(
          chatId: 'chat-42',
          muteState: MuteState.muted,
        ),
      );
      expect(provider.getChatSettings('chat-42')?.muteState, MuteState.muted);

      provider.handleNotificationSettingsEvent({'scope': 'exceptions_cleared'});
      expect(provider.getChatSettings('chat-42'), isNull);
      expect(provider.exceptions, isEmpty);
    });
  });

  group('InAppNotificationBannerOverlay & Skeleton preset', () {
    testWidgets(
      'shows banner, invokes tap, and skips BackdropFilter under PowerSaving',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await SettingsService().init();
        await PowerSavingProvider.instance.updateSettings(
          powerSavingEnabled: true,
          limitFrameRate: true,
        );
        addTearDown(() async {
          InAppNotificationBannerController.instance.dismiss();
          await PowerSavingProvider.instance.updateSettings(
            powerSavingEnabled: false,
            limitFrameRate: false,
          );
        });

        bool tapped = false;
        await tester.pumpWidget(
          const MaterialApp(
            supportedLocales: [Locale('en')],
            home: Stack(
              children: [
                Scaffold(body: SizedBox.expand()),
                InAppNotificationBannerOverlay(),
              ],
            ),
          ),
        );

        InAppNotificationBannerController.instance.show(
          InAppBannerItem(
            id: 'msg-1',
            chatId: 'c1',
            title: 'Alex',
            body: 'Привет!',
            onTap: () => tapped = true,
          ),
          duration: const Duration(seconds: 10),
        );
        await tester.pumpAndSettle();

        expect(find.text('Alex'), findsOneWidget);
        expect(find.text('Привет!'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.tap(find.text('Привет!'));
        await tester.pumpAndSettle();
        expect(tapped, isTrue);
        expect(find.text('Alex'), findsNothing);
      },
    );

    testWidgets(
      'TheavNotificationsHubSkeleton renders cleanly in light and dark themes',
      (tester) async {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          await tester.pumpWidget(
            _wrap(
              const TheavSkeleton(
                loading: true,
                skeleton: TheavNotificationsHubSkeleton(topPadding: 12),
                child: SizedBox.shrink(),
              ),
              brightness: brightness,
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(TheavNotificationsHubSkeleton), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('Notifications localization completeness', () {
    test('all 10 locale files contain required new Notifications keys', () {
      const requiredKeys = [
        'notif_status_os_denied_title',
        'notif_status_os_denied_cta',
        'notif_status_active_title',
        'notif_status_dnd_until',
        'notif_section_chats',
        'notif_section_in_app',
        'notif_section_filters',
        'notif_section_delivery',
        'notif_add_exception',
        'notif_picker_search_hint',
        'notif_sound_crystal',
        'notif_ringtone_classic',
        'notif_badge_screen_title',
        'notif_reset_all_title',
        'notifications_dnd_title',
        'notifications_reactions',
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
}
