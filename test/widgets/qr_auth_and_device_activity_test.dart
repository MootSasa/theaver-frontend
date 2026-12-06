import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/devices_screen.dart';
import 'package:theaver/screens/settings/link_device_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/qr_image_decoder.dart';
import 'package:theaver/utils/date_time_utils.dart';
import 'package:theaver/widgets/bot/mini_app_qr_scanner_sheet.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/qr/qr_login_confirm_sheet.dart';
import 'package:theaver/widgets/qr/theav_qr_scanner_view.dart';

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

Widget _wrapApp(Widget child, {required Map<String, String> l10nMap}) {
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
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, inner) =>
          TheavSkeletonThemeAdapter(child: inner ?? const SizedBox.shrink()),
      home: Scaffold(body: child),
    ),
  );
}

/// Renders a real QR code string into an RGBA pixel buffer (with quiet zone)
/// so [QrImageDecoder.decodeFromRgba] can be tested end-to-end without plugins.
({Uint8List rgba, int size}) _renderQrRgba(
  String payload, {
  int modulePx = 6,
  int quietZone = 4,
  bool inverted = false,
  bool transparentBackground = false,
}) {
  final qrCode = QrCode.fromData(
    data: payload,
    errorCorrectLevel: QrErrorCorrectLevel.M,
  );
  final qrImage = QrImage(qrCode);
  final modules = qrImage.moduleCount;
  final totalModules = modules + quietZone * 2;
  final size = totalModules * modulePx;
  final rgba = Uint8List(size * size * 4);

  for (int y = 0; y < size; y++) {
    final my = (y ~/ modulePx) - quietZone;
    for (int x = 0; x < size; x++) {
      final mx = (x ~/ modulePx) - quietZone;
      final isModule =
          mx >= 0 && mx < modules && my >= 0 && my < modules && qrImage.isDark(my, mx);
      final idx = (y * size + x) * 4;
      if (inverted) {
        final v = isModule ? 255 : 0;
        rgba[idx] = v;
        rgba[idx + 1] = v;
        rgba[idx + 2] = v;
        rgba[idx + 3] = 255;
      } else if (transparentBackground && !isModule) {
        rgba[idx] = 0;
        rgba[idx + 1] = 0;
        rgba[idx + 2] = 0;
        rgba[idx + 3] = 0;
      } else {
        final v = isModule ? 0 : 255;
        rgba[idx] = v;
        rgba[idx + 1] = v;
        rgba[idx + 2] = v;
        rgba[idx + 3] = 255;
      }
    }
  }
  return (rgba: rgba, size: size);
}

