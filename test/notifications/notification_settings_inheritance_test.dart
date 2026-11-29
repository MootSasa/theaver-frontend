import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  });
}
