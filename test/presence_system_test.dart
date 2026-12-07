import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/privacy_detail_screen.dart';
import 'package:theaver/screens/settings/privacy_screen.dart';
import 'package:theaver/services/app_lock_service.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/presence_store.dart';
import 'package:theaver/services/privacy_settings_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/websocket_service.dart';
import 'package:theaver/utils/date_time_utils.dart';
import 'package:theaver/utils/presence_formatter.dart';
import 'package:theaver/widgets/chat/chat_list_tile_item.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/user/avatar_with_status.dart';

class _MapLocalizations extends AppLocalizations {
  final Map<String, String> values;
  _MapLocalizations(Locale locale, this.values) : super(locale);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var out = values[key] ?? key;
    if (params != null) {
      params.forEach((k, v) => out = out.replaceAll('{$k}', v));
    }
    return out;
  }
}

class _MapLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> values;
  final Locale locale;
  const _MapLocalizationsDelegate(this.locale, this.values);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _MapLocalizations(this.locale, values);

  @override
  bool shouldReload(covariant _MapLocalizationsDelegate old) => false;
}

const Map<String, String> _ruStrings = {
  'chat_status_online': 'в сети',
  'chat_status_bot': 'бот',
  'chat_status_last_seen_just_now': 'был(а) только что',
  'chat_status_last_seen_minutes': 'был(а) {m} мин. назад',
  'chat_status_last_seen_today': 'был(а) сегодня в {time}',
  'chat_status_last_seen_yesterday': 'был(а) вчера в {time}',
  'chat_status_last_seen_date_time': 'был(а) {day} {month} в {time}',
  'chat_status_last_seen_date_year': 'был(а) {date}',
  'chat_status_last_seen_recently': 'был(а) недавно',
  'chat_status_last_seen_within_week': 'был(а) на этой неделе',
  'chat_status_last_seen_within_month': 'был(а) в этом месяце',
  'chat_status_last_seen_long_time_ago': 'был(а) давно',
  'privacy_title': 'Приватность',
  'privacy_section_visibility': 'Кто видит',
  'privacy_section_toggles': 'Переключатели',
  'privacy_last_seen': 'Был(а) в сети',
  'privacy_footer_last_seen_everybody':
      'Все пользователи видят, когда вы в сети или заходили в последний раз.',
  'privacy_footer_last_seen_restricted':
      'Если вы скрываете точное время от человека, его статус тоже станет для вас приблизительным.',
  'privacy_profile_photo': 'Фото профиля',
  'privacy_phone_number': 'Номер телефона',
  'privacy_phone_call': 'Звонки по телефону',
  'privacy_calls': 'Звонки',
  'privacy_groups_channels': 'Группы и каналы',
  'privacy_bio': 'О себе',
  'privacy_birthday': 'День рождения',
  'privacy_forwarded_messages': 'Пересылаемые сообщения',
  'privacy_forward_anonymous': 'Скрыто',
  'privacy_forward_show_sender': 'Показывать отправителя',
  'privacy_show_online_status': 'Показывать статус онлайн',
  'privacy_show_read_receipts': 'Отчёты о прочтении',
  'privacy_read_receipts': 'Отчёты о прочтении',
  'privacy_who_can_see': 'Кто может видеть',
  'privacy_everybody': 'Все',
  'privacy_contacts': 'Мои контакты',
  'privacy_nobody': 'Никто',
  'privacy_always_allow': 'Всегда показывать',
  'privacy_never_allow': 'Никогда не показывать',
  'privacy_add_users': 'Добавить пользователей',
  'security_title': 'Безопасность',
};

class _FakePrivacyProvider extends PrivacySettingsProvider {
  PrivacySettings _state = const PrivacySettings();
  final List<String> loadedRuleTypes = [];
  final List<(String, PrivacyVisibility)> updatedFields = [];

  @override
  PrivacySettings get privacy => _state;

  @override
  bool get isLoading => false;

  @override
  bool get hasLoadedPrivacy => true;

  @override
  Future<void> loadAll() async {}

  @override
  Future<List<PrivacyException>> loadExceptions(String ruleType) async {
    loadedRuleTypes.add(ruleType);
    return const [];
  }

  @override
  Future<bool> updatePrivacyField(String field, dynamic value) async {
    if (value is PrivacyVisibility) {
      updatedFields.add((field, value));
      if (field == 'last_seen_visibility') {
        _state = _state.copyWith(lastSeenVisibility: value);
        notifyListeners();
      }
    }
    return true;
  }
}

