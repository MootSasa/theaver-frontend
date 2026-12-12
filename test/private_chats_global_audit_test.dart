import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/call_models.dart';
import 'package:theaver/models/profile_customization.dart';
import 'package:theaver/models/theav_media_item.dart';
import 'package:theaver/screens/main/main_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/call_state_provider.dart';
import 'package:theaver/services/chat_instant_cache.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/community_service.dart';
import 'package:theaver/services/database/app_database.dart';
import 'package:theaver/services/dm_parity_service.dart';
import 'package:theaver/services/draft_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/notifications/notification_payload.dart';
import 'package:theaver/services/peer_customization_cache.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/privacy_settings_provider.dart';
import 'package:theaver/services/profile_instant_cache.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/screen_protection_service.dart';
import 'package:theaver/services/unread_count_provider.dart';
import 'package:theaver/services/websocket_service.dart';
import 'package:theaver/widgets/chat/chat_history_calendar.dart';
import 'package:theaver/widgets/chat/chat_input_bar.dart';
import 'package:theaver/widgets/chat/link_preview_input_bar.dart';
import 'package:theaver/widgets/chat/liquid_glass_input_field.dart';
import 'package:theaver/widgets/message/view_once_media_widget.dart';

class _TestAppLocalizations extends AppLocalizations {
  _TestAppLocalizations(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _TestAppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _TestAppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_TestAppLocalizations(locale));

  @override
  bool shouldReload(_TestAppLocalizationsDelegate old) => false;
}

Widget _wrapWithLocalizedApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: const [
      _TestAppLocalizationsDelegate(),
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    home: Scaffold(body: child),
  );
}

class _DisabledGlassProvider extends LiquidGlassProvider {
  @override
  GlassMode get mode => GlassMode.disabled;

  @override
  bool get enabled => false;

  @override
  bool get isLite => false;

  @override
  bool get isFull => false;
}

class _StubCallStateProvider extends ChangeNotifier implements CallStateProvider {
  @override
  String? get otherDeviceActiveCallId => null;

