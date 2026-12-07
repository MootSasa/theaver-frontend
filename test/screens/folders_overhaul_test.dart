import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/chat_folder.dart';
import 'package:theaver/screens/settings/folder_chat_picker_screen.dart';
import 'package:theaver/screens/settings/folder_edit_screen.dart';
import 'package:theaver/screens/settings/folders_screen.dart';
import 'package:theaver/services/chat_folder_service.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/database/app_database.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/widgets/design_system/theav_design_system.dart';
import 'package:theaver/widgets/folders/folder_icon_catalog.dart';

class _MapLocalizations extends AppLocalizations {
  final Map<String, String> map;
  _MapLocalizations(super.locale, this.map);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var out = map[key] ?? key;
    if (params != null) {
      params.forEach((k, v) {
        out = out.replaceAll('{$k}', v);
      });
    }
    return out;
  }
}

class _MapLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  final Map<String, String> map;
  const _MapLocalizationsDelegate(this.map);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _MapLocalizations(locale, map);

  @override
  bool shouldReload(covariant _MapLocalizationsDelegate old) => false;
}

Map<String, String> _loadStrings(String lang) {
  final raw = jsonDecode(File('assets/l10n/$lang.json').readAsStringSync())
      as Map<String, dynamic>;
  return raw.map((k, v) => MapEntry(k, v.toString()));
}

Widget _wrapApp(Widget child, {required Map<String, String> l10nMap}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => LiquidGlassProvider(),
      ),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en')],
      localizationsDelegates: [
        _MapLocalizationsDelegate(l10nMap),
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFF332222),
        ),
      ),
      builder: (context, inner) =>
          TheavSkeletonThemeAdapter(child: inner ?? const SizedBox.shrink()),
      home: child,
    ),
  );
}

Chat _chat({
  required String id,
  required String type,
  String name = 'Chat',
  bool isBot = false,
  bool isArchived = false,
  int unreadCount = 0,
  String? otherUserId,
}) {
  return Chat(
    id: id,
    chatType: type,
    name: name,
    updatedAt: '2026-12-06T12:00:00Z',
    isBot: isBot,
    isArchived: isArchived,
    unreadCount: unreadCount,
    otherUserId: otherUserId,
  );
}

DbChat _dbChat({
  required String id,
  required String type,
  required String name,
  bool isBot = false,
}) {
  return DbChat(
    chatId: id,
    chatType: type,
    name: name,
    unreadCount: 0,
    isPinned: false,
    isOnline: false,
    isBot: isBot,
    isVerified: false,
    isArchived: false,
    isPublic: false,
    hasProtectedContent: false,
    showAuthorProfiles: false,
    signMessages: false,
    hasActiveCall: false,
    messageAutoDeleteTime: 0,
    isForum: false,
    participantsHidden: false,
    hasAggressiveAntiSpamEnabled: false,
    maxReactionsPerPost: 11,
    unreadMentionsCount: 0,
    unreadReactionsCount: 0,
    lastReadInboxMessageId: 0,
    lastReadOutboxMessageId: 0,
    lastMessageIsRound: false,
    updatedAt: '2026-12-06T12:00:00Z',
  );
}

