import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/models/name_color_preset.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/archive_preferences_service.dart';
import 'package:theaver/services/peer_customization_cache.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/theav_theme_service.dart';
import 'package:theaver/services/wallpaper_provider.dart';
import 'package:theaver/services/websocket_service.dart';
import 'package:theaver/theme/theme_provider.dart';

class _RecordedHttp {
  final String method;
  final Uri url;
  final String? authHeader;
  final String body;
  final String? activeUidAtDispatch;

  const _RecordedHttp({
    required this.method,
    required this.url,
    required this.authHeader,
    required this.body,
    required this.activeUidAtDispatch,
  });
}

Account _makeAccount(String userId, String token) {
  return Account(
    userId: userId,
    token: token,
    username: 'user_$userId',
    displayName: 'User $userId',
    lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
  );
}

http.Response _jsonResp(Map<String, dynamic> body, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _settleAsync() async {
  for (int i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final accountManager = AccountManager();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await accountManager.init();
    await accountManager.clearAll();
    PeerCustomizationCache.instance.clearForTesting();
    await ArchivePreferencesService().reloadForTest(userId: null);
  });

  tearDown(() async {
    await accountManager.clearAll();
    PeerCustomizationCache.instance.clearForTesting();
    await ArchivePreferencesService().reloadForTest(userId: null);
  });

  // ===========================================================================
  // 1. WallpaperProvider (R30 #4)
  // ===========================================================================
  group('WallpaperProvider R30 cross-account isolation & lifecycle', () {
    late Directory tempDir;
    late File wpAFile;
    late File wpBFile;
    late File newWpFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wp_r30_test_');
      wpAFile = File('${tempDir.path}/wp_a.png')..writeAsStringSync('wp_a');
      wpBFile = File('${tempDir.path}/wp_b.png')..writeAsStringSync('wp_b');
      newWpFile = File('${tempDir.path}/wp_new.png')..writeAsStringSync('new');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'pre-notify switch blocks stale sync/set/remove/WS clear and never leaks Account B token or deletes Account B files',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_A_chat_wallpaper_path': wpAFile.path,
          'user_A_chat_wallpaper_url': 'https://cdn.example/wp_a.png',
          'user_B_chat_wallpaper_path': wpBFile.path,
          'user_B_chat_wallpaper_url': 'https://cdn.example/wp_b.png',
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final requests = <_RecordedHttp>[];
        late WallpaperProvider provider;

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedHttp(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              activeUidAtDispatch: provider.currentUserId,
            ),
          );
          if (req.url.path.endsWith('/api/user/appearance')) {
            if (req.headers['Authorization'] == 'Bearer token_A') {
              return _jsonResp({
                'success': true,
                'appearance': {'wallpaper_url': 'https://cdn.example/wp_a.png'},
              });
            }
            if (req.headers['Authorization'] == 'Bearer token_B') {
              return _jsonResp({
                'success': true,
                'appearance': {'wallpaper_url': 'https://cdn.example/wp_b.png'},
              });
            }
          }
          return _jsonResp({'success': true, 'wallpaper_url': 'https://cdn.example/uploaded.png'});
        });

        await http.runWithClient(() async {
          provider = WallpaperProvider();
          addTearDown(provider.dispose);
          await provider.init();
          await _settleAsync();

          expect(provider.currentUserId, 'user_A');
          expect(provider.wallpaperPath, wpAFile.path);
          expect(provider.wallpaperUrl, 'https://cdn.example/wp_a.png');
          requests.clear();

          // Enter exact pre-notify window: AccountManager.currentAccount is user_B,
          // while WallpaperProvider._currentUserId is still user_A.
          final switchFuture = accountManager.setCurrentAccount('user_B');
          expect(accountManager.currentAccount?.userId, 'user_B');
          expect(provider.currentUserId, 'user_A');

          // Fire stale Account A operations during pre-notify window.
          final staleSet = provider.setWallpaper(newWpFile.path);
          final staleRemove = provider.removeWallpaper(syncToServer: true);
          final staleRemote = provider.onRemoteWallpaperUpdated(
            'https://cdn.example/stale_remote.png',
            targetUserId: 'user_A',
          );
          WebSocketService().emitForTesting(
            WebSocketEvent(
              type: WebSocketEventType.userAppearanceUpdated,
              data: {
                'user_id': 'user_A',
                'wallpaper_url': null,
              },
              timestamp: 1,
            ),
          );

          await Future.wait([switchFuture, staleSet, staleRemove, staleRemote]);
          await _settleAsync();

          // Neither DELETE nor POST upload may ever be dispatched.
          expect(
            requests.where((r) => r.method == 'DELETE' || r.method == 'POST'),
            isEmpty,
          );
          // No request may have been dispatched while provider still pointed to user_A.
          expect(
            requests.where((r) => r.activeUidAtDispatch == 'user_A'),
            isEmpty,
          );

          // Account A & B files and prefs must remain intact.
          expect(await wpAFile.exists(), isTrue);
          expect(await wpBFile.exists(), isTrue);
          expect(provider.currentUserId, 'user_B');
          expect(provider.wallpaperPath, wpBFile.path);
          expect(provider.wallpaperUrl, 'https://cdn.example/wp_b.png');

          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('user_A_chat_wallpaper_path'), wpAFile.path);
          expect(
            prefs.getString('user_A_chat_wallpaper_url'),
            'https://cdn.example/wp_a.png',
          );
          expect(prefs.getString('user_B_chat_wallpaper_path'), wpBFile.path);
          expect(
            prefs.getString('user_B_chat_wallpaper_url'),
            'https://cdn.example/wp_b.png',
          );
        }, () => mockClient);
      },
    );

    test(
      'in-flight _syncFromServer returning null wallpaper for Account A does NOT clear or delete Account B wallpaper after switch',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_A_chat_wallpaper_path': wpAFile.path,
          'user_A_chat_wallpaper_url': 'https://cdn.example/wp_a.png',
          'user_B_chat_wallpaper_path': wpBFile.path,
          'user_B_chat_wallpaper_url': 'https://cdn.example/wp_b.png',
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final aAppearanceStarted = Completer<void>();
        final aAppearanceResponse = Completer<http.Response>();

        final mockClient = MockClient((req) async {
          if (req.url.path.endsWith('/api/user/appearance') &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!aAppearanceStarted.isCompleted) aAppearanceStarted.complete();
            return aAppearanceResponse.future;
          }
          if (req.url.path.endsWith('/api/user/appearance') &&
              req.headers['Authorization'] == 'Bearer token_B') {
            return _jsonResp({
              'success': true,
              'appearance': {'wallpaper_url': 'https://cdn.example/wp_b.png'},
            });
          }
          return _jsonResp({'success': true});
        });

        await http.runWithClient(() async {
          final provider = WallpaperProvider();
          addTearDown(provider.dispose);
          await provider.init();
          await aAppearanceStarted.future;

          // Switch to Account B while Account A's getAppearance is still in flight.
          await accountManager.setCurrentAccount('user_B');
          await _settleAsync();
          expect(provider.currentUserId, 'user_B');
          expect(provider.wallpaperPath, wpBFile.path);

          // Complete Account A's stale appearance sync with wallpaper_url: null
          // (would previously call removeWallpaper(syncToServer: false) using live user_B!).
          aAppearanceResponse.complete(
            _jsonResp({
              'success': true,
              'appearance': {'wallpaper_url': null},
            }),
          );
          await _settleAsync();

          // Account B's file, prefs, and state MUST be 100% untouched!
          expect(await wpBFile.exists(), isTrue);
          expect(provider.currentUserId, 'user_B');
          expect(provider.wallpaperPath, wpBFile.path);
          expect(provider.wallpaperUrl, 'https://cdn.example/wp_b.png');

          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('user_B_chat_wallpaper_path'), wpBFile.path);
          expect(
            prefs.getString('user_B_chat_wallpaper_url'),
            'https://cdn.example/wp_b.png',
          );
        }, () => mockClient);
      },
    );

    test(
      'dispose() cancels WebSocket subscription and stops reacting to WS events cleanly',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_A_chat_wallpaper_path': wpAFile.path,
          'user_A_chat_wallpaper_url': 'https://cdn.example/wp_a.png',
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.setCurrentAccount('user_A');

        final mockClient = MockClient((req) async {
          return _jsonResp({
            'success': true,
            'appearance': {'wallpaper_url': 'https://cdn.example/wp_a.png'},
          });
        });

        await http.runWithClient(() async {
          final provider = WallpaperProvider();
          int notifications = 0;
          provider.addListener(() => notifications++);
          await provider.init();
          await _settleAsync();
          expect(provider.wallpaperPath, wpAFile.path);

          final countBeforeDispose = notifications;
          provider.dispose();

          // Emit a WS wallpaper clear event after dispose — must not throw,
          // must not notify, must not delete wpAFile or clear SharedPreferences.
          WebSocketService().emitForTesting(
            WebSocketEvent(
              type: WebSocketEventType.userAppearanceUpdated,
              data: {
                'user_id': 'user_A',
                'wallpaper_url': null,
              },
              timestamp: 2,
            ),
          );
          await _settleAsync();

          expect(notifications, countBeforeDispose);
          expect(await wpAFile.exists(), isTrue);
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('user_A_chat_wallpaper_path'), wpAFile.path);
          expect(
            prefs.getString('user_A_chat_wallpaper_url'),
            'https://cdn.example/wp_a.png',
          );
        }, () => mockClient);
      },
    );
  });

  // ===========================================================================
  // 2. ProfileThemeProvider (R30 #5)
  // ===========================================================================
  group('ProfileThemeProvider R30 cross-account isolation & token binding', () {
    test(
      'pre-notify switch blocks stale refresh, setPreset, setNameColorAndStyle, updateCustomization, uploadBanner, and deleteBanner',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_A_profile_color_preset_id': 'red',
          'user_A_user_name_color_preset_id': 'name_orange',
          'user_A_user_reply_strip_style': 'dualColor',
          'user_B_profile_color_preset_id': 'green',
          'user_B_user_name_color_preset_id': 'name_blue',
          'user_B_user_reply_strip_style': 'solid',
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final requests = <_RecordedHttp>[];
        late ProfileThemeProvider provider;

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedHttp(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              activeUidAtDispatch: provider.currentUserId,
            ),
          );
          if (req.method == 'GET' &&
              req.url.path.endsWith('/api/user/appearance')) {
            if (req.headers['Authorization'] == 'Bearer token_B') {
              return _jsonResp({
                'success': true,
                'appearance': {
                  'profile_color_preset_id': 'green',
                  'name_color_preset_id': 'name_blue',
                  'reply_strip_style': 'solid',
                  'profile_banner_url': 'https://cdn.example/banner_b.jpg',
                },
              });
            }
            return _jsonResp({
              'success': true,
              'appearance': {
                'profile_color_preset_id': 'red',
                'name_color_preset_id': 'name_orange',
                'reply_strip_style': 'dualColor',
                'profile_banner_url': 'https://cdn.example/banner_a.jpg',
              },
            });
          }
          return _jsonResp({'success': true, 'appearance': {}});
        });

        await http.runWithClient(() async {
          provider = ProfileThemeProvider();
          addTearDown(provider.dispose);
          await provider.init();
          await _settleAsync();

          expect(provider.currentUserId, 'user_A');
          expect(provider.selectedPresetId, 'red');
          requests.clear();

          // Trigger setCurrentAccount('user_B') without awaiting (pre-notify window).
          final switchFuture = accountManager.setCurrentAccount('user_B');
          expect(accountManager.currentAccount?.userId, 'user_B');
          expect(provider.currentUserId, 'user_A');

          final staleRefresh = provider.refresh();
          final stalePreset = provider.setPreset(ProfileColorPresets.purple);
          final staleNameColor = provider.setNameColorAndStyle(
            NameColorPresets.pink,
            ReplyStripStyle.segmented,
          );
          final staleUpdate = provider.updateCustomization(
            emojiStatusUnicode: '🔥',
          );
          final staleUpload = provider.uploadBanner(
            bytes: Uint8List.fromList([1, 2, 3, 4]),
          );
          final staleDelete = provider.deleteBanner();

          await Future.wait([
            switchFuture,
            staleRefresh,
            stalePreset,
            staleNameColor,
            staleUpdate,
            staleUpload,
            staleDelete,
          ]);
          await _settleAsync();

          // No mutating HTTP calls (PUT/POST/DELETE) may ever be sent.
          expect(
            requests.where(
              (r) =>
                  r.method == 'PUT' ||
                  r.method == 'POST' ||
                  r.method == 'DELETE',
            ),
            isEmpty,
          );
          // No request dispatched while provider was still user_A.
          expect(
            requests.where((r) => r.activeUidAtDispatch == 'user_A'),
            isEmpty,
          );

          // Account A prefs must remain untouched; Account B must have B's state.
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('user_A_profile_color_preset_id'), 'red');
          expect(
            prefs.getString('user_A_user_name_color_preset_id'),
            'name_orange',
          );
          expect(prefs.getString('user_B_profile_color_preset_id'), 'green');
          expect(
            prefs.getString('user_B_user_name_color_preset_id'),
            'name_blue',
          );
          expect(provider.currentUserId, 'user_B');
          expect(provider.selectedPresetId, 'green');
          expect(
            provider.currentBannerUrl,
            'https://cdn.example/banner_b.jpg',
          );
        }, () => mockClient);
      },
    );

    test(
      'removing Account A and activating Account B never falls back to Account B token for stale Account A operations',
      () async {
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final requests = <_RecordedHttp>[];
        late ProfileThemeProvider provider;

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedHttp(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              activeUidAtDispatch: provider.currentUserId,
            ),
          );
          return _jsonResp({'success': true, 'appearance': {}});
        });

        await http.runWithClient(() async {
          // Construct WITHOUT init() (no AccountManager listener) so provider._currentUserId
          // stays 'user_A' even after AccountManager removes user_A and activates user_B.
          provider = ProfileThemeProvider();
          addTearDown(provider.dispose);
          await provider.switchUser('user_A', force: true);
          await _settleAsync();
          expect(provider.currentUserId, 'user_A');
          requests.clear();

          // Remove Account A and make Account B the active account.
          await accountManager.removeAccount('user_A');
          await accountManager.setCurrentAccount('user_B');
          expect(accountManager.hasAccount('user_A'), isFalse);
          expect(accountManager.currentAccount?.userId, 'user_B');
          expect(provider.currentUserId, 'user_A');

          // None of these may fall back to AuthService.getToken() (token_B)!
          await provider.refresh();
          await provider.setPreset(ProfileColorPresets.pink);
          await provider.setNameColorAndStyle(
            NameColorPresets.violet,
            ReplyStripStyle.dualColor,
          );
          final updated = await provider.updateCustomization(
            emojiStatusUnicode: '⚡',
          );
          final uploaded = await provider.uploadBanner(
            bytes: Uint8List.fromList([9, 8, 7]),
          );
          final deleted = await provider.deleteBanner();
          await _settleAsync();

          expect(updated, isFalse);
          expect(uploaded, isNull);
          expect(deleted, isFalse);
          expect(
            requests.where((r) => r.authHeader == 'Bearer token_B'),
            isEmpty,
          );
          expect(requests, isEmpty);
        }, () => mockClient);
      },
    );

    test(
      'in-flight uploadBanner and deleteBanner discard response after switching to Account B instead of mutating live _currentUserId',
      () async {
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final uploadStarted = Completer<void>();
        final uploadResponse = Completer<http.StreamedResponse>();
        final deleteStarted = Completer<void>();
        final deleteResponse = Completer<http.Response>();

        final mockClient = MockClient.streaming((req, bodyStream) async {
          if (req.method == 'POST' &&
              req.url.path.endsWith('/api/user/banner') &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!uploadStarted.isCompleted) uploadStarted.complete();
            return uploadResponse.future;
          }
          if (req.method == 'DELETE' &&
              req.url.path.endsWith('/api/user/banner') &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!deleteStarted.isCompleted) deleteStarted.complete();
            final resp = await deleteResponse.future;
            return http.StreamedResponse(
              Stream.value(resp.bodyBytes),
              resp.statusCode,
              headers: resp.headers,
            );
          }
          if (req.method == 'GET' &&
              req.url.path.endsWith('/api/user/appearance') &&
              req.headers['Authorization'] == 'Bearer token_B') {
            final resp = _jsonResp({
              'success': true,
              'appearance': {
                'profile_banner_url': 'https://cdn.example/banner_b_keep.jpg',
              },
            });
            return http.StreamedResponse(
              Stream.value(resp.bodyBytes),
              resp.statusCode,
              headers: resp.headers,
            );
          }
          final resp = _jsonResp({
            'success': true,
            'appearance': {
              'profile_banner_url': 'https://cdn.example/banner_a_initial.jpg',
            },
          });
          return http.StreamedResponse(
            Stream.value(resp.bodyBytes),
            resp.statusCode,
            headers: resp.headers,
          );
        });

        await http.runWithClient(() async {
          final provider = ProfileThemeProvider();
          addTearDown(provider.dispose);
          await provider.init();
          await _settleAsync();
          expect(provider.currentUserId, 'user_A');

          // 1. Start uploadBanner for Account A, then switch to Account B mid-flight.
          final uploadFuture = provider.uploadBanner(
            bytes: Uint8List.fromList([1, 2, 3, 4]),
          );
          await uploadStarted.future;

          await accountManager.setCurrentAccount('user_B');
          await _settleAsync();
          expect(provider.currentUserId, 'user_B');
          expect(
            provider.currentBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );

          final uploadBody = utf8.encode(
            jsonEncode({
              'success': true,
              'profile_banner_url': 'https://cdn.example/banner_a_uploaded.jpg',
              'appearance': {
                'profile_banner_url': 'https://cdn.example/banner_a_uploaded.jpg',
              },
            }),
          );
          uploadResponse.complete(
            http.StreamedResponse(Stream.value(uploadBody), 200),
          );
          final uploadResult = await uploadFuture;
          await _settleAsync();

          expect(uploadResult, isNull);
          expect(provider.currentUserId, 'user_B');
          expect(
            provider.currentBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );
          expect(
            PeerCustomizationCache.instance.getSync('user_B')?.profileBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );

          // 2. Switch back to Account A, start deleteBanner, then switch to Account B mid-flight.
          await accountManager.setCurrentAccount('user_A');
          await _settleAsync();
          expect(provider.currentUserId, 'user_A');

          final deleteFuture = provider.deleteBanner();
          await deleteStarted.future;

          await accountManager.setCurrentAccount('user_B');
          await _settleAsync();
          expect(provider.currentUserId, 'user_B');
          expect(
            provider.currentBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );

          deleteResponse.complete(_jsonResp({'success': true}));
          final deleteResult = await deleteFuture;
          await _settleAsync();

          expect(deleteResult, isFalse);
          expect(provider.currentUserId, 'user_B');
          expect(
            provider.currentBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );
          expect(
            PeerCustomizationCache.instance.getSync('user_B')?.profileBannerUrl,
            'https://cdn.example/banner_b_keep.jpg',
          );
        }, () => mockClient);
      },
    );
  });

  // ===========================================================================
  // 3. ArchivePreferencesService (R30 #6)
  // ===========================================================================
  group('ArchivePreferencesService R30 cross-account isolation', () {
    test(
      'pre-notify switch and rapid switch never write Account A toggle into Account B SharedPreferences key',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_user_A_archive_hidden_above_list': false,
          'user_user_B_archive_hidden_above_list': false,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final service = ArchivePreferencesService();
        await service.init();
        expect(service.currentUserId, 'user_A');
        expect(service.isHiddenAboveList, isFalse);

        // 1. Pre-notify window: start switch to user_B without awaiting, then toggle on stale user_A.
        final switchToBFuture = accountManager.setCurrentAccount('user_B');
        expect(accountManager.currentAccount?.userId, 'user_B');
        expect(service.currentUserId, 'user_A');

        final staleToggle = service.setHiddenAboveList(true);
        await Future.wait([switchToBFuture, staleToggle]);
        await _settleAsync();

        final prefs = await SharedPreferences.getInstance();
        expect(service.currentUserId, 'user_B');
        expect(service.isHiddenAboveList, isFalse);
        expect(prefs.getBool('user_user_B_archive_hidden_above_list'), isFalse);
        expect(prefs.getBool('user_user_A_archive_hidden_above_list'), isFalse);

        // 2. Rapid race: start setHiddenAboveList(true) on user_A and immediately switch to user_B
        //    while setHiddenAboveList is suspended on await SharedPreferences.getInstance().
        await accountManager.setCurrentAccount('user_A');
        await _settleAsync();
        expect(service.currentUserId, 'user_A');

        final racingWrite = service.setHiddenAboveList(true);
        final racingSwitch = accountManager.setCurrentAccount('user_B');
        await Future.wait([racingWrite, racingSwitch]);
        await _settleAsync();

        expect(service.currentUserId, 'user_B');
        expect(service.isHiddenAboveList, isFalse);
        expect(prefs.getBool('user_user_B_archive_hidden_above_list'), isFalse);

        // 3. Legitimate active-owner toggle still persists strictly to Account B's key.
        await service.setHiddenAboveList(true);
        expect(service.isHiddenAboveList, isTrue);
        expect(prefs.getBool('user_user_B_archive_hidden_above_list'), isTrue);
        expect(prefs.getBool('user_user_A_archive_hidden_above_list'), isFalse);
      },
    );
  });

  // ===========================================================================
  // 4. ThemeProvider (R30 #7)
  // ===========================================================================
  group('ThemeProvider R30 pre-notify isolation', () {
    test(
      'pre-notify switch blocks setActiveTheme from committing setThemeMode or mutating stale prefs',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_user_A_theme_mode': ThemeMode.light.index,
          'user_user_B_theme_mode': ThemeMode.light.index,
          'user_user_A_message_font_size': 16.0,
          'user_user_B_message_font_size': 14.0,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final themeService = TheavThemeService();
        await themeService.init();
        await themeService.switchUser('user_A', force: true, syncCloud: false);

        final provider = ThemeProvider();
        addTearDown(provider.dispose);
        await _settleAsync();
        expect(provider.currentUserId, 'user_A');
        expect(provider.themeMode, ThemeMode.light);

        final darkSlate = TheavThemeService.builtInThemes
            .firstWhere((t) => t.id == 'dark_slate');

        // Enter pre-notify window for Account B.
        final switchFuture = accountManager.setCurrentAccount('user_B');
        expect(accountManager.currentAccount?.userId, 'user_B');
        expect(provider.currentUserId, 'user_A');

        final staleSetActive = provider.setActiveTheme(darkSlate);
        final staleSetMode = provider.setThemeMode(ThemeMode.dark);
        final staleSchedule = provider.setScheduleEnabled(true);
        final staleDarkSched = provider.setDarkSchedule(
          start: const TimeOfDay(hour: 21, minute: 0),
          end: const TimeOfDay(hour: 8, minute: 0),
        );
        final staleFont = provider.setMessageFontSize(22.0);
        final staleIconSync = provider.setSyncWithAppIcon(false);

        await Future.wait([
          switchFuture,
          staleSetActive,
          staleSetMode,
          staleSchedule,
          staleDarkSched,
          staleFont,
          staleIconSync,
        ]);
        await _settleAsync();

        final prefs = await SharedPreferences.getInstance();
        expect(provider.currentUserId, 'user_B');
        expect(provider.themeMode, ThemeMode.light);
        expect(provider.scheduleEnabled, isFalse);
        expect(provider.messageFontSize, 14.0);

        expect(prefs.getInt('user_user_A_theme_mode'), ThemeMode.light.index);
        expect(prefs.getInt('user_user_B_theme_mode'), ThemeMode.light.index);
        expect(prefs.getBool('user_user_A_theme_schedule_enabled'), isNull);
        expect(prefs.getBool('user_user_B_theme_schedule_enabled'), isNull);
        expect(prefs.getDouble('user_user_A_message_font_size'), 16.0);
        expect(prefs.getDouble('user_user_B_message_font_size'), 14.0);
      },
    );

    test(
      'account switch mid-setActiveTheme aborts before committing setThemeMode to prefs',
      () async {
        SharedPreferences.setMockInitialValues({
          'user_user_A_theme_mode': ThemeMode.light.index,
          'user_user_B_theme_mode': ThemeMode.light.index,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');

        final themeService = TheavThemeService();
        await themeService.init();
        await themeService.switchUser('user_A', force: true, syncCloud: false);

        final provider = ThemeProvider();
        addTearDown(provider.dispose);
        await _settleAsync();
        expect(provider.currentUserId, 'user_A');
        expect(provider.themeMode, ThemeMode.light);

        final darkSlate = TheavThemeService.builtInThemes
            .firstWhere((t) => t.id == 'dark_slate');

        // Start setActiveTheme(darkSlate) for user_A (suspends on _service.setActiveTheme)
        // and immediately switch AccountManager to user_B.
        final setActiveFuture = provider.setActiveTheme(darkSlate);
        final switchFuture = accountManager.setCurrentAccount('user_B');
        await Future.wait([setActiveFuture, switchFuture]);
        await _settleAsync();

        final prefs = await SharedPreferences.getInstance();
        expect(provider.currentUserId, 'user_B');
        expect(provider.themeMode, ThemeMode.light);
        expect(prefs.getInt('user_user_A_theme_mode'), ThemeMode.light.index);
        expect(prefs.getInt('user_user_B_theme_mode'), ThemeMode.light.index);
      },
    );
  });
}
