import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/services/notifications/notification_payload.dart';

void main() {
  group('normalizePushPayload', () {
    test('flat FCM data map is kept', () {
      final data = normalizePushPayload(<String, dynamic>{'chat_id': '5', 'type': 'new_message'});
      expect(data['chat_id'], '5');
      expect(data['type'], 'new_message');
    });

    test('HMS onNotificationOpenedApp extras are unpacked', () {
      final data = normalizePushPayload(<String, dynamic>{
        'extras': <String, dynamic>{'chat_id': '7', 'chat_name': 'Команда'},
      });
      expect(data['chat_id'], '7');
      expect(data['chat_name'], 'Команда');
    });

    test('HMS remoteMessage.dataOfMap JSON string is unpacked', () {
      final data = normalizePushPayload(<String, dynamic>{
        'remoteMessage': <String, dynamic>{
          'dataOfMap': jsonEncode(<String, String>{'chat_id': '9', 'type': 'new_message'}),
        },
      });
      expect(data['chat_id'], '9');
    });

    test('top-level data JSON string is unpacked', () {
      final data = normalizePushPayload(<String, dynamic>{
        'data': jsonEncode(<String, String>{'chat_id': '3'}),
      });
      expect(data['chat_id'], '3');
    });

    test('local JSON payload string is decoded', () {
      final data = normalizePushPayload(jsonEncode(<String, dynamic>{'chat_id': '11', 'is_group': true}));
      expect(data['chat_id'], '11');
      expect(data['is_group'], true);
    });

    test('legacy bare chat id payload', () {
      final data = normalizePushPayload('15');
      expect(data['chat_id'], '15');
      expect(data['type'], 'new_message');
    });
  });

  group('ChatMessageNotification', () {
    test('fromWebSocket extracts message, sender and media fallback text', () {
      final m = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': 42,
        'chat_name': 'Команда',
        'is_group': true,
        'message': <String, dynamic>{
          'id': 1001,
          'sender_id': 7,
          'sender_name': 'Иван',
          'message_type': 'voice',
          'content': '',
        },
      })!;
      expect(m.chatId, '42');
      expect(m.messageId, '1001');
      expect(m.senderId, '7');
      expect(m.text, '🎤 Голосовое сообщение');
      expect(m.isGroup, isTrue);
    });

    test('fromWebSocket without chat id returns null', () {
      expect(ChatMessageNotification.fromWebSocket(<String, dynamic>{'message': <String, dynamic>{}}), isNull);
    });

    test('fromWebSocket picks chat avatar for groups and sender avatar for private chats', () {
      final group = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': '1',
        'chat_type': 'group',
        'avatar_url': 'https://s/sender.jpg',
        'chat_avatar_url': 'https://s/group.jpg',
        'message': <String, dynamic>{'sender_avatar_url': 'https://s/sender.jpg', 'content': 'hi'},
      })!;
      expect(group.avatarUrl, 'https://s/group.jpg');
      expect(group.senderAvatarUrl, 'https://s/sender.jpg');

      final private = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': '2',
        'chat_type': 'private',
        'message': <String, dynamic>{'sender_avatar_url': 'https://s/u.jpg', 'content': 'hi'},
      })!;
      expect(private.avatarUrl, 'https://s/u.jpg');
    });

    test('fromPush maps backend payload incl. channel and mention flags', () {
      final m = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'new_message',
        'chat_id': '8',
        'chat_name': 'Новости',
        'sender_name': 'Админ',
        'message_text': 'Пост',
        'chat_type': 'channel',
        'is_group': 'true',
        'is_mention': 'true',
        'id': '55',
      })!;
      expect(m.isChannel, isTrue);
      expect(m.isGroup, isFalse);
      expect(m.isMention, isTrue);
      expect(m.messageId, '55');
      expect(m.toTapPayload()['chat_type'], 'channel');
    });

    test('fromWebSocket extracts supergroup, mentioned_user_ids and reply_to_sender_id', () {
      final m = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': 99,
        'chat_type': 'supergroup',
        'chat_name': 'Разработка',
        'message': <String, dynamic>{
          'id': 321,
          'sender_id': 10,
          'sender_name': 'Анна',
          'content': 'Ответила тебе',
          'mentioned_user_ids': [42, '77'],
          'reply_to_sender_id': 77,
        },
      })!;
      expect(m.isGroup, isTrue);
      expect(m.isChannel, isFalse);
      expect(m.mentionedUserIds, <String>['42', '77']);
      expect(m.replyToSenderId, '77');
    });

    test('fromPush distinguishes silent broadcast from muted chat sound', () {
      final mutedChat = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'new_message',
        'chat_id': '12',
        'sound': 'none',
        'chat_type': 'supergroup',
      })!;
      expect(mutedChat.isGroup, isTrue);
      expect(mutedChat.soundDisabled, isTrue);
      expect(mutedChat.isSilent, isFalse);

      final silentMsg = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'new_message',
        'chat_id': '12',
        'silent': 'true',
        'sound': 'none',
      })!;
      expect(silentMsg.isSilent, isTrue);
      expect(silentMsg.soundDisabled, isTrue);
    });

    test('fromPush handles reaction notifications and strips spoiler/view-once mediaUrl', () {
      final reaction = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'reaction',
        'chat_id': '77',
        'sender_name': 'Мария',
        'message_text': 'Отреагировала ❤️ на сообщение',
        'chat_type': 'private',
      })!;
      expect(reaction.isReaction, isTrue);
      expect(reaction.notificationType, 'reaction');

      final viewOnce = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': '88',
        'chat_type': 'private',
        'message': <String, dynamic>{
          'id': 500,
          'sender_id': 2,
          'sender_name': 'Иван',
          'message_type': 'image',
          'file_url': 'https://cdn.example/secret.jpg',
          'is_view_once': true,
        },
      })!;
      expect(viewOnce.mediaUrl, isNull);

      final dice = ChatMessageNotification.fromWebSocket(<String, dynamic>{
        'chat_id': '89',
        'chat_type': 'group',
        'message': <String, dynamic>{
          'id': 501,
          'sender_id': 2,
          'sender_name': 'Иван',
          'message_type': 'dice',
          'content': '',
        },
      })!;
      expect(dice.text, contains('🎲'));
    });

    test('fromPush reads non-reserved msg_type with fallback to legacy message_type', () {
      final modern = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'new_message',
        'chat_id': '101',
        'msg_type': 'image',
        'message_text': 'Фото',
        'topic_id': '5',
        'thread_root_message_id': '777',
      })!;
      expect(modern.messageType, 'image');
      expect(modern.topicId, '5');
      expect(modern.threadRootMessageId, '777');

      final legacy = ChatMessageNotification.fromPush(<String, dynamic>{
        'type': 'new_message',
        'chat_id': '102',
        'message_type': 'voice',
        'message_text': 'Голосовое',
      })!;
      expect(legacy.messageType, 'voice');
    });
  });
}
