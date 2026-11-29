import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/services/notifications/notification_history_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('NotificationHistoryStore delete & edit sync', () {
    test('editMessage updates text of matching messageId and ignores unknown ids', () async {
      await NotificationHistoryStore.append(
        'chat-1',
        const NotificationHistoryEntry(
          text: 'Original 1',
          senderName: 'Alice',
          timestampMs: 1000,
          messageId: 'm1',
        ),
      );
      await NotificationHistoryStore.append(
        'chat-1',
        const NotificationHistoryEntry(
          text: 'Original 2',
          senderName: 'Alice',
          timestampMs: 2000,
          messageId: 'm2',
        ),
      );

      final missing = await NotificationHistoryStore.editMessage('chat-1', 'm999', 'Edited');
      expect(missing, isNull);

      final updated = await NotificationHistoryStore.editMessage('chat-1', 'm1', 'Edited 1');
      expect(updated, isNotNull);
      expect(updated!.map((e) => e.text).toList(), ['Edited 1', 'Original 2']);

      final persisted = await NotificationHistoryStore.read('chat-1');
      expect(persisted.first.text, 'Edited 1');
    });

    test('removeMessages deletes targeted messages and clears chat when no incoming messages remain', () async {
      await NotificationHistoryStore.append(
        'chat-2',
        const NotificationHistoryEntry(
          text: 'Own reply',
          senderName: 'Вы',
          timestampMs: 500,
          isOwn: true,
        ),
      );
      await NotificationHistoryStore.append(
        'chat-2',
        const NotificationHistoryEntry(
          text: 'Incoming A',
          senderName: 'Bob',
          timestampMs: 1000,
          messageId: 'm10',
        ),
      );
      await NotificationHistoryStore.append(
        'chat-2',
        const NotificationHistoryEntry(
          text: 'Incoming B',
          senderName: 'Bob',
          timestampMs: 2000,
          messageId: 'm11',
        ),
      );

      final untouched = await NotificationHistoryStore.removeMessages('chat-2', {'m999'});
      expect(untouched, isNull);

      final partial = await NotificationHistoryStore.removeMessages('chat-2', {'m10'});
      expect(partial, isNotNull);
      expect(partial!.map((e) => e.messageId).toList(), [null, 'm11']);
      expect(await NotificationHistoryStore.activeChats(), contains('chat-2'));

      // Removing the last incoming message clears the whole chat even if only own reply stayed
      final emptied = await NotificationHistoryStore.removeMessages('chat-2', {'m11'});
      expect(emptied, isEmpty);
      expect(await NotificationHistoryStore.read('chat-2'), isEmpty);
      expect(await NotificationHistoryStore.activeChats(), isNot(contains('chat-2')));
    });
  });
}
