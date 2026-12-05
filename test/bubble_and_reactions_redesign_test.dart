import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/media_album.dart';
import 'package:theaver/models/theav_media_item.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/screens/settings/chat_settings_screen.dart';
import 'package:theaver/screens/settings/settings_search_index.dart';
import 'package:theaver/services/chat_instant_cache.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/widgets/chat/reactions_panel.dart';
import 'package:theaver/widgets/chat/theav_avatar_stack.dart';
import 'package:theaver/widgets/media_viewer/theav_media_viewer.dart';
import 'package:theaver/widgets/message/bubble_tail_painter.dart';
import 'package:theaver/widgets/message/document_message_widget.dart';
import 'package:theaver/widgets/message/group_message_avatar_row.dart';
import 'package:theaver/widgets/message/media_album_layout.dart';
import 'package:theaver/widgets/message/media_album_widget.dart';
import 'package:theaver/widgets/message/message_bubble.dart';
import 'package:theaver/widgets/message/sticker_message_widget.dart';
import 'package:theaver/widgets/theme/viewport_gradient_box.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _TestL10n extends AppLocalizations {
  _TestL10n(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _TestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _TestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async => _TestL10n(locale);

  @override
  bool shouldReload(_TestL10nDelegate old) => false;
}

const TheavPalette _testPalette = TheavPalette(
  primary: Color(0xFF2B82F6),
  onPrimary: Colors.white,
  background: Color(0xFFF3F5F8),
  surface: Colors.white,
  onSurface: Color(0xFF14181F),
  appBarBackground: Colors.white,
  appBarForeground: Color(0xFF14181F),
  chatBubbleOutgoing: Color(0xFF2B82F6),
  chatBubbleOutgoingText: Colors.white,
  chatBubbleOutgoingSubtext: Color(0xCCFFFFFF),
  chatBubbleIncoming: Color(0xFFFFFFFF),
  chatBubbleIncomingText: Color(0xFF14181F),
  chatBubbleIncomingSubtext: Color(0xFF6B7280),
  chatDateBadge: Color(0x55000000),
  chatDateBadgeText: Colors.white,
);

const TheavWallpaper _testWallpaper = TheavWallpaper(
  type: 'solid',
  backgroundColor: Color(0xFFF3F5F8),
);

Message _msg({
  required String id,
  String senderId = 'u1',
  String content = 'Hello',
  String messageType = 'text',
  String createdAt = '2026-12-05T10:00:00Z',
  String? fileUrl,
  String? fileName,
  int? mediaWidth,
  int? mediaHeight,
  String? groupedId,
  bool isRound = false,
  Map<String, dynamic>? replyMarkup,
  Map<String, int> reactions = const {},
  Set<String> myReactions = const {},
  Map<String, List<ReactionUser>> reactionUsers = const {},
  Map<String, ReactionCustomMeta> reactionCustomMeta = const {},
}) {
  final Map<String, dynamic> payload = {
    if (mediaWidth != null) 'width': mediaWidth,
    if (mediaHeight != null) 'height': mediaHeight,
    if (replyMarkup != null) 'reply_markup': replyMarkup,
  };
  return Message(
    id: id,
    chatId: 'c1',
    senderId: senderId,
    senderName: 'Alice',
    content: content,
    messageType: messageType,
    isEdited: false,
    createdAt: createdAt,
    fileUrl: fileUrl,
    fileName: fileName,
    groupedId: groupedId,
    isRound: isRound,
    mediaPayload: payload.isNotEmpty ? payload : null,
    reactions: reactions,
    myReactions: myReactions,
    reactionUsers: reactionUsers,
    reactionCustomMeta: reactionCustomMeta,
  );
}

