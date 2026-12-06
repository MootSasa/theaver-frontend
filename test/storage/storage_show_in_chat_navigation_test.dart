import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/cache_service.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/database/app_database.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/tiling_layout_controller.dart';
import 'package:theaver/utils/swipe_back_route.dart';
import 'package:theaver/widgets/storage/storage_media_explorer.dart';
import 'package:theaver/widgets/tiling/tile_viewport_scope.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> ruStrings;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().init();
    ruStrings = _loadRuStrings();
  });

  tearDown(() {
    TilingLayoutController.instance.closeAllChats();
    TilingLayoutController.instance.closeEmojiSidecar();
    AppDatabase.setActiveUser(null);
  });

  group('Storage Show-in-Chat & Back Navigation', () {
    testWidgets(
        'openChatOrMessage in mounted single-pane workspace keeps Storage stack intact and returns to Storage on back',
        (tester) async {
      final tiling = TilingLayoutController.instance;
      tiling.closeAllChats();
      tiling.updateWindowMetrics(const Size(390, 844));

      final owner = Object();
      final leftNavKey = GlobalKey<NavigatorState>();
      tiling.attachWorkspace(
        owner: owner,
        leftTileNavigatorKey: leftNavKey,
        rightWorkspaceRectResolver: () => null,
        onRequestAnimatedSinglePaneClose: (_) async {},
      );
      addTearDown(() => tiling.detachWorkspace(owner));

      final db = AppDatabase.forTesting(
        NativeDatabase.memory(),
        userId: 'storage_nav_test',
      );
      AppDatabase.setActiveUser('storage_nav_test');
      AppDatabase.setTestingInstance('storage_nav_test', db);
      addTearDown(() async {
        await AppDatabase.removeUserDatabase('storage_nav_test');
      });

      final chat = Chat(
        id: 'chat_nastya',
        chatType: 'private',
        name: 'Настя',
        updatedAt: '2026-12-06T12:00:00Z',
      );
      await db.saveChat(chat.toCompanion());
      final dbChat = (await db.getChat('chat_nastya'))!;

      // Also verify local_* messageId gets promoted to confirmed serverId via Drift
      await db.saveMessage(
        const MessagesCompanion(
          localId: Value('local_photo_77'),
          serverId: Value('90077'),
          chatId: Value('chat_nastya'),
          senderId: Value('user_1'),
          content: Value('photo'),
          messageType: Value('image'),
          fileUrl: Value('/uploads/photo_77.jpg'),
          createdAt: Value('2026-12-06T12:00:00Z'),
        ),
      );

      BuildContext? detailScreenContext;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en')],
          localizationsDelegates: [
            _MapLocalizationsDelegate(ruStrings),
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          home: TileViewportScope(
            tileId: TilingLayoutController.kLeftTileId,
            isChatTile: false,
            child: Navigator(
              key: leftNavKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('MainScreenMock')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Simulate Settings -> Storage -> StorageUsage -> ChatStorageDetail stack
      leftNavKey.currentState!.push(
        SwipeBackPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('StorageScreenMock')),
        ),
      );
      await tester.pumpAndSettle();

      leftNavKey.currentState!.push(
        SwipeBackPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('StorageUsageScreenMock')),
        ),
      );
      await tester.pumpAndSettle();

      leftNavKey.currentState!.push(
        SwipeBackPageRoute<void>(
          builder: (ctx) {
            detailScreenContext = ctx;
            return const Scaffold(body: Text('ChatStorageDetailMock'));
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ChatStorageDetailMock'), findsOneWidget);

      // Trigger "Показать в чате" with a local_* ID that already has serverId in Drift
      await StorageMediaActions.openChatOrMessage(
        detailScreenContext!,
        chatId: 'chat_nastya',
        messageId: 'local_photo_77',
        fallbackChatName: 'Настя',
        dbChatsById: {'chat_nastya': dbChat},
      );
      await tester.pumpAndSettle();

      // 1. Chat tile opened with promoted server messageId
      expect(tiling.chatTiles.length, 1);
      expect(tiling.chatTiles.first.chatId, 'chat_nastya');
      expect(tiling.chatTiles.first.initialMessageId, '90077');
      expect(tiling.singlePaneShowingChat, isTrue);

      // 2. Left tile navigation stack was NOT destroyed (ChatStorageDetailMock still on top)
      expect(leftNavKey.currentState!.canPop(), isTrue);
      expect(find.text('ChatStorageDetailMock'), findsOneWidget);

      // 3. Pressing Back from chat closes the chat tile and returns directly to ChatStorageDetailMock
      final handledChatBack = await tiling.handleBackAction();
      await tester.pumpAndSettle();
      expect(handledChatBack, isTrue);
      expect(tiling.chatTiles, isEmpty);
      expect(tiling.singlePaneShowingChat, isFalse);
      expect(find.text('ChatStorageDetailMock'), findsOneWidget);

      // Wait past TilingLayoutController's 220ms double-back debounce window
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 260)),
      );

      // 4. Next Back pops ChatStorageDetailMock -> StorageUsageScreenMock
      final handledDetailBack = await tiling.handleBackAction();
      await tester.pumpAndSettle();
      expect(handledDetailBack, isTrue);
      expect(find.text('StorageUsageScreenMock'), findsOneWidget);

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 260)),
      );

      // 5. Next Back pops StorageUsageScreenMock -> StorageScreenMock
      final handledUsageBack = await tiling.handleBackAction();
      await tester.pumpAndSettle();
      expect(handledUsageBack, isTrue);
      expect(find.text('StorageScreenMock'), findsOneWidget);
    });

    testWidgets(
        'ValueListenableBuilder(contentRevisionNotifier) rebuilds cached MaterialPageRoute when tile switches chat or bumps revision',
        (tester) async {
      final tiling = TilingLayoutController.instance;
      tiling.closeAllChats();
      tiling.updateWindowMetrics(const Size(1200, 800));

      tiling.openChatInActiveTile(
        chatId: 'chat_a',
        chatType: 'private',
        chatName: 'Chat A',
        initialMessageId: '101',
      );
      final descriptor = tiling.chatTiles.first;

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: descriptor.navigatorKey,
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => ValueListenableBuilder<int>(
                valueListenable: descriptor.contentRevisionNotifier,
                builder: (_, __, ___) => KeyedSubtree(
                  key: descriptor.contentKey,
                  child: Scaffold(
                    body: Text(
                      '${descriptor.chatId}:${descriptor.initialMessageId}:${descriptor.revision}',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('chat_a:101:0'), findsOneWidget);

      // Replace tile with another chat & target message — must rebuild inside cached MaterialPageRoute
      tiling.openChatInActiveTile(
        chatId: 'chat_b',
        chatType: 'supergroup',
        chatName: 'Chat B',
        initialMessageId: '202',
      );
      await tester.pump();
      expect(find.text('chat_b:202:1'), findsOneWidget);

      // Repeated jump to the exact SAME chat & message without live handler still bumps revision
      tiling.openChatInActiveTile(
        chatId: 'chat_b',
        chatType: 'supergroup',
        chatName: 'Chat B',
        initialMessageId: '202',
      );
      await tester.pump();
      expect(find.text('chat_b:202:2'), findsOneWidget);
    });

    test(
        'TilingLayoutController invokes registered live jump handler without tearing down chat tile and clears handler on chat swap',
        () async {
      final tiling = TilingLayoutController.instance;
      tiling.closeAllChats();
      tiling.updateWindowMetrics(const Size(1200, 800));

      tiling.openChatInActiveTile(
        chatId: 'chat_live',
        chatType: 'private',
        chatName: 'Live Chat',
      );
      final tile = tiling.chatTiles.first;
      final jumpedIds = <String>[];
      Future<void> jumpHandler(String msgId) async {
        jumpedIds.add(msgId);
      }

      tiling.registerTileJumpToMessageHandler(
        tile.tileId,
        'chat_live',
        jumpHandler,
      );

      final initialRev = tile.revision;

      // Jump 1
      tiling.openChatInActiveTile(
        chatId: 'chat_live',
        chatType: 'private',
        chatName: 'Live Chat',
        initialMessageId: '42',
      );
      await Future<void>.delayed(Duration.zero);
      expect(jumpedIds, ['42']);
      expect(tile.revision, initialRev);

      // Repeated jump to SAME message ID still invokes handler
      tiling.openChatInActiveTile(
        chatId: 'chat_live',
        chatType: 'private',
        chatName: 'Live Chat',
        initialMessageId: '42',
      );
      await Future<void>.delayed(Duration.zero);
      expect(jumpedIds, ['42', '42']);
      expect(tile.revision, initialRev);

      // Adjacent focus jump also invokes handler
      tiling.openChatInAdjacentTile(
        chatId: 'chat_live',
        chatType: 'private',
        chatName: 'Live Chat',
        initialMessageId: '99',
      );
      await Future<void>.delayed(Duration.zero);
      expect(jumpedIds, ['42', '42', '99']);

      // Switching tile to another chat clears stale handler and bumps revision
      tiling.openChatInActiveTile(
        chatId: 'chat_other',
        chatType: 'private',
        chatName: 'Other Chat',
        initialMessageId: '500',
      );
      await Future<void>.delayed(Duration.zero);
      expect(jumpedIds, ['42', '42', '99']);
      expect(tile.revision, initialRev + 1);
      expect(tile.chatId, 'chat_other');
    });

    test(
        'CacheService.resolveMessageId prefers non-empty serverId and AppDatabase.getMessagesWithFiles orders newest first',
        () async {
      final db = AppDatabase.forTesting(
        NativeDatabase.memory(),
        userId: 'cache_msg_id_test',
      );
      addTearDown(db.close);

      await db.saveMessage(
        const MessagesCompanion(
          localId: Value('local_old'),
          serverId: Value('   '),
          chatId: Value('chat_1'),
          senderId: Value('u1'),
          content: Value('old'),
          messageType: Value('image'),
          fileUrl: Value('/uploads/same.jpg'),
          createdAt: Value('2026-12-01T10:00:00Z'),
        ),
      );
      await db.saveMessage(
        const MessagesCompanion(
          localId: Value('local_new'),
          serverId: Value('8842'),
          chatId: Value('chat_1'),
          senderId: Value('u1'),
          content: Value('new'),
          messageType: Value('image'),
          fileUrl: Value('/uploads/same.jpg'),
          createdAt: Value('2026-12-06T10:00:00Z'),
        ),
      );

      final rows = await db.getMessagesWithFiles(chatId: 'chat_1');
      expect(rows.length, 2);
      // Newest first
      expect(rows.first.localId, 'local_new');
      expect(CacheService.resolveMessageId(rows.first), '8842');
      // Blank serverId falls back cleanly to localId
      expect(rows.last.localId, 'local_old');
      expect(CacheService.resolveMessageId(rows.last), 'local_old');
    });
  });
}
