import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/devices_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/auth_service.dart';

class _DevicesTestL10n extends AppLocalizations {
  _DevicesTestL10n(super.locale);

  static const Map<String, String> _values = {
    'devices_active_now': 'Active now',
    'devices_client_app_label': 'Client app',
    'devices_custom_client_badge': 'Third-party',
    'devices_rename_title': 'Rename device',
    'devices_terminate': 'Terminate session',
  };

  @override
  String translate(String key, [Map<String, String>? params]) {
    return _values[key] ?? key;
  }
}

class _DevicesTestL10nDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _DevicesTestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _DevicesTestL10n(locale);

  @override
  bool shouldReload(_DevicesTestL10nDelegate old) => false;
}

void main() {
  test('AuthService.platformSystemApiId maps each DeviceType consistently', () {
    expect(AuthService.platformSystemApiId(DeviceType.android), 1);
    expect(AuthService.platformSystemApiId(DeviceType.ios), 2);
    expect(AuthService.platformSystemApiId(DeviceType.windows), 3);
    expect(AuthService.platformSystemApiId(DeviceType.macos), 4);
    expect(AuthService.platformSystemApiId(DeviceType.linux), 5);
    expect(AuthService.platformSystemApiId(DeviceType.web), 6);
    expect(AuthService.platformSystemApiId(DeviceType.unknown), 6);
  });

  test('DeviceSession serializes and restores custom client attribution', () {
    final now = DateTime.utc(2026, 11, 28, 12, 0);
    final created = DateTime.utc(2026, 10, 15, 8, 30);
    final custom = DeviceSession(
      id: 's1',
      deviceId: 'dev_custom',
      userId: '42',
      deviceName: 'Arch Workstation',
      deviceType: DeviceType.linux,
      os: 'Linux',
      osVersion: '6.12',
      lastActive: now,
      createdAt: created,
      isCurrent: false,
      apiId: 100042,
      clientAppName: 'Aurora Client',
      isOfficialClient: false,
    );

    final decoded = DeviceSession.fromJson(custom.toJson());
    expect(decoded.apiId, 100042);
    expect(decoded.clientAppName, 'Aurora Client');
    expect(decoded.isOfficialClient, isFalse);
    expect(decoded.createdAt, created);

    final updated = decoded.copyWith(
      clientAppName: 'Theaver for Linux',
      isOfficialClient: true,
    );
    expect(updated.clientAppName, 'Theaver for Linux');
    expect(updated.isOfficialClient, isTrue);
    expect(updated.createdAt, created);

    final legacyJson = Map<String, dynamic>.from(custom.toJson())
      ..remove('apiId')
      ..remove('clientAppName')
      ..remove('isOfficialClient')
      ..remove('createdAt');
    final legacy = DeviceSession.fromJson(legacyJson);
    expect(legacy.apiId, isNull);
    expect(legacy.clientAppName, isNull);
    expect(legacy.isOfficialClient, isTrue);
    expect(legacy.createdAt, isNull);
  });

  testWidgets('DeviceSessionTile shows custom client name and badge cleanly', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 28, 12, 0);
    final customSession = DeviceSession(
      id: 's_custom',
      deviceId: 'dev_aurora',
      userId: '42',
      deviceName: 'Fedora Laptop',
      deviceType: DeviceType.linux,
      os: 'Linux',
      osVersion: '6.11',
      lastActive: now,
      isCurrent: false,
      apiId: 100007,
      clientAppName: 'Aurora Client',
      isOfficialClient: false,
    );
    final officialSession = DeviceSession(
      id: 's_official',
      deviceId: 'dev_official',
      userId: '42',
      deviceName: 'Pixel 9 Pro',
      deviceType: DeviceType.android,
      os: 'Android',
      osVersion: '15',
      lastActive: now,
      isCurrent: true,
      apiId: 1,
      clientAppName: 'Theaver for Android',
      isOfficialClient: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [_DevicesTestL10nDelegate()],
        home: Scaffold(
          body: Column(
            children: [
              DeviceSessionTile(
                session: customSession,
                isCurrent: false,
                lastActiveLabel: '2 min ago',
                onRename: () {},
                onLogout: () {},
              ),
              DeviceSessionTile(
                session: officialSession,
                isCurrent: true,
                lastActiveLabel: 'Just now',
                onRename: () {},
                onLogout: null,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fedora Laptop'), findsOneWidget);
    expect(find.text('Aurora Client • Linux 6.11'), findsOneWidget);
    expect(find.text('Third-party'), findsOneWidget);
    expect(find.text('Pixel 9 Pro'), findsOneWidget);
    expect(find.text('Theaver for Android • Android 15'), findsOneWidget);
    expect(find.text('Active now'), findsOneWidget);
  });
}