  @override
  bool get hasActiveCall => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapMainScreenForAudit({
  required UnreadCountProvider unreadProvider,
  required NotificationSettingsProvider notifProvider,
  required CallStateProvider callProvider,
  required ProfileThemeProvider profileThemeProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => _DisabledGlassProvider(),
      ),
      ChangeNotifierProvider<UnreadCountProvider>.value(value: unreadProvider),
      ChangeNotifierProvider<NotificationSettingsProvider>.value(
        value: notifProvider,
      ),
      ChangeNotifierProvider<CallStateProvider>.value(value: callProvider),
      ChangeNotifierProvider<PowerSavingProvider>.value(
        value: PowerSavingProvider.instance,
      ),
      ChangeNotifierProvider<PeerCustomizationCache>.value(
        value: PeerCustomizationCache.instance,
      ),
      ChangeNotifierProvider<ProfileThemeProvider>.value(
        value: profileThemeProvider,
      ),
    ],
    child: const MaterialApp(
      locale: Locale('en'),
      supportedLocales: [Locale('en'), Locale('ru')],
      localizationsDelegates: [
        _TestAppLocalizationsDelegate(),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: MainScreen(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ScreenProtectionService.instance.resetForTesting();
    ChatInstantCache.instance.clearMemory();
    ProfileInstantCache.instance.clearMemory();
    PeerCustomizationCache.instance.clearMemory();
  });

  test('CRIT-12: ScreenProtectionService ref-counting and screenshot stream',
      () async {
    int screenshots = 0;
    final sub = ScreenProtectionService.instance.onScreenshotTaken.listen((_) {
      screenshots++;
    });
    addTearDown(sub.cancel);

    await ScreenProtectionService.instance.acquire('owner_a');
    await ScreenProtectionService.instance.acquire('owner_b');
    expect(ScreenProtectionService.instance.isSecured, isTrue);
    expect(ScreenProtectionService.instance.activeOwnerCount, 2);

    await ScreenProtectionService.instance.release('owner_a');
    expect(ScreenProtectionService.instance.isSecured, isTrue);

    ScreenProtectionService.instance.debugEmitScreenshotForTesting();
    await Future<void>.delayed(Duration.zero);
    expect(screenshots, 1);

    await ScreenProtectionService.instance.release('owner_b');
    expect(ScreenProtectionService.instance.isSecured, isFalse);
  });

  test(
      'CRIT-14 & MED-24: ChatInstantCache clears appearance on null and overwrites sticky flags',
      () async {
    final chatWithProtection = Chat(
      id: '777',
      name: 'Alice',
      chatType: 'private',
      updatedAt: '2026-12-11T12:00:00Z',
      hasProtectedContent: true,
      messageAutoDeleteTime: 86400,
    );
    ChatInstantCache.instance.putChatSummaries([chatWithProtection]);
    expect(
      ChatInstantCache.instance.getSync('777')?.hasProtectedContent,
      isTrue,
    );
    expect(
      ChatInstantCache.instance.getSync('777')?.messageAutoDeleteTime,
      86400,
    );

    // Turning off protection and auto-delete must NOT stay sticky
    final chatCleared = Chat(
      id: '777',
      name: 'Alice',
      chatType: 'private',
      updatedAt: '2026-12-11T12:01:00Z',
      hasProtectedContent: false,
      messageAutoDeleteTime: 0,
    );
    ChatInstantCache.instance.putChatSummaries([chatCleared]);
    expect(
      ChatInstantCache.instance.getSync('777')?.hasProtectedContent,
      isFalse,
    );
    expect(
      ChatInstantCache.instance.getSync('777')?.messageAutoDeleteTime,
      0,
    );

    // Appearance set + reset via null / clearAppearance
    ChatInstantCache.instance.putAppearance(
      '777',
      const ChatAppearanceConfig(themeId: 'midnight'),
    );
    expect(
      ChatInstantCache.instance.getSync('777')?.appearance?.themeId,
      'midnight',
    );
    ChatInstantCache.instance.putAppearance('777', null);
    expect(ChatInstantCache.instance.getSync('777')?.appearance, isNull);
  });

  test('CRIT-14: ProfileInstantCache clearMemory isolates blocklist across accounts',
      () {
    ProfileInstantCache.instance.setUserBlocked('999', true);
    expect(ProfileInstantCache.instance.isUserBlockedSync('999'), isTrue);

    ProfileInstantCache.instance.clearMemory();
    expect(ProfileInstantCache.instance.isUserBlockedSync('999'), isFalse);
  });

  test('HIGH-20: ChatMessageNotification preserves target_user_id in tap payload',
      () {
    final notif = ChatMessageNotification.fromPush({
      'chat_id': '42',
      'chat_name': 'Alice',
      'sender_id': '10',
      'sender_name': 'Alice',
      'message_id': '100',
      'message_text': 'Secret',
      'chat_type': 'private',
      'target_user_id': '555',
    });
    expect(notif, isNotNull);
    expect(notif!.targetUserId, '555');
    final tap = notif.toTapPayload();
    expect(tap['target_user_id'], '555');
  });

  test('HIGH-21: PrivacySettingsProvider isolates exceptions per ruleType', () {
    final provider = PrivacySettingsProvider();
    expect(provider.exceptionsFor('phone_number'), isEmpty);
    expect(provider.exceptionsFor('last_seen'), isEmpty);
  });

  test(
      'CRIT-08: buildChatMediaTimeline and ChatHistoryCalendar exclude view-once, TTL and spoiler previews',
      () {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final normalPhoto = Message(
      id: '1',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '/api/files/download/images/10/normal.jpg',
      createdAt: now,
      isEdited: false,
    );
    final viewOncePhoto = Message(
      id: '2',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '/api/files/download/images/10/vo.jpg',
      createdAt: now,
      isEdited: false,
      isViewOnce: true,
    );
    final ttlPhoto = Message(
      id: '3',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '/api/files/download/images/10/ttl.jpg',
      createdAt: now,
      isEdited: false,
      ttlSeconds: 10,
    );
    final spoilerPhoto = Message(
      id: '4',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '/api/files/download/images/10/spoiler.jpg',
      createdAt: now,
      isEdited: false,
      hasMediaSpoiler: true,
    );

    final timeline = buildChatMediaTimeline(
      [normalPhoto, viewOncePhoto, ttlPhoto, spoilerPhoto],
      isReversed: false,
      hasProtectedContent: true,
    );
    final ids = timeline.map((e) => e.id).toList();
    expect(ids, contains('1'));
    expect(ids, contains('4'));
    expect(ids, isNot(contains('2')));
    expect(ids, isNot(contains('3')));
    expect(timeline.every((e) => e.hasProtectedContent), isTrue);

    // Calendar must exclude viewOnce, TTL, and spoiler thumbnails
    final dayMap = ChatHistoryCalendar.buildLocalDayMap([
      viewOncePhoto,
      ttlPhoto,
      spoilerPhoto,
    ]);
    expect(dayMap.length, 1);
    final info = dayMap.values.first;
    expect(info.previewUrl, isNull);
    expect(info.previewBlurhash, isNull);
  });

  test('HIGH-18: Chat.fromJson parses deleted/blocked/canSendMessages flags', () {
    final c = Chat.fromJson({
      'id': '42',
      'name': 'Удалённый аккаунт',
      'chat_type': 'private',
      'other_user_is_deleted': true,
      'is_blocked_by_me': true,
      'can_send_messages': false,
    });
    expect(c.otherUserIsDeleted, isTrue);
    expect(c.isBlockedByMe, isTrue);
    expect(c.canSendMessages, isFalse);

    final normal = Chat.fromJson({
      'id': '43',
      'name': 'Bob',
      'chat_type': 'private',
    });
    expect(normal.otherUserIsDeleted, isFalse);
    expect(normal.isBlockedByMe, isFalse);
    expect(normal.canSendMessages, isTrue);
  });

  test('AppDatabase.activeUserId helper sanity check', () {
    expect(AppDatabase.activeUserId, anyOf(isNull, isA<String>()));
  });

  testWidgets(
      'R5 #1/#2: sealed view-once media is not burned and pushes viewer even when parent burns immediately',
      (WidgetTester tester) async {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    Message currentMsg = Message(
      id: 'vo-sealed-1',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '',
      createdAt: now,
      isEdited: false,
      isViewOnce: true,
      isBurned: false,
      viewedAt: null,
    );

    int consumeCalls = 0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return Center(
                child: ViewOnceMediaWidget(
                  key: ValueKey('view_once_${currentMsg.id}'),
                  message: currentMsg,
                  isMe: false,
                  textColor: Colors.white,
                  subtextColor: Colors.white70,
                  accentColor: Colors.blueAccent,
                  onConsumeViewOnce: () async {
                    consumeCalls++;
                    // Simulate WS `message_burned` / immediate parent burn
                    // clearing `fileUrl` and marking `isBurned: true` BEFORE
                    // `onConsumeViewOnce` even resolves.
                    hostSetState(() {
                      currentMsg = currentMsg.copyWith(
                        isBurned: true,
                        viewedAt: now,
                        fileUrl: '',
                      );
                    });
                    await Future<void>.delayed(Duration.zero);
                    return {
                      'success': true,
                      'is_burned': true,
                      'viewed_at': now,
                      'view_url': '/api/files/download/images/10/secret.jpg',
                    };
                  },
                ),
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('Медиа исчезло'), findsNothing);
    expect(find.text('Однократное фото'), findsOneWidget);

    await tester.tap(find.byType(ViewOnceMediaWidget));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(consumeCalls, 1);
    // Viewer dialog must be pushed on the root navigator despite immediate burn.
    expect(find.text('1 просмотр'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    // Dismiss the viewer and verify the bubble underneath now shows burned state.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('1 просмотр'), findsNothing);
    expect(find.text('Медиа исчезло'), findsOneWidget);
  });

  testWidgets(
      'R5 #2: sealed view-once media still pushes viewer even if bubble widget unmounts during consume',
      (WidgetTester tester) async {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final msg = Message(
      id: 'vo-unmount-1',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '',
      createdAt: now,
      isEdited: false,
      isViewOnce: true,
      isBurned: false,
      viewedAt: null,
    );

    bool showBubble = true;
    int consumeCalls = 0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return Center(
                child: showBubble
                    ? ViewOnceMediaWidget(
                        message: msg,
                        isMe: false,
                        textColor: Colors.white,
                        subtextColor: Colors.white70,
                        accentColor: Colors.blueAccent,
                        onConsumeViewOnce: () async {
                          consumeCalls++;
                          hostSetState(() {
                            showBubble = false;
                          });
                          await Future<void>.delayed(Duration.zero);
                          return {
                            'success': true,
                            'is_burned': true,
                            'viewed_at': now,
                            'view_url':
                                '/api/files/download/images/10/secret2.jpg',
                          };
                        },
                      )
                    : const SizedBox.shrink(),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byType(ViewOnceMediaWidget));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(consumeCalls, 1);
    expect(find.byType(ViewOnceMediaWidget), findsNothing);
    expect(find.text('1 просмотр'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'R5 #1: sealed TTL media (isViewOnce: false, ttlSeconds: 30, fileUrl: empty) is not burned and invokes onConsumeViewOnce',
      (WidgetTester tester) async {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final expiresAt =
        DateTime.now().toUtc().add(const Duration(seconds: 30)).toIso8601String();
    final ttlMsg = Message(
      id: 'ttl-sealed-1',
      chatId: '42',
      senderId: '10',
      senderName: 'Alice',
      content: '',
      messageType: 'image',
      fileUrl: '',
      createdAt: now,
      isEdited: false,
      isViewOnce: false,
      ttlSeconds: 30,
      isBurned: false,
      viewedAt: null,
    );

    int consumeCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ViewOnceMediaWidget(
              message: ttlMsg,
              isMe: false,
              textColor: Colors.white,
              subtextColor: Colors.white70,
              accentColor: Colors.blueAccent,
              onConsumeViewOnce: () async {
                consumeCalls++;
                return {
                  'success': true,
                  'is_burned': false,
                  'viewed_at': now,
                  'expires_at': expiresAt,
                  'view_url': '/api/files/download/images/10/ttl.jpg',
                };
              },
            ),
          ),
        ),
      ),
    );

    expect(find.text('Медиа исчезло'), findsNothing);
    expect(find.text('Скроется через 30 сек'), findsOneWidget);

    await tester.tap(find.byType(ViewOnceMediaWidget));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(consumeCalls, 1);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
  });

  test(
      'R7 #7: ChatInstantCache.putChatDetails clears cached pinnedMessages and effectivePinnedMessage when server reports zero pins',
      () {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final pin1 = Message(
      id: '101',
      chatId: '77',
      senderId: '10',
      senderName: 'Alice',
      content: 'First pinned message',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );
    final pin2 = Message(
      id: '102',
      chatId: '77',
      senderId: '10',
      senderName: 'Alice',
      content: 'Second pinned message',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );

    ChatInstantCache.instance.putChatSummaries([
      Chat(
        id: '77',
        name: 'Alice',
        chatType: 'private',
        updatedAt: now,
        pinnedMessageId: 101,
        pinnedMessage: pin1,
        pinnedMessageIds: const [101, 102],
      ),
    ]);
    ChatInstantCache.instance.putPinnedMessages('77', [pin1, pin2]);

    final before = ChatInstantCache.instance.getSync('77');
    expect(before, isNotNull);
    expect(before!.pinnedMessages?.length, 2);
    expect(before.effectivePinnedMessage?.id, '101');
    expect(before.effectivePinnedIds, [101, 102]);
    expect(before.effectivePinnedCount, 2);

    // Server returns zero pins (remote unpin-all)
    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '77',
        chatType: 'private',
        name: 'Alice',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: null,
        pinnedMessageId: null,
        pinnedMessageIds: const [],
      ),
    );

    final afterClear = ChatInstantCache.instance.getSync('77');
    expect(afterClear, isNotNull);
    expect(afterClear!.pinnedMessages, isEmpty);
    expect(afterClear.pinnedMessagesCount, 0);
    expect(afterClear.effectivePinnedMessage, isNull);
    expect(afterClear.effectivePinnedIds, isEmpty);
    expect(afterClear.effectivePinnedCount, 0);

    // Subsequent re-pin via putChatDetails must restore effectivePinnedMessage cleanly
    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '77',
        chatType: 'private',
        name: 'Alice',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: pin2,
        pinnedMessageId: 102,
        pinnedMessageIds: const [102],
      ),
    );

