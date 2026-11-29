import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/models/chat_draft.dart';
import 'package:theaver/services/draft_service.dart';
import 'package:theaver/services/chat_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final service = DraftService();
    service.clearAllForTesting();
    await service.init();
  });

  group('ChatDraft Model Tests', () {
    test('toJson and fromJson serialize correctly', () {
      final now = DateTime.now();
      final draft = ChatDraft(
        text: 'Hello world',
        replyToMessageId: 'msg-123',
        quoteText: 'quoted line',
        isQuote: true,
        updatedAt: now,
      );

      final json = draft.toJson();
      expect(json['text'], 'Hello world');
      expect(json['reply_to_message_id'], 'msg-123');
      expect(json['quote_text'], 'quoted line');
      expect(json['is_quote'], true);

      final restored = ChatDraft.fromJson(json);
      expect(restored.text, 'Hello world');
      expect(restored.replyToMessageId, 'msg-123');
      expect(restored.quoteText, 'quoted line');
      expect(restored.isQuote, true);
      expect(restored.isNotEmpty, true);
      expect(restored.isEmpty, false);
    });

    test('isEmpty and isNotEmpty logic', () {
      final emptyDraft = ChatDraft(text: '   ');
      expect(emptyDraft.isEmpty, true);
      expect(emptyDraft.isNotEmpty, false);

      final draftWithReply = ChatDraft(text: '', replyToMessageId: '42');
      expect(draftWithReply.isEmpty, true);
      expect(draftWithReply.isNotEmpty, false);
    });
  });

  group('DraftService Local and Memory State', () {
    test('saveDraft updates memory cache immediately and publishes to draftsNotifier on flush or immediate flag', () async {
      final service = DraftService();
      expect(service.getDraft('chat-1'), isNull);

      service.saveDraft(
        'chat-1',
        text: 'Draft for chat 1',
        replyToMessageId: 'reply-1',
      );

      final draft = service.getDraft('chat-1');
      expect(draft, isNotNull);
      expect(draft!.text, 'Draft for chat 1');
      expect(draft.replyToMessageId, 'reply-1');
      // Not published to main screen yet while actively typing
      expect(service.getPublishedDraft('chat-1'), isNull);
      expect(service.draftsNotifier.value['chat-1'], isNull);

      // Flush (e.g. on input blur or leaving chat) publishes immediately
      await service.flushDraft('chat-1');
      expect(service.getPublishedDraft('chat-1')?.text, 'Draft for chat 1');
      expect(service.draftsNotifier.value['chat-1']?.text, 'Draft for chat 1');
    });

    test('saveDraft with empty content deletes the draft', () {
      final service = DraftService();
      service.saveDraft('chat-2', text: 'Some text');
      expect(service.getDraft('chat-2'), isNotNull);

      service.saveDraft('chat-2', text: '');
      expect(service.getDraft('chat-2'), isNull);
      expect(service.draftsNotifier.value.containsKey('chat-2'), isFalse);
    });

    test('deleteDraft removes from cache and draftsNotifier', () {
      final service = DraftService();
      service.saveDraft('chat-3', text: 'Draft 3');
      expect(service.getDraft('chat-3'), isNotNull);

      service.deleteDraft('chat-3');
      expect(service.getDraft('chat-3'), isNull);
      expect(service.draftsNotifier.value.containsKey('chat-3'), isFalse);
    });

    test('populateFromChats sets drafts from chats list without overwriting newer existing drafts', () {
      final service = DraftService();
      
      final chatWithoutDraft = Chat(
        id: 'c1',
        chatType: 'private',
        name: 'User 1',
        unreadCount: 0,
        updatedAt: '2026-01-01',
      );

      final chatWithDraft = Chat(
        id: 'c2',
        chatType: 'group',
        name: 'Group 2',
        unreadCount: 0,
        updatedAt: '2026-01-01',
        draft: ChatDraft(text: 'Server draft text', updatedAt: DateTime.parse('2026-01-01T10:00:00Z')),
      );

      service.populateFromChats([chatWithoutDraft, chatWithDraft]);

      expect(service.getDraft('c1'), isNull);
      expect(service.getDraft('c2')?.text, 'Server draft text');
      expect(service.draftsNotifier.value['c2']?.text, 'Server draft text');
    });

    test('handleDraftEvent updates or removes draft correctly from incoming WebSocket event', () {
      final service = DraftService();

      // Incoming update event
      service.handleDraftEvent('chat-ws', {
        'text': 'Ws draft',
        'reply_to_message_id': 'ws-reply',
        'updated_at': DateTime.now().toIso8601String(),
      });

      expect(service.getDraft('chat-ws')?.text, 'Ws draft');
      expect(service.getDraft('chat-ws')?.replyToMessageId, 'ws-reply');

      // Incoming delete event (null draft)
      service.handleDraftEvent('chat-ws', null);
      expect(service.getDraft('chat-ws'), isNull);
    });

    test('clearLocalDraftOnSend suppresses delayed stale echo and populateFromChats within window', () async {
      final service = DraftService();
      final emitted = <({String chatId, ChatDraft? draft})>[];
      final sub = service.remoteUpdatesStream.listen(emitted.add);
      addTearDown(sub.cancel);

      service.saveDraft('chat-race', text: 'Привет');
      expect(service.hasPendingLocalChanges('chat-race'), isTrue);

      service.clearLocalDraftOnSend('chat-race', sentText: 'Привет');
      expect(service.hasPendingLocalChanges('chat-race'), isFalse);
      expect(service.getDraft('chat-race'), isNull);

      // Delayed server echo of the sent text via WebSocket or chat list sync
      service.handleDraftEvent('chat-race', {
        'text': 'Привет',
        'updated_at': DateTime.now().toIso8601String(),
      });
      service.populateFromChats([
        Chat(
          id: 'chat-race',
          chatType: 'private',
          name: 'Peer',
          unreadCount: 0,
          updatedAt: '2026-11-29T20:00:00Z',
          draft: ChatDraft(
            text: 'Привет',
            updatedAt: DateTime.now(),
          ),
        ),
      ]);

      await Future<void>.delayed(Duration.zero);
      expect(service.getDraft('chat-race'), isNull);
      expect(service.draftsNotifier.value.containsKey('chat-race'), isFalse);
      expect(emitted, isEmpty);
    });

    test('typing same or new text locally after clearLocalDraftOnSend clears suppression guard', () async {
      final service = DraftService();
      service.saveDraft('chat-retype', text: 'Привет');
      service.clearLocalDraftOnSend('chat-retype', sentText: 'Привет');

      // User intentionally types text again immediately after sending
      service.saveDraft('chat-retype', text: 'Привет');
      expect(service.getDraft('chat-retype')?.text, 'Привет');
      expect(service.hasPendingLocalChanges('chat-retype'), isTrue);

      await service.flushDraft('chat-retype');
      expect(service.hasPendingLocalChanges('chat-retype'), isFalse);
      expect(service.getPublishedDraft('chat-retype')?.text, 'Привет');
    });
  });
}
