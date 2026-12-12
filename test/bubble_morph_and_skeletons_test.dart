import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/chat/controllers/private_chat_translate_controller.dart';
import 'package:theaver/screens/chat/widgets/private_chat_banners.dart';
import 'package:theaver/screens/chat/widgets/private_chat_empty_state.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/dm_parity_service.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/chat/bubble_shimmer_widgets.dart';
import 'package:theaver/widgets/chat/channel_post_card.dart';
import 'package:theaver/widgets/message/message_bubble.dart';
import 'package:theaver/widgets/message/voice_message_widget.dart';

class _MotionTestL10n extends AppLocalizations {
  _MotionTestL10n(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _MotionTestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _MotionTestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_MotionTestL10n(locale));

  @override
  bool shouldReload(_MotionTestL10nDelegate old) => false;
}

Widget _wrapMotionApp(
  Widget child, {
  bool disableAnimations = false,
  Size size = const Size(400, 800),
  double textScale = 1.0,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ProfileThemeProvider>(
        create: (_) => ProfileThemeProvider(),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        _MotionTestL10nDelegate(),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          disableAnimations: disableAnimations,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

Message _makeMessage({
  String id = 'm_1',
  String content = 'Hello there',
  bool isOwn = false,
  int sendStatus = 1,
  String messageType = 'text',
}) {
  return Message(
    id: id,
    chatId: 'chat_morph',
    senderId: isOwn ? 'me' : 'peer',
    content: content,
    messageType: messageType,
    isEdited: false,
    createdAt: '2026-12-12T12:00:00Z',
    senderName: isOwn ? 'Me' : 'Peer',
    isOwn: isOwn,
    sendStatus: sendStatus,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsService().init();
    await AccountManager().init();
    await AccountManager().clearAll();
    final acc = Account(userId: 'me', username: 'me', token: 'tok');
    await AccountManager().addAccount(acc);
    await AccountManager().setCurrentAccount('me');
    await SettingsService().reloadForUser('me');
  });

  group('Zero indeterminate CircularProgressIndicator in chat bubbles, posts, and banners', () {
    testWidgets(
      'MessageBubble uses pending clock for sendStatus==0 and skeleton for isTranslating (zero spinners)',
      (tester) async {
        await tester.pumpWidget(
          _wrapMotionApp(
            Column(
              children: [
                MessageBubble(
                  message: _makeMessage(id: 'm_send', isOwn: true, sendStatus: 0),
                  isMe: true,
                  currentUserId: 'me',
                  formatTime: (_) => '12:00',
                ),
                MessageBubble(
                  message: _makeMessage(id: 'm_tr', isOwn: false, content: 'Guten Morgen'),
                  isMe: false,
                  currentUserId: 'me',
                  formatTime: (_) => '12:01',
                  isTranslating: true,
                ),
                MessageBubble(
                  message: _makeMessage(id: 'm_auto', isOwn: false, content: 'Auto translating'),
                  isMe: false,
                  currentUserId: 'me',
                  formatTime: (_) => '12:02',
                  isAutoTranslating: true,
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(TheavPendingClockIcon), findsOneWidget);
        expect(find.byType(TheavBubbleTextSkeleton), findsOneWidget);
        expect(find.byType(TheavTextShimmerOverlay), findsWidgets);
        expect(find.byType(ShaderMask), findsOneWidget);
      },
    );

    testWidgets(
      'ChannelPostCard uses pending clock and translation skeleton with zero spinners',
      (tester) async {
        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  ChannelPostCard(
                    message: _makeMessage(
                      id: 'p_1',
                      content: 'Channel breaking news!',
                      sendStatus: 0,
                    ),
                    channelName: 'News',
                    isTranslating: true,
                  ),
                  ChannelPostCard(
                    message: _makeMessage(
                      id: 'p_2',
                      content: 'Second channel post',
                    ),
                    channelName: 'News',
                    isAutoTranslating: true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(TheavPendingClockIcon), findsOneWidget);
        expect(find.byType(TheavBubbleTextSkeleton), findsOneWidget);
        expect(find.byType(ShaderMask), findsOneWidget);
      },
    );

    testWidgets(
      'VoiceMessageWidget uses pending clock and transcript skeleton while isTranscribing (zero spinners)',
      (tester) async {
        await tester.pumpWidget(
          _wrapMotionApp(
            VoiceMessageWidget(
              messageId: 'v_1',
              audioUrl: 'https://example.com/v.ogg',
              duration: const Duration(seconds: 7),
              waveform: const [10, 40, 80, 30, 60, 20],
              isMe: true,
              sendStatus: 0,
              timeText: '12:05',
              isTranscribing: true,
              onTranscribeTap: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(TheavPendingClockIcon), findsOneWidget);
        expect(find.byType(TheavBubbleTextSkeleton), findsOneWidget);
      },
    );

    testWidgets(
      'All chat banners and empty state loading indicators use shimmers with zero spinners at 320px @ 1.3x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = TextEditingController(text: 'hello');
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  InlineChatSearchBar(
                    controller: ctrl,
                    isSearching: true,
                    onClose: () {},
                  ),
                  ChatAutoTranslateBanner(
                    isEnabled: true,
                    targetLangCode: 'ru',
                    uiLocale: 'ru',
                    isTranslating: true,
                    onToggleOriginalTap: () {},
                    onDisableTap: () {},
                  ),
                  ChatOutboxStatusBanner(
                    count: 3,
                    isRetrying: true,
                    onRetryAll: () {},
                    onCancel: () {},
                  ),
                  const PrivateChatDmEmptyCard(
                    peerName: 'Alice',
                    isMutualGroupsLoading: true,
                  ),
                ],
              ),
            ),
            size: const Size(320, 720),
            textScale: 1.3,
          ),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(TheavBannerShimmerStrip), findsNWidgets(3));
      },
    );
  });

  group('Smooth bubble morphing (AnimatedSize) and reduced-motion fallbacks', () {
    testWidgets(
      'MessageBubble smoothly interpolates width and height when manual translation skeleton and text arrive',
      (tester) async {
        final msg = _makeMessage(id: 'm_morph', content: 'Hi');

        Widget buildBubble({
          bool isTranslating = false,
          TranslationResult? tr,
        }) {
          return _wrapMotionApp(
            SingleChildScrollView(
              child: MessageBubble(
                message: msg,
                isMe: false,
                currentUserId: 'me',
                formatTime: (_) => '12:00',
                isTranslating: isTranslating,
                translation: tr,
              ),
            ),
          );
        }

        await tester.pumpWidget(buildBubble());
        await tester.pump();
        final Size initialSize =
            tester.getSize(find.byType(TheavBubbleAnimatedSize));

        // Trigger translation skeleton: size must smoothly interpolate mid-flight.
        await tester.pumpWidget(buildBubble(isTranslating: true));
        await tester.pump(const Duration(milliseconds: 60));
        final Size midSkeletonSize =
            tester.getSize(find.byType(TheavBubbleAnimatedSize));
        await tester.pump(const Duration(milliseconds: 280));
        final Size settledSkeletonSize =
            tester.getSize(find.byType(TheavBubbleAnimatedSize));

        expect(midSkeletonSize.height, greaterThan(initialSize.height));
        expect(midSkeletonSize.height, lessThan(settledSkeletonSize.height));
        expect(settledSkeletonSize.width, greaterThan(initialSize.width));

        // Transition to multi-line translated text: smooth growth again without errors.
        const longTr = TranslationResult(
          messageId: 'm_morph',
          targetLang: 'ru',
          sourceLang: 'en',
          translatedText:
              'Привет! Это длинный переведённый абзац, который занимает несколько строк в пузыре сообщения.',
        );
        await tester.pumpWidget(buildBubble(isTranslating: false, tr: longTr));
        await tester.pump(const Duration(milliseconds: 60));
        final Size midTextSize =
            tester.getSize(find.byType(TheavBubbleAnimatedSize));
        await tester.pump(const Duration(milliseconds: 300));
        final Size finalTextSize =
            tester.getSize(find.byType(TheavBubbleAnimatedSize));

        expect(finalTextSize.height, greaterThan(settledSkeletonSize.height));
        expect(midTextSize.height, greaterThan(settledSkeletonSize.height));
        expect(midTextSize.height, lessThan(finalTextSize.height));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Reduced motion disables AnimatedSize and degrades shimmer to static opacity with identical end state',
      (tester) async {
        final msg = _makeMessage(id: 'm_rm', content: 'Hello');
        const tr = TranslationResult(
          messageId: 'm_rm',
          targetLang: 'ru',
          sourceLang: 'en',
          translatedText: 'Привет',
        );

        await tester.pumpWidget(
          _wrapMotionApp(
            MessageBubble(
              message: msg,
              isMe: false,
              currentUserId: 'me',
              formatTime: (_) => '12:00',
              isAutoTranslating: true,
            ),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.byType(AnimatedSize), findsNothing);
        expect(find.byType(ShaderMask), findsNothing);
        expect(find.text('Hello'), findsOneWidget);

        // End state reaches translated text immediately on frame 0 without motion.
        await tester.pumpWidget(
          _wrapMotionApp(
            MessageBubble(
              message: msg,
              isMe: false,
              currentUserId: 'me',
              formatTime: (_) => '12:00',
              translation: tr,
              isAutoTranslation: true,
            ),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.text('Привет'), findsOneWidget);
        expect(find.text('Hello'), findsNothing);
      },
    );

    testWidgets(
      'TheavTextShimmerOverlay & TheavShimmerPulse stop cleanly when TickerMode disabled or unmounted',
      (tester) async {
        await tester.pumpWidget(
          _wrapMotionApp(
            const TickerMode(
              enabled: true,
              child: Column(
                children: [
                  TheavTextShimmerOverlay(
                    active: true,
                    child: Text('Translating...'),
                  ),
                  TheavShimmerPulse(
                    active: true,
                    child: Text('→A'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ShaderMask), findsOneWidget);

        // Disable TickerMode (simulating off-route) -> stops smoothly.
        await tester.pumpWidget(
          _wrapMotionApp(
            const TickerMode(
              enabled: false,
              child: Column(
                children: [
                  TheavTextShimmerOverlay(
                    active: true,
                    child: Text('Translating...'),
                  ),
                  TheavShimmerPulse(
                    active: true,
                    child: Text('→A'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(ShaderMask), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Outgoing vs incoming alignment and non-nested AnimatedSize invariants hold',
      (tester) async {
        final textMsg = _makeMessage(id: 'm_align', content: 'Hello');
        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  MessageBubble(
                    message: textMsg,
                    isMe: true,
                    currentUserId: 'me',
                    formatTime: (_) => '12:00',
                  ),
                  MessageBubble(
                    message: textMsg,
                    isMe: false,
                    currentUserId: 'me',
                    formatTime: (_) => '12:01',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        final animatedBoxes = tester
            .widgetList<TheavBubbleAnimatedSize>(
              find.byType(TheavBubbleAnimatedSize),
            )
            .toList();
        expect(animatedBoxes.length, 2);
        expect(animatedBoxes[0].alignment, Alignment.topRight);
        expect(animatedBoxes[1].alignment, Alignment.topLeft);

        // Voice MessageBubble must NOT nest two TheavBubbleAnimatedSize widgets.
        final voiceMsg = Message(
          id: 'm_voice_nonest',
          chatId: 'chat_1',
          senderId: 'other',
          senderName: 'Alice',
          content: '',
          messageType: 'voice',
          fileUrl: 'https://example.com/v.m4a',
          duration: 5,
          isEdited: false,
          createdAt: '2026-01-01T12:00:00Z',
        );
        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: MessageBubble(
                message: voiceMsg,
                isMe: false,
                currentUserId: 'me',
                formatTime: (_) => '12:00',
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(TheavBubbleAnimatedSize), findsOneWidget);

        // ChannelPostCard smoothly morphs body without wrapping MessageReactionsRow.
        final postMsg = _makeMessage(id: 'p_morph', content: 'Short post');
        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: ChannelPostCard(
                message: postMsg,
                channelName: 'News',
                isTranslating: false,
                reactionsOverride: const {'👍': 1},
              ),
            ),
          ),
        );
        await tester.pump();
        final double initialPostH =
            tester.getSize(find.byType(TheavBubbleAnimatedSize)).height;

        await tester.pumpWidget(
          _wrapMotionApp(
            SingleChildScrollView(
              child: ChannelPostCard(
                message: postMsg,
                channelName: 'News',
                isTranslating: true,
                reactionsOverride: const {'👍': 1},
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 60));
        final double midPostH =
            tester.getSize(find.byType(TheavBubbleAnimatedSize)).height;
        await tester.pump(const Duration(milliseconds: 280));
        final double settledPostH =
            tester.getSize(find.byType(TheavBubbleAnimatedSize)).height;

        expect(midPostH, greaterThan(initialPostH));
        expect(midPostH, lessThan(settledPostH));
        expect(tester.takeException(), isNull);

        // TheavBubbleTextSkeleton must support IntrinsicWidth and ultra-narrow widths (90px) cleanly.
        await tester.pumpWidget(
          _wrapMotionApp(
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IntrinsicWidth(
                  child: TheavBubbleTextSkeleton(
                    tintColor: Colors.white,
                    lineCount: 3,
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: TheavBubbleTextSkeleton(
                    tintColor: Colors.white,
                    lineCount: 2,
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('PrivateChatTranslateController in-flight tracking', () {
    test('isMessageInFlight reflects active batch translation cleanly', () async {
      final ctrl = PrivateChatTranslateController();
      addTearDown(ctrl.dispose);

      await ctrl.initForSession(
        chatId: 'chat_inflight',
        targetLang: 'ru',
        userId: 'me',
        accountEpoch: 1,
      );

      final gate = Completer<BatchTranslateResult>();
      final msg = _makeMessage(id: 'm_inf', content: 'Good morning everyone');

      final fut = ctrl.requestBatchTranslation(
        [msg],
        batchTranslator: (ids, targetLang) => gate.future,
      );

      expect(ctrl.isMessageInFlight('m_inf'), isTrue);
      expect(ctrl.isTranslating, isTrue);

      gate.complete(
        const BatchTranslateResult(
          success: true,
          targetLang: 'ru',
          translations: {
            'm_inf': TranslationResult(
              messageId: 'm_inf',
              targetLang: 'ru',
              sourceLang: 'en',
              translatedText: 'Доброе утро всем',
            ),
          },
        ),
      );
      await fut;

      expect(ctrl.isMessageInFlight('m_inf'), isFalse);
      expect(ctrl.isTranslating, isFalse);
      expect(ctrl.translationFor('m_inf')?.translatedText, 'Доброе утро всем');
    });
  });
}