void main() {
  late Map<String, String> ruStrings;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    ruStrings = _loadStrings('ru');
  });

  group('ChatFolder Telegram-style filter rules', () {
    test('separates contacts, non-contacts, bots, groups, channels, communities',
        () {
      const contactsOnly = ChatFolder(
        id: 'c',
        name: 'Contacts',
        includedTypes: [ChatFolder.typeContacts],
      );
      const nonContactsOnly = ChatFolder(
        id: 'nc',
        name: 'Strangers',
        includedTypes: [ChatFolder.typeNonContacts],
      );
      const botsOnly = ChatFolder(
        id: 'b',
        name: 'Bots',
        includedTypes: [ChatFolder.typeBot],
      );

      final contactChat = _chat(id: '1', type: 'private', otherUserId: '10');
      final strangerChat = _chat(id: '2', type: 'private', otherUserId: '20');
      final botChat = _chat(id: '3', type: 'private', isBot: true);
      final savedChat = _chat(id: '4', type: 'saved');

      expect(contactsOnly.matchesChat(contactChat, isContactOverride: true), isTrue);
      expect(contactsOnly.matchesChat(strangerChat, isContactOverride: false), isFalse);
      expect(contactsOnly.matchesChat(botChat, isContactOverride: true), isFalse);
      expect(contactsOnly.matchesChat(savedChat), isTrue);

      expect(nonContactsOnly.matchesChat(strangerChat, isContactOverride: false), isTrue);
      expect(nonContactsOnly.matchesChat(contactChat, isContactOverride: true), isFalse);
      expect(nonContactsOnly.matchesChat(botChat, isContactOverride: false), isFalse);

      expect(botsOnly.matchesChat(botChat), isTrue);
      expect(botsOnly.matchesChat(contactChat, isContactOverride: true), isFalse);
    });

    test('honors excludeMuted, excludeRead, excludeArchived and explicit overrides',
        () {
      const unreadUnmuted = ChatFolder(
        id: 'focus',
        name: 'Focus',
        includedTypes: [ChatFolder.typeGroup, ChatFolder.typeChannel],
        includedChatIds: ['pinned-archived'],
        excludedChatIds: ['blocked-group'],
        excludeMuted: true,
        excludeRead: true,
        excludeArchived: true,
      );

      final activeUnread = _chat(id: 'g1', type: 'group', unreadCount: 3);
      final readGroup = _chat(id: 'g2', type: 'group', unreadCount: 0);
      final markedUnread = _chat(id: 'g3', type: 'group', unreadCount: -1);
      final archivedUnread =
          _chat(id: 'g4', type: 'group', unreadCount: 2, isArchived: true);
      final pinnedArchived = _chat(
        id: 'pinned-archived',
        type: 'private',
        unreadCount: 0,
        isArchived: true,
      );
      final excludedGroup =
          _chat(id: 'blocked-group', type: 'group', unreadCount: 9);

      expect(unreadUnmuted.matchesChat(activeUnread, isMutedOverride: false), isTrue);
      expect(unreadUnmuted.matchesChat(activeUnread, isMutedOverride: true), isFalse);
      expect(unreadUnmuted.matchesChat(readGroup, isMutedOverride: false), isFalse);
      expect(unreadUnmuted.matchesChat(markedUnread, isMutedOverride: false), isTrue);
      expect(unreadUnmuted.matchesChat(archivedUnread, isMutedOverride: false), isFalse);
      // Explicit include wins over state exclusions; explicit exclude always wins
      expect(unreadUnmuted.matchesChat(pinnedArchived, isMutedOverride: true), isTrue);
      expect(unreadUnmuted.matchesChat(excludedGroup, isMutedOverride: false), isFalse);
    });

    test('preserves JSON round-trip and legacy private expansion', () {
      const folder = ChatFolder(
        id: 'work',
        name: 'Work',
        iconName: 'work',
        includedTypes: ['private', 'group'],
        includedChatIds: ['100'],
        excludedChatIds: ['200'],
        excludeMuted: true,
        excludeRead: false,
        excludeArchived: true,
        order: 2,
      );

      final restored = ChatFolder.fromJson(folder.toJson());
      expect(restored.iconName, 'work');
      expect(restored.excludeMuted, isTrue);
      expect(restored.excludeRead, isFalse);
      expect(restored.excludeArchived, isTrue);
      expect(
        restored.canonicalIncludedTypes,
        containsAll([
          ChatFolder.typeContacts,
          ChatFolder.typeNonContacts,
          ChatFolder.typeGroup,
        ]),
      );
    });
  });

  group('FolderIconCatalog', () {
    test('contains 36 unique iconoir entries, resolves legacy aliases, and suggests icons',
        () {
      expect(FolderIconCatalog.entries.length, 36);
      final names = FolderIconCatalog.entries.map((e) => e.name).toSet();
      expect(names.length, 36);

      expect(FolderIconCatalog.normalizeName('person'), 'user');
      expect(FolderIconCatalog.normalizeName('campaign'), 'megaphone');
      expect(FolderIconCatalog.normalizeName('unknown_xyz'), 'folder');
      expect(
        FolderIconCatalog.normalizeName('folder', folderId: 'all'),
        'chat',
      );

      expect(
        FolderIconCatalog.suggestIconName(
          includedTypes: {ChatFolder.typeBot},
          excludeRead: false,
          excludeMuted: false,
          excludeArchived: false,
        ),
        'bots',
      );
      expect(
        FolderIconCatalog.suggestIconName(
          includedTypes: {
            ChatFolder.typeContacts,
            ChatFolder.typeNonContacts,
            ChatFolder.typeGroup,
          },
          excludeRead: true,
          excludeMuted: false,
          excludeArchived: true,
        ),
        'unread',
      );
    });
  });

  group('FoldersScreen & FolderEditScreen UI', () {
    testWidgets(
        'FoldersScreen renders hero, reorderable folders (incl. All Chats), no FAB, and 1-tap Recommended Folders',
        (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          FoldersScreen(
            initialFolders: [
              ChatFolder.defaults.first, // 'all'
              const ChatFolder(
                id: 'work',
                name: 'Работа',
                iconName: 'work',
                includedTypes: [ChatFolder.typeGroup],
                order: 1,
              ),
            ],
            useLocalTestState: true,
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byKey(const ValueKey('folder_drag_all')), findsOneWidget);
      expect(find.byKey(const ValueKey('folder_drag_work')), findsOneWidget);
      expect(find.byKey(const ValueKey('folders_create_row')), findsOneWidget);
      expect(find.text(ruStrings['folders_recommended_header']!), findsOneWidget);

      // Adding "Unread" preset in 1 tap moves it into user's folders and removes from recommended
      final addUnreadBtn =
          find.byKey(const ValueKey('folders_add_preset_unread'));
      await tester.ensureVisible(addUnreadBtn);
      await tester.pumpAndSettle();
      await tester.tap(addUnreadBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('folder_row_unread')), findsOneWidget);
      expect(find.byKey(const ValueKey('folders_add_preset_unread')), findsNothing);
      expect(
        ChatFolderService.isPresetPresentIn(
          [ChatFolder.recommendedPresets.first.template],
          ChatFolder.recommendedPresets.first.template,
        ),
        isTrue,
      );
    });

    testWidgets(
        'FolderEditScreen lets user pick an Iconoir icon, add chat types via full-screen picker, and save',
        (tester) async {
      ChatFolder? savedFolder;
      final chats = [
        _dbChat(id: 'c1', type: 'private', name: 'Алексей'),
        _dbChat(id: 'c2', type: 'group', name: 'Команда Theaver'),
      ];

      await tester.pumpWidget(
        _wrapApp(
          FolderEditScreen(
            initialChats: chats,
            skipChatsLoad: true,
            onSaveOverride: (folder, {required isEditing}) async {
              savedFolder = folder;
            },
          ),
          l10nMap: ruStrings,
        ),
      );
      await tester.pumpAndSettle();

      // Verify folder name TextField has no tinted fill color overriding TheavInsetGroup
      final nameFieldFinder =
          find.byKey(const ValueKey('folder_edit_name_field'));
      final nameFieldWidget = tester.widget<TextField>(nameFieldFinder);
      expect(nameFieldWidget.decoration?.filled, isFalse);
      expect(nameFieldWidget.decoration?.fillColor, Colors.transparent);

      // Enter folder name
      await tester.enterText(nameFieldFinder, 'Проекты');
      await tester.pump();

      // Open icon picker context menu anchored below the icon button (not a bottom sheet)
      final iconButtonFinder =
          find.byKey(const ValueKey('folder_edit_icon_button'));
      final iconButtonRect = tester.getRect(iconButtonFinder);
      await tester.tap(iconButtonFinder);
      await tester.pumpAndSettle();

      expect(find.byType(TheavSheetSurface), findsNothing);
      final menuTitleFinder = find.text(ruStrings['folders_pick_icon_title']!);
      expect(menuTitleFinder, findsOneWidget);
      // Context menu should appear right below the icon button, near its left edge
      final menuTitleTopLeft = tester.getTopLeft(menuTitleFinder);
      expect(menuTitleTopLeft.dy, greaterThan(iconButtonRect.bottom));
      expect(menuTitleTopLeft.dy, lessThan(iconButtonRect.bottom + 48));

      final rocketOption = find.byKey(const ValueKey('folder_icon_option_rocket'));
      await tester.ensureVisible(rocketOption);
      await tester.pumpAndSettle();
      await tester.tap(rocketOption);
      await tester.pumpAndSettle();
      expect(menuTitleFinder, findsNothing);

      // Open full-screen Included Chats picker
      await tester.tap(find.byKey(const ValueKey('folder_edit_add_chats_row')));
      await tester.pumpAndSettle();

      expect(find.byType(FolderChatPickerScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('folder_picker_type_group')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('folder_picker_chat_c1')));
      await tester.pump();

      // Confirm picker via header check button
      await tester.tap(find.byTooltip(ruStrings['common_done']!));
      await tester.pumpAndSettle();

      // Included type & chat now appear on FolderEditScreen
      expect(
        find.byKey(const ValueKey('folder_edit_included_type_group')),
        findsOneWidget,
      );
      expect(find.text('Алексей'), findsOneWidget);

      // Save folder
      final saveBtn = find.byKey(const ValueKey('folder_edit_save_button'));
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedFolder, isNotNull);
      expect(savedFolder!.name, 'Проекты');
      expect(savedFolder!.iconName, 'rocket');
      expect(savedFolder!.includedTypes, contains(ChatFolder.typeGroup));
      expect(savedFolder!.includedChatIds, contains('c1'));
    });
  });

  group('Folders Localization Parity (All 10 Locales)', () {
    const locales = ['ru', 'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'];
    const requiredKeys = [
      'folders_hero_description',
      'folders_my_folders_header',
      'folders_create_new',
      'folders_recommended_header',
      'folders_pick_icon_title',
      'folders_icon_cat_communication',
      'folders_icon_cat_work',
      'folders_icon_cat_lifestyle',
      'folders_type_contacts',
      'folders_type_non_contacts',
      'folders_type_communities',
      'folders_type_bots',
      'folders_exclude_muted',
      'folders_exclude_read',
      'folders_exclude_archived',
      'folders_preset_unread',
      'folders_preset_bots',
      'folders_preset_unmuted',
    ];

    for (final lang in locales) {
      test('Locale $lang.json contains all redesigned folder keys', () {
        final strings = _loadStrings(lang);
        for (final key in requiredKeys) {
          expect(
            strings[key]?.trim().isNotEmpty,
            isTrue,
            reason: 'Missing key "$key" in $lang.json',
          );
        }
      });
    }
  });
}
