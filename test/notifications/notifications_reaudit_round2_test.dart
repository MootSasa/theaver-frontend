import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/models/call_models.dart';
import 'package:theaver/models/community_models.dart';
import 'package:theaver/services/call_state_provider.dart';
import 'package:theaver/services/community_service.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/notifications/message_notification_presenter.dart';
import 'package:theaver/services/notifications/notification_payload.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/unread_count_provider.dart';
import 'package:theaver/widgets/call/incoming_call_overlay.dart';
import 'package:theaver/widgets/notifications/in_app_notification_banner.dart';

class _FakeCallStateProvider extends CallStateProvider {
  CallSession? _mockIncoming;
  bool declinedCalled = false;
  bool? acceptedWithVideo;

  void setMockIncoming(CallSession? call) {
    _mockIncoming = call;
    notifyListeners();
  }

  @override
  bool get hasIncomingCall => _mockIncoming != null;

  @override
  CallSession? get incomingCall => _mockIncoming;

  @override
  Future<void> declineIncomingCall() async {
    declinedCalled = true;
    _mockIncoming = null;
    notifyListeners();
  }

  @override
  Future<CallSession?> acceptIncomingCall({bool? isVideo}) async {
    final prev = _mockIncoming;
    acceptedWithVideo = isVideo ?? prev?.isVideo ?? false;
    _mockIncoming = null;
    notifyListeners();
    return prev;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CommunityService.clearMemoryCache();
    InAppNotificationBannerController.instance.dismiss();
  });

  group('Quiet Hours (DND) schedule & enforcement', () {
    test('isWithinDND handles disabled, overnight, and daytime windows', () {
      final off = GlobalNotificationSettings(
        dndEnabled: false,
        dndStartMinute: 23 * 60,
        dndEndMinute: 7 * 60,
      );
      expect(off.isWithinDND(DateTime(2026, 12, 2, 23, 30)), isFalse);

      final overnight = GlobalNotificationSettings(
        dndEnabled: true,
        dndStartMinute: 23 * 60,
        dndEndMinute: 7 * 60,
      );
      expect(overnight.isWithinDND(DateTime(2026, 12, 2, 23, 0)), isTrue);
      expect(overnight.isWithinDND(DateTime(2026, 12, 2, 2, 15)), isTrue);
      expect(overnight.isWithinDND(DateTime(2026, 12, 2, 6, 59)), isTrue);
      expect(overnight.isWithinDND(DateTime(2026, 12, 2, 7, 0)), isFalse);
      expect(overnight.isWithinDND(DateTime(2026, 12, 2, 14, 0)), isFalse);

      final daytime = GlobalNotificationSettings(
        dndEnabled: true,
        dndStartMinute: 13 * 60,
        dndEndMinute: 15 * 60,
      );
      expect(daytime.isWithinDND(DateTime(2026, 12, 2, 12, 59)), isFalse);
      expect(daytime.isWithinDND(DateTime(2026, 12, 2, 13, 0)), isTrue);
      expect(daytime.isWithinDND(DateTime(2026, 12, 2, 14, 59)), isTrue);
      expect(daytime.isWithinDND(DateTime(2026, 12, 2, 15, 0)), isFalse);
    });

    test('DND JSON serialization round-trips cleanly', () {
      final s = GlobalNotificationSettings(
        dndEnabled: true,
        dndStartMinute: 22 * 60 + 30,
        dndEndMinute: 7 * 60 + 15,
        dndTimezoneOffsetMinutes: 180,
      );
      final serverJson = s.toServerJson();
      expect(serverJson['dnd_enabled'], isTrue);
      expect(serverJson['dnd_start_minute'], 22 * 60 + 30);
      expect(serverJson['dnd_end_minute'], 7 * 60 + 15);
      expect(serverJson['dnd_timezone_offset_minutes'], 180);

      final parsed = GlobalNotificationSettings.fromJson(serverJson);
      expect(parsed.dndEnabled, isTrue);
      expect(parsed.dndStartMinute, 22 * 60 + 30);
      expect(parsed.dndEndMinute, 7 * 60 + 15);
      expect(parsed.dndTimezoneOffsetMinutes, 180);
    });

    test('shouldShowNotification silences regular messages & reactions during DND but allows keywords', () async {
      final service = SettingsService();
      await service.init();
      await service.reloadForUser('dnd_enforce_user');

      final now = DateTime.now();
      final startMin = ((now.hour * 60 + now.minute) - 60 + 1440) % 1440;
      final endMin = ((now.hour * 60 + now.minute) + 60) % 1440;

      await service.saveNotificationSettings(
        GlobalNotificationSettings(
          notificationsEnabled: true,
          privateChatNotifications: true,
          groupChatNotifications: true,
          reactionsNotifications: true,
          keywordsNotifications: true,
          globalKeywords: ['север', 'alert'],
          dndEnabled: true,
          dndStartMinute: startMin,
          dndEndMinute: endMin,
        ),
      );

      final provider = NotificationSettingsProvider();
      expect(
        provider.shouldShowNotification('dm-1', chatType: 'private', messageText: 'hello'),
        isFalse,
      );
      expect(
        provider.shouldShowReactionNotification('dm-1', chatType: 'private'),
        isFalse,
      );
      expect(
        provider.shouldShowNotification(
          'dm-1',
          chatType: 'private',
          messageText: 'Critical alert on server',
        ),
        isTrue,
      );
    });

    test('matchesKeyword enforces full Unicode word boundaries across scripts', () {
      expect(NotificationSettingsProvider.matchesKeyword('Grüße über alles', 'über'), isTrue);
      expect(NotificationSettingsProvider.matchesKeyword('überall', 'über'), isFalse);
      expect(NotificationSettingsProvider.matchesKeyword('проверка тест123', 'тест'), isFalse);
      expect(NotificationSettingsProvider.matchesKeyword('проверка: тест!', 'тест'), isTrue);
    });
  });

  group('UnreadCountProvider community isolation & filter mode', () {
    test('rejects raw community channel IDs from setCount/increment/decrement/clear', () {
      CommunityService.cacheCommunity(
        Community(
          id: 'comm-1',
          name: 'Dev Community',
          createdAt: DateTime(2026, 1, 1),
          channels: const [
            CommunityChannel(
              id: 'chan-raw-1',
              communityId: 'comm-1',
              name: 'general',
              unreadCount: 3,
            ),
          ],
        ),
      );
      expect(CommunityService.isCommunityChannelId('chan-raw-1'), isTrue);

      final unread = UnreadCountProvider();
      unread.setCount('chan-raw-1', 5);
      unread.increment('chan-raw-1');
      expect(unread.getCount('chan-raw-1'), 0);

      // Synthetic community_comm-1 ID IS allowed (single source of truth)
      unread.setCount('community_comm-1', 3);
      expect(unread.getCount('community_comm-1'), 3);

      // Concurrent loadFromChats (which excludes communities) must preserve community_<id> badges
      unread.loadFromChats(const []);
      expect(unread.getCount('community_comm-1'), 3);
      expect(
        unread.getUnreadChatCountForFilter(
          (id, chatType) => chatType == 'community',
          badgeMode: BadgeMode.messages,
        ),
        3,
      );
    });

    test('getUnreadChatCountForFilter respects includeMutedChats and badgeMode', () {
      final unread = UnreadCountProvider();
      unread.setCount('dm-1', 4);
      unread.setCount('dm-muted', 7);

      bool isPrivate(String _, String chatType) => chatType == 'private';
      bool isMuted(String id, String? _) => id == 'dm-muted';

      expect(
        unread.getUnreadChatCountForFilter(
          isPrivate,
          includeMutedChats: false,
          badgeMode: BadgeMode.chats,
          isMutedResolver: isMuted,
        ),
        1,
      );
      expect(
        unread.getUnreadChatCountForFilter(
          isPrivate,
          includeMutedChats: true,
          badgeMode: BadgeMode.chats,
          isMutedResolver: isMuted,
        ),
        2,
      );
      expect(
        unread.getUnreadChatCountForFilter(
          isPrivate,
          includeMutedChats: false,
          badgeMode: BadgeMode.messages,
          isMutedResolver: isMuted,
        ),
        4,
      );
      expect(
        unread.getUnreadChatCountForFilter(
          isPrivate,
          includeMutedChats: true,
          badgeMode: BadgeMode.messages,
          isMutedResolver: isMuted,
        ),
        11,
      );
    });
  });

  group('IncomingCallOverlay & InAppNotificationBannerOverlay widgets', () {
    testWidgets('IncomingCallOverlay shows Decline, Audio Accept, and Video Accept for video calls',
        (tester) async {
      final fakeCalls = _FakeCallStateProvider();
      fakeCalls.setMockIncoming(
        CallSession(
          id: 'call-vid-1',
          chatId: 'dm-42',
          initiatorId: 'user-99',
          title: 'Alice',
          callType: 'video',
          isVideo: true,
          status: 'ringing',
          startedAt: DateTime(2026, 12, 2, 12, 0),
        ),
      );
      bool acceptedCallbackFired = false;

      await tester.pumpWidget(
        ChangeNotifierProvider<CallStateProvider>.value(
          value: fakeCalls,
          child: MaterialApp(
            // Mount directly inside MaterialApp.builder (above Navigator/Overlay) just like main.dart
            builder: (context, child) => Stack(
              children: [
                if (child != null) child,
                IncomingCallOverlay(
                  onCallAccepted: () => acceptedCallbackFired = true,
                ),
              ],
            ),
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );

      expect(find.byIcon(Icons.call_end_rounded), findsOneWidget);
      expect(find.byIcon(Icons.call_rounded), findsOneWidget);
      expect(find.byIcon(Icons.videocam_rounded), findsOneWidget);

      // Long-pressing without any Overlay ancestor must NOT throw No Overlay widget found
      await tester.longPress(find.byIcon(Icons.call_end_rounded));
      await tester.pump();
      expect(fakeCalls.declinedCalled, isTrue);

      // Re-show and verify Audio Accept passes isVideo: false
      fakeCalls.setMockIncoming(
        CallSession(
          id: 'call-vid-2',
          chatId: 'dm-42',
          initiatorId: 'user-99',
          title: 'Alice',
          callType: 'video',
          isVideo: true,
          status: 'ringing',
          startedAt: DateTime(2026, 12, 2, 12, 0),
        ),
      );
      await tester.pump();
      await tester.tap(find.byIcon(Icons.call_rounded));
      await tester.pumpAndSettle();
      expect(fakeCalls.acceptedWithVideo, isFalse);
      expect(acceptedCallbackFired, isTrue);

      // Re-show and verify Video Accept passes isVideo: true
      acceptedCallbackFired = false;
      fakeCalls.setMockIncoming(
        CallSession(
          id: 'call-vid-3',
          chatId: 'dm-42',
          initiatorId: 'user-99',
          title: 'Alice',
          callType: 'video',
          isVideo: true,
          status: 'ringing',
          startedAt: DateTime(2026, 12, 2, 12, 0),
        ),
      );
      await tester.pump();
      await tester.tap(find.byIcon(Icons.videocam_rounded));
      await tester.pumpAndSettle();

      expect(fakeCalls.acceptedWithVideo, isTrue);
      expect(acceptedCallbackFired, isTrue);
    });

    testWidgets('InAppNotificationBannerOverlay renders, fires onTap, and dismisses by chatId',
        (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                InAppNotificationBannerOverlay(),
              ],
            ),
          ),
        ),
      );

      InAppNotificationBannerController.instance.show(
        InAppBannerItem(
          id: 'b1',
          chatId: 'chat-7',
          title: 'Bob',
          body: 'Are you free?',
          onTap: () => tapped = true,
        ),
        duration: const Duration(seconds: 30),
      );
      await tester.pump();

      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Are you free?'), findsOneWidget);

      await tester.tap(find.text('Are you free?'));
      await tester.pump();
      expect(tapped, isTrue);
      expect(find.text('Bob'), findsNothing);

      // Re-show and verify dismissForChat clears it
      InAppNotificationBannerController.instance.show(
        const InAppBannerItem(
          id: 'b2',
          chatId: 'chat-8',
          title: 'Carol',
          body: 'Ping',
        ),
        duration: const Duration(seconds: 30),
      );
      await tester.pump();
      expect(find.text('Carol'), findsOneWidget);

      InAppNotificationBannerController.instance.dismissForChat('chat-8');
      await tester.pump();
      expect(find.text('Carol'), findsNothing);
    });
  });

  group('Badge sync, DND alignment, and platform options', () {
    test('GlobalNotificationSettings defaults DND end minute to 420 (07:00) matching backend', () {
      final defaults = GlobalNotificationSettings();
      expect(defaults.dndStartMinute, 1380);
      expect(defaults.dndEndMinute, 420);
      final parsed = GlobalNotificationSettings.fromJson(const {});
      expect(parsed.dndEndMinute, 420);
    });

    test('UnreadCountProvider exposes hasLoadedInitialChats to guard cold-start badge wipes', () {
      final provider = UnreadCountProvider();
      expect(provider.hasLoadedInitialChats, isFalse);
      provider.loadFromChats(const []);
      expect(provider.hasLoadedInitialChats, isTrue);
      provider.clearForAccountSwitch();
      expect(provider.hasLoadedInitialChats, isFalse);
    });

    test('MessagePresentationOptions carries darwinSound for bundled iOS/macOS audio', () {
      const opts = MessagePresentationOptions(
        soundEnabled: true,
        darwinSound: 'aurora.wav',
      );
      expect(opts.soundEnabled, isTrue);
      expect(opts.darwinSound, 'aurora.wav');
    });

    test('InAppNotificationBannerController queues distinct chats without overwriting', () {
      final ctrl = InAppNotificationBannerController.instance;
      ctrl.dismiss(clearQueue: true);

      ctrl.show(
        const InAppBannerItem(id: 'm1', chatId: 'chat-a', title: 'Alice', body: 'First'),
        duration: const Duration(seconds: 30),
      );
      ctrl.show(
        const InAppBannerItem(id: 'm2', chatId: 'chat-b', title: 'Bob', body: 'Second'),
        duration: const Duration(seconds: 30),
      );
      ctrl.show(
        const InAppBannerItem(id: 'm3', chatId: 'chat-b', title: 'Bob', body: 'Second updated'),
        duration: const Duration(seconds: 30),
      );

      // Chat A remains visible; Chat B is coalesced in the queue instead of replacing Chat A.
      expect(ctrl.current.value?.chatId, 'chat-a');
      expect(ctrl.queuedCount, 1);

      // Dismissing Chat A advances immediately to Chat B's latest message.
      ctrl.dismiss();
      expect(ctrl.current.value?.chatId, 'chat-b');
      expect(ctrl.current.value?.body, 'Second updated');
      expect(ctrl.queuedCount, 0);

      ctrl.dismiss(clearQueue: true);
      expect(ctrl.current.value, isNull);
    });

    test('MessageNotificationPresenter separates Darwin IDs and thread identifiers per topic/reaction', () {
      const m1 = ChatMessageNotification(
        chatId: '42',
        chatName: 'Team',
        senderName: 'Alice',
        text: 'One',
        messageId: '101',
        topicId: '5',
      );
      const m2 = ChatMessageNotification(
        chatId: '42',
        chatName: 'Team',
        senderName: 'Bob',
        text: 'Two',
        messageId: '102',
        topicId: '9',
      );
      const react = ChatMessageNotification(
        chatId: '42',
        chatName: 'Team',
        senderName: 'Alice',
        text: 'Reacted ❤️',
        messageId: 'react_101',
        isReaction: true,
        notificationType: 'reaction',
      );

      expect(MessageNotificationPresenter.idForMessage(m1), isNot(MessageNotificationPresenter.idForMessage(m2)));
      expect(MessageNotificationPresenter.threadIdFor(m1), 'chat_42_t_5');
      expect(MessageNotificationPresenter.threadIdFor(m2), 'chat_42_t_9');
      expect(MessageNotificationPresenter.threadIdFor(react), 'chat_42_react');
    });
  });
}
