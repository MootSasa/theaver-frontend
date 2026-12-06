import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/devices_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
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

Map<String, String> _loadRuStrings() {
  final raw = jsonDecode(File('assets/l10n/ru.json').readAsStringSync())
      as Map<String, dynamic>;
  return raw.map((k, v) => MapEntry(k, v.toString()));
}

Widget _wrapApp(
  Widget child, {
  required Map<String, String> l10nMap,
  double textScale = 1.0,
  Brightness brightness = Brightness.dark,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => LiquidGlassProvider(),
      ),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en')],
      localizationsDelegates: [
        _MapLocalizationsDelegate(l10nMap),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      theme: brightness == Brightness.dark
          ? ThemeData.dark(useMaterial3: true)
          : ThemeData.light(useMaterial3: true),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: TheavSkeletonThemeAdapter(child: inner ?? const SizedBox.shrink()),
      ),
      home: child,
    ),
  );
}

List<DeviceSession> _sampleSessions() {
  final now = DateTime.now();
  return [
    DeviceSession(
      id: 'sess_current',
      deviceId: 'dev_current',
      userId: '1',
      deviceName: 'Samsung Galaxy S24 Ultra Enterprise Edition',
      deviceType: DeviceType.android,
      os: 'Android',
      osVersion: '15',
      lastActive: now,
      createdAt: DateTime(2026, 9, 10, 14, 25),
      isCurrent: true,
      location: 'Москва, Россия',
      ipAddress: '198.51.100.14',
      appVersion: '2.4.0',
      clientAppName: 'Theaver for Android',
      isOfficialClient: true,
    ),
    DeviceSession(
      id: 'sess_other_1',
      deviceId: 'dev_macbook',
      userId: '1',
      deviceName: 'MacBook Pro 16-inch M3 Max Workstation',
      deviceType: DeviceType.macos,
      os: 'macOS',
      osVersion: '15.2',
      lastActive: now.subtract(const Duration(minutes: 12)),
      createdAt: DateTime(2026, 10, 3, 9, 15),
      isCurrent: false,
      location: 'Санкт-Петербург, Россия',
      ipAddress: '203.0.113.42',
      appVersion: '2.4.0',
      clientAppName: 'Theaver Desktop',
      isOfficialClient: true,
    ),
    DeviceSession(
      id: 'sess_other_2',
      deviceId: 'dev_custom',
      userId: '1',
      deviceName: 'Arch Linux Custom Workstation',
      deviceType: DeviceType.linux,
      os: 'Linux',
      osVersion: '6.12',
      lastActive: now.subtract(const Duration(hours: 3)),
      createdAt: DateTime(2026, 11, 20, 18, 5),
      isCurrent: false,
      location: 'Берлин, Германия',
      ipAddress: '192.0.2.88',
      apiId: 100042,
      clientAppName: 'Aurora Client',
      isOfficialClient: false,
    ),
  ];
}