Widget _wrapApp(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('en')],
    localizationsDelegates: const [
      _TestL10nDelegate(),
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    theme: theme ??
        ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
          extensions: const [
            TheavThemeExtension(
              palette: _testPalette,
              wallpaper: _testWallpaper,
              bubbleRadius: 16.0,
              messageFontSize: 15.0,
            ),
          ],
        ),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  setUpAll(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });
  group('Unified Telegram Bubble Path & Surface Style', () {
    test('buildTelegramBubblePath extends symmetrically by horizontalOutset when hasTail is true',
        () {
      const rect = Rect.fromLTWH(0, 0, 200, 60);

      final outPath = buildTelegramBubblePath(
        rect,
        computeClusterBubbleBorderRadius(
          isMe: true,
          isFirstInCluster: true,
          isLastInCluster: true,
        ),
        isMe: true,
        hasTail: true,
      );
      final outBounds = outPath.getBounds();
      expect(outBounds.left, closeTo(0.0, 0.2));
      expect(
        outBounds.right,
        closeTo(rect.right + BubbleTailPainter.horizontalOutset, 0.5),
      );
      expect(outBounds.top, closeTo(0.0, 0.2));
      expect(outBounds.bottom, closeTo(rect.bottom, 0.2));

      final inPath = buildTelegramBubblePath(
        rect,
        computeClusterBubbleBorderRadius(
          isMe: false,
          isFirstInCluster: true,
          isLastInCluster: true,
        ),
        isMe: false,
        hasTail: true,
      );
      final inBounds = inPath.getBounds();
      expect(
        inBounds.left,
        closeTo(rect.left - BubbleTailPainter.horizontalOutset, 0.5),
      );
      expect(inBounds.right, closeTo(rect.right, 0.2));

      final noTailPath = buildTelegramBubblePath(
        rect,
        computeClusterBubbleBorderRadius(
          isMe: true,
          isFirstInCluster: true,
          isLastInCluster: false,
        ),
        isMe: true,
        hasTail: false,
      );
      expect(noTailPath.getBounds().right, closeTo(rect.right, 0.1));
      expect(noTailPath.getBounds().left, closeTo(rect.left, 0.1));
    });

    test('buildTelegramBubblePath clamps short bubbles cleanly and suppresses tail on sharp corners',
        () {
      const shortRect = Rect.fromLTWH(0, 0, 120, 28);
      final shortPath = buildTelegramBubblePath(
        shortRect,
        computeClusterBubbleBorderRadius(
          isMe: true,
          isFirstInCluster: true,
          isLastInCluster: true,
          outerRadius: 24.0,
        ),
        isMe: true,
        hasTail: true,
      );
      final shortBounds = shortPath.getBounds();
      expect(shortBounds.width.isFinite, isTrue);
      expect(shortBounds.height.isFinite, isTrue);
      expect(shortBounds.top, greaterThanOrEqualTo(-0.5));
      expect(shortBounds.bottom, lessThanOrEqualTo(shortRect.bottom + 0.5));

      final sharpPath = buildTelegramBubblePath(
        const Rect.fromLTWH(0, 0, 160, 48),
        BorderRadius.circular(1.0),
        isMe: true,
        hasTail: true,
      );
      expect(sharpPath.getBounds().right, closeTo(160.0, 0.1));
    });

    test('BubbleSurfaceStyle.resolve applies fallback overlay tint for highlighted gradient bubbles',
        () {
      final baseTheme = ThemeData.light();
      final customExt = TheavThemeExtension(
        palette: _testPalette.copyWith(
          chatBubbleOutgoingGradient: const [
            Color(0xFF3366FF),
            Color(0xFF00CC99),
          ],
        ),
        wallpaper: _testWallpaper,
        bubbleRadius: 16.0,
        messageFontSize: 15.0,
      );

      final normal = BubbleSurfaceStyle.resolve(
        theme: baseTheme,
        themeExt: customExt,
        isMe: true,
        isHighlighted: false,
      );
      expect(normal.hasGradient, isTrue);
      expect(normal.selectionOverlayTint, isNull);

      final highlighted = BubbleSurfaceStyle.resolve(
        theme: baseTheme,
        themeExt: customExt,
        isMe: true,
        isHighlighted: true,
      );
      expect(highlighted.hasGradient, isTrue);
      expect(highlighted.selectionOverlayTint, isNotNull);
    });
  });

  group('Sender Clustering & Media Album Geometry', () {
    test('areMessagesInSameSenderCluster splits across bubbleless items, inline keyboards, and time gaps',
        () {
      final t1 = _msg(id: '1', createdAt: '2026-12-05T10:00:00Z');
      final t2 = _msg(id: '2', createdAt: '2026-12-05T10:02:00Z');
      final sticker = _msg(
        id: '3',
        messageType: 'sticker',
        createdAt: '2026-12-05T10:02:10Z',
      );
      final roundVid = _msg(
        id: '4',
        messageType: 'video',
        isRound: true,
        createdAt: '2026-12-05T10:02:20Z',
      );
      final withKeyboard = _msg(
        id: '5',
        createdAt: '2026-12-05T10:02:30Z',
        replyMarkup: {
          'inline_keyboard': [
            [
              {'text': 'OK', 'callback_data': 'ok'}
            ]
          ],
        },
      );
      final lateMsg = _msg(id: '6', createdAt: '2026-12-05T10:15:00Z');

      expect(areMessagesInSameSenderCluster(t1, t2), isTrue);
      expect(areMessagesInSameSenderCluster(t2, sticker), isFalse);
      expect(areMessagesInSameSenderCluster(t2, roundVid), isFalse);
      // Messages with inline keyboards end the cluster below them
      expect(
        isLastInSenderCluster(current: withKeyboard, newerNeighbor: t2),
        isTrue,
      );
      expect(
        isFirstInSenderCluster(current: t2, olderNeighbor: withKeyboard),
        isTrue,
      );
      expect(areMessagesInSameSenderCluster(t2, lateMsg), isFalse);
    });

    test('MediaAlbumLayoutCalculator preserves exact 2dp vertical seams under maxHeight clamping',
        () {
      final items = List.generate(
        6,
        (i) => MediaAlbumItem(
          message: _msg(
            id: 'p$i',
            messageType: 'image',
            fileUrl: '/img/$i.jpg',
            mediaWidth: 900,
            mediaHeight: 1600,
          ),
          index: i,
          totalCount: 6,
        ),
      );
      final layout = MediaAlbumLayoutCalculator.computeLayout(
        items: items,
        maxWidth: 280.0,
        maxHeight: 260.0,
        isMe: true,
      );

      expect(layout.totalHeight, closeTo(260.0, 0.5));

      final rowBottoms = <double, double>{};
      for (final pos in layout.positions) {
        final key = (pos.top * 10).round() / 10.0;
        final bottom = pos.top + pos.height;
        rowBottoms[key] = rowBottoms.containsKey(key)
            ? (rowBottoms[key]! > bottom ? rowBottoms[key]! : bottom)
            : bottom;
      }
      final sortedTops = rowBottoms.keys.toList()..sort();
      expect(sortedTops.length, greaterThanOrEqualTo(2));
      for (int i = 0; i < sortedTops.length - 1; i++) {
        final gap = sortedTops[i + 1] - rowBottoms[sortedTops[i]]!;
        expect(gap, closeTo(MediaAlbumLayoutCalculator.spacing, 0.15));
      }
    });

    testWidgets('Captionless MediaAlbumWidget wraps inside ViewportGradientBox with unified tail',
        (tester) async {
      final firstMsg = _msg(
        id: 'a1',
        messageType: 'image',
        content: '',
        fileUrl: null,
        mediaWidth: 800,
        mediaHeight: 600,
        groupedId: 'grp1',
      );
      final secondMsg = _msg(
        id: 'a2',
        messageType: 'image',
        content: '',
        fileUrl: null,
        mediaWidth: 800,
        mediaHeight: 600,
        groupedId: 'grp1',
      );
      final album = MediaAlbum(
        groupedId: 'grp1',
        primaryMessage: firstMsg,
        items: [
          MediaAlbumItem(message: firstMsg, index: 0, totalCount: 2),
          MediaAlbumItem(message: secondMsg, index: 1, totalCount: 2),
        ],
      );

      await tester.pumpWidget(
        _wrapApp(
          MediaAlbumWidget(
            album: album,
            isMe: true,
            currentUserId: 'u1',
            isFirstInCluster: true,
            isLastInCluster: true,
            formatTime: (_) => '10:00',
          ),
        ),
      );
      await tester.pump();

      final boxFinder = find.byType(ViewportGradientBox);
      expect(boxFinder, findsOneWidget);
      final box = tester.widget<ViewportGradientBox>(boxFinder);
      expect(box.hasTail, isTrue);
      expect(box.isMe, isTrue);
      expect(box.solidColor?.a ?? 0.0, greaterThan(0.5));
    });

    testWidgets('Standalone document MessageBubble renders inside a non-transparent ViewportGradientBox',
        (tester) async {
      final docMsg = _msg(
        id: 'd1',
        messageType: 'document',
        content: '',
        fileUrl: '/uploads/report.pdf',
        fileName: 'report.pdf',
      );

      await tester.pumpWidget(
        _wrapApp(
          MessageBubble(
            message: docMsg,
            isMe: false,
            currentUserId: 'me',
            isFirstInCluster: true,
            isLastInCluster: true,
            formatTime: (_) => '10:05',
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DocumentMessageWidget), findsOneWidget);
      final box = tester.widget<ViewportGradientBox>(
        find.byType(ViewportGradientBox),
      );
      expect(box.hasTail, isTrue);
      expect(box.solidColor?.a ?? 0.0, greaterThan(0.5));
    });

    testWidgets('MessageBubble places reactions inside text bubble and outside captionless sticker',
        (tester) async {
      final textMsg = _msg(
        id: 'm1',
        content: 'Nice message!',
        reactions: const {'👍': 2},
        myReactions: const {'👍'},
      );
      await tester.pumpWidget(
        _wrapApp(
          MessageBubble(
            message: textMsg,
            isMe: true,
            currentUserId: 'u1',
            formatTime: (_) => '10:00',
            reactions: textMsg.reactions,
            myReactions: textMsg.myReactions,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final textRow = tester.widget<MessageReactionsRow>(
        find.byType(MessageReactionsRow),
      );
      expect(textRow.surfaceContext, ReactionSurfaceContext.insideOutgoing);
      expect(
        find.descendant(
          of: find.byType(ViewportGradientBox),
          matching: find.byType(MessageReactionsRow),
        ),
        findsOneWidget,
      );

      final stickerMsg = _msg(
        id: 'm2',
        messageType: 'sticker',
        content: '',
        fileUrl: '/stickers/s1.webp',
        reactions: const {'🔥': 1},
        myReactions: const {'🔥'},
      );
      await tester.pumpWidget(
        _wrapApp(
          MessageBubble(
            message: stickerMsg,
            isMe: false,
            currentUserId: 'me',
            formatTime: (_) => '10:01',
            reactions: stickerMsg.reactions,
            myReactions: stickerMsg.myReactions,
          ),
        ),
      );
      await tester.pump();

      final stickerRow = tester.widget<MessageReactionsRow>(
        find.byType(MessageReactionsRow),
      );
      expect(stickerRow.surfaceContext, ReactionSurfaceContext.outsideMedia);
    });
  });

  group('ParsedMessageReactions, Sync Engine & Animation Bus', () {
    test('mergeFromWebSocket preserves local myReactions when another user reacts', () {
      final merged = ParsedMessageReactions.mergeFromWebSocket(
        {
          'message_id': 'm1',
          'user_id': 'other_user',
          'emoji': '🔥',
          'action': 'added',
          'reactions': [
            {
              'emoji': '👍',
              'count': 1,
              'is_mine': false,
              'users': [
                {'user_id': 'me', 'display_name': 'Me'},
              ],
            },
            {
              'emoji': '🔥',
              'count': 1,
              'is_mine': false,
              'users': [
                {'user_id': 'other_user', 'display_name': 'Other'},
              ],
            },
          ],
        },
        currentUserId: 'me',
        existingMyReactions: {'👍'},
      );

      expect(merged.counts, {'👍': 1, '🔥': 1});
      expect(merged.myReactions, {'👍'});
      expect(merged.users['🔥']?.first.userId, 'other_user');
    });

    test('mergeFromWebSocket adopts authoritative FIFO eviction on own user event', () {
      final merged = ParsedMessageReactions.mergeFromWebSocket(
        {
          'message_id': 'm1',
          'user_id': 'me',
          'emoji': '🎉',
          'action': 'added',
          'reactions': [
            {'emoji': '🔥', 'count': 1, 'is_mine': true},
            {'emoji': '🎉', 'count': 1, 'is_mine': true},
          ],
        },
        currentUserId: 'me',
        existingMyReactions: {'👍', '🔥'},
      );

      expect(merged.myReactions, {'🔥', '🎉'});
      expect(merged.counts.containsKey('👍'), isFalse);
    });

    test('applyOptimisticToggle enforces FIFO limit, adds selfUser avatar, and clears Drift JSON when empty',
        () {
      const self = ReactionUser(userId: 'me', displayName: 'Me', avatarUrl: '/me.jpg');
      var snap = const ParsedMessageReactions(
        counts: {},
        myReactions: {},
        users: {},
        customMeta: {},
      );

      snap = snap.applyOptimisticToggle('👍', maxPerUser: 2, selfUser: self);
      expect(snap.counts, {'👍': 1});
      expect(snap.myReactions, {'👍'});
      expect(snap.users['👍']?.first.userId, 'me');

      snap = snap.applyOptimisticToggle('❤️', maxPerUser: 2, selfUser: self);
      expect(snap.counts, {'👍': 1, '❤️': 1});
      expect(snap.myReactions, {'👍', '❤️'});

      snap = snap.applyOptimisticToggle('🔥', maxPerUser: 2, selfUser: self);
      expect(snap.counts, {'❤️': 1, '🔥': 1});
      expect(snap.myReactions, {'❤️', '🔥'});
      expect(snap.users.containsKey('👍'), isFalse);

      final encoded = snap.toDriftJson();
      expect(encoded, isNotNull);

      snap = snap.applyOptimisticToggle('❤️', maxPerUser: 2, selfUser: self);
      snap = snap.applyOptimisticToggle('🔥', maxPerUser: 2, selfUser: self);
      expect(snap.counts, isEmpty);
      expect(snap.myReactions, isEmpty);
      final emptyJson = snap.toDriftJson();
      final reparsed = ParsedMessageReactions.parse(jsonDecode(emptyJson));
      expect(reparsed.counts, isEmpty);
      expect(reparsed.myReactions, isEmpty);
    });

    test('ChatInstantCache.messagesEqual detects reaction count, myReactions, and reactor changes',
        () {
      final a = _msg(
        id: '1',
        reactions: const {'👍': 1},
        myReactions: const {'👍'},
        reactionUsers: const {
          '👍': [ReactionUser(userId: 'u1', displayName: 'Alice')],
        },
      );
      final same = _msg(
        id: '1',
        reactions: const {'👍': 1},
        myReactions: const {'👍'},
        reactionUsers: const {
          '👍': [ReactionUser(userId: 'u1', displayName: 'Alice')],
        },
      );
      final diffCount = _msg(
        id: '1',
        reactions: const {'👍': 2},
        myReactions: const {'👍'},
      );
      final diffMine = _msg(
        id: '1',
        reactions: const {'👍': 1},
        myReactions: const {},
      );
      final diffUsers = _msg(
        id: '1',
        reactions: const {'👍': 1},
        myReactions: const {'👍'},
        reactionUsers: const {},
      );

      expect(ChatInstantCache.messagesEqual([a], [same]), isTrue);
      expect(ChatInstantCache.messagesEqual([a], [diffCount]), isFalse);
      expect(ChatInstantCache.messagesEqual([a], [diffMine]), isFalse);
      expect(ChatInstantCache.messagesEqual([a], [diffUsers]), isFalse);
    });

    testWidgets('MessageReactionsRow switches from avatars to numeric counter when totalReactors > 5',
        (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          const MessageReactionsRow(
            reactions: {'👍': 3, '🔥': 3},
            myReactions: {'👍'},
            reactionUsers: {
              '👍': [
                ReactionUser(userId: '1', displayName: 'A'),
                ReactionUser(userId: '2', displayName: 'B'),
                ReactionUser(userId: '3', displayName: 'C'),
              ],
              '🔥': [
                ReactionUser(userId: '4', displayName: 'D'),
                ReactionUser(userId: '5', displayName: 'E'),
                ReactionUser(userId: '6', displayName: 'F'),
              ],
            },
            showAvatars: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TheavAvatarStack), findsNothing);
      expect(find.text('3'), findsNWidgets(2));
    });

    test('ReactionAnimationBus normalizes variation selectors on recordOrigin/consumeOrigin', () {
      ReactionAnimationBus.recordOrigin(
        messageId: 'm42',
        emoji: '❤️',
        globalOrigin: const Offset(120, 240),
      );
      final consumed = ReactionAnimationBus.consumeOrigin('m42', '❤');
      expect(consumed, const Offset(120, 240));
      expect(ReactionAnimationBus.consumeOrigin('m42', '❤️'), isNull);
    });

    testWidgets(
      'MessageBubble smoothly animates height on 1st reaction add & last reaction remove without ClipRect slicing',
      (tester) async {
        Map<String, int> reactions = const {};
        Set<String> myReactions = const {};
        late StateSetter outerSetState;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return _wrapApp(
                MessageBubble(
                  message: _msg(
                    id: 'smooth_1',
                    content: 'Hi',
                    reactions: reactions,
                    myReactions: myReactions,
                  ),
                  isMe: true,
                  currentUserId: 'u1',
                  formatTime: (_) => '12:00',
                  reactions: reactions,
                  myReactions: myReactions,
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        final double emptyHeight =
            tester.getSize(find.byType(ViewportGradientBox)).height;

        // Add 1st reaction -> must grow gradually, not snap instantly on frame 1
        outerSetState(() {
          reactions = const {'❤️': 1};
          myReactions = const {'❤️'};
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        final double midAddHeight =
            tester.getSize(find.byType(ViewportGradientBox)).height;
        expect(midAddHeight, greaterThan(emptyHeight + 1.0));

        // Verify zero SizeTransition clipping and Clip.none on AnimatedSize
        expect(
          find.descendant(
            of: find.byType(MessageReactionsRow),
            matching: find.byType(SizeTransition),
          ),
          findsNothing,
        );
        final animatedSize = tester.widget<AnimatedSize>(
          find.descendant(
            of: find.byType(MessageReactionsRow),
            matching: find.byType(AnimatedSize),
          ),
        );
        expect(animatedSize.clipBehavior, Clip.none);

        await tester.pumpAndSettle();
        final double fullHeight =
            tester.getSize(find.byType(ViewportGradientBox)).height;
        expect(fullHeight, greaterThan(midAddHeight + 1.0));

        // Remove last reaction -> must start collapsing immediately, not snap
        outerSetState(() {
          reactions = const {};
          myReactions = const {};
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        final double midRemoveHeight =
            tester.getSize(find.byType(ViewportGradientBox)).height;
        expect(midRemoveHeight, lessThan(fullHeight - 1.0));
        expect(midRemoveHeight, greaterThan(emptyHeight + 1.0));

        await tester.pumpAndSettle();
        final double finalHeight =
            tester.getSize(find.byType(ViewportGradientBox)).height;
        expect(finalHeight, closeTo(emptyHeight, 0.5));
      },
    );

    testWidgets(
      'ScopedDoubleTapReactionDetector blocks double-tap on interactive emoji/sticker/GIF while allowing empty side space',
      (tester) async {
        int doubleTapCount = 0;
        int gifTapCount = 0;
        final bubbleKey = GlobalKey();

        final gifMsg = _msg(
          id: 'gif_1',
          messageType: 'gif',
          content: '',
          fileUrl: 'https://example.com/funny.gif',
          mediaWidth: 200,
          mediaHeight: 150,
        );

        await tester.pumpWidget(
          _wrapApp(
            SizedBox(
              width: 400,
              child: ScopedDoubleTapReactionDetector(
                targetKey: bubbleKey,
                onDoubleTap: () => doubleTapCount++,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: MessageBubble(
                    key: bubbleKey,
                    message: gifMsg,
                    isMe: false,
                    currentUserId: 'me',
                    formatTime: (_) => '12:00',
                    onMediaTap: (_, {localFilePath}) => gifTapCount++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(GifMessageWidget), findsOneWidget);

        // Single tap ON the GIF fires immediately on frame 0 without waiting 300ms
        final Offset gifCenter = tester.getCenter(find.byType(GifMessageWidget));
        await tester.tapAt(gifCenter);
        await tester.pump();
        expect(gifTapCount, 1);

        // Rapid double-tap ON the GIF must NOT trigger double-tap reaction
        await tester.tapAt(gifCenter);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(gifCenter);
        await tester.pump(const Duration(milliseconds: 350));
        expect(doubleTapCount, 0);
        expect(gifTapCount, greaterThanOrEqualTo(3));

        // Double-tap on empty space to the RIGHT of the GIF MUST trigger reaction
        final Rect rowRect = tester.getRect(find.byType(MessageBubble));
        final Offset emptySidePoint = Offset(rowRect.right - 12.0, rowRect.center.dy);
        await tester.tapAt(emptySidePoint);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(emptySidePoint);
        await tester.pump(const Duration(milliseconds: 350));
        expect(doubleTapCount, 1);
      },
    );

    testWidgets(
      'Standalone GIF viewer renders Save-to-GIF and Forward quick action pills without swipe strip',
      (tester) async {
        bool forwarded = false;
        final gifItem = TheavMediaItem.fromMessage(
          _msg(
            id: 'gif_standalone',
            messageType: 'gif',
            content: '',
            fileUrl: 'https://example.com/cat.gif',
            mediaWidth: 320,
            mediaHeight: 240,
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            TheavMediaViewer(
              items: [gifItem],
              initialIndex: 0,
              config: TheavMediaViewerConfig(
                onForwardItem: (_, __) {
                  forwarded = true;
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('GIF'), findsOneWidget);
        expect(find.text('Сохранить в GIF'), findsOneWidget);
        expect(find.text('Переслать'), findsOneWidget);

        await tester.tap(find.text('Переслать'));
        await tester.pump();
        expect(forwarded, isTrue);
      },
    );

    testWidgets(
      'Captionless visual MediaAlbumWidget renders MessageReactionsRow inside ViewportGradientBox',
      (tester) async {
        final m1 = _msg(
          id: 'alb_rx_1',
          messageType: 'image',
          content: '',
          fileUrl: null,
          mediaWidth: 800,
          mediaHeight: 600,
          groupedId: 'g_rx_1',
          reactions: const {'❤️': 2, '🔥': 1},
          myReactions: const {'❤️'},
        );
        final m2 = _msg(
          id: 'alb_rx_2',
          messageType: 'image',
          content: '',
          fileUrl: null,
          mediaWidth: 800,
          mediaHeight: 600,
          groupedId: 'g_rx_1',
        );
        final album = MediaAlbum(
          groupedId: 'g_rx_1',
          kind: MediaAlbumKind.visual,
          primaryMessage: m1,
          items: [
            MediaAlbumItem(message: m1, index: 0, totalCount: 2),
            MediaAlbumItem(message: m2, index: 1, totalCount: 2),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(
            MediaAlbumWidget(
              album: album,
              isMe: true,
              currentUserId: 'u1',
              formatTime: (_) => '12:00',
              reactions: const {'❤️': 2, '🔥': 1},
              myReactions: const {'❤️'},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final reactionsInsideBubble = find.descendant(
          of: find.byType(ViewportGradientBox),
          matching: find.byType(MessageReactionsRow),
        );
        expect(reactionsInsideBubble, findsOneWidget);

        final rowWidget = tester.widget<MessageReactionsRow>(reactionsInsideBubble);
        expect(rowWidget.surfaceContext, ReactionSurfaceContext.insideOutgoing);
      },
    );

    testWidgets(
      'MessageReactionsRow wraps static emoji inside uniform 20x20 FittedBox to prevent size jumps and clipping',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const MessageReactionsRow(
              reactions: {'🔥': 1},
              myReactions: {'🔥'},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final fittedFinder = find.descendant(
          of: find.byType(MessageReactionsRow),
          matching: find.byType(FittedBox),
        );
        expect(fittedFinder, findsOneWidget);

        final fittedWidget = tester.widget<FittedBox>(fittedFinder);
        expect(fittedWidget.fit, BoxFit.contain);

        final iconBoxFinder = find.ancestor(
          of: fittedFinder,
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 20.0 && w.height == 20.0,
          ),
        );
        expect(iconBoxFinder, findsOneWidget);
      },
    );

    testWidgets(
      'Quick Reaction setting persists, surfaces first in quick strip, is searchable, and updates via ChatSettingsScreen picker',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        addTearDown(() async {
          await SettingsService().setQuickReaction(
            SettingsService.defaultQuickReaction,
          );
        });

        await SettingsService().setQuickReaction('❤️');
        expect(SettingsService().quickReaction, '❤️');

        // Search index discovers Quick Reaction in both Russian and English
        final entries = SettingsSearchIndex.defaultEntries();
        expect(
          SettingsSearchIndex.filter(entries, 'быстрая реакция')
              .map((e) => e.id),
          contains('quick_reaction'),
        );
        expect(
          SettingsSearchIndex.filter(entries, 'quick reaction')
              .map((e) => e.id),
          contains('quick_reaction'),
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              _TestL10nDelegate(),
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('en')],
            locale: const Locale('en'),
            theme: ThemeData(
              useMaterial3: true,
              extensions: const [
                TheavThemeExtension(
                  palette: _testPalette,
                  wallpaper: _testWallpaper,
                  bubbleRadius: 16.0,
                ),
              ],
            ),
            home: const ChatSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        final tileFinder =
            find.byKey(const ValueKey('chat_settings_quick_reaction_tile'));
        expect(tileFinder, findsOneWidget);

        await tester.tap(tileFinder);
        await tester.pumpAndSettle();

        final fireOption = find.byKey(const ValueKey('quick_reaction_option_🔥'));
        expect(fireOption, findsOneWidget);

        await tester.tap(fireOption);
        await tester.pumpAndSettle();

        expect(SettingsService().quickReaction, '🔥');
        expect(SettingsService().quickReactionNotifier.value, '🔥');

        final quickStrip = ReactionRecentsService.instance.getQuickEmojis();
        expect(quickStrip.first, '🔥');
      },
    );
  });
}