Widget _wrapWithLocale(
  Widget child, {
  Locale locale = const Locale('ru'),
  Map<String, String> strings = _ruStrings,
  PrivacySettingsProvider? privacyProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => LiquidGlassProvider()),
      ChangeNotifierProvider<PresenceStore>.value(
        value: PresenceStore.instance,
      ),
      ChangeNotifierProvider<AppLockService>.value(
        value: AppLockService.instance,
      ),
      if (privacyProvider != null)
        ChangeNotifierProvider<PrivacySettingsProvider>.value(
          value: privacyProvider,
        ),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: [_MapLocalizationsDelegate(locale, strings)],
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  tearDown(() {
    PresenceStore.instance.clear();
    WebSocketService().setConnectedForTesting(false);
  });

  group('PresenceStore UTC, privacy & offline semantics', () {
    test('preserves UTC RFC3339 round-trip without double timezone shift', () {
      const isoUtc = '2026-11-15T10:30:00.000Z';
      final parsed = PresenceStore.instance.applyWebSocketStatus({
        'user_id': '42',
        'is_online': false,
        'last_seen': isoUtc,
      });

      expect(parsed, isNotNull);
      expect(parsed!.lastSeenUtc, isNotNull);
      expect(parsed.lastSeenUtc!.isUtc, isTrue);
      expect(parsed.lastSeenIsoUtc, isoUtc);

      // Re-parsing stored ISO string produces exact same instant.
      final reparsed = DateTimeUtils.parseUtcDateTime(parsed.lastSeenIsoUtc);
      expect(reparsed!.toUtc(), parsed.lastSeenUtc);
    });

    test('never fabricates DateTime.now() when last_seen is omitted or null', () {
      final hidden = PresenceStore.instance.applyWebSocketStatus({
        'user_id': '99',
        'is_online': false,
        'last_seen_status': 'recently',
      });
      expect(hidden, isNotNull);
      expect(hidden!.isOnline, isFalse);
      expect(hidden.lastSeenUtc, isNull);
      expect(hidden.lastSeenStatus, 'recently');
      expect(hidden.hasExactPresence, isFalse);

      // Explicit null clears previously known exact timestamp (e.g. privacy tightened).
      PresenceStore.instance.ingest(
        '99',
        isOnline: false,
        lastSeen: DateTime.utc(2026, 11, 15, 10, 0),
      );
      expect(PresenceStore.instance.get('99')!.lastSeenUtc, isNotNull);

      PresenceStore.instance.applyWebSocketStatus({
        'user_id': '99',
        'is_online': false,
        'last_seen': null,
        'last_seen_status': 'long_time_ago',
      });
      expect(PresenceStore.instance.get('99')!.lastSeenUtc, isNull);
      expect(PresenceStore.instance.get('99')!.lastSeenStatus, 'long_time_ago');
    });

    test('masks online status when own WebSocket is offline and restores on reconnect', () {
      WebSocketService().setConnectedForTesting(false);
      PresenceStore.instance.ingest('7', isOnline: true);

      expect(PresenceStore.instance.isEffectivelyOnline('7'), isFalse);
      expect(
        PresenceStore.instance.isEffectivelyOnline(
          '7',
          ignoreConnectionState: true,
        ),
        isTrue,
      );

      WebSocketService().setConnectedForTesting(true);
      expect(PresenceStore.instance.isEffectivelyOnline('7'), isTrue);

      // Bots are never online even when WS is connected.
      PresenceStore.instance.ingest('8', isOnline: true, isBot: true);
      expect(PresenceStore.instance.isEffectivelyOnline('8'), isFalse);
      expect(PresenceStore.instance.get('8')!.lastSeenStatus, 'bot');
    });
  });

  group('PresenceFormatter full Telegram scale & smart timer delays', () {
    testWidgets('formats bot, online, exact timestamps, and approximate statuses', (
      tester,
    ) async {
      final origNow = DateTimeUtils.nowProvider;
      final fixedNow = DateTime(2026, 12, 3, 18, 0, 0);
      DateTimeUtils.nowProvider = () => fixedNow;
      try {
        late BuildContext captured;
        await tester.pumpWidget(
          _wrapWithLocale(
            Builder(
              builder: (ctx) {
                captured = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pump();

        expect(
          PresenceFormatter.format(captured, isOnline: true, isBot: true),
          'бот',
        );
        expect(
          PresenceFormatter.format(captured, isOnline: true),
          'в сети',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: fixedNow.subtract(const Duration(seconds: 25)),
          ),
          'был(а) только что',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: fixedNow.subtract(const Duration(minutes: 12)),
          ),
          'был(а) 12 мин. назад',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: DateTime(2026, 12, 3, 14, 5),
          ),
          'был(а) сегодня в 14:05',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: DateTime(2026, 12, 2, 9, 30),
          ),
          'был(а) вчера в 09:30',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: DateTime(2026, 11, 15, 21, 45),
          ),
          'был(а) 15 ноября в 21:45',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeen: DateTime(2025, 11, 15, 12, 0),
          ),
          'был(а) 15.11.2025',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeenStatus: 'recently',
          ),
          'был(а) недавно',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeenStatus: 'within_week',
          ),
          'был(а) на этой неделе',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeenStatus: 'within_month',
          ),
          'был(а) в этом месяце',
        );
        expect(
          PresenceFormatter.format(
            captured,
            isOnline: false,
            lastSeenStatus: 'long_time_ago',
          ),
          'был(а) давно',
        );
      } finally {
        DateTimeUtils.nowProvider = origNow;
      }
    });

    test('nextRefreshDelay schedules exact boundaries and returns null when static', () {
      final now = DateTime(2026, 12, 3, 18, 0, 10);
      expect(
        PresenceFormatter.nextRefreshDelay(isOnline: true, now: now),
        isNull,
      );
      expect(
        PresenceFormatter.nextRefreshDelay(
          isOnline: false,
          isBot: true,
          lastSeen: now,
          now: now,
        ),
        isNull,
      );
      expect(
        PresenceFormatter.nextRefreshDelay(
          isOnline: false,
          lastSeen: now.subtract(const Duration(seconds: 20)),
          now: now,
        ),
        const Duration(seconds: 40, milliseconds: 250),
      );
      expect(
        PresenceFormatter.nextRefreshDelay(
          isOnline: false,
          lastSeen: now.subtract(const Duration(days: 5)),
          now: now,
        ),
        isNull,
      );
    });
  });

  group('AvatarBadgeCutoutClipper geometry & ChatListTileItem badge priority', () {
    test('analytical 2-arc cutout punches clean hole at 45° rim across radii 14..48', () {
      for (final radius in [14.0, 22.0, 34.0, 48.0]) {
        final size = Size(radius * 2, radius * 2);
        final center = AvatarBadgeCutoutClipper.defaultBadgeCenter(radius);
        final avatarCenter = Offset(radius, radius);

        // Badge center sits right on the 45° circle circumference (distance == radius).
        final dist = (center - avatarCenter).distance;
        expect(dist, closeTo(radius, 0.01));

        final indicatorDiameter = (radius * 0.52).clamp(8.0, 18.0);
        final gap = (indicatorDiameter * 0.22).clamp(1.8, 3.0);
        final cutoutRadius = indicatorDiameter / 2 + gap;

        final clipper = AvatarBadgeCutoutClipper(
          center: center,
          cutoutRadius: cutoutRadius,
          clipToCircle: true,
        );
        final path = clipper.getClip(size);
        expect(path.fillType, PathFillType.nonZero);

        // Badge center and immediate transparent halo must NOT be inside clipped avatar.
        expect(path.contains(center), isFalse);
        final innerEdgePoint = Offset(
          center.dx - (cutoutRadius - 0.5) * math.sqrt1_2,
          center.dy - (cutoutRadius - 0.5) * math.sqrt1_2,
        );
        expect(path.contains(innerEdgePoint), isFalse);

        // Avatar center and top-left quadrant MUST remain inside clipped avatar.
        expect(path.contains(avatarCenter), isTrue);
        expect(path.contains(Offset(radius * 0.5, radius * 0.5)), isTrue);
      }
    });

    testWidgets('AvatarWithStatus hides online dot when WS offline and animates in on reconnect', (
      tester,
    ) async {
      WebSocketService().setConnectedForTesting(false);
      PresenceStore.instance.ingest('u1', isOnline: true);

      await tester.pumpWidget(
        _wrapWithLocale(
          const Center(
            child: AvatarWithStatus(
              userId: 'u1',
              avatarUrl: null,
              name: 'Alice',
              radius: 22,
              isOnline: true,
              watchPresence: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatar_online_indicator')), findsNothing);

      WebSocketService().setConnectedForTesting(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avatar_online_indicator')), findsOneWidget);
    });

    testWidgets('ChatListTileItem enforces priority selection > active call > online without opaque borders', (
      tester,
    ) async {
      WebSocketService().setConnectedForTesting(true);
      final chatWithCall = Chat(
        id: 'c1',
        chatType: 'private',
        otherUserId: 'u2',
        name: 'Bob',
        updatedAt: '2026-12-03T12:00:00Z',
        isOnline: true,
        hasActiveCall: true,
      );

      // 1. Active call overrides online dot.
      await tester.pumpWidget(
        _wrapWithLocale(
          ChatListTileItem(
            chat: chatWithCall,
            isSelectMode: false,
            isSelected: false,
            isMuted: false,
            onTap: () {},
            onLongPress: () {},
            onSwipeAction: (_) async {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('avatar_active_call_badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('avatar_online_indicator')), findsNothing);
      final callBadge = tester.widget<Container>(
        find.byKey(const ValueKey('avatar_active_call_badge')),
      );
      expect((callBadge.decoration as BoxDecoration).border, isNull);

      // 2. Selection checkmark overrides active call & online dot.
      await tester.pumpWidget(
        _wrapWithLocale(
          ChatListTileItem(
            chat: chatWithCall,
            isSelectMode: true,
            isSelected: true,
            isMuted: false,
            onTap: () {},
            onLongPress: () {},
            onSwipeAction: (_) async {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('avatar_selection_badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('avatar_active_call_badge')), findsNothing);
      expect(find.byKey(const ValueKey('avatar_online_indicator')), findsNothing);
      final selBadge = tester.widget<Container>(
        find.byKey(const ValueKey('avatar_selection_badge')),
      );
      expect((selBadge.decoration as BoxDecoration).border, isNull);
    });
  });

  group('Privacy UI & canonical rule_type mapping', () {
    test('canonicalRuleType normalizes all UI field keys', () {
      expect(
        PrivacyDetailScreen.canonicalRuleType('last_seen_visibility'),
        'last_seen',
      );
      expect(
        PrivacyDetailScreen.canonicalRuleType('profile_photo_visibility'),
        'profile_photo',
      );
      expect(
        PrivacyDetailScreen.canonicalRuleType('call_privacy'),
        'call',
      );
      expect(
        PrivacyDetailScreen.canonicalRuleType('groups_channels_privacy'),
        'groups_channels',
      );
      expect(
        PrivacyDetailScreen.canonicalRuleType('messages_privacy'),
        'messages',
      );
    });

    testWidgets('PrivacyScreen removes redundant show_online_status switch', (
      tester,
    ) async {
      final fake = _FakePrivacyProvider();
      await tester.pumpWidget(
        _wrapWithLocale(const PrivacyScreen(), privacyProvider: fake),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Отчёты о прочтении'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Показывать статус онлайн'), findsNothing);
      expect(find.text('Отчёты о прочтении'), findsOneWidget);
    });

    testWidgets(
      'PrivacyDetailScreen updates selection immediately and loads canonical rule_type',
      (tester) async {
        final fake = _FakePrivacyProvider();
        await tester.pumpWidget(
          _wrapWithLocale(
            const PrivacyDetailScreen(
              field: 'last_seen_visibility',
              title: 'Был(а) в сети',
            ),
            privacyProvider: fake,
          ),
        );
        await tester.pumpAndSettle();

        expect(fake.loadedRuleTypes, ['last_seen']);
        expect(
          find.text(
            'Все пользователи видят, когда вы в сети или заходили в последний раз.',
          ),
          findsOneWidget,
        );

        // Default is PrivacyVisibility.everybody; tap "Никто" and verify immediate reactive update.
        await tester.tap(find.text('Никто'));
        await tester.pumpAndSettle();

        expect(fake.privacy.lastSeenVisibility, PrivacyVisibility.nobody);
        final nobodyRow = tester.widget<TheavListRow>(
          find.ancestor(
            of: find.text('Никто'),
            matching: find.byType(TheavListRow),
          ),
        );
        expect((nobodyRow.trailing as TheavCheckCircle).selected, isTrue);
        expect(
          find.text(
            'Если вы скрываете точное время от человека, его статус тоже станет для вас приблизительным.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
