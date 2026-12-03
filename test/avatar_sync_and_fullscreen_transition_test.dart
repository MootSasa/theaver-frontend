import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:theaver/config/app_config.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/avatar_sync_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/utils/image_utils.dart';
import 'package:theaver/widgets/media_viewer/theav_media_viewer.dart';
import 'package:theaver/widgets/profile/avatar_gallery_viewer.dart';
import 'package:theaver/widgets/profile/expandable_avatar.dart';

class _SyncAppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _SyncAppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale));

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}

Future<Uint8List> _createSyntheticPng({
  required int width,
  required int height,
  Color color = const Color(0xFF2E6B8A),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return byteData!.buffer.asUint8List();
}

Widget _wrapTestApp({
  required Widget home,
  Size size = const Size(393, 852),
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => LiquidGlassProvider(),
      ),
      ChangeNotifierProvider<ProfileThemeProvider>(
        create: (_) => ProfileThemeProvider(),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      localizationsDelegates: const [
        _SyncAppLocalizationsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ru'), Locale('en')],
      locale: const Locale('ru'),
      builder: (context, child) => MediaQuery(
        data: MediaQueryData(size: size),
        child: child!,
      ),
      home: home,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Avatar canonical identity & local path classification', () {
    test('isLocalAvatarPath never misclassifies relative server /api/ or /avatars/ URLs as local files', () {
      expect(
        isLocalAvatarPath('/api/files/avatar/12/uuid.jpg?mt=ticket1'),
        isFalse,
      );
      expect(
        isLocalAvatarPath(
          '/api/files/avatar/12/uuid.jpg?mt=ticket1#acrop=0.1000,0.1000,0.8000,0.8000',
        ),
        isFalse,
      );
      expect(isLocalAvatarPath('/avatars/12/uuid.jpg'), isFalse);
      expect(isLocalAvatarPath('/uploads/avatar.jpg'), isFalse);
      expect(
        isLocalAvatarPath('https://api.theaver.app/api/files/avatar/12/uuid.jpg'),
        isFalse,
      );
      expect(isLocalAvatarPath('data:image/png;base64,AAAA'), isFalse);

      expect(
        isLocalAvatarPath('/data/user/0/app.theaver/app_flutter/avatars/avatar_1_123.jpg'),
        isTrue,
      );
      expect(
        isLocalAvatarPath(
          'file:///tmp/avatar_1_123.jpg#acrop=0.1000,0.1000,0.8000,0.8000',
        ),
        isTrue,
      );
    });

    test('canonicalAvatarKey matches identical avatars across relative/absolute URLs, rotating ?mt= tickets, and #acrop', () {
      final apiBase = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final k1 = canonicalAvatarKey('/api/files/avatar/7/abc.jpg?mt=AAA');
      final k2 = canonicalAvatarKey(
        '$apiBase/api/files/avatar/7/abc.jpg?mt=BBB#acrop=0.1000,0.1500,0.7000,0.7000',
      );
      final k3 = canonicalAvatarKey('$apiBase/api/files/avatar/7/abc.jpg');

      expect(k1, isNotNull);
      expect(k1, equals(k2));
      expect(k2, equals(k3));
    });

    test('deduplicateAvatarUrls collapses rotating ?mt= duplicates and retains #acrop metadata', () {
      final apiBase = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final deduped = deduplicateAvatarUrls([
        '$apiBase/api/files/avatar/7/abc.jpg?mt=FRESH',
        '/api/files/avatar/7/abc.jpg?mt=OLD#acrop=0.1000,0.2000,0.6000,0.6000',
        '/api/files/avatar/7/other.jpg?mt=ONE',
      ]);

      expect(deduped.length, 2);
      expect(deduped[0], contains('mt=FRESH'));
      expect(deduped[0], contains('#acrop=0.1000,0.2000,0.6000,0.6000'));
      expect(deduped[1], contains('other.jpg'));
    });
  });

  group('AvatarSyncService deduplication, ID resolution & deletion', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      AvatarSyncService().resetTransientStateForTests();
    });

    test('mergeWithLocalHistory replaces synced local path in-place without duplicating and resolves avatar_id across ?mt= rotation', () {
      final sync = AvatarSyncService();
      final apiBase = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
      const localPath =
          '/data/user/0/app.theaver/app_flutter/avatars/avatar_42_1000.jpg';
      final syncedRemoteUrl = '$apiBase/api/files/avatar/42/new.jpg?mt=T1';
      const olderServerUrl = '/api/files/avatar/42/older.jpg?mt=T0';

      sync.recordSyncedMappingForTests(
        localPath,
        syncedRemoteUrl,
        avatarId: 901,
      );

      final merged = sync.mergeWithLocalHistory(
        localHistory: <String>[syncedRemoteUrl],
        existingUrls: <String>[localPath, olderServerUrl],
        accountAvatarUrl: syncedRemoteUrl,
      );

      // Must contain exactly 2 entries (new remote + older server), NEVER 3.
      expect(merged.length, 2);
      expect(merged[0], syncedRemoteUrl);
      expect(merged[1], olderServerUrl);

      // Avatar ID resolves for local path, original signed URL, AND rotated ticket URL.
      expect(sync.resolveAvatarId(localPath), 901);
      expect(sync.resolveAvatarId(syncedRemoteUrl), 901);
      expect(
        sync.resolveAvatarId('/api/files/avatar/42/new.jpg?mt=ROTATED'),
        901,
      );
    });

    test('reconcileWithServerAvatars prunes stale/deleted URLs and avoids duplicates across ?mt= tickets while preserving pending local files', () async {
      final tmpDir = Directory.systemTemp.createTempSync('theaver_reconcile_');
      try {
        final pendingFile = File('${tmpDir.path}/avatar_42_pending.jpg')
          ..writeAsBytesSync(<int>[1, 2, 3, 4]);
        final apiBase = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');

        SharedPreferences.setMockInitialValues(<String, Object>{
          'pending_avatars_42': <String>[pendingFile.path],
          'local_avatar_history_42': <String>[
            pendingFile.path,
            '$apiBase/api/files/avatar/42/keep.jpg?mt=EXPIRED',
            '$apiBase/api/files/avatar/42/deleted_on_server.jpg?mt=OLD',
          ],
        });

        final sync = AvatarSyncService();
        final reconciled = await sync.reconcileWithServerAvatars(
          '42',
          <String>[
            '/api/files/avatar/42/keep.jpg?mt=FRESH',
            '/api/files/avatar/42/second.jpg?mt=FRESH2',
          ],
          serverIdsByUrl: <String, int>{
            '/api/files/avatar/42/keep.jpg?mt=FRESH': 101,
            '/api/files/avatar/42/second.jpg?mt=FRESH2': 102,
          },
        );

        expect(reconciled.length, 3);
        expect(reconciled[0], pendingFile.path);
        expect(reconciled[1], '/api/files/avatar/42/keep.jpg?mt=FRESH');
        expect(reconciled[2], '/api/files/avatar/42/second.jpg?mt=FRESH2');

        // Persisted history must also be pruned of the deleted avatar and stale duplicate.
        final stored = await sync.getLocalAvatarUrls('42');
        expect(stored.length, 3);
        expect(stored.any((u) => u.contains('deleted_on_server')), isFalse);
      } finally {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      }
    });

    test('removeAvatar removes matching remote entry from local_avatar_history even when ?mt= ticket differs', () async {
      final apiBase = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
      SharedPreferences.setMockInitialValues(<String, Object>{
        'local_avatar_history_42': <String>[
          '$apiBase/api/files/avatar/42/a.jpg?mt=TICKET_OLD',
          '$apiBase/api/files/avatar/42/b.jpg?mt=TICKET_KEEP',
        ],
      });

      final sync = AvatarSyncService();
      await sync.removeAvatar(
        '42',
        '/api/files/avatar/42/a.jpg?mt=TICKET_NEW',
      );

      final remaining = await sync.getLocalAvatarUrls('42');
      expect(remaining.length, 1);
      expect(remaining.single, contains('/42/b.jpg'));
    });
  });

  group('Fullscreen avatar Hero transition (zero aspect-ratio jump & zero skirt flash)', () {
    testWidgets('landscape 16:9 avatar fits tightly to 393x221 Hero destination without stretching to 393x852', (
      WidgetTester tester,
    ) async {
      late Directory tmpDir;
      late String imgPath;
      await tester.runAsync(() async {
        tmpDir = Directory.systemTemp.createTempSync('theaver_hero_landscape_');
        final bytes = await _createSyntheticPng(width: 320, height: 180);
        final f = File('${tmpDir.path}/wide.png');
        await f.writeAsBytes(bytes, flush: true);
        imgPath = f.path;
      });

      try {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;

        late BuildContext precacheCtx;
        await tester.pumpWidget(
          _wrapTestApp(
            home: Builder(
              builder: (context) {
                precacheCtx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        // Decode FileImage into ImageCache in real async zone BEFORE ExpandableAvatar mounts.
        await tester.runAsync(
          () => precacheImage(FileImage(File(imgPath)), precacheCtx),
        );

        await tester.pumpWidget(
          _wrapTestApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Align(
                  alignment: Alignment.topCenter,
                  child: ExpandableAvatar(
                    avatarUrls: <String>[imgPath],
                    expandFactor: 1.0,
                    mirrorSkirtHeight: 104.0,
                    displayName: 'Wide',
                    onTap: () => AvatarGalleryViewer.open(
                      context,
                      avatarUrls: <String>[imgPath],
                      displayName: 'Wide',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Source Hero in ExpandableAvatar keeps its child mounted in placeholderBuilder
        // when expanded so the mirror skirt never flashes blank bgColor.
        final Hero sourceHero = tester.widget<Hero>(
          find.descendant(
            of: find.byType(ExpandableAvatar),
            matching: find.byType(Hero),
          ),
        );
        expect(sourceHero.placeholderBuilder, isNotNull);

        // Tap upper 1:1 photo to launch fullscreen viewer.
        await tester.tapAt(const Offset(196, 180));
        await tester.pump();
        // Inspect mid-flight shuttle: height must smoothly interpolate between 393 and ~221,
        // NEVER ballooning toward full-screen 852!
        await tester.pump(const Duration(milliseconds: 115));
        expect(tester.takeException(), isNull);

        // Complete transition to rest.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(TheavMediaViewer), findsOneWidget);

        // Destination Hero rect inside TheavMediaViewer must match exact 16:9 fitted rect (~393 x 221).
        final destHeroFinder = find.descendant(
          of: find.byType(TheavMediaViewer),
          matching: find.byType(Hero),
        );
        expect(destHeroFinder, findsOneWidget);
        final Rect destRect = tester.getRect(destHeroFinder);
        expect(destRect.width, closeTo(393.0, 1.0));
        expect(destRect.height, closeTo(393.0 * 180.0 / 320.0, 1.5));
        expect(destRect.center.dy, closeTo(852.0 * 0.5, 1.5));

        // Close viewer cleanly.
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(AvatarGalleryViewer), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.runAsync(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });
      }
    });

    testWidgets('portrait 3:4 avatar fits tightly to 393x524 Hero destination without stretching to 393x852', (
      WidgetTester tester,
    ) async {
      late Directory tmpDir;
      late String imgPath;
      await tester.runAsync(() async {
        tmpDir = Directory.systemTemp.createTempSync('theaver_hero_portrait_');
        final bytes = await _createSyntheticPng(width: 240, height: 320);
        final f = File('${tmpDir.path}/tall.png');
        await f.writeAsBytes(bytes, flush: true);
        imgPath = f.path;
      });

      try {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.physicalSize = const Size(393, 852);
        tester.view.devicePixelRatio = 1.0;

        late BuildContext precacheCtx;
        await tester.pumpWidget(
          _wrapTestApp(
            home: Builder(
              builder: (context) {
                precacheCtx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.runAsync(
          () => precacheImage(FileImage(File(imgPath)), precacheCtx),
        );

        await tester.pumpWidget(
          _wrapTestApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Align(
                  alignment: Alignment.topCenter,
                  child: ExpandableAvatar(
                    avatarUrls: <String>[imgPath],
                    expandFactor: 1.0,
                    mirrorSkirtHeight: 104.0,
                    displayName: 'Tall',
                    onTap: () => AvatarGalleryViewer.open(
                      context,
                      avatarUrls: <String>[imgPath],
                      displayName: 'Tall',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tapAt(const Offset(196, 180));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        final destHeroFinder = find.descendant(
          of: find.byType(TheavMediaViewer),
          matching: find.byType(Hero),
        );
        expect(destHeroFinder, findsOneWidget);
        final Rect destRect = tester.getRect(destHeroFinder);
        expect(destRect.width, closeTo(393.0, 1.0));
        expect(destRect.height, closeTo(393.0 * 320.0 / 240.0, 1.5));
        expect(destRect.center.dy, closeTo(852.0 * 0.5, 1.5));

        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.byType(AvatarGalleryViewer), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.runAsync(() async {
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        });
      }
    });
  });
}