void main() {
  late Map<String, String> ruStrings;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().init();
    ruStrings = _loadRuStrings();
  });

  group('DevicesScreen Redesign', () {
    testWidgets(
        'Device rows allocate wide horizontal space to device names with zero trailing IconButtons and no list-row IP clutter',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: _sampleSessions(),
            initialTTLDays: 180,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      // Section order preserved: This device -> Link devices -> Other devices
      expect(find.text('Это устройство'), findsOneWidget);
      expect(find.text('Подключение устройств'), findsOneWidget);
      expect(find.text('Другие устройства'), findsOneWidget);

      // No trailing IconButtons cluttering device session rows
      expect(
        find.descendant(
          of: find.byType(DeviceSessionTile),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );

      // Long device names get generous width (>210px on 360px phone) and wrap up to 2 lines
      final currentNameFinder =
          find.text('Samsung Galaxy S24 Ultra Enterprise Edition');
      expect(currentNameFinder, findsOneWidget);
      final currentNameWidget = tester.widget<Text>(currentNameFinder);
      expect(currentNameWidget.maxLines, 2);
      expect(tester.getSize(currentNameFinder).width, greaterThanOrEqualTo(210));

      final otherNameFinder =
          find.text('MacBook Pro 16-inch M3 Max Workstation');
      expect(otherNameFinder, findsOneWidget);
      expect(tester.getSize(otherNameFinder).width, greaterThanOrEqualTo(210));

      // IP addresses are kept out of the main list rows (moved into details sheet)
      expect(find.textContaining('198.51.100.14'), findsNothing);
      expect(find.textContaining('203.0.113.42'), findsNothing);
    });

    testWidgets(
        'Tapping a device opens redesigned details sheet with full metadata, first login, and rename/terminate actions',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: _sampleSessions(),
            initialTTLDays: 180,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('MacBook Pro 16-inch M3 Max Workstation'));
      await tester.pumpAndSettle();

      // Structured metadata rows inside details sheet
      expect(find.text('Клиентское приложение'), findsOneWidget);
      expect(find.text('Theaver Desktop v2.4.0'), findsOneWidget);
      expect(find.text('Система'), findsOneWidget);
      expect(find.text('macOS 15.2'), findsOneWidget);
      expect(find.text('Местоположение'), findsOneWidget);
      expect(find.text('Санкт-Петербург, Россия'), findsOneWidget);
      expect(find.text('IP-адрес'), findsOneWidget);
      expect(find.text('203.0.113.42'), findsOneWidget);
      expect(find.text('Последняя активность'), findsOneWidget);
      expect(find.text('Первый вход'), findsOneWidget);
      expect(find.text('03.10.2026, 09:15'), findsOneWidget);

      // Action buttons inside sheet
      expect(find.text('Переименовать устройство'), findsOneWidget);
      expect(find.text('Завершить сессию'), findsOneWidget);

      // Tapping Rename opens the unified rename sheet with TheavInlineTextField
      await tester.tap(find.text('Переименовать устройство'));
      await tester.pumpAndSettle();

      expect(find.byType(TheavInlineTextField), findsOneWidget);
      expect(find.text('Сохранить'), findsOneWidget);
    });

    testWidgets(
        'Long-press and desktop right-click open TheavContextMenu with appropriate device actions',
        (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: _sampleSessions(),
            initialTTLDays: 180,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      // 1. Long-press on another device opens context menu with Rename, Copy IP, and Terminate
      await tester.longPress(find.text('MacBook Pro 16-inch M3 Max Workstation'));
      await tester.pumpAndSettle();

      expect(find.text('Переименовать устройство'), findsOneWidget);
      expect(find.text('Скопировать IP'), findsOneWidget);
      expect(find.text('Завершить сессию'), findsOneWidget);

      // Dismiss menu by tapping outside
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 2. Desktop right-click on current device opens context menu WITHOUT Terminate
      final currentCenter = tester.getCenter(
        find.text('Samsung Galaxy S24 Ultra Enterprise Edition'),
      );
      final gesture = await tester.startGesture(
        currentCenter,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Переименовать устройство'), findsOneWidget);
      expect(find.text('Скопировать IP'), findsOneWidget);
      expect(find.text('Завершить сессию'), findsNothing);
    });

    testWidgets(
        'Renders cleanly at 320px width and 1.3x text scale without RenderFlex overflow',
        (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: _sampleSessions(),
            initialTTLDays: 90,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
          textScale: 1.3,
          brightness: Brightness.light,
        ),
      );
      await tester.pumpAndSettle();

      final err = tester.takeException();
      expect(err, isNull, reason: err?.toString());
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
    });
  });

  group('Devices Localization Parity (All 10 Locales)', () {
    const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
    const requiredKeys = [
      'devices_link_section',
      'devices_system',
      'devices_location',
      'devices_ip_address',
      'devices_last_active',
      'devices_first_login',
      'devices_copy_ip',
      'devices_ip_copied',
      'devices_paste_code',
    ];

    for (final loc in locales) {
      test('Locale $loc.json contains all redesigned devices keys with clean casing', () {
        final data = jsonDecode(
          File('assets/l10n/$loc.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        for (final key in requiredKeys) {
          expect(data[key], isA<String>(), reason: '$loc missing $key');
          expect((data[key] as String).trim(), isNotEmpty);
        }
        // Verify Latin/Cyrillic locales are no longer shouting in ALL CAPS
        if (loc != 'ja' && loc != 'ko' && loc != 'zh') {
          final section = data['devices_link_section'] as String;
          expect(
            section,
            isNot(equals(section.toUpperCase())),
            reason: '$loc devices_link_section should not be ALL CAPS',
          );
        }
      });
    }
  });
}
