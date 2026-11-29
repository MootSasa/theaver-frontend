import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/settings_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('ChatNotificationSettings inheritance & MuteState.default_', () {
    test('MuteState.default_ and nullable previewEnabled inherit category settings', () async {
      final service = SettingsService();
      await service.init();
      await service.reloadForUser('inheritance_user');

      await service.saveNotificationSettings(
        GlobalNotificationSettings(
          privateChatNotifications: false,
          privateChatPreview: false,
          keywordsNotifications: true,
          globalKeywords: ['deploy'],
        ),
      );

      await service.saveChatNotificationSettings(
        'default-chat',
        const ChatNotificationSettings(
          chatId: 'default-chat',
          muteState: MuteState.default_,
          previewEnabled: null,
        ),
      );

      final effDefault = service.getEffectiveChatSettings('default-chat', chatType: 'private');
      expect(effDefault.muteState, MuteState.muted);
      expect(effDefault.isMuted, isTrue);
      expect(effDefault.previewEnabled, isFalse);
      expect(effDefault.keywords, contains('deploy'));

      await service.saveChatNotificationSettings(
        'override-chat',
        const ChatNotificationSettings(
          chatId: 'override-chat',
          muteState: MuteState.notMuted,
          previewEnabled: true,
        ),
      );

      final effOverride = service.getEffectiveChatSettings('override-chat', chatType: 'private');
      expect(effOverride.muteState, MuteState.notMuted);
      expect(effOverride.isMuted, isFalse);
      expect(effOverride.previewEnabled, isTrue);
    });

    test('Server JSON round-trip preserves MuteState.default_ and nullable previewEnabled', () {
      final parsedDefault = ChatNotificationSettings.fromJson({
        'chat_id': 'c99',
        'mute_state': 'default',
        'preview_enabled': null,
      });
      expect(parsedDefault.muteState, MuteState.default_);
      expect(parsedDefault.previewEnabled, isNull);
      expect(parsedDefault.toServerJson()['mute_state'], 'default');
      expect(parsedDefault.toServerJson()['preview_enabled'], isNull);

      final parsedUnmuted = ChatNotificationSettings.fromJson({
        'chat_id': 'c100',
        'mute_state': 'not_muted',
        'preview_enabled': false,
      });
      expect(parsedUnmuted.muteState, MuteState.notMuted);
      expect(parsedUnmuted.previewEnabled, isFalse);
      expect(parsedUnmuted.toServerJson()['mute_state'], 'not_muted');
      expect(parsedUnmuted.toServerJson()['preview_enabled'], isFalse);

      // CopyWith allows clearing previewEnabled back to null
      final cleared = parsedUnmuted.copyWith(clearPreviewEnabled: true);
      expect(cleared.previewEnabled, isNull);
    });

    test('isDefaultOnly identifies empty override configurations accurately', () {
      const bare = ChatNotificationSettings(chatId: 'c1');
      expect(bare.isDefaultOnly, isTrue);

      expect(bare.copyWith(muteState: MuteState.notMuted).isDefaultOnly, isFalse);
      expect(bare.copyWith(previewEnabled: false).isDefaultOnly, isFalse);
      expect(bare.copyWith(soundEnabled: false).isDefaultOnly, isFalse);
      expect(bare.copyWith(soundUri: 'aurora').isDefaultOnly, isFalse);
      expect(bare.copyWith(vibration: VibrationPattern.short).isDefaultOnly, isFalse);
      expect(bare.copyWith(mentionsOnly: true).isDefaultOnly, isFalse);
      expect(bare.copyWith(keywords: ['alert']).isDefaultOnly, isFalse);
    });

    test('shouldShowNotification allows mentions over disabled category but suppresses explicit chat mute', () async {
      final service = SettingsService();
      await service.init();
      await service.reloadForUser('mention_override_user');
      await service.saveNotificationSettings(
        GlobalNotificationSettings(
          notificationsEnabled: true,
          groupChatNotifications: false,
          mentionsNotifications: true,
          keywordsNotifications: true,
          globalKeywords: ['urgent'],
        ),
      );

      final provider = NotificationSettingsProvider();
      // Chat inheriting muted group category: regular messages suppressed, mentions allowed.
      expect(
        provider.shouldShowNotification('grp-default', chatType: 'group', isMention: false),
        isFalse,
      );
      expect(
        provider.shouldShowNotification('grp-default', chatType: 'group', isMention: true),
        isTrue,
      );

      // Explicitly muted chat: even mentions are suppressed unless a keyword matches.
      await provider.saveChatSettings(
        'grp-explicit-mute',
        const ChatNotificationSettings(
          chatId: 'grp-explicit-mute',
          muteState: MuteState.muted,
        ),
      );
      expect(
        provider.shouldShowNotification('grp-explicit-mute', chatType: 'group', isMention: true),
        isFalse,
      );
      expect(
        provider.shouldShowNotification(
          'grp-explicit-mute',
          chatType: 'group',
          isMention: false,
          messageText: 'URGENT server alert',
        ),
        isTrue,
      );
    });
  });
}