void main() {
  late Map<String, String> ruStrings;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    ruStrings = _loadRuStrings();
  });

  group('QrImageDecoder', () {
    test('decodes standard black-on-white QR login URL from RGBA buffer', () {
      const expected = 'theaver://qr-login?token=tok_real_qr_123456';
      final rendered = _renderQrRgba(expected);
      final decoded = QrImageDecoder.decodeFromRgba(
        rendered.rgba,
        rendered.size,
        rendered.size,
      );
      expect(decoded, expected);
    });

    test('decodes inverted white-on-black QR grant URL from RGBA buffer', () {
      const expected = 'theaver://qr-login?mode=grant&token=tok_grant_987654';
      final rendered = _renderQrRgba(expected, inverted: true);
      final decoded = QrImageDecoder.decodeFromRgba(
        rendered.rgba,
        rendered.size,
        rendered.size,
      );
      expect(decoded, expected);
    });

    test('decodes transparent-background PNG QR by compositing over white', () {
      const expected = 'https://theaver.app/qr-login?token=tok_alpha_42';
      final rendered = _renderQrRgba(expected, transparentBackground: true);
      final decoded = QrImageDecoder.decodeFromRgba(
        rendered.rgba,
        rendered.size,
        rendered.size,
      );
      expect(decoded, expected);
    });

    test('returns null for blank image with no QR code', () {
      final blank = Uint8List(64 * 64 * 4)..fillRange(0, 64 * 64 * 4, 255);
      expect(QrImageDecoder.decodeFromRgba(blank, 64, 64), isNull);
    });
  });

  group('TheavQrScannerView image-pick fallback', () {
    testWidgets('invokes onScanned when image picker decodes a QR payload',
        (tester) async {
      String? scanned;
      await tester.pumpWidget(
        _wrapApp(
          TheavQrScannerView(
            enableCamera: false,
            onPickImageOverride: () async =>
                'theaver://qr-login?token=picked_tok',
            onScanned: (v) => scanned = v,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('theav_qr_image_fallback_viewport')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('theav_qr_pick_image_button')));
      await tester.pumpAndSettle();

      expect(scanned, 'theaver://qr-login?token=picked_tok');
    });

    testWidgets('shows inline error when picked image contains no QR code',
        (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          TheavQrScannerView(
            enableCamera: false,
            onPickImageOverride: () async => null,
            onScanned: (_) {},
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('theav_qr_pick_image_button')));
      await tester.pumpAndSettle();

      expect(
        find.text(ruStrings['qr_scanner_not_found_in_image']!),
        findsOneWidget,
      );
    });
  });

  group('Two-step QR login preview & confirmation', () {
    testWidgets('displays target device details, 2FA notice, and confirms on tap',
        (tester) async {
      bool confirmCalled = false;
      QrLoginConfirmOutcome? outcome;

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                outcome = await confirmQrLoginWithPreview(
                  ctx,
                  rawInput: 'theaver://qr-login?token=tok_mac_1',
                  showToastOnResult: false,
                  previewFn: ({token, shortCode}) async => {
                    'success': true,
                    'mode': 'login',
                    'scope': '',
                    'device_name': 'MacBook Pro 16',
                    'device_type': 'macos',
                    'os_name': 'macOS',
                    'os_version': '15.2',
                    'app_version': '1.19.0',
                    'client_app_name': 'Theaver Desktop',
                    'is_official_client': true,
                    'city': 'Москва',
                    'country': 'Россия',
                    'ip_address': '91.108.4.1',
                    'requires_2fa': true,
                  },
                  confirmFn: ({token, shortCode}) async {
                    confirmCalled = true;
                    expect(token, 'theaver://qr-login?token=tok_mac_1');
                    return {'success': true, 'status': 'awaiting_2fa'};
                  },
                );
              },
              child: const Text('Start'),
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();

      expect(find.text('MacBook Pro 16'), findsOneWidget);
      expect(find.textContaining('macOS 15.2'), findsOneWidget);
      expect(find.textContaining('Москва, Россия'), findsOneWidget);
      expect(find.text(ruStrings['qr_confirm_2fa_notice']!), findsOneWidget);
      expect(confirmCalled, isFalse);

      final confirmBtn =
          find.byKey(const ValueKey('qr_confirm_submit_button'));
      await tester.ensureVisible(confirmBtn);
      await tester.pumpAndSettle();
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(confirmCalled, isTrue);
      expect(outcome?.confirmed, isTrue);
      expect(outcome?.awaiting2FA, isTrue);
    });

    testWidgets('shows Developer Console heading when scope=developer_portal',
        (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                await confirmQrLoginWithPreview(
                  ctx,
                  rawInput: 'ABCD-1234',
                  showToastOnResult: false,
                  previewFn: ({token, shortCode}) async => {
                    'success': true,
                    'mode': 'login',
                    'scope': 'developer_portal',
                    'device_name': 'Theaver Developer Console',
                    'device_type': 'web',
                    'requires_2fa': false,
                  },
                  confirmFn: ({token, shortCode}) async => {
                    'success': true,
                    'status': 'confirmed',
                  },
                );
              },
              child: const Text('OpenDev'),
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('OpenDev'));
      await tester.pumpAndSettle();

      expect(find.text(ruStrings['qr_confirm_dev_portal_title']!), findsOneWidget);
      expect(find.text('Theaver Developer Console'), findsOneWidget);
    });

    testWidgets('formats wrong-mode errors clearly for both flows', (tester) async {
      late String devicesErr;
      late String loginErr;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) {
              devicesErr = formatQrAuthError(
                ctx,
                {'error': 'qr_wrong_mode', 'mode': 'grant'},
                isClaimFlow: false,
              );
              loginErr = formatQrAuthError(
                ctx,
                {'error': 'qr_wrong_mode', 'mode': 'login'},
                isClaimFlow: true,
              );
              return const SizedBox.shrink();
            },
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pump();
      expect(devicesErr, ruStrings['qr_error_wrong_mode_for_devices']);
      expect(loginErr, ruStrings['qr_error_wrong_mode_for_login']);
    });
  });

  group('Per-device online status & UTC last_active', () {
    test('DateTimeUtils.parseUtcDateTime converts backend UTC RFC3339 cleanly',
        () {
      final parsed =
          DateTimeUtils.parseUtcDateTime('2026-12-06T18:30:00Z');
      expect(parsed, isNotNull);
      expect(parsed!.toUtc().hour, 18);
      expect(parsed.toUtc().minute, 30);
    });

    testWidgets(
        'DevicesScreen shows Online for active other device and exact relative time for offline device',
        (tester) async {
      final fixedNow = DateTime(2026, 12, 6, 20, 0);
      final prevNowProvider = DateTimeUtils.nowProvider;
      DateTimeUtils.nowProvider = () => fixedNow;
      addTearDown(() => DateTimeUtils.nowProvider = prevNowProvider);

      final sessions = [
        DeviceSession(
          id: '1',
          deviceId: 'dev-current',
          userId: '1',
          deviceName: 'Pixel 9 Pro',
          deviceType: DeviceType.android,
          os: 'Android',
          osVersion: '15',
          lastActive: fixedNow,
          isCurrent: true,
          isOnline: true,
          location: 'Москва, Россия',
        ),
        DeviceSession(
          id: '2',
          deviceId: 'dev-online-desktop',
          userId: '1',
          deviceName: 'MacBook Pro Active',
          deviceType: DeviceType.macos,
          os: 'macOS',
          osVersion: '15',
          lastActive: fixedNow.subtract(const Duration(minutes: 25)),
          isCurrent: false,
          isOnline: true,
          location: 'Санкт-Петербург',
        ),
        DeviceSession(
          id: '3',
          deviceId: 'dev-offline-tablet',
          userId: '1',
          deviceName: 'iPad Air Idle',
          deviceType: DeviceType.ios,
          os: 'iOS',
          osVersion: '18',
          lastActive: fixedNow.subtract(const Duration(minutes: 15)),
          isCurrent: false,
          isOnline: false,
          location: 'Казань',
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: sessions,
            initialTTLDays: 180,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      // Both current device and active other device display "В сети"
      expect(find.text(ruStrings['devices_active_now']!), findsNWidgets(2));
      // Offline device displays accurate relative time "15 мин. назад"
      expect(
        find.textContaining('15 ${ruStrings['devices_minutes_ago']}'),
        findsOneWidget,
      );
      // No RefreshIndicator and no manual refresh header button
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byTooltip(ruStrings['devices_refresh']!), findsNothing);
    });

    testWidgets(
        'tapping Link Device pushes dedicated LinkDeviceScreen instead of a bottom sheet',
        (tester) async {
      final now = DateTime(2026, 12, 6, 20, 0);
      await tester.pumpWidget(
        _wrapApp(
          DevicesScreen(
            initialSessions: [
              DeviceSession(
                id: '1',
                deviceId: 'dev-current',
                userId: '1',
                deviceName: 'Desktop',
                deviceType: DeviceType.windows,
                os: 'Windows',
                osVersion: '11',
                lastActive: now,
                isCurrent: true,
                isOnline: true,
              ),
            ],
            initialTTLDays: 180,
            skipNetworkLoad: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(ruStrings['devices_link_desktop_title']!));
      await tester.pumpAndSettle();

      expect(find.byType(LinkDeviceScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('devices_link_tab_control')),
        findsOneWidget,
      );
    });
  });

  group('MiniAppQrScannerSheet', () {
    testWidgets('submits manual QR payload cleanly via unified sheet',
        (tester) async {
      String? popped;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                popped = await showDialog<String>(
                  context: ctx,
                  builder: (_) => const Dialog(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: MiniAppQrScannerSheet(
                        hintText: 'Scan test payload',
                      ),
                    ),
                  ),
                );
              },
              child: const Text('OpenMiniAppQR'),
            ),
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('OpenMiniAppQR'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mini_app_qr_camera_viewport')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('mini_app_qr_manual_input')),
        'miniapp://payload-777',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('mini_app_qr_submit_button')));
      await tester.pumpAndSettle();

      expect(popped, 'miniapp://payload-777');
    });
  });
}
