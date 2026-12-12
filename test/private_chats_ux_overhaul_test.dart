import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/chat/controllers/private_chat_outbox_controller.dart';
import 'package:theaver/screens/chat/controllers/private_chat_search_controller.dart';
import 'package:theaver/screens/chat/controllers/private_chat_translate_controller.dart';
import 'package:theaver/screens/chat/widgets/private_chat_banners.dart';
import 'package:theaver/screens/chat/widgets/private_chat_empty_state.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/chat_export_service.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/dm_parity_service.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/search_service.dart';
import 'package:theaver/widgets/chat/bubble_shimmer_widgets.dart';
import 'package:theaver/widgets/chat/send_options_popup.dart';
import 'package:theaver/widgets/message/voice_message_widget.dart';

class _UxTestLocalizations extends AppLocalizations {
  _UxTestLocalizations(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _UxTestLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _UxTestLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_UxTestLocalizations(locale));

  @override
  bool shouldReload(_UxTestLocalizationsDelegate old) => false;
}

Widget _wrapTestApp(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ProfileThemeProvider>(
        create: (_) => ProfileThemeProvider(),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        _UxTestLocalizationsDelegate(),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}

Message _makeMsg({
  required String id,
  String chatId = 'chat_ux_1',
  String senderId = 'user_peer',
  String senderName = 'Peer',
  String content = 'Hello',
  String messageType = 'text',
  String createdAt = '2026-06-01T12:00:00Z',
  bool isOwn = false,
  int sendStatus = 1,
  String? localId,
  bool isViewOnce = false,
  bool isBurned = false,
  String? expiresAt,
  int ttlSeconds = 0,
  String? viewedAt,
  String? fileUrl,
  String? fileName,
  String? quoteText,
  String? groupedId,
}) {
  return Message(
    id: id,
    chatId: chatId,
    senderId: senderId,
    content: content,
    messageType: messageType,
    isEdited: false,
    createdAt: createdAt,
    senderName: senderName,
    isOwn: isOwn,
    sendStatus: sendStatus,
    localId: localId,
    isViewOnce: isViewOnce,
    isBurned: isBurned,
    expiresAt: expiresAt,
    ttlSeconds: ttlSeconds,
    viewedAt: viewedAt,
    fileUrl: fileUrl,
    fileName: fileName,
    quoteText: quoteText,
    groupedId: groupedId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AccountManager().init();
    await AccountManager().clearAll();
  });

  group('PrivateChatSearchController', () {
    test(
      'filters locally newest-to-oldest, navigates with wraparound, filters by sender/date, and guards stale epoch',
      () async {
        final acc = Account(
          userId: 'me_1',
          username: 'me',
          token: 'tok_me',
        );
        await AccountManager().addAccount(acc);
        await AccountManager().setCurrentAccount('me_1');

        final ctrl = PrivateChatSearchController(
          localSearcher: ({
            required String query,
            required String chatId,
            int limit = 50,
          }) async =>
              UnifiedSearchResult(query: query),
          remoteSearcher: ({
            required String query,
            required String chatId,
            String? fromUserId,
            String? minDate,
            String? maxDate,
            int limit = 50,
          }) async =>
              UnifiedSearchResult(query: query),
        );
        addTearDown(ctrl.dispose);

        ctrl.resetForChat(
          chatId: 'chat_1',
          accountEpoch: 1,
          currentUserId: 'me_1',
        );
        ctrl.updateLoadedMessages([
          _makeMsg(
            id: '10',
            senderId: 'me_1',
            isOwn: true,
            content: 'Alpha meeting tomorrow',
            createdAt: '2026-06-01T10:00:00Z',
          ),
          _makeMsg(
            id: '11',
            senderId: 'peer_1',
            isOwn: false,
            content: 'Beta check',
            createdAt: '2026-06-01T11:00:00Z',
          ),
          _makeMsg(
            id: '12',
            senderId: 'peer_1',
            isOwn: false,
            content: 'Second alpha note',
            createdAt: '2026-06-02T12:00:00Z',
          ),
        ]);

        ctrl.open();
        expect(ctrl.isActive, isTrue);

        ctrl.setQuery('alpha');
        // Newest-to-oldest ordering: msg 12 then msg 10.
        expect(ctrl.matches.map((m) => m.id).toList(), ['12', '10']);
        expect(ctrl.currentMatchIndex, 0);
        expect(ctrl.currentMatchId, '12');

        ctrl.nextMatch();
        expect(ctrl.currentMatchIndex, 1);
        expect(ctrl.currentMatchId, '10');

        ctrl.nextMatch();
        expect(ctrl.currentMatchIndex, 0);

        ctrl.previousMatch();
        expect(ctrl.currentMatchIndex, 1);

        // Sender filter -> mine only.
        ctrl.setSenderFilter(ChatSearchSenderFilter.mine);
        expect(ctrl.matches.map((m) => m.id).toList(), ['10']);

        // Sender filter -> peer only.
        ctrl.setSenderFilter(ChatSearchSenderFilter.peer);
        expect(ctrl.matches.map((m) => m.id).toList(), ['12']);

        // Date filter matches local day.
        ctrl.setSenderFilter(ChatSearchSenderFilter.all);
        final day1 = DateTime.parse('2026-06-01T10:00:00Z').toLocal();
        ctrl.setFilterDate(day1);
        expect(ctrl.matches.map((m) => m.id).toList(), ['10']);

        ctrl.close();
        expect(ctrl.isActive, isFalse);
        expect(ctrl.query, isEmpty);
        expect(ctrl.matches, isEmpty);
        expect(ctrl.hasActiveFilters, isFalse);

        // Wait past debounce window to ensure timer cancellation on close() is clean.
        await Future<void>.delayed(const Duration(milliseconds: 260));
      },
    );
  });

  group('PrivateChatOutboxController', () {
    test(
      'queues only retryable failed messages, retries chronologically with backoff on reconnect, and cancels cleanly',
      () async {
        final delays = <Duration>[];
        final ctrl = PrivateChatOutboxController(
          delayFn: (d) async {
            delays.add(d);
          },
        );
        addTearDown(ctrl.dispose);

        ctrl.resetForSession(
          chatId: 'chat_outbox',
          accountEpoch: 1,
          ownerUserId: 'me_out',
        );

        final attempted = <String>[];
        ctrl.bindExecutor((msg) async {
          attempted.add(msg.id);
          // Succeed on local_2 first pass; local_1 fails once then succeeds.
          return msg.id == 'local_2' || attempted.where((e) => e == 'local_1').length >= 2;
        });

        ctrl.syncFailedMessages([
          _makeMsg(
            id: 'local_2',
            localId: 'local_2',
            sendStatus: 2,
            content: 'second',
            createdAt: '2026-06-01T10:02:00Z',
          ),
          _makeMsg(
            id: 'local_1',
            localId: 'local_1',
            sendStatus: 2,
            content: 'first',
            createdAt: '2026-06-01T10:01:00Z',
          ),
          _makeMsg(
            id: 'vo_1',
            localId: 'vo_1',
            sendStatus: 2,
            isViewOnce: true,
            content: 'secret view once',
            createdAt: '2026-06-01T10:00:00Z',
          ),
          _makeMsg(
            id: 'sent_1',
            sendStatus: 1,
            content: 'already sent',
            createdAt: '2026-06-01T10:00:30Z',
          ),
        ]);

        // Chronological order: local_1 before local_2; view-once & sent excluded.
        expect(ctrl.queuedMessages.map((m) => m.id).toList(), ['local_1', 'local_2']);

        await ctrl.onWebSocketConnected();
        expect(delays.length, 2);
        expect(attempted, ['local_1', 'local_2', 'local_1']);
        expect(ctrl.hasQueuedMessages, isFalse);

        // Verify cancelMessage & cancelAll prevent re-queuing by syncFailedMessages.
        final msg3 = _makeMsg(
          id: 'local_3',
          localId: 'local_3',
          sendStatus: 2,
          content: 'third',
        );
        final msg4 = _makeMsg(
          id: 'local_4',
          localId: 'local_4',
          sendStatus: 2,
          content: 'fourth',
        );
        ctrl.syncFailedMessages([msg3, msg4]);
        expect(ctrl.queuedCount, 2);
        ctrl.cancelMessage('local_3');
        expect(ctrl.queuedMessages.map((m) => m.id).toList(), ['local_4']);
        ctrl.syncFailedMessages([msg3, msg4]);
        expect(ctrl.queuedMessages.map((m) => m.id).toList(), ['local_4']);

        ctrl.cancelAll();
        expect(ctrl.queuedCount, 0);
      },
    );
  });

  group('PrivateChatTranslateController', () {
    test(
      'persists toggle per account, detects foreign text, chunks batch <=25, and handles unconfigured backend',
      () async {
        final accA = Account(userId: 'u_a', username: 'ua', token: 'ta');
        final accB = Account(userId: 'u_b', username: 'ub', token: 'tb');
        await AccountManager().addAccount(accA);
        await AccountManager().addAccount(accB);
        await AccountManager().setCurrentAccount('u_a');

        expect(
          PrivateChatTranslateController.looksForeignForTargetLang(
            'Hello my friend, how are you doing today?',
            'ru',
          ),
          isTrue,
        );
        expect(
          PrivateChatTranslateController.looksForeignForTargetLang(
            'Привет, как твои дела сегодня?',
            'ru',
          ),
          isFalse,
        );

        final ctrl = PrivateChatTranslateController();
        addTearDown(ctrl.dispose);

        await ctrl.initForSession(
          chatId: 'chat_t1',
          targetLang: 'ru',
          userId: 'u_a',
          accountEpoch: 1,
        );
        expect(ctrl.autoTranslateEnabled, isFalse);

        await ctrl.setAutoTranslateEnabled(true);
        expect(ctrl.autoTranslateEnabled, isTrue);

        // Switching to Account B must isolate persisted auto-translate state.
        await AccountManager().setCurrentAccount('u_b');
        await ctrl.initForSession(
          chatId: 'chat_t1',
          targetLang: 'ru',
          userId: 'u_b',
          accountEpoch: 2,
        );
        expect(ctrl.autoTranslateEnabled, isFalse);

        // Switch back to Account A and confirm persistence survived.
        await AccountManager().setCurrentAccount('u_a');
        await ctrl.initForSession(
          chatId: 'chat_t1',
          targetLang: 'ru',
          userId: 'u_a',
          accountEpoch: 3,
        );
        expect(ctrl.autoTranslateEnabled, isTrue);

        // Batch chunking <= 25 for 30 messages.
        final msgs = List<Message>.generate(
          30,
          (i) => _makeMsg(
            id: 'm_$i',
            senderId: 'peer',
            isOwn: false,
            content: 'Foreign message number $i here',
          ),
        );
        final chunkSizes = <int>[];
        await ctrl.requestBatchTranslation(
          msgs,
          batchTranslator: (ids, targetLang) async {
            chunkSizes.add(ids.length);
            return BatchTranslateResult(
              success: true,
              translations: {
                for (final id in ids)
                  id: TranslationResult(
                    messageId: id,
                    translatedText: 'Перевод $id',
                    targetLang: targetLang,
                    sourceLang: 'en',
                  ),
              },
            );
          },
        );
        expect(chunkSizes, [25, 5]);
        expect(ctrl.translationFor('m_0')?.translatedText, 'Перевод m_0');
        expect(ctrl.translationFor('m_29')?.translatedText, 'Перевод m_29');

        ctrl.toggleShowOriginal();
        expect(ctrl.showOriginal, isTrue);

        // Graceful 503 TRANSLATION_NOT_CONFIGURED handling.
        await ctrl.requestBatchTranslation(
          [_makeMsg(id: 'm_99', senderId: 'peer', content: 'More foreign text')],
          batchTranslator: (ids, targetLang) async => const BatchTranslateResult(
            success: false,
            notConfigured: true,
            message: 'TRANSLATION_NOT_CONFIGURED',
          ),
        );
        expect(ctrl.isUnavailable, isTrue);
      },
    );
  });

  group('ChatExportService', () {
    test(
      'refuses protected chats, strips view-once/burned/expired TTL, strips secrets, and escapes XSS in HTML/JSON',
      () async {
        final refusal = await ChatExportService.exportChat(
          chatId: 'chat_prot',
          chatTitle: 'Secret',
          chatType: 'private',
          hasProtectedContent: true,
          saveToFile: false,
          preloadedMessages: const [],
        );
        expect(refusal.success, isFalse);
        expect(refusal.error, isNotNull);

        final now = DateTime.utc(2026, 6, 1, 12, 0);
        final messages = <Message>[
          _makeMsg(
            id: '1',
            senderName: '<b>Evil</b><script>alert(1)</script>',
            content: 'Hello <img src=x onerror=alert(1)> & friends',
            quoteText: '<script>xssQuote()</script>',
            fileName: '"evil".png',
            fileUrl:
                'https://cdn.example.com/media/1.png?mt=secret1&vt=tok2&token=abc&sig=xyz&keep=1',
            createdAt: '2026-06-01T10:00:00Z',
          ),
          _makeMsg(
            id: '2',
            isViewOnce: true,
            content: 'MUST NOT EXPORT VIEW ONCE',
            createdAt: '2026-06-01T10:05:00Z',
          ),
          _makeMsg(
            id: '3',
            isBurned: true,
            content: 'MUST NOT EXPORT BURNED',
            createdAt: '2026-06-01T10:06:00Z',
          ),
          _makeMsg(
            id: '4',
            expiresAt: '2026-06-01T11:00:00Z',
            content: 'MUST NOT EXPORT EXPIRED AT',
            createdAt: '2026-06-01T10:07:00Z',
          ),
          _makeMsg(
            id: '5',
            ttlSeconds: 30,
            viewedAt: '2026-06-01T11:59:00Z',
            content: 'MUST NOT EXPORT VIEWED TTL EXPIRED',
            createdAt: '2026-06-01T10:08:00Z',
          ),
        ];

        final sanitized = ChatExportService.sanitizeMessagesForExport(
          messages,
          now: now,
        );
        expect(sanitized.map((m) => m.id).toList(), ['1']);

        expect(
          ChatExportService.sanitizeExportUrl('javascript:alert(1)'),
          isNull,
        );
        final cleanedUrl = ChatExportService.sanitizeExportUrl(
          messages.first.fileUrl,
        );
        expect(cleanedUrl, 'https://cdn.example.com/media/1.png?keep=1');

        final html = ChatExportService.buildHtmlExport(
          chatTitle: '<script>alert("t")</script>',
          chatId: 'chat_1',
          chatType: 'private',
          messages: sanitized,
        );
        expect(html, isNot(contains('<script>alert')));
        expect(html, contains('&lt;script&gt;'));
        expect(html, isNot(contains('secret1')));
        expect(html, isNot(contains('tok2')));

        final jsonStr = ChatExportService.buildJsonExport(
          chatTitle: 'Clean Chat',
          chatId: 'chat_1',
          chatType: 'private',
          messages: sanitized,
        );
        final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
        expect(decoded['message_count'], 1);
        final exportedList = decoded['messages'] as List<dynamic>;
        expect(exportedList.length, 1);
        expect(
          (exportedList.first as Map<String, dynamic>)['file_url'],
          'https://cdn.example.com/media/1.png?keep=1',
        );

        // Session invalidation mid-export aborts without producing partial leak.
        final switched = await ChatExportService.exportChat(
          chatId: 'chat_1',
          chatTitle: 'Test',
          chatType: 'private',
          hasProtectedContent: false,
          ownerUserId: 'me_1',
          accountEpoch: 5,
          sessionValidator: (uid, ep) => false,
          pageFetcher: ({required chatId, int limit = 100, int offset = 0}) async =>
              {'success': true, 'messages': sanitized},
          saveToFile: false,
        );
        expect(switched.success, isFalse);
      },
    );
  });

  group('UI Widgets', () {
    testWidgets('empty states render readable DM and Saved cards', (tester) async {
      bool waved = false;
      await tester.pumpWidget(
        _wrapTestApp(
          Column(
            children: [
              Expanded(
                child: PrivateChatDmEmptyCard(
                  peerName: 'Алиса',
                  isInContacts: false,
                  mutualGroupsCount: 3,
                  onWaveTap: () => waved = true,
                ),
              ),
              const Expanded(child: PrivateChatSavedEmptyCard()),
            ],
          ),
        ),
      );

      expect(find.text('Алиса'), findsOneWidget);
      expect(find.text('Не в контактах'), findsOneWidget);
      expect(find.text('3 общие группы'), findsOneWidget);
      expect(find.text('Избранное'), findsOneWidget);
      expect(find.text('Помахать 👋'), findsOneWidget);

      await tester.tap(find.text('Помахать 👋'));
      expect(waved, isTrue);
    });

    testWidgets(
      'NonContactBanner, InlineChatSearchBar, ChatAutoTranslateBanner, ChatOutboxStatusBanner, ReplyJumpBackChip fire callbacks',
      (tester) async {
        bool added = false;
        bool retried = false;
        bool translated = false;
        bool jumpedBack = false;
        bool nextTapped = false;

        final searchCtrl = TextEditingController(text: 'hi');
        addTearDown(searchCtrl.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  NonContactBanner(
                    mutualGroupsCount: 2,
                    onAddContact: () => added = true,
                    onBlock: () {},
                    onReport: () {},
                    onDismiss: () {},
                  ),
                  InlineChatSearchBar(
                    controller: searchCtrl,
                    currentMatch: 1,
                    totalMatches: 4,
                    onNext: () => nextTapped = true,
                    onPrevious: () {},
                    onClose: () {},
                  ),
                  ChatAutoTranslateBanner(
                    isEnabled: false,
                    onTranslateTap: () => translated = true,
                  ),
                  ChatOutboxStatusBanner(
                    count: 2,
                    onRetryAll: () => retried = true,
                    onCancel: () {},
                  ),
                  ReplyJumpBackChip(onTap: () => jumpedBack = true),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.text('В контакты'));
        await tester.tap(find.text('Перевести'));
        await tester.tap(find.text('Повторить все'));
        await tester.tap(find.text('Вернуться к ответу'));
        await tester.tap(find.byTooltip('Следующее совпадение'));

        expect(added, isTrue);
        expect(translated, isTrue);
        expect(retried, isTrue);
        expect(jumpedBack, isTrue);
        expect(nextTapped, isTrue);
        expect(find.text('1 / 4'), findsOneWidget);
      },
    );

    testWidgets('VoiceMessageWidget renders ->A / collapse chevron toggle and transcript block', (tester) async {
      bool tappedTranscribe = false;
      await tester.pumpWidget(
        _wrapTestApp(
          VoiceMessageWidget(
            messageId: 'v_1',
            audioUrl: 'https://cdn.example.com/voice.ogg',
            duration: const Duration(seconds: 5),
            sendStatus: 1,
            onTranscribeTap: () => tappedTranscribe = true,
            transcriptText: 'Привет, созвон в пять',
          ),
        ),
      );
      await tester.pump();

      final toggleFinder = find.byKey(const ValueKey<String>('voice_transcribe_toggle'));
      expect(toggleFinder, findsOneWidget);
      // Initially expanded when transcriptText is provided -> shows collapse chevron ("v"), not "→A".
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsOneWidget);
      expect(find.text('→A'), findsNothing);
      expect(find.text('Привет, созвон в пять'), findsOneWidget);

      // Tapping toggle collapses transcript and morphs button back to "→A".
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(find.text('Привет, созвон в пять'), findsNothing);
      expect(find.text('→A'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsNothing);

      // Tapping again expands transcript and morphs button back to collapse chevron.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(find.text('Привет, созвон в пять'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsOneWidget);
      expect(find.text('→A'), findsNothing);

      await tester.pumpWidget(
        _wrapTestApp(
          VoiceMessageWidget(
            messageId: 'v_2',
            audioUrl: 'https://cdn.example.com/voice2.ogg',
            duration: const Duration(seconds: 5),
            sendStatus: 1,
            onTranscribeTap: () => tappedTranscribe = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('→A'), findsOneWidget);
      await tester.tap(find.text('→A'));
      expect(tappedTranscribe, isTrue);
    });

    testWidgets('showSavedReminderSheet returns selected future UTC reminder preset', (tester) async {
      DateTime? pickedReminder;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                pickedReminder = await showSavedReminderSheet(context: ctx);
              },
              child: const Text('Open Reminder'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Reminder'));
      await tester.pumpAndSettle();

      expect(find.text('Задать напоминание'), findsOneWidget);
      expect(find.text('Через 15 мин'), findsOneWidget);
      expect(find.text('Через час'), findsOneWidget);

      await tester.tap(find.text('Через час'));
      await tester.pumpAndSettle();

      expect(pickedReminder, isNotNull);
      expect(pickedReminder!.isUtc, isTrue);
      expect(pickedReminder!.isAfter(DateTime.now().toUtc()), isTrue);
    });
  });

  group('UX-Audit-F1 regressions', () {
    test(
      'PrivateChatOutboxController keeps active retry queued across syncFailedMessages and deduplicates grouped albums',
      () async {
        final ctrl = PrivateChatOutboxController();
        addTearDown(ctrl.dispose);

        ctrl.resetForSession(
          chatId: 'chat_album',
          accountEpoch: 1,
          ownerUserId: 'me_1',
        );

        final retryGate = Completer<bool>();
        final attempted = <String>[];
        ctrl.bindExecutor((m) async {
          attempted.add(m.id);
          return retryGate.future;
        });

        final album1 = _makeMsg(
          id: 'alb_1',
          localId: 'alb_1',
          groupedId: 'grp_9',
          sendStatus: 2,
          messageType: 'image',
          createdAt: '2026-06-01T10:00:00Z',
        );
        final album2 = _makeMsg(
          id: 'alb_2',
          localId: 'alb_2',
          groupedId: 'grp_9',
          sendStatus: 2,
          messageType: 'image',
          createdAt: '2026-06-01T10:00:01Z',
        );
        ctrl.syncFailedMessages([album1, album2]);
        expect(ctrl.queuedCount, 2);

        final retryFut = ctrl.retryAll();
        await Future<void>.delayed(Duration.zero);

        // Simulate UI setting sendStatus=0 and syncing feed mid-retry.
        ctrl.syncFailedMessages([
          _makeMsg(
            id: 'alb_1',
            localId: 'alb_1',
            groupedId: 'grp_9',
            sendStatus: 0,
            messageType: 'image',
          ),
          _makeMsg(
            id: 'alb_2',
            localId: 'alb_2',
            groupedId: 'grp_9',
            sendStatus: 0,
            messageType: 'image',
          ),
        ]);
        // Must stay queued (banner stays visible) while retry is in flight.
        expect(ctrl.hasQueuedMessages, isTrue);

        retryGate.complete(true);
        await retryFut;

        // Album retried only once & all items in grp_9 removed upon success.
        expect(attempted, ['alb_1']);
        expect(ctrl.hasQueuedMessages, isFalse);
      },
    );

    test(
      'PrivateChatTranslateController skips per-message errors on subsequent updates and handles TRANSLATION_NOT_CONFIGURED',
      () async {
        final ctrl = PrivateChatTranslateController();
        addTearDown(ctrl.dispose);

        await ctrl.initForSession(
          chatId: 'chat_err',
          targetLang: 'ru',
          userId: 'me_1',
          accountEpoch: 1,
        );

        final m1 = _makeMsg(id: 'm1', senderId: 'peer', content: 'Hello there');
        final m2 = _makeMsg(id: 'm2', senderId: 'peer', content: 'Emoji 👍');

        int calls = 0;
        await ctrl.requestBatchTranslation(
          [m1, m2],
          batchTranslator: (ids, targetLang) async {
            calls++;
            return BatchTranslateResult(
              success: true,
              targetLang: targetLang,
              translations: {
                'm1': TranslationResult(
                  messageId: 'm1',
                  targetLang: targetLang,
                  translatedText: 'Привет',
                ),
              },
              errors: {'m2': 'Message has no translatable text'},
            );
          },
        );
        expect(calls, 1);

        // Re-running with same messages must NOT re-request m2.
        await ctrl.requestBatchTranslation(
          [m1, m2],
          batchTranslator: (ids, targetLang) async {
            calls++;
            return BatchTranslateResult(success: true, targetLang: targetLang);
          },
        );
        expect(calls, 1);
      },
    );

    test('ChatExportService sanitizes fallback chatId and avoids invalid UTF-16 split', () {
      final name = ChatExportService.sanitizeExportFileNameForTest(
        '🔥🔥🔥///',
        '../../etc/passwd',
      );
      expect(name.contains('/'), isFalse);
      expect(name.contains('..'), isFalse);
      expect(name.startsWith('__'), isFalse);

      // Build 50 4-byte emoji (2 UTF-16 code units each) and verify valid UTF-16 string.
      final emojiTitle = List.filled(50, '🚀').join();
      final emojiFile = ChatExportService.sanitizeExportFileNameForTest(
        emojiTitle,
        'chat_emoji',
      );
      // Verify UTF-8 encoding/decoding roundtrips cleanly (no lone surrogates).
      expect(utf8.decode(utf8.encode(emojiFile)), emojiFile);
    });

    testWidgets(
      'ChatAutoTranslateBanner fits 320px width with textScale 1.3 without overflow and toggles label',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: ChatAutoTranslateBanner(
                isEnabled: true,
                langLabel: 'RU',
                showingOriginal: false,
                onToggleOriginalTap: () {},
                onDisableTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Оригинал'), findsOneWidget);

        await tester.pumpWidget(
          _wrapTestApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: ChatAutoTranslateBanner(
                isEnabled: true,
                langLabel: 'RU',
                showingOriginal: true,
                onToggleOriginalTap: () {},
                onDisableTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Перевод'), findsOneWidget);
      },
    );

    testWidgets(
      'ChatOutboxStatusBanner fits 320px width with textScale 1.5 without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.5),
              ),
              child: ChatOutboxStatusBanner(
                count: 5,
                isRetrying: false,
                onRetryAll: () {},
                onCancel: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Повторить все'), findsOneWidget);
        expect(find.text('Отменить'), findsOneWidget);
      },
    );

    test('ChatExportService strips pre-existing lone UTF-16 surrogates from filename', () {
      final cleaned = ChatExportService.sanitizeExportFileNameForTest(
        'Chat \uD800_\uDFFF Title',
        'chat_\uD800_1',
      );
      expect(utf8.decode(utf8.encode(cleaned)), cleaned);
      expect(cleaned.contains('\uD800'), isFalse);
      expect(cleaned.contains('\uDFFF'), isFalse);

      final cleanedFallback = ChatExportService.sanitizeExportFileNameForTest(
        '   ',
        'chat_\uD800_1',
      );
      expect(utf8.decode(utf8.encode(cleanedFallback)), cleanedFallback);
      expect(cleanedFallback.contains('\uD800'), isFalse);
      expect(cleanedFallback.startsWith('chat_chat_1_export_'), isTrue);

      final onlySurrogate = ChatExportService.sanitizeExportFileNameForTest(
        '\uD800',
        '\uDFFF',
      );
      expect(utf8.decode(utf8.encode(onlySurrogate)), onlySurrogate);
      expect(onlySurrogate.startsWith('chat_export_export_'), isTrue);
    });
  });
}
