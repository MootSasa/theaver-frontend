import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/models/app_icon_variant.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/app_icon_service.dart';
import 'package:theaver/services/mini_app_js_bridge.dart';
import 'package:theaver/services/theav_theme_service.dart';
import 'package:theaver/theme/app_icon_theme_presets.dart';
import 'package:theaver/theme/theme_provider.dart';

void main() {
  group('TheavTheme Model & Packaging Tests', () {
    test('FourCornerGradient JSON serialization roundtrip', () {
      final gradient = FourCornerGradient.defaultSunset;
      final json = gradient.toJson();

      expect(json['topLeft'], '#7B1FA2');
      expect(json['topRight'], '#FF7043');
      expect(json['bottomLeft'], '#E91E63');
      expect(json['bottomRight'], '#FFD54F');

      final reconstructed = FourCornerGradient.fromJson(json);
      expect(reconstructed.topLeft.toARGB32(), gradient.topLeft.toARGB32());
      expect(reconstructed.topRight.toARGB32(), gradient.topRight.toARGB32());
      expect(reconstructed.bottomLeft.toARGB32(), gradient.bottomLeft.toARGB32());
      expect(reconstructed.bottomRight.toARGB32(), gradient.bottomRight.toARGB32());
    });

    test('TheavTheme JSON serialization roundtrip', () {
      const original = TheavTheme(
        id: 'test_theme_1',
        name: 'Space Neon',
        author: 'Tester',
        isDark: true,
        bubbleRadius: 18.0,
        palette: TheavPalette(
          primary: Color(0xFF0088CC),
          onPrimary: Colors.white,
          background: Color(0xFF14181E),
          surface: Color(0xFF2C2C2E),
          onSurface: Colors.white,
          appBarBackground: Color(0xFF14181E),
          appBarForeground: Colors.white,
          chatBubbleOutgoing: Color(0xFF0088CC),
          chatBubbleOutgoingText: Colors.white,
          chatBubbleOutgoingSubtext: Color(0xB3FFFFFF),
          chatBubbleIncoming: Color(0xFF2C2C2E),
          chatBubbleIncomingText: Colors.white,
          chatBubbleIncomingSubtext: Color(0xFF8E8E93),
          chatDateBadge: Color(0x66000000),
          chatDateBadgeText: Colors.white,
        ),
        wallpaper: TheavWallpaper(
          type: 'pattern',
          patternName: 'space',
          backgroundColor: Color(0xFF14181E),
          patternColor: Color(0xFF5CB8E6),
          patternOpacity: 0.18,
          motionEnabled: true,
        ),
      );

      final json = original.toJson();
      final fromJson = TheavTheme.fromJson(json);

      expect(fromJson.id, original.id);
      expect(fromJson.name, original.name);
      expect(fromJson.author, original.author);
      expect(fromJson.isDark, original.isDark);
      expect(fromJson.bubbleRadius, original.bubbleRadius);
      expect(fromJson.palette.primary.toARGB32(), original.palette.primary.toARGB32());
      expect(fromJson.wallpaper.type, original.wallpaper.type);
      expect(fromJson.wallpaper.patternName, 'space');
      expect(fromJson.wallpaper.motionEnabled, true);
    });

    test('TheavWallpaper image & imageUrl serialization roundtrip', () {
      const wallpaper = TheavWallpaper(
        type: 'image',
        imagePath: '/local/test/path.png',
        imageUrl: 'https://storage.theaver.app/wallpapers/user1/test.png',
        blurRadius: 10.0,
        dimming: 0.3,
      );

      final json = wallpaper.toJson();
      expect(json['type'], 'image');
      expect(json['imagePath'], '/local/test/path.png');
      expect(json['imageUrl'], 'https://storage.theaver.app/wallpapers/user1/test.png');
      expect(json['blurRadius'], 10.0);
      expect(json['dimming'], 0.3);

      final fromJson = TheavWallpaper.fromJson(json);
      expect(fromJson.type, 'image');
      expect(fromJson.imagePath, '/local/test/path.png');
      expect(fromJson.imageUrl, 'https://storage.theaver.app/wallpapers/user1/test.png');
      expect(fromJson.blurRadius, 10.0);
      expect(fromJson.dimming, 0.3);
      expect(fromJson.hasImage, true);
    });

    test('TheavWallpaper copyWith clearImageUrl', () {
      const wallpaper = TheavWallpaper(
        type: 'image',
        imagePath: '/old/path.png',
        imageUrl: 'https://storage.theaver.app/wallpapers/old.png',
      );

      final updated = wallpaper.copyWith(
        imagePath: '/new/path.png',
        clearImageUrl: true,
      );

      expect(updated.imagePath, '/new/path.png');
      expect(updated.imageUrl, isNull);
    });

    test('TheavWallpaper copyWith clearFourCornerGradient', () {
      final wallpaper = TheavWallpaper(
        type: 'color',
        fourCornerGradient: FourCornerGradient.defaultSunset,
      );
      expect(wallpaper.fourCornerGradient, isNotNull);

      final cleared = wallpaper.copyWith(
        type: 'image',
        clearFourCornerGradient: true,
      );
      expect(cleared.fourCornerGradient, isNull);
      expect(cleared.type, 'image');
    });

    test('TheavTheme ZIP packaging roundtrip', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final service = TheavThemeService();
      final theme = TheavThemeService.builtInThemes[0];

      // Export to ZIP
      final zipBytes = await service.exportThemePackage(theme);
      expect(zipBytes.isNotEmpty, true);

      // Import from ZIP
      final imported = await service.importThemePackage(zipBytes);
      expect(imported.name, theme.name);
      expect(imported.isDark, theme.isDark);
      expect(imported.palette.primary.toARGB32(), theme.palette.primary.toARGB32());
      expect(imported.wallpaper.type, theme.wallpaper.type);
      expect(imported.wallpaper.patternName, theme.wallpaper.patternName);
    });

    test('TheavTheme ZIP packaging preserves Cyrillic and emoji theme names', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final service = TheavThemeService();
      final theme = TheavThemeService.builtInThemes[0].copyWith(
        id: 'cyrillic_theme_test',
        name: 'Моя русская тема 🌸 №1',
      );

      final zipBytes = await service.exportThemePackage(theme);
      final imported = await service.importThemePackage(zipBytes);
      expect(imported.name, 'Моя русская тема 🌸 №1');
    });

    test('TheavTheme importThemePackage uses defaultName fallback if manifest name is empty', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final service = TheavThemeService();
      final theme = TheavThemeService.builtInThemes[0].copyWith(
        id: 'empty_name_theme',
        name: '   ',
      );

      final zipBytes = await service.exportThemePackage(theme);
      final imported = await service.importThemePackage(zipBytes, defaultName: 'Импортированная тема');
      expect(imported.name, 'Импортированная тема');
    });

    test('TheavTheme.fromJson handles missing fields with safe defaults', () {
      final minimalJson = <String, dynamic>{};
      final theme = TheavTheme.fromJson(minimalJson);

      expect(theme.name, 'Custom Theme');
      expect(theme.author, 'Theaver User');
      expect(theme.isDark, false);
      expect(theme.bubbleRadius, 16.0);
      expect(theme.palette.primary, const Color(0xFF0088CC));
      expect(theme.palette.background, const Color(0xFFFFFFFF));
      expect(theme.palette.error, const Color(0xFFEF5350));
      expect(theme.wallpaper.type, 'pattern');
      expect(theme.wallpaper.backgroundColor, const Color(0xFFEAF2F8));
    });

    test('TheavTheme.fromJson ignores extra unknown fields without errors', () {
      final jsonWithExtras = <String, dynamic>{
        'name': 'Future Theme',
        'extraFutureSetting': true,
        'someRandomList': [1, 2, 3],
        'palette': {
          'primary': '#FF0000',
          'nonExistentColorKey': '#123456',
          'futureGradientMode': 'mesh',
        },
        'wallpaper': {
          'type': 'pattern',
          'extraWallpaperParam': 42,
        },
      };

      final theme = TheavTheme.fromJson(jsonWithExtras);
      expect(theme.name, 'Future Theme');
      expect(theme.palette.primary, const Color(0xFFFF0000));
      expect(theme.wallpaper.type, 'pattern');
    });

    test('TheavColorUtils handles invalid hex strings gracefully', () {
      expect(TheavColorUtils.fromHex('not-a-hex'), const Color(0xFF0088CC));
      expect(TheavColorUtils.fromHex(''), const Color(0xFF0088CC));
      expect(TheavColorUtils.fromHex('#XYZ123'), const Color(0xFF0088CC));
    });
  });

  group('TheavThemeService Filename Sanitization Tests', () {
    test('Preserves Cyrillic characters in filename', () {
      expect(TheavThemeService.sanitizeFileName('Моя новая тема'), equals('Моя новая тема'));
      expect(TheavThemeService.sanitizeFileName('Тема для лета 2026'), equals('Тема для лета 2026'));
    });

    test('Preserves emojis, symbols, and punctuation in filename', () {
      expect(TheavThemeService.sanitizeFileName('🌸 Sakura Bloom (Dark) #1!'), equals('🌸 Sakura Bloom (Dark) #1!'));
    });

    test('Replaces filesystem-illegal characters safely', () {
      expect(TheavThemeService.sanitizeFileName('Theme:Sub/Name*With?Invalid"Chars|<>'), equals('Theme_Sub_Name_With_Invalid_Chars___'));
    });

    test('Removes trailing spaces and dots', () {
      expect(TheavThemeService.sanitizeFileName('My Theme . . '), equals('My Theme'));
    });

    test('Falls back to default name when all characters are illegal or empty', () {
      expect(TheavThemeService.sanitizeFileName(''), equals('theme'));
      expect(TheavThemeService.sanitizeFileName('   '), equals('theme'));
      expect(TheavThemeService.sanitizeFileName('///:::***???'), equals('theme'));
      expect(TheavThemeService.sanitizeFileName('///', fallback: 'custom_fallback'), equals('custom_fallback'));
    });
  });

  group('TheavThemeService Multi-Account Isolation Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Each account maintains isolated active themes without leaking', () async {
      SharedPreferences.setMockInitialValues({});
      final service = TheavThemeService();

      // Account 1: Switch and set Arctic Frost (Light)
      await service.switchUser('user_A', force: true);
      expect(service.currentUserId, equals('user_A'));
      final arcticFrost = TheavThemeService.builtInThemes.firstWhere((t) => t.id == 'arctic_frost');
      await service.setActiveTheme(arcticFrost);
      expect(service.activeLightThemeId, equals('arctic_frost'));

      // Save a custom theme for Account 1
      final customA = arcticFrost.copyWith(
        id: 'custom_user_a_theme',
        name: 'Тема Пользователя А',
        isBuiltIn: false,
      );
      await service.saveTheme(customA, saveToCloud: false);
      expect(service.customThemes.any((t) => t.id == 'custom_user_a_theme'), isTrue);

      // Account 2: Switch to user_B
      await service.switchUser('user_B', force: true);
      expect(service.currentUserId, equals('user_B'));
      // user_B must have fresh defaults, NOT user_A's theme or custom themes
      expect(service.activeLightThemeId, equals(TheavThemeService.iconAdaptiveLightId));
      expect(service.customThemes.any((t) => t.id == 'custom_user_a_theme'), isFalse);

      // Set Emerald Nature for Account 2
      final emeraldNature = TheavThemeService.builtInThemes.firstWhere((t) => t.id == 'emerald_nature');
      await service.setActiveTheme(emeraldNature);
      expect(service.activeLightThemeId, equals('emerald_nature'));

      // Switch back to Account 1: must still have Arctic Frost and its custom theme
      await service.switchUser('user_A', force: true);
      expect(service.activeLightThemeId, equals('arctic_frost'));
      expect(service.customThemes.any((t) => t.id == 'custom_user_a_theme'), isTrue);

      // Switch back to Account 2: must still have Emerald Nature
      await service.switchUser('user_B', force: true);
      expect(service.activeLightThemeId, equals('emerald_nature'));
      expect(service.customThemes.any((t) => t.id == 'custom_user_a_theme'), isFalse);
    });

    test('Legacy device keys migrate seamlessly to the first user', () async {
      SharedPreferences.setMockInitialValues({
        'device_active_light_theme_id': 'warm_romance',
      });
      final service = TheavThemeService();

      // First user logs in -> legacy keys migrated
      await service.switchUser('migrated_user', force: true);
      expect(service.activeLightThemeId, equals('warm_romance'));

      // Second user logs in -> starts fresh with default, not legacy
      await service.switchUser('second_user', force: true);
      expect(service.activeLightThemeId, equals(TheavThemeService.iconAdaptiveLightId));
    });

    test('ThemeProvider isolates themeMode across accounts', () async {
      SharedPreferences.setMockInitialValues({
        'user_user_A_theme_mode': ThemeMode.dark.index,
        'user_user_B_theme_mode': ThemeMode.light.index,
      });

      final accountManager = AccountManager();
      await accountManager.init();

      // Ensure Account A exists and is active
      if (accountManager.hasAccount('user_A')) {
        await accountManager.removeAccount('user_A');
      }
      if (accountManager.hasAccount('user_B')) {
        await accountManager.removeAccount('user_B');
      }

      await accountManager.addAccount(Account(
        userId: 'user_A',
        token: 'token_A',
        username: 'userA',
        displayName: 'User A',
        lastLogin: DateTime.now(),
      ));

      await accountManager.addAccount(Account(
        userId: 'user_B',
        token: 'token_B',
        username: 'userB',
        displayName: 'User B',
        lastLogin: DateTime.now(),
      ));

      await accountManager.setCurrentAccount('user_A');
      final provider = ThemeProvider();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(provider.themeMode, equals(ThemeMode.dark));

      // Switch to User B in AccountManager
      await accountManager.setCurrentAccount('user_B');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(provider.themeMode, equals(ThemeMode.light));

      // Change User B mode to system
      await provider.setToSystem();
      expect(provider.themeMode, equals(ThemeMode.system));

      // Switch back to User A
      await accountManager.setCurrentAccount('user_A');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(provider.themeMode, equals(ThemeMode.dark));
    });
  });

  group('Public Theme Sharing & Link Extraction Tests', () {
    test('extractThemeCode successfully extracts valid theaver.app/addtheme codes', () {
      expect(TheavThemeService.extractThemeCode('https://theaver.app/addtheme/cKQjOAcSGnlLUJMb'), equals('cKQjOAcSGnlLUJMb'));
      expect(TheavThemeService.extractThemeCode('http://theaver.app/addtheme/1234567890abcdef'), equals('1234567890abcdef'));
      expect(TheavThemeService.extractThemeCode('theaver.app/addtheme/AbCdEf123456'), equals('AbCdEf123456'));
      expect(TheavThemeService.extractThemeCode('Check out this theme: https://theaver.app/addtheme/themeCode123 and let me know!'), equals('themeCode123'));
      expect(TheavThemeService.extractThemeCode('theaver://addtheme/customCode789'), equals('customCode789'));
    });

    test('extractThemeCode returns null for non-theaver or non-theme URLs', () {
      expect(TheavThemeService.extractThemeCode('https://t.me/addtheme/cKQjOAcSGnlLUJMb'), isNull);
      expect(TheavThemeService.extractThemeCode('https://theaver.app/u/123'), isNull);
      expect(TheavThemeService.extractThemeCode('https://example.com/addtheme/abc'), isNull);
      expect(TheavThemeService.extractThemeCode('Just a random message without links'), isNull);
    });
  });

  group('Built-in Light & Dark Theme Symmetry Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('All 10 built-in theme families provide both Light and Dark counterparts', () {
      expect(TheavThemeService.builtInThemes.length, 20);
      expect(TheavThemeService.builtInThemes[0].id, 'theaver_classic');
      expect(TheavThemeService.builtInThemes[1].id, 'dark_slate');
      expect(TheavThemeService.builtInThemes[2].id, TheavThemeService.iconAdaptiveLightId);
      expect(TheavThemeService.builtInThemes[3].id, TheavThemeService.iconAdaptiveDarkId);

      final lightThemes = TheavThemeService.builtInThemesForBrightness(false);
      final darkThemes = TheavThemeService.builtInThemesForBrightness(true);
      expect(lightThemes.length, 10);
      expect(darkThemes.length, 10);
      expect(lightThemes.first.id, TheavThemeService.iconAdaptiveLightId);
      expect(darkThemes.first.id, TheavThemeService.iconAdaptiveDarkId);
      expect(lightThemes.every((t) => !t.isDark && t.isBuiltIn), isTrue);
      expect(darkThemes.every((t) => t.isDark && t.isBuiltIn), isTrue);

      for (final builtIn in TheavThemeService.builtInThemes) {
        final counterpart = TheavThemeService.getBuiltInCounterpart(builtIn.id);
        expect(
          counterpart,
          isNotNull,
          reason: '${builtIn.id} must have a symmetric counterpart',
        );
        expect(counterpart!.isDark, isNot(builtIn.isDark));
        expect(
          TheavThemeService.getBuiltInCounterpart(counterpart.id)?.id,
          builtIn.id,
        );
      }

      for (int i = 0; i < lightThemes.length; i++) {
        expect(
          TheavThemeService.getBuiltInCounterpart(lightThemes[i].id)?.id,
          darkThemes[i].id,
        );
      }
    });

    test('ThemeProvider syncs counterpart theme while preserving System mode when requested', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = ThemeProvider();
      addTearDown(provider.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(provider.themeMode, ThemeMode.system);
      final emeraldLight = TheavThemeService.builtInThemes
          .firstWhere((t) => t.id == 'emerald_nature');

      await provider.setActiveTheme(
        emeraldLight,
        syncCounterpart: true,
        preserveSystemMode: true,
      );

      expect(provider.activeLightTheme.id, 'emerald_nature');
      expect(provider.activeDarkTheme.id, 'emerald_nature_dark');
      expect(provider.themeMode, ThemeMode.system);
    });
  });

  group('Icon-Adaptive Theme Presets & Sync Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AppIconService.instance.resetForTesting();
      AppIconService.instance.debugPlatformOverride = TargetPlatform.fuchsia;
    });

    tearDown(() {
      AppIconService.instance.resetForTesting();
    });

    test('All 20 AppIconVariants produce 40 valid opaque Light/Dark MiniApp palettes', () {
      expect(AppIconVariant.all.length, 20);
      for (final variant in AppIconVariant.all) {
        for (final isDark in [false, true]) {
          final theme = AppIconThemePresets.forIcon(variant.id, isDark: isDark);
          expect(theme.isDark, isDark);
          expect(
            theme.id,
            isDark
                ? AppIconThemePresets.iconAdaptiveDarkId
                : AppIconThemePresets.iconAdaptiveLightId,
          );
          expect(theme.palette.background.a, 1.0);
          expect(theme.palette.surface.a, 1.0);

          final colors = MiniAppJsBridge.resolveThemeColors(theme.toThemeData());
          expect(
            colors.dockBg.toARGB32(),
            isNot(equals(colors.bodyBg.toARGB32())),
            reason: '${variant.id} (isDark=$isDark) dockBg must differ from bodyBg',
          );
          expect(
            colors.dockBg.toARGB32(),
            isNot(equals(colors.headerBg.toARGB32())),
            reason: '${variant.id} (isDark=$isDark) dockBg must differ from headerBg',
          );
        }
      }
    });

    test('Applying an icon updates icon_adaptive palettes live without touching static themes', () async {
      final service = TheavThemeService();
      await service.switchUser('icon_sync_user', force: true);

      expect(service.activeLightThemeId, TheavThemeService.iconAdaptiveLightId);
      expect(service.activeDarkThemeId, TheavThemeService.iconAdaptiveDarkId);

      await AppIconService.instance.applyIcon('pixel_crt');
      final expectedLight = AppIconThemePresets.forIcon('pixel_crt', isDark: false);
      final expectedDark = AppIconThemePresets.forIcon('pixel_crt', isDark: true);

      expect(
        service.activeLightTheme.palette.primary.toARGB32(),
        expectedLight.palette.primary.toARGB32(),
      );
      expect(
        service.activeDarkTheme.palette.primary.toARGB32(),
        expectedDark.palette.primary.toARGB32(),
      );

      // Selecting a static built-in theme opts out of live icon tracking.
      final emerald = TheavThemeService.builtInThemes
          .firstWhere((t) => t.id == 'emerald_nature');
      await service.setActiveTheme(emerald);
      await AppIconService.instance.applyIcon('gta6_vice');

      expect(service.activeLightThemeId, 'emerald_nature');
      expect(
        service.activeLightTheme.palette.primary.toARGB32(),
        emerald.palette.primary.toARGB32(),
      );
    });

    test('ThemeProvider.setSyncWithAppIcon(false) locks current colors and true restores live sync', () async {
      await TheavThemeService().switchUser('provider_sync_user', force: true);
      final provider = ThemeProvider();
      addTearDown(provider.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(provider.isSyncWithAppIcon, isTrue);
      await AppIconService.instance.applyIcon('honey_comb');
      final honeyPrimary =
          AppIconThemePresets.forIcon('honey_comb', isDark: false)
              .palette
              .primary
              .toARGB32();
      expect(provider.activeLightTheme.palette.primary.toARGB32(), honeyPrimary);

      await provider.setSyncWithAppIcon(false);
      expect(provider.isSyncWithAppIcon, isFalse);
      expect(provider.activeLightTheme.isBuiltIn, isFalse);
      expect(provider.activeLightTheme.palette.primary.toARGB32(), honeyPrimary);

      // Subsequent icon changes must leave the locked theme colors untouched.
      await AppIconService.instance.applyIcon('pixel_crt');
      expect(provider.activeLightTheme.palette.primary.toARGB32(), honeyPrimary);

      // Re-enabling sync immediately adopts the active icon's palette again.
      await provider.setSyncWithAppIcon(true);
      expect(provider.isSyncWithAppIcon, isTrue);
      expect(
        provider.activeLightTheme.id,
        TheavThemeService.iconAdaptiveLightId,
      );
      expect(
        provider.activeLightTheme.palette.primary.toARGB32(),
        AppIconThemePresets.forIcon('pixel_crt', isDark: false)
            .palette
            .primary
            .toARGB32(),
      );
    });
  });

  group('TheavThemeService R32 Pre-Notify, Hydration & Token Isolation Tests', () {
    Account makeAccount(String userId, String token) => Account(
          userId: userId,
          token: token,
          username: 'user_$userId',
          displayName: 'User $userId',
          lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
        );

    http.Response jsonResp(Map<String, dynamic> body, [int statusCode = 200]) =>
        http.Response.bytes(
          utf8.encode(jsonEncode(body)),
          statusCode,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );

    Future<void> settleAsync() async {
      for (int i = 0; i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final accountManager = AccountManager();
      await accountManager.init();
      await accountManager.clearAll();
      await TheavThemeService().switchUser(null, force: true, syncCloud: false);
    });

    tearDown(() async {
      final accountManager = AccountManager();
      await accountManager.clearAll();
      await TheavThemeService().switchUser(null, force: true, syncCloud: false);
    });

    test(
      'pre-notify switchUser aborts cleanly without migrating legacy keys, mutating themes, notifying listeners, or calling cloud sync',
      () async {
        SharedPreferences.setMockInitialValues({
          'device_active_light_theme_id': 'warm_romance',
          'user_user_B_active_light_theme_id': 'emerald_nature',
        });
        final accountManager = AccountManager();
        await accountManager.init();
        await accountManager.clearAll();
        await accountManager.addAccount(makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_B');

        final service = TheavThemeService();
        await service.switchUser('user_B', force: true, syncCloud: false);
        expect(service.activeLightThemeId, equals('emerald_nature'));

        // Move AccountManager to user_A without switching TheavThemeService yet.
        await service.runWithoutAccountListener(
          () => accountManager.setCurrentAccount('user_A'),
        );
        expect(accountManager.currentAccount?.userId, equals('user_A'));
        expect(service.activeLightThemeId, equals('emerald_nature'));

        final requests = <({String method, String path, String? auth})>[];
        final mockClient = MockClient((req) async {
          requests.add((
            method: req.method,
            path: req.url.path,
            auth: req.headers['Authorization'],
          ));
          return jsonResp({'success': true, 'themes': []});
        });

        var notifications = 0;
        void onThemeChange() => notifications++;
        service.addListener(onThemeChange);
        addTearDown(() => service.removeListener(onThemeChange));

        await http.runWithClient(() async {
          // Start switchUser('user_A') — suspends on await SharedPreferences.getInstance()
          // with _accountUidAtSwitch == 'user_A'.
          final staleSwitchA = service.switchUser(
            'user_A',
            force: true,
            syncCloud: true,
          );

          // Immediately enter pre-notify switch to user_B without bumping _switchEpoch
          // before switchUser('user_A') resumes.
          final switchToB = service.runWithoutAccountListener(
            () => accountManager.setCurrentAccount('user_B'),
          );
          expect(accountManager.currentAccount?.userId, equals('user_B'));
          expect(service.currentUserId, equals('user_A'));

          await Future.wait([staleSwitchA, switchToB]);
          await settleAsync();

          expect(notifications, equals(0));
          expect(service.activeLightThemeId, equals('emerald_nature'));
          expect(requests, isEmpty);

          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('user_user_A_active_light_theme_id'), isNull);
          expect(prefs.getBool('device_themes_legacy_migrated'), isNull);
        }, () => mockClient);
      },
    );

    test(
      'late AccountManager hydration syncs _accountUidAtSwitch so subsequent pre-notify logout blocks stale writes and cloud sync',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_user_A_active_light_theme_id': 'arctic_frost',
        });
        final accountManager = AccountManager();
        await accountManager.init();
        await accountManager.clearAll();

        final service = TheavThemeService();
        await service.init();

        // Simulate startup where TheavThemeService switches to user_A BEFORE
        // AccountManager has hydrated currentAccount (so _accountUidAtSwitch is null).
        await service.switchUser('user_A', force: true, syncCloud: false);
        expect(service.currentUserId, equals('user_A'));
        expect(accountManager.currentAccount, isNull);
        expect(service.activeLightThemeId, equals('arctic_frost'));

        // Late AccountManager hydration for the same user_A must bind _accountUidAtSwitch.
        await accountManager.addAccount(makeAccount('user_A', 'token_A'));
        await settleAsync();
        expect(accountManager.currentAccount?.userId, equals('user_A'));
        expect(service.currentUserId, equals('user_A'));

        final requests = <({String method, String path, String? auth})>[];
        final mockClient = MockClient((req) async {
          requests.add((
            method: req.method,
            path: req.url.path,
            auth: req.headers['Authorization'],
          ));
          return jsonResp({'success': true, 'themes': []});
        });

        final emerald = TheavThemeService.builtInThemes
            .firstWhere((t) => t.id == 'emerald_nature');
        final staleCustom = emerald.copyWith(
          id: 'stale_pre_notify_logout_theme',
          name: 'Stale Logout Theme',
          isBuiltIn: false,
        );

        await http.runWithClient(() async {
          // Enter pre-notify logout window: AccountManager.currentAccount is null
          // while TheavThemeService._currentUserId is still 'user_A'.
          final logoutFuture = accountManager.clearCurrentAccount();
          expect(accountManager.currentAccount, isNull);
          expect(service.currentUserId, equals('user_A'));

          final staleSetActive = service.setActiveTheme(emerald);
          final staleSave = service.saveTheme(staleCustom, saveToCloud: true);
          final staleDelete = service.deleteTheme('arctic_frost');
          final staleSync = service.syncCloudThemes();

          await Future.wait([
            logoutFuture,
            staleSetActive,
            staleSave,
            staleDelete,
            staleSync,
          ]);
          await settleAsync();

          expect(await staleSave, isFalse);
          expect(requests, isEmpty);
          expect(service.currentUserId, isNull);

          final prefs = await SharedPreferences.getInstance();
          expect(
            prefs.getString('user_user_A_active_light_theme_id'),
            equals('arctic_frost'),
          );
          expect(
            prefs.getString('user_user_A_cached_custom_themes'),
            isNull,
          );
        }, () => mockClient);
      },
    );

    test(
      'unscoped targetUid == null never falls back to AccountManager currentAccount token for cloud sync, save, wallpaper upload, or delete',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('theme_r32_test_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final localWpFile = File('${tempDir.path}/wp.png')
          ..writeAsBytesSync([137, 80, 78, 71]);

        final accountManager = AccountManager();
        await accountManager.init();
        await accountManager.clearAll();
        await accountManager.addAccount(makeAccount('user_A', 'token_A'));

        final service = TheavThemeService();
        // Force unscoped (null) user while AccountManager().currentAccount is user_A.
        await service.switchUser(null, force: true, syncCloud: false);
        expect(service.currentUserId, isNull);
        expect(accountManager.currentAccount?.userId, equals('user_A'));

        final requests = <({String method, String path, String? auth})>[];
        final mockClient = MockClient.streaming((req, _) async {
          requests.add((
            method: req.method,
            path: req.url.path,
            auth: req.headers['Authorization'],
          ));
          final resp = jsonResp({
            'success': true,
            'wallpaper_url': 'https://cdn.example/leaked.png',
            'themes': [
              {
                'theme_id': 'cloud_a_theme',
                'name': 'Account A Cloud Theme',
                'is_dark': false,
                'theme_data': TheavThemeService.builtInThemes.first.toJson(),
              },
            ],
          });
          return http.StreamedResponse(
            Stream.value(resp.bodyBytes),
            resp.statusCode,
            headers: resp.headers,
          );
        });

        final customWithLocalWp = TheavThemeService.builtInThemes.first.copyWith(
          id: 'unscoped_custom_theme',
          name: 'Unscoped Custom',
          isBuiltIn: false,
          wallpaper: TheavWallpaper(
            type: 'image',
            imagePath: localWpFile.path,
          ),
        );

        await http.runWithClient(() async {
          await service.syncCloudThemes();
          await service.saveTheme(customWithLocalWp, saveToCloud: true);
          await service.deleteTheme('cloud_a_theme');
          final sharedUrl = await service.sharePublicTheme(customWithLocalWp);
          await settleAsync();

          expect(sharedUrl, isNull);
          expect(requests, isEmpty);
          expect(
            service.customThemes.any((t) => t.id == 'cloud_a_theme'),
            isFalse,
          );

          final prefs = await SharedPreferences.getInstance();
          final deviceCached = prefs.getString('device_cached_custom_themes');
          expect(deviceCached, isNot(contains('cloud_a_theme')));

          // Also verify bound Account A saveTheme passes explicit token: ownerToken
          // to AuthService.uploadWallpaper and POST /api/user/themes.
          await service.switchUser('user_A', force: true, syncCloud: false);
          final savedBound = await service.saveTheme(
            customWithLocalWp.copyWith(id: 'bound_a_theme'),
            saveToCloud: true,
          );
          await settleAsync();

          expect(savedBound, isTrue);
          expect(
            requests.any(
              (r) =>
                  r.method == 'POST' &&
                  r.path.endsWith('/api/user/wallpaper') &&
                  r.auth == 'Bearer token_A',
            ),
            isTrue,
          );
          expect(
            requests.any(
              (r) =>
                  r.method == 'POST' &&
                  r.path.endsWith('/api/user/themes') &&
                  r.auth == 'Bearer token_A',
            ),
            isTrue,
          );
        }, () => mockClient);
      },
    );
  });
}


