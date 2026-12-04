import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:theaver/models/community_models.dart';
import 'package:theaver/models/media_album.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/community_service.dart';
import 'package:theaver/services/database/app_database.dart';
import 'package:theaver/services/groups_channels_parity_service.dart';
import 'package:theaver/services/notification_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/unread_count_provider.dart';
import 'package:theaver/widgets/chat/chat_list_tile_item.dart';
import 'package:theaver/widgets/chat/visible_message_detector.dart';
import 'package:theaver/widgets/message/message_status_widget.dart';
import 'package:visibility_detector/visibility_detector.dart';

Message _makeMessage({
  required String id,
  String chatId = 'chat_1',
  String senderId = 'user_other',
  String content = 'hello',
  bool isRead = false,
  int sendStatus = 1,
  int? topicId,
  String? threadRootMessageId,
}) {
  return Message(
    id: id,
    chatId: chatId,
    senderId: senderId,
    content: content,
    messageType: 'text',
    isEdited: false,
    isRead: isRead,
    createdAt: '2026-12-01T10:00:00Z',
    senderName: 'Tester',
    sendStatus: sendStatus,
    topicId: topicId,
    threadRootMessageId: threadRootMessageId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    NotificationService().clearAllActiveChats();
  });

  group('Message & Chat model read-state parsing', () {
    test('Message.fromJson keeps isRead=false even when read_at is non-null (C3)', () {
      final msg = Message.fromJson({
        'id': '101',
        'chat_id': 'group_1',
        'sender_id': 'user_b',
        'content': 'Unread for me, read by user_c',
        'message_type': 'text',
        'is_read': false,
        'read_at': '2026-12-01T12:00:00Z',
        'created_at': '2026-12-01T11:55:00Z',
      });
      expect(msg.isRead, isFalse);
      expect(msg.readAt, isNotNull);

      final readMsg = Message.fromJson({
        'id': '102',
        'chat_id': 'group_1',
        'sender_id': 'user_b',
        'content': 'Actually read',
        'message_type': 'text',
        'is_read': true,
        'read_at': '2026-12-01T12:00:00Z',
        'created_at': '2026-12-01T11:55:00Z',
      });
      expect(readMsg.isRead, isTrue);
    });

    test('Chat.fromJson parses last_message_id and last_message_is_read', () {
      final chat = Chat.fromJson({
        'id': 'dm_1',
        'chat_type': 'private',
        'name': 'Alice',
        'last_message': 'Hey',
        'last_message_id': 500,
        'last_message_is_read': false,
        'last_read_outbox_message_id': 450,
        'unread_count': 0,
      });
      expect(chat.lastMessageId, '500');
      expect(chat.lastMessageIsRead, isFalse);
      expect(chat.lastReadOutboxMessageId, 450);
    });

    test('MediaAlbum.isRead requires EVERY album item to be read (H7)', () {
      final primaryRead = _makeMessage(id: '10', isRead: true);
      final secondUnread = _makeMessage(id: '11', isRead: false);
      final partialAlbum = MediaAlbum(
        groupedId: 'grp_1',
        primaryMessage: primaryRead,
        items: [
          MediaAlbumItem(message: primaryRead, index: 0, totalCount: 2),
          MediaAlbumItem(message: secondUnread, index: 1, totalCount: 2),
        ],
      );
      expect(partialAlbum.isRead, isFalse);

      final allReadAlbum = MediaAlbum(
        groupedId: 'grp_2',
        primaryMessage: primaryRead,
        items: [
          MediaAlbumItem(message: primaryRead, index: 0, totalCount: 2),
          MediaAlbumItem(
            message: secondUnread.copyWith(isRead: true),
            index: 1,
            totalCount: 2,
          ),
        ],
      );
      expect(allReadAlbum.isRead, isTrue);
    });

    test('Community unread aggregation clamps negative channel unreads and sums @/heart badges', () {
      final comm = Community(
        id: 'comm_1',
        name: 'Test Community',
        createdAt: DateTime.utc(2026, 12, 1),
        channels: [
          const CommunityChannel(
            id: 'ch_1',
            communityId: 'comm_1',
            name: 'general',
            unreadCount: 5,
            unreadMentionsCount: 2,
            unreadReactionsCount: 1,
          ),
          const CommunityChannel(
            id: 'ch_2',
            communityId: 'comm_1',
            name: 'random',
            unreadCount: -1,
            unreadMentionsCount: 0,
            unreadReactionsCount: 3,
          ),
        ],
      );
      expect(comm.totalUnreadCount, 5);
      expect(comm.totalUnreadMentionsCount, 2);
      expect(comm.totalUnreadReactionsCount, 4);
    });

    test('ForumTopic.copyWith preserves and updates unread metadata fields', () {
      const topic = ForumTopic(
        id: 7,
        chatId: 'forum_1',
        title: 'Old title',
        unreadCount: 4,
        isMarkedUnread: true,
        unreadMentionsCount: 2,
        unreadReactionsCount: 1,
        lastMessage: 'Hello',
      );
      final updated = topic.copyWith(title: 'New title', isPinned: true);
      expect(updated.title, 'New title');
      expect(updated.isPinned, isTrue);
      expect(updated.unreadCount, 4);
      expect(updated.isMarkedUnread, isTrue);
      expect(updated.unreadMentionsCount, 2);
      expect(updated.unreadReactionsCount, 1);
      expect(updated.lastMessage, 'Hello');
    });
  });

  group('UnreadCountProvider refcounts, archives & community pruning', () {
    test('Nested openChat/closeChat cleanly balances NotificationService active refcount', () {
      final provider = UnreadCountProvider();
      addTearDown(provider.dispose);

      expect(NotificationService().isChatActive('chat_a'), isFalse);
      provider.openChat('chat_a');
      provider.openChat('chat_a');
      expect(NotificationService().isChatActive('chat_a'), isTrue);

      provider.closeChat('chat_a');
      expect(NotificationService().isChatActive('chat_a'), isTrue);

      provider.closeChat('chat_a');
      expect(NotificationService().isChatActive('chat_a'), isFalse);

      // Extra closeChat must be a safe no-op
      provider.closeChat('chat_a');
      expect(NotificationService().isChatActive('chat_a'), isFalse);
    });

    test('clearForAccountSwitch clears NotificationService active chats', () {
      final provider = UnreadCountProvider();
      addTearDown(provider.dispose);

      provider.openChat('chat_switch');
      expect(NotificationService().isChatActive('chat_switch'), isTrue);
      provider.clearForAccountSwitch();
      expect(NotificationService().isChatActive('chat_switch'), isFalse);
    });

    test('getBadgeCount excludes archived chats by default and respects setArchived', () {
      final provider = UnreadCountProvider();
      addTearDown(provider.dispose);

      provider.loadFromChats([
        Chat(
          id: 'c_active',
          chatType: 'private',
          name: 'Active',
          updatedAt: '2026-12-01T12:00:00Z',
          unreadCount: 3,
          isArchived: false,
        ),
        Chat(
          id: 'c_arch',
          chatType: 'private',
          name: 'Archived',
          updatedAt: '2026-12-01T12:00:00Z',
          unreadCount: 7,
          isArchived: true,
        ),
      ]);

      expect(
        provider.getBadgeCount(
          badgeEnabled: true,
          badgeMode: BadgeMode.messages,
          includeMutedChats: true,
        ),
        3,
      );
      expect(
        provider.getBadgeCount(
          badgeEnabled: true,
          badgeMode: BadgeMode.messages,
          includeMutedChats: true,
          includeArchivedChats: true,
        ),
        10,
      );

      provider.setArchived('c_arch', false);
      expect(
        provider.getBadgeCount(
          badgeEnabled: true,
          badgeMode: BadgeMode.messages,
          includeMutedChats: true,
        ),
        10,
      );
    });

    test('pruneCommunityChannelIds removes leaked raw channel IDs while preserving community_*', () {
      final provider = UnreadCountProvider();
      addTearDown(provider.dispose);

      provider.setCount('raw_chan_1', 4, chatType: 'group');
      provider.setCount('community_comm_1', 4, chatType: 'community');
      provider.setCount('dm_1', 2, chatType: 'private');

      expect(provider.totalUnread, 10);
      provider.pruneCommunityChannelIds({'raw_chan_1'});
      expect(provider.getCount('raw_chan_1'), 0);
      expect(provider.hasAuthoritativeCount('raw_chan_1'), isFalse);
      expect(provider.getCount('community_comm_1'), 4);
      expect(provider.getCount('dm_1'), 2);
      expect(provider.totalUnread, 6);
    });
  });

  group('AppDatabase read-state SQL correctness', () {
    late AppDatabase db;

    setUp(() async {
      await AppDatabase.closeAll();
      db = AppDatabase.forTesting(NativeDatabase.memory(), userId: 'test_u1');
      AppDatabase.setActiveUser('test_u1');
      AppDatabase.setTestingInstance('test_u1', db);
    });

    tearDown(() async {
      await AppDatabase.closeAll();
    });

    test('watchTotalUnread counts -1 as +1 and excludes archived chats', () async {
      await db.saveChats([
        const ChatsCompanion(
          chatId: Value('c1'),
          chatType: Value('private'),
          name: Value('DM 1'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
          unreadCount: Value(2),
          isArchived: Value(false),
        ),
        const ChatsCompanion(
          chatId: Value('c2'),
          chatType: Value('private'),
          name: Value('DM 2 Manual'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
          unreadCount: Value(-1),
          isArchived: Value(false),
        ),
        const ChatsCompanion(
          chatId: Value('c3'),
          chatType: Value('private'),
          name: Value('Archived'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
          unreadCount: Value(5),
          isArchived: Value(true),
        ),
      ]);

      final total = await db.watchTotalUnread().first;
      expect(total, 3); // 2 + 1 (manual -1), archived 5 excluded
    });

    test('batchMarkAsRead clears unreadCount, unreadMentionsCount, and unreadReactionsCount', () async {
      await db.saveChat(
        const ChatsCompanion(
          chatId: Value('g1'),
          chatType: Value('group'),
          name: Value('Group'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
          unreadCount: Value(3),
          unreadMentionsCount: Value(2),
          unreadReactionsCount: Value(4),
        ),
      );

      await db.batchMarkAsRead(['g1']);
      final row = await db.getChat('g1');
      expect(row, isNotNull);
      expect(row!.unreadCount, 0);
      expect(row.unreadMentionsCount, 0);
      expect(row.unreadReactionsCount, 0);
    });

    test('markOutboxMessagesReadUpTo respects HWM, sendStatus==1, and topic/thread scope', () async {
      await db.saveChat(
        const ChatsCompanion(
          chatId: Value('g2'),
          chatType: Value('group'),
          name: Value('Forum'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
        ),
      );
      await db.saveMessages([
        const MessagesCompanion(
          localId: Value('100'),
          serverId: Value('100'),
          chatId: Value('g2'),
          senderId: Value('me'),
          content: Value('Topic 1 sent'),
          messageType: Value('text'),
          createdAt: Value('2026-12-01T10:00:00Z'),
          sendStatus: Value(1),
          isRead: Value(false),
          topicId: Value(1),
        ),
        const MessagesCompanion(
          localId: Value('150'),
          serverId: Value('150'),
          chatId: Value('g2'),
          senderId: Value('me'),
          content: Value('Topic 1 newer'),
          messageType: Value('text'),
          createdAt: Value('2026-12-01T10:01:00Z'),
          sendStatus: Value(1),
          isRead: Value(false),
          topicId: Value(1),
        ),
        const MessagesCompanion(
          localId: Value('local_fail'),
          serverId: Value('90'),
          chatId: Value('g2'),
          senderId: Value('me'),
          content: Value('Failed msg'),
          messageType: Value('text'),
          createdAt: Value('2026-12-01T09:59:00Z'),
          sendStatus: Value(2),
          isRead: Value(false),
          topicId: Value(1),
        ),
        const MessagesCompanion(
          localId: Value('105'),
          serverId: Value('105'),
          chatId: Value('g2'),
          senderId: Value('me'),
          content: Value('Topic 2 sent'),
          messageType: Value('text'),
          createdAt: Value('2026-12-01T10:00:30Z'),
          sendStatus: Value(1),
          isRead: Value(false),
          topicId: Value(2),
        ),
      ]);

      await db.markOutboxMessagesReadUpTo('g2', 'me', 120, topicId: 1);

      final msgs = await db.getMessages('g2', limit: 20, includeThreadComments: true);
      final byLocal = {for (final m in msgs) m.localId: m};
      expect(byLocal['100']!.isRead, isTrue);
      expect(byLocal['150']!.isRead, isFalse); // above HWM 120
      expect(byLocal['local_fail']!.isRead, isFalse); // sendStatus != 1
      expect(byLocal['105']!.isRead, isFalse); // different topicId
    });
  });

  group('VisibleMessageDetector & ChatListTileItem widgets', () {
    testWidgets('VisibleMessageDetector gates on enabled and fires when enabled becomes true', (tester) async {
      int seenCount = 0;
      bool enabled = false;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return VisibleMessageDetector(
                  messageId: '500',
                  scopeId: 'pane_1',
                  enabled: enabled,
                  visibilityThreshold: 0.3,
                  visibleDuration: Duration.zero,
                  onMessageSeen: () => seenCount++,
                  child: const SizedBox(width: 200, height: 80),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(seenCount, 0);

      outerSetState(() => enabled = true);
      await tester.pumpAndSettle();
      expect(seenCount, 1);
    });

    testWidgets('VisibleMessageDetector fires on tall messages via minVisibleHeight fallback (C10)', (tester) async {
      int seenCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 200,
              child: SingleChildScrollView(
                child: VisibleMessageDetector(
                  messageId: '600',
                  scopeId: 'pane_tall',
                  visibilityThreshold: 0.5, // 200 / 2000 = 0.1 < 0.5
                  minVisibleHeight: 120.0, // 200 >= 120 triggers fallback!
                  visibleDuration: Duration.zero,
                  onMessageSeen: () => seenCount++,
                  child: const SizedBox(width: 200, height: 2000),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(seenCount, 1);
    });

    testWidgets('VisibleMessageDetector supports duplicate messageIds across different scopeIds (H8)', (tester) async {
      int pane1Seen = 0;
      int pane2Seen = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                VisibleMessageDetector(
                  messageId: '700',
                  scopeId: 'tile_left',
                  visibleDuration: Duration.zero,
                  onMessageSeen: () => pane1Seen++,
                  child: const SizedBox(width: 100, height: 80),
                ),
                VisibleMessageDetector(
                  messageId: '700',
                  scopeId: 'tile_right',
                  visibleDuration: Duration.zero,
                  onMessageSeen: () => pane2Seen++,
                  child: const SizedBox(width: 100, height: 80),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(pane1Seen, 1);
      expect(pane2Seen, 1);
    });

    testWidgets('ChatListTileItem does NOT show false DoubleCheck on unread outgoing message when lastReadOutboxMessageId > 0', (tester) async {
      final unreadOutgoingChat = Chat(
        id: 'dm_chk',
        chatType: 'private',
        name: 'Bob',
        updatedAt: '2026-12-01T12:00:00Z',
        lastMessage: 'New unread msg',
        lastMessageTime: '2026-12-01T12:00:00Z',
        lastMessageSenderId: 'me_1',
        lastMessageId: '500',
        lastMessageIsRead: false,
        lastReadOutboxMessageId: 400, // older msg was read, NOT 500!
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatListTileItem(
              chat: unreadOutgoingChat,
              isSelectMode: false,
              isSelected: false,
              isMuted: false,
              currentUserId: 'me_1',
              onTap: () {},
              onLongPress: () {},
              onSwipeAction: (_) async {},
            ),
          ),
        ),
      );
      await tester.pump();
      final statusFinder = find.byType(MessageStatusWidget);
      expect(statusFinder, findsOneWidget);
      expect(
        find.descendant(of: statusFinder, matching: find.byType(iconoir.Check)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: statusFinder,
          matching: find.byType(iconoir.DoubleCheck),
        ),
        findsNothing,
      );

      final readOutgoingChat = unreadOutgoingChat.copyWith(
        lastMessageIsRead: true,
        lastReadOutboxMessageId: 500,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatListTileItem(
              chat: readOutgoingChat,
              isSelectMode: false,
              isSelected: false,
              isMuted: false,
              currentUserId: 'me_1',
              onTap: () {},
              onLongPress: () {},
              onSwipeAction: (_) async {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(MessageStatusWidget),
          matching: find.byType(iconoir.DoubleCheck),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'VisibleMessageDetector fires reliably when enabled flips false->true and retryToken increments in the same frame',
      (tester) async {
        VisibilityDetectorController.instance.updateInterval = Duration.zero;
        int seenCount = 0;

        Widget buildTree({required bool enabled, required int retryToken}) {
          return MaterialApp(
            home: Scaffold(
              body: VisibleMessageDetector(
                messageId: '999',
                scopeId: 'resume_race',
                enabled: enabled,
                retryToken: retryToken,
                visibleDuration: Duration.zero,
                onMessageSeen: () => seenCount++,
                child: const SizedBox(width: 120, height: 80),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildTree(enabled: false, retryToken: 0));
        await tester.pumpAndSettle();
        expect(seenCount, 0);

        // Coalesced app-resume frame: enabled false->true AND retryToken++ simultaneously.
        await tester.pumpWidget(buildTree(enabled: true, retryToken: 1));
        await tester.pumpAndSettle();
        expect(seenCount, 1);
      },
    );
  });

  group('Round-2 re-audit regression fixes', () {
    test('AppDatabase.updateChat updates partial fields without requiring chatType', () async {
      await AppDatabase.closeAll();
      final db = AppDatabase.forTesting(NativeDatabase.memory(), userId: 'test_r2');
      AppDatabase.setActiveUser('test_r2');
      AppDatabase.setTestingInstance('test_r2', db);
      addTearDown(AppDatabase.closeAll);

      await db.saveChat(
        const ChatsCompanion(
          chatId: Value('chat_partial'),
          chatType: Value('group'),
          name: Value('Original Name'),
          updatedAt: Value('2026-12-01T12:00:00Z'),
          unreadCount: Value(5),
          isArchived: Value(false),
        ),
      );

      // Partial update omitting chatType must not throw InvalidDataException and must preserve chatType.
      await db.updateChat(
        'chat_partial',
        const ChatsCompanion(
          name: Value('Updated Name'),
          unreadCount: Value(2),
          isArchived: Value(true),
        ),
      );

      final updated = await db.getChat('chat_partial');
      expect(updated, isNotNull);
      expect(updated!.chatType, 'group');
      expect(updated.name, 'Updated Name');
      expect(updated.unreadCount, 2);
      expect(updated.isArchived, isTrue);
    });

    test('PostCommentsResult.fromJson parses root_message_id cleanly', () {
      final res = PostCommentsResult.fromJson({
        'success': true,
        'linked_chat_id': '88',
        'root_message_id': 4321,
        'comments': const [],
        'has_more': false,
        'can_comment': true,
      });
      expect(res.success, isTrue);
      expect(res.linkedChatId, '88');
      expect(res.rootMessageId, '4321');
    });

    test('UnreadBadgeItemsResult distinguishes failure from empty success', () {
      const failed = UnreadBadgeItemsResult.failure();
      expect(failed.success, isFalse);
      expect(failed.count, 0);

      final emptySuccess = UnreadBadgeItemsResult.fromJson(
        {'success': true, 'count': 0, 'message_ids': const [], 'reactions': const []},
        itemsKey: 'reactions',
      );
      expect(emptySuccess.success, isTrue);
      expect(emptySuccess.count, 0);
    });

    test('CommunityService.updateChannelBadges and clearChannelAllUnread notify unreadRevision', () {
      CommunityService.clearMemoryCache();
      addTearDown(CommunityService.clearMemoryCache);

      final comm = Community(
        id: 'comm_r2',
        name: 'Test Comm',
        createdAt: DateTime.utc(2026, 12, 1),
        isMember: true,
        channels: const [
          CommunityChannel(
            id: 'chan_r2_1',
            communityId: 'comm_r2',
            name: 'general',
            unreadCount: 3,
            unreadMentionsCount: 1,
            unreadReactionsCount: 2,
          ),
        ],
      );
      CommunityService.cacheCommunity(comm, syncUnread: false);
      final beforeRev = CommunityService.unreadRevision.value;

      CommunityService.updateChannelBadges(
        'chan_r2_1',
        unreadMentionsCount: 4,
        unreadReactionsCount: 5,
      );
      expect(CommunityService.unreadRevision.value, greaterThan(beforeRev));
      final updated = CommunityService.getCachedCommunity('comm_r2');
      expect(updated!.channels.first.unreadMentionsCount, 4);
      expect(updated.channels.first.unreadReactionsCount, 5);

      CommunityService.clearChannelAllUnread('chan_r2_1');
      final cleared = CommunityService.getCachedCommunity('comm_r2');
      expect(cleared!.channels.first.unreadCount, 0);
      expect(cleared.channels.first.unreadMentionsCount, 0);
      expect(cleared.channels.first.unreadReactionsCount, 0);
    });
  });

  group('Quick-close auto-read & instant unread divider regression tests', () {
    test('resolveLocalFirstUnreadMessageId finds exact first unread within knownUnreadCount', () {
      final msgs = [
        _makeMessage(id: '10', senderId: 'peer', isRead: true),
        _makeMessage(id: '11', senderId: 'peer', isRead: false),
        _makeMessage(id: '12', senderId: 'me', isRead: false),
        _makeMessage(id: '13', senderId: 'peer', isRead: false),
      ];
      final anchor = resolveLocalFirstUnreadMessageId<Message>(
        messagesOldestFirst: msgs,
        knownUnreadCount: 2,
        isIncoming: (m) => m.senderId != 'me',
        isUnread: (m) => !m.isRead,
        idOf: (m) => m.id,
      );
      expect(anchor, '11');
    });

    test('resolveLocalFirstUnreadMessageId caps scan at knownUnreadCount against stale isRead=false history', () {
      final msgs = [
        _makeMessage(id: '1', senderId: 'peer', isRead: false),
        _makeMessage(id: '2', senderId: 'peer', isRead: false),
        _makeMessage(id: '3', senderId: 'peer', isRead: false),
        _makeMessage(id: '4', senderId: 'peer', isRead: false),
      ];
      final anchor = resolveLocalFirstUnreadMessageId<Message>(
        messagesOldestFirst: msgs,
        knownUnreadCount: 1,
        isIncoming: (m) => m.senderId != 'me',
        isUnread: (m) => !m.isRead,
        idOf: (m) => m.id,
      );
      expect(anchor, '4');
    });

    test('resolveLocalFirstUnreadMessageId returns null for manually marked-unread chat with read newest message', () {
      final msgs = [
        _makeMessage(id: '10', senderId: 'peer', isRead: true),
        _makeMessage(id: '11', senderId: 'peer', isRead: true),
      ];
      final anchor = resolveLocalFirstUnreadMessageId<Message>(
        messagesOldestFirst: msgs,
        knownUnreadCount: 1,
        isIncoming: (m) => m.senderId != 'me',
        isUnread: (m) => !m.isRead,
        idOf: (m) => m.id,
      );
      expect(anchor, isNull);
    });

    test('selectQuickCloseUnreadIdsToFlush allows full-fit quick close and protects large unread backlogs', () {
      // Quick close before initial position ready when all 2 unread messages are visible
      expect(
        selectQuickCloseUnreadIdsToFlush(
          visibleUnreadIds: const ['101', '102', 'local_tmp'],
          isInitialPositionReady: false,
          knownUnreadCount: 2,
          canReadBeforeReady: true,
        ),
        const ['101', '102'],
      );

      // Quick close before initial position ready with 40 unread backlog (only 3 visible) -> DO NOT flush
      expect(
        selectQuickCloseUnreadIdsToFlush(
          visibleUnreadIds: const ['201', '202', '203'],
          isInitialPositionReady: false,
          knownUnreadCount: 40,
          canReadBeforeReady: true,
        ),
        isEmpty,
      );

      // Quick close before initial position ready when knownUnreadCount is 0 -> DO NOT flush stale rows
      expect(
        selectQuickCloseUnreadIdsToFlush(
          visibleUnreadIds: const ['201'],
          isInitialPositionReady: false,
          knownUnreadCount: 0,
          canReadBeforeReady: true,
        ),
        isEmpty,
      );

      // Once initial position is ready, flush visible unread messages even if more remain off-screen
      expect(
        selectQuickCloseUnreadIdsToFlush(
          visibleUnreadIds: const ['301', '302'],
          isInitialPositionReady: true,
          knownUnreadCount: 40,
          canReadBeforeReady: false,
        ),
        const ['301', '302'],
      );
    });

    testWidgets(
      'collectVisibleMessageIds captures only viewport-visible messages in a reverse chat ListView',
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        final keys = {
          for (int i = 1; i <= 20; i++) '$i': GlobalKey(),
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 300,
                width: 360,
                child: ListView.builder(
                  controller: controller,
                  reverse: true,
                  itemCount: 20,
                  itemBuilder: (context, index) {
                    // index 0 is newest ("20"), index 19 is oldest ("1")
                    final id = '${20 - index}';
                    return SizedBox(
                      key: keys[id],
                      height: 100,
                      child: Text('Msg $id'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final visibleAtBottom = collectVisibleMessageIds(
          scrollController: controller,
          candidates: [
            for (final e in keys.entries) (id: e.key, key: e.value),
          ],
        );
        expect(visibleAtBottom, containsAll(const ['20', '19', '18']));
        expect(visibleAtBottom, isNot(contains('1')));
        expect(visibleAtBottom, isNot(contains('10')));

        // Scroll up to reveal older messages
        controller.jumpTo(1000);
        await tester.pumpAndSettle();

        final visibleAfterScroll = collectVisibleMessageIds(
          scrollController: controller,
          candidates: [
            for (final e in keys.entries) (id: e.key, key: e.value),
          ],
        );
        expect(visibleAfterScroll, contains('9'));
        expect(visibleAfterScroll, isNot(contains('20')));
      },
    );

    testWidgets(
      'VisibleMessageDetector reports live onVisibilityStateChanged even while enabled=false',
      (WidgetTester tester) async {
        final observed = <bool>[];
        int seenCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VisibleMessageDetector(
                messageId: 'live_obs_1',
                enabled: false,
                visibleDuration: Duration.zero,
                onVisibilityStateChanged: observed.add,
                onMessageSeen: () => seenCount++,
                child: const SizedBox(width: 200, height: 80),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(observed, contains(true));
        expect(seenCount, 0);
      },
    );

    testWidgets('ensureEndOfFrame completes cleanly without stalling', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      bool completed = false;
      final fut = ensureEndOfFrame().then((_) => completed = true);
      await tester.pump();
      await fut;
      expect(completed, isTrue);
    });
  });
}
