import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/widgets/chat/reactions_panel.dart';
import 'package:theaver/widgets/chat/theav_avatar_stack.dart';
import 'package:theaver/services/chat_service.dart';

Widget createTestApp(Widget child) {
  return MaterialApp(
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.deepPurple,
        primaryContainer: const Color(0xFFE8DEF8),
      ),
    ),
    home: Scaffold(
      body: Center(child: child),
    ),
  );
}

void main() {
  group('MessageReactionsRow Widget Tests', () {
    testWidgets('Renders reaction badges and counts properly', (WidgetTester tester) async {
      await tester.pumpWidget(
        createTestApp(
          const MessageReactionsRow(
            reactions: {'👍': 3, '❤️': 1},
            myReactions: {'👍'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('👍'), findsOneWidget);
      expect(find.text('❤️'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('Highlights user selected reactions with distinct adaptive fill and no border jump',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        createTestApp(
          const MessageReactionsRow(
            reactions: {'🔥': 2, '🎉': 5},
            myReactions: {'🔥'},
            surfaceContext: ReactionSurfaceContext.insideIncoming,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final animatedContainers = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .toList();

      expect(animatedContainers.length, 2);
      final selectedDeco = animatedContainers[0].decoration as BoxDecoration;
      final unselectedDeco = animatedContainers[1].decoration as BoxDecoration;
      expect(selectedDeco.border, isNull);
      expect(unselectedDeco.border, isNull);
      expect(selectedDeco.color, isNot(equals(unselectedDeco.color)));
    });

    testWidgets('Shows TheavAvatarStack mini avatars for small DM/group reaction counts',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        createTestApp(
          const MessageReactionsRow(
            reactions: {'🔥': 2},
            myReactions: {'🔥'},
            reactionUsers: {
              '🔥': [
                ReactionUser(userId: '1', displayName: 'Alice'),
                ReactionUser(userId: '2', displayName: 'Bob'),
              ],
            },
            showAvatars: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TheavAvatarStack), findsOneWidget);
      expect(find.text('2'), findsNothing);
    });

    testWidgets('Hides mini avatars when showAvatars is false (e.g. channels)',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        createTestApp(
          const MessageReactionsRow(
            reactions: {'🔥': 2},
            myReactions: {'🔥'},
            reactionUsers: {
              '🔥': [
                ReactionUser(userId: '1', displayName: 'Alice'),
                ReactionUser(userId: '2', displayName: 'Bob'),
              ],
            },
            showAvatars: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TheavAvatarStack), findsNothing);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('Tapping a badge calls onTap callback with correct emoji', (WidgetTester tester) async {
      String? tappedEmoji;

      await tester.pumpWidget(
        createTestApp(
          MessageReactionsRow(
            reactions: const {'🚀': 1},
            myReactions: const {'🚀'},
            onTap: (emoji) {
              tappedEmoji = emoji;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('🚀'));
      await tester.pumpAndSettle();

      expect(tappedEmoji, '🚀');
    });

    testWidgets('Adding new reaction appends chronologically at the end without shifting existing pills',
        (WidgetTester tester) async {
      Map<String, int> reactions = {'❤️': 2};
      Set<String> myReactions = {};

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return createTestApp(
              Column(
                children: [
                  MessageReactionsRow(
                    reactions: reactions,
                    myReactions: myReactions,
                  ),
                  ElevatedButton(
                    onPressed: () {
                      setState(() {
                        reactions = {'❤️': 2, '🚀': 1};
                        myReactions = {'🚀'};
                      });
                    },
                    child: const Text('Add Reaction'),
                  ),
                ],
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('❤️'), findsOneWidget);
      expect(find.text('🚀'), findsNothing);

      await tester.tap(find.text('Add Reaction'));
      await tester.pump();
      expect(find.text('🚀'), findsOneWidget);

      final wrapFinder = find.byType(Wrap);
      expect(wrapFinder, findsOneWidget);
      final wrapWidget = tester.widget<Wrap>(wrapFinder);
      expect(wrapWidget.children.length, 2);

      final firstKey = (wrapWidget.children[0] as KeyedSubtree).key as ValueKey<String>;
      final secondKey = (wrapWidget.children[1] as KeyedSubtree).key as ValueKey<String>;

      expect(firstKey.value, '❤️');
      expect(secondKey.value, '🚀');

      await tester.pumpAndSettle();
    });

    testWidgets('Removing reaction collapses and disposes badge cleanly; rapid re-add revives without key collision',
        (WidgetTester tester) async {
      Map<String, int> reactions = {'🚀': 1, '❤️': 2};
      Set<String> myReactions = {'🚀'};
      late StateSetter outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return createTestApp(
              MessageReactionsRow(
                reactions: reactions,
                myReactions: myReactions,
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Start removing 🚀
      outerSetState(() {
        reactions = {'❤️': 2};
        myReactions = {};
      });
      await tester.pump(const Duration(milliseconds: 40));

      // Rapidly re-add 🚀 mid-exit — must revive cleanly with zero duplicate-key error
      outerSetState(() {
        reactions = {'❤️': 2, '🚀': 1};
        myReactions = {'🚀'};
      });
      await tester.pumpAndSettle();
      expect(find.text('🚀'), findsOneWidget);
      expect(find.text('❤️'), findsOneWidget);

      // Now remove completely and settle
      outerSetState(() {
        reactions = {'❤️': 2};
        myReactions = {};
      });
      await tester.pumpAndSettle();
      expect(find.text('🚀'), findsNothing);
      expect(find.text('❤️'), findsOneWidget);
    });

    testWidgets('First reaction add and last reaction remove animate cleanly inside always-mounted row',
        (WidgetTester tester) async {
      Map<String, int> reactions = {};
      Set<String> myReactions = {};
      late StateSetter outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return createTestApp(
              MessageReactionsRow(
                reactions: reactions,
                myReactions: myReactions,
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(MessageReactionsRow)).height, 0.0);

      outerSetState(() {
        reactions = {'👍': 1};
        myReactions = {'👍'};
      });
      await tester.pumpAndSettle();
      expect(find.text('👍'), findsOneWidget);
      expect(tester.getSize(find.byType(MessageReactionsRow)).height, greaterThan(20.0));

      outerSetState(() {
        reactions = {};
        myReactions = {};
      });
      await tester.pumpAndSettle();
      expect(find.text('👍'), findsNothing);
      expect(tester.getSize(find.byType(MessageReactionsRow)).height, 0.0);
    });

    test('Message.fromJson parses localId, reaction lists, users, and customMeta correctly', () {
      final json = {
        'id': '123',
        'chat_id': '1',
        'sender_id': '42',
        'content': 'Hello from device 1',
        'local_id': 'uuid-1234',
        'reactions': [
          {
            'emoji': '👍',
            'count': 3,
            'is_mine': true,
            'users': [
              {'user_id': '42', 'display_name': 'Alice', 'avatar_url': '/a.jpg'},
            ],
          },
          {
            'emoji': 'custom:99',
            'count': 1,
            'is_mine': false,
            'custom_emoji_url': '/ce/99.tgs',
            'custom_emoji_format': 'tgs',
          },
        ],
      };

      final message = Message.fromJson(json);
      expect(message.id, '123');
      expect(message.localId, 'uuid-1234');
      expect(message.reactions['👍'], 3);
      expect(message.reactions['custom:99'], 1);
      expect(message.myReactions, contains('👍'));
      expect(message.myReactions, isNot(contains('custom:99')));
      expect(message.reactionUsers['👍']?.length, 1);
      expect(message.reactionUsers['👍']?.first.displayName, 'Alice');
      expect(message.reactionCustomMeta['custom:99']?.url, '/ce/99.tgs');
      expect(message.reactionCustomMeta['custom:99']?.format, 'tgs');
    });

    test('ReactionSettings normalizes variation selectors and resolves quick reaction', () {
      expect(ReactionSettings.normalizeEmoji('❤️'), '❤');
      expect(ReactionSettings.normalizeEmoji('❤'), '❤');

      const selectedHeart = ReactionSettings(
        mode: 'selected',
        allowedReactions: ['❤', '🔥'],
      );
      expect(selectedHeart.isReactionAllowed('❤️'), isTrue);
      expect(selectedHeart.isReactionAllowed('👍'), isFalse);
      expect(
        ReactionSettings.normalizeEmoji(
          selectedHeart.resolveQuickReactionEmoji() ?? '',
        ),
        '❤',
      );

      const selectedNoHeart = ReactionSettings(
        mode: 'selected',
        allowedReactions: ['🔥', '👍'],
      );
      expect(selectedNoHeart.resolveQuickReactionEmoji(), '🔥');

      const noneSettings = ReactionSettings(mode: 'none');
      expect(noneSettings.resolveQuickReactionEmoji(), isNull);
    });
  });
}
