import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/transcript_cache_service.dart';
import 'package:theaver/widgets/chat/bubble_shimmer_widgets.dart';
import 'package:theaver/widgets/message/message_bubble.dart';
import 'package:theaver/widgets/message/voice_message_widget.dart';

Message _makeVoiceMessage({
  required String id,
  String? fileUrl = 'https://cdn.example.com/api/files/stream/voice/1/sample.m4a',
  bool isViewOnce = false,
  bool isBurned = false,
  int ttlSeconds = 0,
  String? expiresAt,
}) {
  return Message(
    id: id,
    chatId: 'chat_1',
    senderId: 'u_1',
    senderName: 'User 1',
    content: '',
    createdAt: '2026-12-12T12:00:00Z',
    isEdited: false,
    messageType: 'voice',
    fileUrl: fileUrl,
    isViewOnce: isViewOnce,
    isBurned: isBurned,
    ttlSeconds: ttlSeconds,
    expiresAt: expiresAt,
    sendStatus: 1,
  );
}

Widget _wrapTestApp(
  Widget child, {
  bool disableAnimations = false,
  double textScale = 1.0,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        disableAnimations: disableAnimations,
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: Center(
          child: SizedBox(width: 280, child: child),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TranscriptCacheService.instance.resetForTest();
  });

  tearDown(() {
    TranscriptCacheService.instance.resetForTest();
  });

  group('TranscriptCacheService', () {
    test('persists across restarts and resolves by messageId or canonical remote mediaUrl', () async {
      final cache = TranscriptCacheService.instance;
      await cache.init(userId: 'user_42');

      cache.put(
        messageId: '1001',
        mediaUrl: 'https://cdn.example.com/api/files/stream/voice/42/note.m4a?token=aaa',
        text: 'Привет, это тестовое голосовое',
        userId: 'user_42',
      );
      await cache.flushForTest();

      // Simulate app restart (clear in-memory cache, keep SharedPreferences).
      cache.clearMemory();
      expect(
        cache.getSync(messageId: '1001'),
        isNull,
      );

      // Reload from disk by messageId.
      final byId = await cache.get(
        messageId: '1001',
        userId: 'user_42',
      );
      expect(byId, 'Привет, это тестовое голосовое');

      // Forwarded copy has a different messageId + different auth query token,
      // but the exact same canonical media object -> resolves instantaneously!
      final byForwardedMedia = cache.getSync(
        messageId: '9999',
        mediaUrl: 'https://cdn.example.com/api/files/stream/voice/42/note.m4a?token=bbb',
      );
      expect(byForwardedMedia, 'Привет, это тестовое голосовое');
    });

    test('never indexes local filesystem paths as cross-message media keys', () async {
      final cache = TranscriptCacheService.instance;
      await cache.init(userId: 'user_42');

      expect(
        TranscriptCacheService.canonicalRemoteMediaKey('/tmp/voice_note.m4a'),
        isNull,
      );
      expect(
        TranscriptCacheService.canonicalRemoteMediaKey('file:///var/voice.wav'),
        isNull,
      );

      cache.put(
        messageId: 'm_local_1',
        mediaUrl: '/tmp/voice_note.m4a',
        text: 'Local note',
        userId: 'user_42',
      );
      expect(
        cache.getSync(messageId: 'm_local_2', mediaUrl: '/tmp/voice_note.m4a'),
        isNull,
      );
      expect(
        cache.getSync(messageId: 'm_local_1'),
        'Local note',
      );
    });

    test('isolates accounts and wipes persisted entries on clearUserDisk', () async {
      final cache = TranscriptCacheService.instance;
      await cache.init(userId: 'acc_a');
      cache.put(messageId: '10', text: 'Account A secret', userId: 'acc_a');
      await cache.flushForTest();

      // Switch to account B -> must not see account A's transcript.
      final fromB = await cache.get(messageId: '10', userId: 'acc_b');
      expect(fromB, isNull);

      cache.put(messageId: '20', text: 'Account B note', userId: 'acc_b');
      await cache.flushForTest();

      // Wipe account A from disk; account B remains intact.
      await cache.clearUserDisk('acc_a');
      expect(await cache.get(messageId: '10', userId: 'acc_a'), isNull);
      expect(await cache.get(messageId: '20', userId: 'acc_b'), 'Account B note');
    });

    test('enforces LRU maxEntries bound and cleans secondary index on eviction', () async {
      final cache = TranscriptCacheService.instance;
      await cache.init(userId: 'user_lru');

      for (int i = 0; i < TranscriptCacheService.maxEntries + 5; i++) {
        cache.put(
          messageId: 'm_$i',
          mediaUrl: 'https://cdn.example.com/api/files/stream/voice/1/v_$i.m4a',
          text: 'Text $i',
          userId: 'user_lru',
        );
      }

      expect(cache.length, TranscriptCacheService.maxEntries);
      // Oldest 5 entries evicted from both primary and media-key indexes.
      expect(
        cache.getSync(
          messageId: 'm_0',
          mediaUrl: 'https://cdn.example.com/api/files/stream/voice/1/v_0.m4a',
        ),
        isNull,
      );
      expect(cache.getSync(messageId: 'm_504'), 'Text 504');
    });

    test('isMessageCacheable strictly rejects view-once, burned, TTL, and expiring messages', () {
      expect(
        TranscriptCacheService.isMessageCacheable(_makeVoiceMessage(id: '1')),
        isTrue,
      );
      expect(
        TranscriptCacheService.isMessageCacheable(
          _makeVoiceMessage(id: '2', isViewOnce: true),
        ),
        isFalse,
      );
      expect(
        TranscriptCacheService.isMessageCacheable(
          _makeVoiceMessage(id: '3', isBurned: true),
        ),
        isFalse,
      );
      expect(
        TranscriptCacheService.isMessageCacheable(
          _makeVoiceMessage(id: '4', ttlSeconds: 30),
        ),
        isFalse,
      );
      expect(
        TranscriptCacheService.isMessageCacheable(
          _makeVoiceMessage(id: '5', expiresAt: '2026-12-13T00:00:00Z'),
        ),
        isFalse,
      );
    });
  });

  group('TheavTranscribePillContent & VoiceMessageWidget smooth toggle', () {
    testWidgets('morphs ->A into collapse chevron (v) when transcript opens and back on collapse', (tester) async {
      int transcribeTapCount = 0;
      String? transcript;
      bool isTranscribing = false;

      late StateSetter outerSetState;
      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return VoiceMessageWidget(
                messageId: 'voice_morph_1',
                audioUrl: 'https://cdn.example.com/voice_morph.m4a',
                duration: const Duration(seconds: 12),
                waveform: const [20, 50, 80, 40, 60, 30],
                sendStatus: 1,
                transcriptText: transcript,
                isTranscribing: isTranscribing,
                onTranscribeTap: () {
                  transcribeTapCount++;
                  setState(() => isTranscribing = true);
                },
              );
            },
          ),
        ),
      );

      final toggleFinder = find.byKey(const ValueKey<String>('voice_transcribe_toggle'));
      expect(find.text('→A'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsNothing);

      // Tap ->A to start transcription: remains ->A while skeleton is loading.
      await tester.tap(toggleFinder);
      await tester.pump(const Duration(milliseconds: 50));
      expect(transcribeTapCount, 1);
      expect(find.text('→A'), findsOneWidget);
      expect(find.byType(TheavBubbleTextSkeleton), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsNothing);

      // Transcript arrives -> smoothly morphs ->A into collapse chevron ("v").
      outerSetState(() {
        isTranscribing = false;
        transcript = 'Расшифрованный текст голосового';
      });
      await tester.pumpAndSettle();

      expect(find.text('Расшифрованный текст голосового'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsOneWidget);
      expect(find.byType(iconoir.NavArrowDown), findsOneWidget);
      expect(find.text('→A'), findsNothing);

      // Tap collapse chevron -> hides transcript and morphs back to ->A without re-calling onTranscribeTap.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(transcribeTapCount, 1);
      expect(find.text('Расшифрованный текст голосового'), findsNothing);
      expect(find.text('→A'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsNothing);

      // Tap ->A again -> re-opens immediately from local widget state without calling onTranscribeTap.
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(transcribeTapCount, 1);
      expect(find.text('Расшифрованный текст голосового'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsOneWidget);
    });

    testWidgets('degrades cleanly to instant swap under reduced motion and has zero overflow at 320px @ 1.3x', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _wrapTestApp(
          VoiceMessageWidget(
            messageId: 'voice_rm_1',
            audioUrl: 'https://cdn.example.com/voice_rm.m4a',
            duration: const Duration(seconds: 9),
            waveform: const [30, 70, 50, 90, 40],
            isMe: true,
            sendStatus: 1,
            timeText: '20:15',
            transcriptText: 'Короткое сообщение для проверки',
            onTranscribeTap: () {},
          ),
          disableAnimations: true,
          textScale: 1.3,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Under disableAnimations: true, TheavTranscribePillContent swaps directly without AnimatedSwitcher.
      expect(find.byType(AnimatedSwitcher), findsNothing);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('voice_transcribe_toggle')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('→A'), findsOneWidget);
      expect(find.byKey(TheavTranscribePillContent.collapseIconKey), findsNothing);
    });

    testWidgets('tapping ->A inside ScopedDoubleTapReactionDetector fires immediately with zero 300ms double-tap delay', (tester) async {
      bool tappedTranscribe = false;
      bool doubleTapped = false;
      final rowKey = GlobalKey();

      await tester.pumpWidget(
        _wrapTestApp(
          ScopedDoubleTapReactionDetector(
            targetKey: rowKey,
            enabled: true,
            onDoubleTap: () => doubleTapped = true,
            child: KeyedSubtree(
              key: rowKey,
              child: VoiceMessageWidget(
                messageId: 'voice_nodelay_1',
                audioUrl: 'https://cdn.example.com/voice_nodelay.m4a',
                duration: const Duration(seconds: 6),
                waveform: const [20, 40, 70, 50],
                sendStatus: 1,
                onTranscribeTap: () => tappedTranscribe = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey<String>('voice_transcribe_toggle')));
      // Single immediate pump (0ms elapsed, well under kDoubleTapTimeout = 300ms).
      await tester.pump();
      expect(tappedTranscribe, isTrue);
      expect(doubleTapped, isFalse);
    });
  });
}