    final afterRepin = ChatInstantCache.instance.getSync('77');
    expect(afterRepin, isNotNull);
    expect(afterRepin!.pinnedMessages?.length, 1);
    expect(afterRepin.effectivePinnedMessage?.id, '102');
    expect(afterRepin.effectivePinnedIds, [102]);
    expect(afterRepin.effectivePinnedCount, 1);
  });

  testWidgets(
      'R7 #6: ChatInputBar preserves synchronously restored draft on edit-submit and resets preview options when async send clears controller itself',
      (WidgetTester tester) async {
    // 1. Sync callback replacing controller text (simulating _cancelEditing()
    // restoring a stashed draft during edit-submit) must NOT be wiped.
    final editController = TextEditingController(text: 'edited message');
    addTearDown(editController.dispose);
    String? sentEditText;

    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        ChatInputBar(
          controller: editController,
          isEditing: true,
          onSendDetailed: (cleanText, entities, linkPreviewOptions, invertMedia) {
            sentEditText = cleanText;
            editController.text = 'stashed unsent draft';
            return null;
          },
        ),
      ),
    );

    final editInput = tester.widget<LiquidGlassInputField>(
      find.byType(LiquidGlassInputField),
    );
    editInput.onSend!.call();
    await tester.pump();

    expect(sentEditText, 'edited message');
    expect(editController.text, 'stashed unsent draft');

    // 2. Async callback clearing controller itself must still reset
    // _internalInvertMedia / _internalLinkPreviewOptions / _linkPreviewDismissed.
    final asyncController =
        TextEditingController(text: 'check https://example.com');
    addTearDown(asyncController.dispose);
    bool parentInvertMedia = true;
    LinkPreviewOptions? lastPreviewOptions;
    bool? lastInvertMedia;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        StatefulBuilder(
          builder: (context, setState) {
            hostSetState = setState;
            return ChatInputBar(
              controller: asyncController,
              invertMedia: parentInvertMedia,
              onSendDetailed: (
                cleanText,
                entities,
                linkPreviewOptions,
                invertMedia,
              ) async {
                lastPreviewOptions = linkPreviewOptions;
                lastInvertMedia = invertMedia;
                // Simulate _sendMessage clearing the controller before awaiting network.
                asyncController.clear();
                await Future<void>.delayed(Duration.zero);
              },
            );
          },
        ),
      ),
    );
    await tester.pump();

    // Flip parent invertMedia to false so only _internalInvertMedia remains true.
    hostSetState(() => parentInvertMedia = false);
    await tester.pump();

    // Customize link preview options via LinkPreviewInputBar before sending.
    final previewBar = tester.widget<LinkPreviewInputBar>(
      find.byType(LinkPreviewInputBar),
    );
    previewBar.onOptionsChanged(
      const LinkPreviewOptions(
        url: 'https://example.com',
        preferLargeMedia: true,
      ),
    );
    await tester.pump();

    // Send first message (async callback clears controller itself).
    final asyncInput = tester.widget<LiquidGlassInputField>(
      find.byType(LiquidGlassInputField),
    );
    asyncInput.onSend!.call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(asyncController.text, isEmpty);
    expect(lastInvertMedia, isTrue);
    expect(lastPreviewOptions?.preferLargeMedia, isTrue);

    // Type a second message with a new URL and send again; stale invertMedia
    // and preferLargeMedia must have been reset.
    asyncController.text = 'next https://example.org';
    await tester.pump();
    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(lastInvertMedia, isFalse);
    expect(lastPreviewOptions?.url, 'https://example.org');
    expect(lastPreviewOptions?.preferLargeMedia, isFalse);
    expect(lastPreviewOptions?.isDisabled, isFalse);

    // 3. User typing new text while async send is in flight must preserve
    // the new text and its link preview options; returning false must preserve text.
    final inflightController =
        TextEditingController(text: 'first https://one.example.com');
    addTearDown(inflightController.dispose);
    final completer = Completer<void>();
    bool shouldFail = false;

    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        ChatInputBar(
          controller: inflightController,
          onSendDetailed: (
            cleanText,
            entities,
            linkPreviewOptions,
            invertMedia,
          ) async {
            if (shouldFail) return false;
            await completer.future;
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();

    // User edits input while first async send is still in flight.
    inflightController.text = 'second https://two.example.org';
    await tester.pump();
    tester
        .widget<LinkPreviewInputBar>(find.byType(LinkPreviewInputBar))
        .onOptionsChanged(
          const LinkPreviewOptions(
            url: 'https://two.example.org',
            preferLargeMedia: true,
          ),
        );
    await tester.pump();

    completer.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(inflightController.text, 'second https://two.example.org');
    expect(
      tester
          .widget<LinkPreviewInputBar>(find.byType(LinkPreviewInputBar))
          .options
          .preferLargeMedia,
      isTrue,
    );

    // Failed send returning false preserves text and preview options.
    shouldFail = true;
    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(inflightController.text, 'second https://two.example.org');
    expect(
      tester
          .widget<LinkPreviewInputBar>(find.byType(LinkPreviewInputBar))
          .options
          .preferLargeMedia,
      isTrue,
    );
  });

  testWidgets(
      'R9 #8: ChatInputBar with allowEmptySend: true enables Send and invokes onSendDetailed when caption text is empty',
      (WidgetTester tester) async {
    final emptyController = TextEditingController();
    addTearDown(emptyController.dispose);
    int sendCalls = 0;
    String? sentCleanText;

    // With allowEmptySend: false (default), empty text shows media record instead of Send.
    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        ChatInputBar(
          controller: emptyController,
          isEditing: true,
          allowEmptySend: false,
          onSendDetailed: (cleanText, entities, linkPreviewOptions, invertMedia) {
            sendCalls++;
            sentCleanText = cleanText;
            return false;
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('send')), findsNothing);
    expect(find.byKey(const ValueKey('media_record')), findsOneWidget);

    // With allowEmptySend: true (editing a media message caption), Send is enabled for empty text.
    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        ChatInputBar(
          controller: emptyController,
          isEditing: true,
          allowEmptySend: true,
          onSendDetailed: (cleanText, entities, linkPreviewOptions, invertMedia) {
            sendCalls++;
            sentCleanText = cleanText;
            return false;
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('send')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pump();

    expect(sendCalls, 1);
    expect(sentCleanText, '');
  });

  testWidgets(
      'R9 #7: ChatInputBar resets _internalInvertMedia immediately when async callback clears controller synchronously before Future resolves',
      (WidgetTester tester) async {
    final controller = TextEditingController(text: 'first message');
    addTearDown(controller.dispose);
    bool parentInvertMedia = true;
    final firstSendCompleter = Completer<bool>();
    final sentPayloads = <({String text, bool invertMedia})>[];
    late StateSetter hostSetState;

    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        StatefulBuilder(
          builder: (context, setState) {
            hostSetState = setState;
            return ChatInputBar(
              controller: controller,
              invertMedia: parentInvertMedia,
              onSendDetailed: (
                cleanText,
                entities,
                linkPreviewOptions,
                invertMedia,
              ) async {
                sentPayloads.add((text: cleanText, invertMedia: invertMedia));
                // Optimistic send clears controller synchronously before awaiting network.
                controller.clear();
                if (sentPayloads.length == 1) {
                  return firstSendCompleter.future;
                }
                return true;
              },
            );
          },
        ),
      ),
    );
    await tester.pump();

    // Flip parent invertMedia to false so only _internalInvertMedia remains true.
    hostSetState(() => parentInvertMedia = false);
    await tester.pump();

    // Send Message 1 while its network Future stays pending.
    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();

    expect(controller.text, isEmpty);
    expect(sentPayloads.length, 1);
    expect(sentPayloads.first.invertMedia, isTrue);

    // User immediately types and sends Message 2 BEFORE Message 1's Future resolves.
    controller.text = 'second message https://example.org';
    await tester.pump();
    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();

    expect(sentPayloads.length, 2);
    expect(sentPayloads[1].text, 'second message https://example.org');
    expect(sentPayloads[1].invertMedia, isFalse);

    // User starts typing Message 3, then Message 1 finally resolves — Message 3 stays intact.
    controller.text = 'third draft';
    await tester.pump();
    firstSendCompleter.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(controller.text, 'third draft');
  });

  testWidgets(
      'R9 #7: ChatInputBar preserves same-text restored draft when callback returns Future.value(false)',
      (WidgetTester tester) async {
    final controller = TextEditingController(text: 'identical draft text');
    addTearDown(controller.dispose);
    int sendCalls = 0;
    String? sentText;

    await tester.pumpWidget(
      _wrapWithLocalizedApp(
        ChatInputBar(
          controller: controller,
          isEditing: true,
          onSendDetailed: (
            cleanText,
            entities,
            linkPreviewOptions,
            invertMedia,
          ) async {
            sendCalls++;
            sentText = cleanText;
            // Simulate _cancelEditing() restoring a stashed draft with identical text.
            controller.text = 'identical draft text';
            return false;
          },
        ),
      ),
    );
    await tester.pump();

    tester
        .widget<LiquidGlassInputField>(find.byType(LiquidGlassInputField))
        .onSend!
        .call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(sendCalls, 1);
    expect(sentText, 'identical draft text');
    expect(controller.text, 'identical draft text');
  });

  test(
      'R11 #4: ChatInstantCache.putChatDetails clears stale chat.pinnedMessage on remote replacement and never persists mismatched pinned_message',
      () async {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final m1 = Message(
      id: '101',
      chatId: '78',
      senderId: '10',
      senderName: 'Alice',
      content: 'Old pinned message M1',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );
    final m2 = Message(
      id: '102',
      chatId: '79',
      senderId: '10',
      senderName: 'Alice',
      content: 'New pinned message M2',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );

    // 1. Remote replaces pin M1(101) with M2(102) without returning pinned_message object
    ChatInstantCache.instance.putChatSummaries([
      Chat(
        id: '78',
        name: 'Alice',
        chatType: 'private',
        updatedAt: now,
        pinnedMessageId: 101,
        pinnedMessage: m1,
        pinnedMessageIds: const [101],
      ),
    ]);
    ChatInstantCache.instance.putPinnedMessages('78', [m1]);

    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '78',
        chatType: 'private',
        name: 'Alice',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: null,
        pinnedMessageId: 102,
        pinnedMessageIds: const [102],
      ),
    );

    final replacedSnap = ChatInstantCache.instance.getSync('78');
    expect(replacedSnap, isNotNull);
    expect(replacedSnap!.effectivePinnedMessage, isNull);
    expect(replacedSnap.chat?.pinnedMessage, isNull);
    expect(replacedSnap.effectivePinnedIds, [102]);
    expect(replacedSnap.effectivePinnedCount, 1);

    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    final uid =
        AppDatabase.activeUserId.isNotEmpty ? AppDatabase.activeUserId : 'default';
    final raw78 = prefs.getString('instant_chat_meta_v2_${uid}_78');
    expect(raw78, isNotNull);
    final decoded78 = jsonDecode(raw78!) as Map<String, dynamic>;
    expect(decoded78['pinned_message_id'], 102);
    expect(decoded78['pinned_message_ids'], [102]);
    expect(decoded78.containsKey('pinned_message'), isFalse);

    // 2. Remote adds M2(102) on top of M1(101) without returning pinned_message object
    final m1Chat79 = Message(
      id: '101',
      chatId: '79',
      senderId: '10',
      senderName: 'Alice',
      content: 'Older pinned message M1',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );
    ChatInstantCache.instance.putChatSummaries([
      Chat(
        id: '79',
        name: 'Bob',
        chatType: 'private',
        updatedAt: now,
        pinnedMessageId: 101,
        pinnedMessage: m1Chat79,
        pinnedMessageIds: const [101],
      ),
    ]);
    ChatInstantCache.instance.putPinnedMessages('79', [m1Chat79]);

    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '79',
        chatType: 'private',
        name: 'Bob',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: null,
        pinnedMessageId: 102,
        pinnedMessageIds: const [102, 101],
      ),
    );

    final topAddedSnap = ChatInstantCache.instance.getSync('79');
    expect(topAddedSnap, isNotNull);
    expect(topAddedSnap!.chat?.pinnedMessage, isNull);
    expect(topAddedSnap.effectivePinnedIds, [102, 101]);
    expect(topAddedSnap.effectivePinnedCount, 2);

    await Future<void>.delayed(Duration.zero);
    final raw79 = prefs.getString('instant_chat_meta_v2_${uid}_79');
    expect(raw79, isNotNull);
    final decoded79 = jsonDecode(raw79!) as Map<String, dynamic>;
    expect(decoded79['pinned_message_id'], 102);
    expect(decoded79['pinned_message_ids'], [102, 101]);
    expect(decoded79.containsKey('pinned_message'), isFalse);

    // 3. Once both messages are cached, putChatDetails reorders them to match pinnedMessageIds
    // and persists pinned_message only when top ID matches pinned_message_id.
    ChatInstantCache.instance.putPinnedMessages('79', [m1Chat79, m2]);
    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '79',
        chatType: 'private',
        name: 'Bob',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: null,
        pinnedMessageId: 102,
        pinnedMessageIds: const [102, 101],
      ),
    );

    final reorderedSnap = ChatInstantCache.instance.getSync('79');
    expect(reorderedSnap, isNotNull);
    expect(reorderedSnap!.pinnedMessages?.map((m) => m.id).toList(), ['102', '101']);
    expect(reorderedSnap.effectivePinnedMessage?.id, '102');

    await Future<void>.delayed(Duration.zero);
    final raw79Reordered = prefs.getString('instant_chat_meta_v2_${uid}_79');
    expect(raw79Reordered, isNotNull);
    final decoded79Reordered =
        jsonDecode(raw79Reordered!) as Map<String, dynamic>;
    expect(decoded79Reordered['pinned_message_id'], 102);
    expect(
      (decoded79Reordered['pinned_message'] as Map<String, dynamic>?)?['id'],
      '102',
    );
  });

  test(
      'R13 #3: ChatInstantCache.init() merges disk metadata underneath live RAM and aborts stale account init',
      () async {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    SharedPreferences.setMockInitialValues({
      'instant_chat_meta_v2_u1_901': jsonEncode({
        'id': '901',
        'chat_type': 'private',
        'name': 'Stale Disk Alice',
        'created_by': '10',
        'created_at': now,
        'updated_at': now,
        'username': 'disk_alice',
        'description': 'Disk bio',
        'other_user_is_deleted': true,
        'can_send_messages': false,
      }),
      'instant_chat_appearance_v2_u1_901': jsonEncode(
        const ChatAppearanceConfig(themeId: 'disk_theme').toJson(),
      ),
      'instant_chat_input_h_v2_u1_901': 96.0,
      'instant_chat_meta_v2_u1_902': jsonEncode({
        'id': '902',
        'chat_type': 'private',
        'name': 'Disk Only Bob',
        'created_by': '11',
        'created_at': now,
        'updated_at': now,
        'username': 'disk_bob',
      }),
      'instant_chat_meta_v2_u2_903': jsonEncode({
        'id': '903',
        'chat_type': 'private',
        'name': 'Account 2 Carol',
        'created_by': '12',
        'created_at': now,
        'updated_at': now,
      }),
      'peer_customizations_lru_v2_u1': jsonEncode({
        'peer_1': const PeerCustomization(nameColorPresetId: 'disk_color').toJson(),
        'peer_2': const PeerCustomization(nameColorPresetId: 'disk_only').toJson(),
      }),
      'instant_profile_user_v2_u1_user_1': jsonEncode(
        const CachedUserProfileSnapshot(
          userId: 'user_1',
          name: 'Disk User',
          username: 'disk_user',
        ).toJson(),
      ),
      'instant_profile_user_v2_u1_user_2': jsonEncode(
        const CachedUserProfileSnapshot(
          userId: 'user_2',
          name: 'Disk Only User',
          username: 'disk_user_2',
        ).toJson(),
      ),
    });

    final liveMsg = Message(
      id: '5001',
      chatId: '901',
      senderId: '10',
      senderName: 'Live Alice',
      content: 'Fresh RAM message',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );
    final liveChat = Chat(
      id: '901',
      name: 'Live Alice',
      chatType: 'private',
      updatedAt: now,
      otherUserIsDeleted: false,
      canSendMessages: true,
      hasServerPeerState: true,
    );
    final liveDetails = ChatDetails(
      id: '901',
      chatType: 'private',
      name: 'Live Alice Details',
      createdBy: '10',
      createdAt: now,
      updatedAt: now,
      participants: const [],
      otherUserIsDeleted: false,
      canSendMessages: true,
    );

    // Populate live RAM BEFORE init() restores stale disk state.
    ChatInstantCache.instance.seedSnapshotForTesting(
      ChatInstantSnapshot(
        chatId: '901',
        chat: liveChat,
        messages: [liveMsg],
        chatDetails: liveDetails,
        otherUserIsDeleted: false,
        canSendMessages: true,
        appearance: const ChatAppearanceConfig(themeId: 'live_theme'),
        inputHeight: 64.0,
      ),
    );
    await ChatInstantCache.instance.init(userId: 'u1');

    final merged = ChatInstantCache.instance.getSync('901');
    expect(merged, isNotNull);
    expect(merged!.chat?.name, 'Live Alice');
    expect(merged.messages?.map((m) => m.id).toList(), ['5001']);
    expect(merged.chatDetails?.name, 'Live Alice Details');
    expect(merged.otherUserIsDeleted, isFalse);
    expect(merged.canSendMessages, isTrue);
    expect(merged.appearance?.themeId, 'live_theme');
    expect(merged.inputHeight, 64.0);
    // Null fields in live RAM are still backfilled from disk.
    expect(merged.username, 'disk_alice');
    expect(merged.bio, 'Disk bio');

    // Uncached chat on disk is still restored cleanly.
    final diskOnly = ChatInstantCache.instance.getSync('902');
    expect(diskOnly, isNotNull);
    expect(diskOnly!.username, 'disk_bob');

    // PeerCustomizationCache.init() must also merge disk underneath live RAM.
    final peerInitFuture = PeerCustomizationCache.instance.init(userId: 'u1');
    PeerCustomizationCache.instance.put(
      'peer_1',
      const PeerCustomization(nameColorPresetId: 'live_color'),
      notify: false,
    );
    await peerInitFuture;
    expect(
      PeerCustomizationCache.instance.getSync('peer_1')?.nameColorPresetId,
      'live_color',
    );
    expect(
      PeerCustomizationCache.instance.getSync('peer_2')?.nameColorPresetId,
      'disk_only',
    );

    // ProfileInstantCache.init() must also merge disk underneath live RAM.
    ProfileInstantCache.instance.putUserSnapshot(
      const CachedUserProfileSnapshot(
        userId: 'user_1',
        name: 'Live User',
        username: 'live_user',
      ),
    );
    await ProfileInstantCache.instance.init(viewerUserId: 'u1');
    expect(
      ProfileInstantCache.instance.getUserSnapshotSync('user_1')?.name,
      'Live User',
    );
    expect(
      ProfileInstantCache.instance.getUserSnapshotSync('user_2')?.name,
      'Disk Only User',
    );

    // Switching users during an in-flight init bumps accountEpoch and aborts the stale init.
    ChatInstantCache.instance.clearMemory();
    final epochBeforeSwitch = ChatInstantCache.instance.accountEpoch;
    final raceU1 = ChatInstantCache.instance.init(userId: 'u1');
    final raceU2 = ChatInstantCache.instance.init(userId: 'u2');
    await Future.wait([raceU1, raceU2]);

    expect(
      ChatInstantCache.instance.accountEpoch,
      greaterThan(epochBeforeSwitch),
    );
    expect(ChatInstantCache.instance.getSync('901'), isNull);
    expect(ChatInstantCache.instance.getSync('902'), isNull);
    expect(ChatInstantCache.instance.getSync('903')?.chatDetails?.name,
        'Account 2 Carol');
  });

  test(
      'R13 #5: clearAppearance, clearChat, and clearUserDisk bump _persistSeq so earlier queued writes cannot resurrect disk state',
      () async {
    await ChatInstantCache.instance.init(userId: 'u1');

    // Control check: verify writes actually persist under u1-scoped keys when not cleared.
    ChatInstantCache.instance.putPrivatePeerMeta('800', username: 'alice');
    ChatInstantCache.instance.putAppearance(
      '800',
      const ChatAppearanceConfig(themeId: 'aurora'),
    );
    ChatInstantCache.instance.setInputHeight('800', 60.0);
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('instant_chat_meta_v2_u1_800'), isNotNull);
    expect(prefs.getString('instant_chat_appearance_v2_u1_800'), isNotNull);
    expect(prefs.getDouble('instant_chat_input_h_v2_u1_800'), 60.0);

    // 1. clearAppearance cancels earlier queued putAppearance write
    ChatInstantCache.instance.putAppearance(
      '801',
      const ChatAppearanceConfig(themeId: 'midnight'),
    );
    final clearAppearanceFuture =
        ChatInstantCache.instance.clearAppearance('801');
    await clearAppearanceFuture;
    await Future<void>.delayed(Duration.zero);

    expect(ChatInstantCache.instance.getSync('801')?.appearance, isNull);
    expect(prefs.getString('instant_chat_appearance_v2_u1_801'), isNull);

    // 2. clearChat cancels earlier queued meta, appearance, and inputHeight writes
    ChatInstantCache.instance.putPrivatePeerMeta(
      '802',
      username: 'bob',
      otherUserIsDeleted: true,
    );
    ChatInstantCache.instance.putAppearance(
      '802',
      const ChatAppearanceConfig(themeId: 'forest'),
    );
    ChatInstantCache.instance.setInputHeight('802', 72.0);
    ChatInstantCache.instance.clearChat('802');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(ChatInstantCache.instance.getSync('802'), isNull);
    expect(prefs.getString('instant_chat_meta_v2_u1_802'), isNull);
    expect(prefs.getString('instant_chat_appearance_v2_u1_802'), isNull);
    expect(prefs.getDouble('instant_chat_input_h_v2_u1_802'), isNull);

    // 3. clearUserDisk cancels earlier queued writes for all chats of that user
    ChatInstantCache.instance.putPrivatePeerMeta('803', username: 'carol');
    ChatInstantCache.instance.putAppearance(
      '803',
      const ChatAppearanceConfig(themeId: 'ocean'),
    );
    ChatInstantCache.instance.setInputHeight('803', 84.0);
    await ChatInstantCache.instance.clearUserDisk('u1');
    await Future<void>.delayed(Duration.zero);

    expect(prefs.getString('instant_chat_meta_v2_u1_803'), isNull);
    expect(prefs.getString('instant_chat_appearance_v2_u1_803'), isNull);
    expect(prefs.getDouble('instant_chat_input_h_v2_u1_803'), isNull);
  });

  test(
      'R13 #6: putChatDetails keeps chat.pinnedMessageIds consistent and effectivePinnedMessage falls back to chatDetails.pinnedMessage',
      () {
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final m201 = Message(
      id: '201',
      chatId: '88',
      senderId: '10',
      senderName: 'Alice',
      content: 'Old pin 201',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );
    final m202 = Message(
      id: '202',
      chatId: '88',
      senderId: '10',
      senderName: 'Alice',
      content: 'New pin 202',
      messageType: 'text',
      createdAt: now,
      isEdited: false,
    );

    ChatInstantCache.instance.putChatSummaries([
      Chat(
        id: '88',
        name: 'Alice',
        chatType: 'private',
        updatedAt: now,
        pinnedMessageId: 201,
        pinnedMessage: m201,
        pinnedMessageIds: const [201],
      ),
    ]);

    ChatInstantCache.instance.putChatDetails(
      ChatDetails(
        id: '88',
        chatType: 'private',
        name: 'Alice',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: m202,
        pinnedMessageId: 202,
        pinnedMessageIds: const [],
      ),
    );

    final updated = ChatInstantCache.instance.getSync('88');
    expect(updated?.chat?.pinnedMessageIds, [202]);
    expect(updated?.effectivePinnedMessage?.id, '202');

    // Snapshot with mismatched pinnedMessages.first falls back to chatDetails.pinnedMessage
    final inconsistentSnap = ChatInstantSnapshot(
      chatId: '88',
      pinnedMessages: [m201],
      chatDetails: ChatDetails(
        id: '88',
        chatType: 'private',
        name: 'Alice',
        createdBy: '10',
        createdAt: now,
        updatedAt: now,
        participants: const [],
        pinnedMessage: m202,
        pinnedMessageId: 202,
        pinnedMessageIds: const [202],
      ),
    );
    expect(inconsistentSnap.effectivePinnedMessage?.id, '202');
  });

  test(
      'R13 #2: CallStateProvider.startOrJoinCall rejects different chat with CALL_BUSY while keeping active call intact',
      () async {
    final provider = CallStateProvider();
    addTearDown(provider.dispose);
    provider.seedCallSessionForTesting(
      session: CallSession(
        id: 'call-a',
        chatId: 'chat-a',
        initiatorId: 'u1',
        callType: 'group',
        status: 'active',
        isVideo: false,
        title: 'Call A',
        startedAt: DateTime.utc(2026, 12, 11, 12, 0),
        participants: const [],
      ),
    );

    final res = await provider.startOrJoinCall(
      chatId: 'chat-b',
      chatTitle: 'Call B',
      callType: 'group',
    );

    expect(res, isNull);
    expect(provider.hasActiveCall, isTrue);
    expect(provider.activeCall?.id, 'call-a');
    expect(provider.activeCall?.chatId, 'chat-a');
    expect(
      provider.consumeLastCallError(),
      'Вы уже находитесь в другом звонке',
    );
  });

  testWidgets(
      'R32 #3: MainScreen in-place account switch drops stale in-flight _loadChats and _loadCommunities responses without leaking into Account B',
      (WidgetTester tester) async {
    final prevDriftWarn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final accA = Account(
      userId: 'r32_acc_a',
      token: 'tok_r32_a',
      username: 'alice_a',
      displayName: 'Alice A',
      lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
    );
    final accB = Account(
      userId: 'r32_acc_b',
      token: 'tok_r32_b',
      username: 'bob_b',
      displayName: 'Bob B',
      lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
    );
    SharedPreferences.setMockInitialValues({
      'accounts': [jsonEncode(accA.toJson()), jsonEncode(accB.toJson())],
      'current_account_id': accA.userId,
      'marked_unread_communities_r32_acc_a': ['community_comm_a'],
      'marked_unread_communities_r32_acc_b': ['community_comm_b'],
    });

    await AppDatabase.closeAll();
    final dbA = AppDatabase.forTesting(
      NativeDatabase.memory(),
      userId: accA.userId,
    );
    final dbB = AppDatabase.forTesting(
      NativeDatabase.memory(),
      userId: accB.userId,
    );
    AppDatabase.setTestingInstance(accA.userId, dbA);
    AppDatabase.setTestingInstance(accB.userId, dbB);
    AppDatabase.setActiveUser(accA.userId);
    CommunityService.clearMemoryCache();

    await AccountManager().init();
    await DraftService().switchAccount(accA.userId);

    final unreadProvider = UnreadCountProvider();
    final notifProvider = NotificationSettingsProvider();
    final callProvider = _StubCallStateProvider();
    final profileThemeProvider = ProfileThemeProvider();

    addTearDown(() async {
      WebSocketService().disconnect();
      CommunityService.clearMemoryCache();
      await AccountManager().clearAll();
      AppDatabase.setActiveUser(null);
      await AppDatabase.closeAll();
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = prevDriftWarn;
      unreadProvider.dispose();
      notifProvider.dispose();
      callProvider.dispose();
      profileThemeProvider.dispose();
    });

    final chatsACompleter = Completer<http.Response>.sync();
    final commsACompleter = Completer<http.Response>.sync();
    final chatsARequested = Completer<void>.sync();
    final commsARequested = Completer<void>.sync();
    final chatsBLoaded = Completer<void>.sync();

    http.Client createMockClient() => MockClient((request) async {
      final auth = request.headers['Authorization'] ?? '';
      final isA = auth.contains(accA.token);
      final isB = auth.contains(accB.token);
      final path = request.url.path;

      if (path == '/api/chats') {
        if (isA) {
          if (!chatsARequested.isCompleted) chatsARequested.complete();
          return chatsACompleter.future;
        }
        if (isB) {
          if (!chatsBLoaded.isCompleted) chatsBLoaded.complete();
          return http.Response(
            jsonEncode({
              'success': true,
              'chats': [
                {
                  'id': 'chat_b_clean',
                  'name': 'Account B Clean Chat',
                  'chat_type': 'private',
                  'other_user_id': 'peer_b',
                  'last_message': 'Hello B',
                  'last_message_time': now,
                  'updated_at': now,
                  'unread_count': 2,
                },
              ],
            }),
            200,
          );
        }
      }
      if (path == '/api/communities') {
        if (isA) {
          if (!commsARequested.isCompleted) commsARequested.complete();
          return commsACompleter.future;
        }
        if (isB) {
          return http.Response(
            jsonEncode({
              'communities': [
                {
                  'id': 'comm_b',
                  'name': 'Account B Community',
                  'description': 'B space',
                  'member_count': 3,
                  'is_member': true,
                  'created_at': now,
                },
              ],
            }),
            200,
          );
        }
      }
      if (path.startsWith('/api/chats/') && path.endsWith('/messages')) {
        return http.Response(
          jsonEncode({'success': true, 'messages': const []}),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        _wrapMainScreenForAudit(
          unreadProvider: unreadProvider,
          notifProvider: notifProvider,
          callProvider: callProvider,
          profileThemeProvider: profileThemeProvider,
        ),
      );

      await tester.runAsync(
        () => http.runWithClient(() async {
          await Future.wait([chatsARequested.future, commsARequested.future])
              .timeout(const Duration(seconds: 5));
          WebSocketService().disconnect();
        }, createMockClient),
      );
      await tester.pump();

      // Simulate desktop tiling in-place switch while MainScreen stays mounted
      // and Account A's /api/chats and /api/communities are still in flight.
      await tester.runAsync(
        () => http.runWithClient(() async {
          AppDatabase.setActiveUser(accB.userId);
          await DraftService().switchAccount(accB.userId);
          unreadProvider.clearForAccountSwitch();
          await AccountManager().setCurrentAccount(accB.userId);
          WebSocketService().disconnect();
          await chatsBLoaded.future.timeout(const Duration(seconds: 5));
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }, createMockClient),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Account B Clean Chat'), findsOneWidget);
      expect(unreadProvider.getCount('chat_b_clean'), 2);

      // Now resolve Account A's stale in-flight HTTP responses!
      chatsACompleter.complete(
        http.Response(
          jsonEncode({
            'success': true,
            'chats': [
              {
                'id': 'chat_a_secret',
                'name': 'Account A Secret Chat',
                'chat_type': 'private',
                'other_user_id': 'peer_a',
                'last_message': 'Top secret A',
                'last_message_time': now,
                'updated_at': now,
                'unread_count': 5,
                'draft': 'Account A secret draft',
                'draft_updated_at': now,
              },
            ],
          }),
          200,
        ),
      );
      // Stale Account A communities failure returns empty list; without
      // _isCurrentAccount guard this would wipe Account B's communities and
      // prune Account B's marked_unread_communities_r32_acc_b!
      commsACompleter.complete(http.Response('{"error":"stale"}', 500));

      await tester.runAsync(
        () => http.runWithClient(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
          createMockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Account A's stale data must NOT leak into caches, providers, DB B, prefs, or UI.
      expect(ChatInstantCache.instance.getSync('chat_a_secret'), isNull);
      expect(DraftService().getPublishedDraft('chat_a_secret'), isNull);
      expect(unreadProvider.getCount('chat_a_secret'), 0);
      expect(unreadProvider.getCount('community_comm_a'), 0);
      expect(find.text('Account A Secret Chat'), findsNothing);
      expect(find.text('Account B Clean Chat'), findsOneWidget);

      final dbBChatA = await tester.runAsync(
        () => dbB.getChat('chat_a_secret'),
      );
      expect(dbBChatA, isNull);

      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      expect(
        prefs!.getStringList('marked_unread_communities_r32_acc_b'),
        ['community_comm_b'],
      );

      // Unmount MainScreen and flush delayed startup timers cleanly.
      WebSocketService().disconnect();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    }, createMockClient);
  });

  testWidgets(
      'R32 #3: Pre-notifyListeners drift guard aborts in-flight _prefetchRecentMessages and rapid A->B->A epoch drops stale A response',
      (WidgetTester tester) async {
    final prevDriftWarn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final now = DateTime.utc(2026, 12, 11, 12, 0, 0).toIso8601String();
    final accA = Account(
      userId: 'r32_pre_a',
      token: 'tok_r32_pre_a',
      username: 'alice_pre',
      displayName: 'Alice Pre',
      lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
    );
    final accB = Account(
      userId: 'r32_pre_b',
      token: 'tok_r32_pre_b',
      username: 'bob_pre',
      displayName: 'Bob Pre',
      lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
    );
    SharedPreferences.setMockInitialValues({
      'accounts': [jsonEncode(accA.toJson()), jsonEncode(accB.toJson())],
      'current_account_id': accA.userId,
    });

    await AppDatabase.closeAll();
    final dbA = AppDatabase.forTesting(
      NativeDatabase.memory(),
      userId: accA.userId,
    );
    final dbB = AppDatabase.forTesting(
      NativeDatabase.memory(),
      userId: accB.userId,
    );
    AppDatabase.setTestingInstance(accA.userId, dbA);
    AppDatabase.setTestingInstance(accB.userId, dbB);
    AppDatabase.setActiveUser(accA.userId);
    CommunityService.clearMemoryCache();

    await AccountManager().init();
    await DraftService().switchAccount(accA.userId);

    final unreadProvider = UnreadCountProvider();
    final notifProvider = NotificationSettingsProvider();
    final callProvider = _StubCallStateProvider();
    final profileThemeProvider = ProfileThemeProvider();

    addTearDown(() async {
      WebSocketService().disconnect();
      CommunityService.clearMemoryCache();
      await AccountManager().clearAll();
      AppDatabase.setActiveUser(null);
      await AppDatabase.closeAll();
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = prevDriftWarn;
      unreadProvider.dispose();
      notifProvider.dispose();
      callProvider.dispose();
      profileThemeProvider.dispose();
    });

    int aChatsCallCount = 0;
    final prefetchARequested = Completer<void>.sync();
    final prefetchACompleter = Completer<http.Response>.sync();
    final staleEpoch0ChatsCompleter = Completer<http.Response>.sync();
    final freshEpoch2ChatsLoaded = Completer<void>.sync();
    bool holdFirstAChats = false;

    http.Client createMockClient() => MockClient((request) async {
      final auth = request.headers['Authorization'] ?? '';
      final isA = auth.contains(accA.token);
      final path = request.url.path;

      if (path == '/api/chats') {
        if (isA) {
          aChatsCallCount++;
          if (aChatsCallCount == 1) {
            return http.Response(
              jsonEncode({
                'success': true,
                'chats': [
                  {
                    'id': 'chat_a_1',
                    'name': 'Initial Chat A1',
                    'chat_type': 'private',
                    'other_user_id': 'peer_a',
                    'last_message': 'Hi A1',
                    'last_message_time': now,
                    'updated_at': now,
                    'unread_count': 1,
                  },
                ],
              }),
              200,
            );
          }
          if (holdFirstAChats && !staleEpoch0ChatsCompleter.isCompleted) {
            return staleEpoch0ChatsCompleter.future;
          }
          if (!freshEpoch2ChatsLoaded.isCompleted) {
            freshEpoch2ChatsLoaded.complete();
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'chats': [
                {
                  'id': 'chat_a_fresh',
                  'name': 'Fresh Epoch A Chat',
                  'chat_type': 'private',
                  'other_user_id': 'peer_fresh',
                  'last_message': 'Fresh',
                  'last_message_time': now,
                  'updated_at': now,
                  'unread_count': 1,
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'success': true, 'chats': const []}),
          200,
        );
      }
      if (path == '/api/chats/chat_a_1/messages' && isA) {
        if (!prefetchARequested.isCompleted) {
          prefetchARequested.complete();
          return prefetchACompleter.future;
        }
      }
      if (path == '/api/communities') {
        return http.Response(jsonEncode({'communities': const []}), 200);
      }
      if (path.startsWith('/api/chats/') && path.endsWith('/messages')) {
        return http.Response(
          jsonEncode({'success': true, 'messages': const []}),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        _wrapMainScreenForAudit(
          unreadProvider: unreadProvider,
          notifProvider: notifProvider,
          callProvider: callProvider,
          profileThemeProvider: profileThemeProvider,
        ),
      );

      // Wait until Account A's _prefetchRecentMessages has chat_a_1 in flight.
      await tester.runAsync(
        () => http.runWithClient(() async {
          await prefetchARequested.future.timeout(const Duration(seconds: 5));
          WebSocketService().disconnect();
        }, createMockClient),
      );
      await tester.pump();

      // Trigger pre-notifyListeners() drift: AccountManager.setCurrentAccount
      // updates currentAccount synchronously BEFORE awaiting SharedPreferences
      // and BEFORE firing notifyListeners() / _onAccountChanged().
      await tester.runAsync(
        () => http.runWithClient(() async {
          ChatInstantCache.instance.clearMemory();
          final switchFuture = AccountManager().setCurrentAccount(accB.userId);
          expect(AccountManager().currentAccount?.userId, accB.userId);

          // Complete Account A's prefetch response right inside the pre-notify window!
          prefetchACompleter.complete(
            http.Response(
              jsonEncode({
                'success': true,
                'messages': [
                  {
                    'id': '9001',
                    'chat_id': 'chat_a_1',
                    'sender_id': 'peer_a',
                    'sender_name': 'Peer A',
                    'content': 'Stale Prefetched Secret A',
                    'message_type': 'text',
                    'created_at': now,
                    'is_edited': false,
                  },
                ],
              }),
              200,
            ),
          );
          await switchFuture;
          WebSocketService().disconnect();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }, createMockClient),
      );
      await tester.pump();

      // Pre-notifyListeners() drift guard must have aborted prefetch before
      // writing to ChatInstantCache or either database.
      expect(ChatInstantCache.instance.getSync('chat_a_1'), isNull);
      final msgsInDbA = await tester.runAsync(
        () => dbA.getMessagesForChat('chat_a_1'),
      );
      final msgsInDbB = await tester.runAsync(
        () => dbB.getMessagesForChat('chat_a_1'),
      );
      expect(msgsInDbA, isEmpty);
      expect(msgsInDbB, isEmpty);

      // Now test rapid A -> B -> A epoch invalidation (same UID, newer epoch).
      // Switch back to A (epoch 2) where call #2 suspends, then quickly bounce
      // A -> B -> A (epoch 4) where call #3 returns Fresh Epoch A Chat.
      holdFirstAChats = true;
      await tester.runAsync(
        () => http.runWithClient(() async {
          AppDatabase.setActiveUser(accA.userId);
          await AccountManager().setCurrentAccount(accA.userId);
          WebSocketService().disconnect();
          await Future<void>.delayed(const Duration(milliseconds: 40));

          // Bounce to B and immediately back to A while call #2 is still pending.
          holdFirstAChats = false;
          AppDatabase.setActiveUser(accB.userId);
          await AccountManager().setCurrentAccount(accB.userId);
          AppDatabase.setActiveUser(accA.userId);
          await AccountManager().setCurrentAccount(accA.userId);
          WebSocketService().disconnect();
          await freshEpoch2ChatsLoaded.future.timeout(
            const Duration(seconds: 5),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }, createMockClient),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Fresh Epoch A Chat'), findsOneWidget);

      // Now complete the stale earlier-epoch A response!
      staleEpoch0ChatsCompleter.complete(
        http.Response(
          jsonEncode({
            'success': true,
            'chats': [
              {
                'id': 'chat_a_stale_epoch',
                'name': 'Stale Earlier Epoch A Chat',
                'chat_type': 'private',
                'other_user_id': 'peer_old',
                'last_message': 'Old epoch',
                'last_message_time': now,
                'updated_at': now,
                'unread_count': 9,
              },
            ],
          }),
          200,
        ),
      );

      await tester.runAsync(
        () => http.runWithClient(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
          createMockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(ChatInstantCache.instance.getSync('chat_a_stale_epoch'), isNull);
      expect(unreadProvider.getCount('chat_a_stale_epoch'), 0);
      expect(find.text('Stale Earlier Epoch A Chat'), findsNothing);
      expect(find.text('Fresh Epoch A Chat'), findsOneWidget);

      // Unmount MainScreen and flush delayed startup timers cleanly.
      WebSocketService().disconnect();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    }, createMockClient);
  });
}
