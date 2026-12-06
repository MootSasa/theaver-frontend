import 'package:uuid/uuid.dart';

import '../services/chat_service.dart';
import '../services/contacts_service.dart';
import '../services/notification_settings_provider.dart';

/// Descriptor for a one-tap recommended folder preset (Telegram-style).
class RecommendedFolderPreset {
  final ChatFolder template;
  final String titleKey;
  final String fallbackTitle;
  final String descriptionKey;
  final String fallbackDescription;

  const RecommendedFolderPreset({
    required this.template,
    required this.titleKey,
    required this.fallbackTitle,
    required this.descriptionKey,
    required this.fallbackDescription,
  });
}

/// Represents a configurable Telegram-style chat folder tab (e.g. "All",
/// "Personal", "Unread", "Work", or custom) with type filters, per-chat
/// inclusions/exclusions, and state exclusions (muted, read, archived).
class ChatFolder {
  /// Canonical chat-type filter identifiers used in [includedTypes].
  static const String typeContacts = 'contacts';
  static const String typeNonContacts = 'non_contacts';
  static const String typeGroup = 'group';
  static const String typeChannel = 'channel';
  static const String typeCommunity = 'community';
  static const String typeBot = 'bot';

  /// All user-selectable chat type identifiers in display order.
  static const List<String> selectableTypes = [
    typeContacts,
    typeNonContacts,
    typeGroup,
    typeChannel,
    typeCommunity,
    typeBot,
  ];

  final String id;
  final String name;
  final String iconName;
  final List<String> includedTypes;
  final List<String> includedChatIds;
  final List<String> excludedChatIds;
  final bool excludeMuted;
  final bool excludeRead;
  final bool excludeArchived;
  final int order;
  final bool isDefault;

  const ChatFolder({
    required this.id,
    required this.name,
    this.iconName = 'folder',
    this.includedTypes = const [],
    this.includedChatIds = const [],
    this.excludedChatIds = const [],
    this.excludeMuted = false,
    this.excludeRead = false,
    this.excludeArchived = false,
    this.order = 0,
    this.isDefault = false,
  });

  /// Expands legacy `'private'`/`'saved'` entries into canonical UI types
  /// (`contacts`, `non_contacts`, `group`, `channel`, `community`, `bot`).
  Set<String> get canonicalIncludedTypes {
    final out = <String>{};
    for (final raw in includedTypes) {
      switch (raw) {
        case 'private':
          out.add(typeContacts);
          out.add(typeNonContacts);
          break;
        case 'saved':
          out.add(typeContacts);
          break;
        case typeContacts:
        case typeNonContacts:
        case typeGroup:
        case typeChannel:
        case typeCommunity:
        case typeBot:
          out.add(raw);
          break;
      }
    }
    return out;
  }

  /// Whether at least one chat type or explicit chat is included.
  bool get hasAnyIncludedSource =>
      includedTypes.isNotEmpty || includedChatIds.isNotEmpty;

  /// Whether any state-based exclusion filter is enabled.
  bool get hasAnyStateExclusion =>
      excludeMuted || excludeRead || excludeArchived;

  ChatFolder copyWith({
    String? id,
    String? name,
    String? iconName,
    List<String>? includedTypes,
    List<String>? includedChatIds,
    List<String>? excludedChatIds,
    bool? excludeMuted,
    bool? excludeRead,
    bool? excludeArchived,
    int? order,
    bool? isDefault,
  }) {
    return ChatFolder(
      id: id ?? this.id,
      name: name ?? this.name,
      iconName: iconName ?? this.iconName,
      includedTypes: includedTypes ?? this.includedTypes,
      includedChatIds: includedChatIds ?? this.includedChatIds,
      excludedChatIds: excludedChatIds ?? this.excludedChatIds,
      excludeMuted: excludeMuted ?? this.excludeMuted,
      excludeRead: excludeRead ?? this.excludeRead,
      excludeArchived: excludeArchived ?? this.excludeArchived,
      order: order ?? this.order,
      isDefault: isDefault ?? this.isDefault,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'icon_name': iconName,
        'included_types': includedTypes,
        'included_chat_ids': includedChatIds,
        'excluded_chat_ids': excludedChatIds,
        'exclude_muted': excludeMuted,
        'exclude_read': excludeRead,
        'exclude_archived': excludeArchived,
        'order': order,
        'is_default': isDefault,
      };

  factory ChatFolder.fromJson(Map<String, dynamic> json) {
    return ChatFolder(
      id: json['id'] as String? ?? const Uuid().v4(),
      name: json['name'] as String? ?? '',
      iconName: json['icon_name'] as String? ?? 'folder',
      includedTypes: (json['included_types'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      includedChatIds: (json['included_chat_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      excludedChatIds: (json['excluded_chat_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      excludeMuted: json['exclude_muted'] == true,
      excludeRead: json['exclude_read'] == true,
      excludeArchived: json['exclude_archived'] == true,
      order: (json['order'] as num?)?.toInt() ?? 0,
      isDefault: json['is_default'] as bool? ?? false,
    );
  }

  /// Determines if [chat] matches this folder's filter rules (Telegram semantics):
  /// 1. System `'all'` folder matches every non-archived chat.
  /// 2. [excludedChatIds] always wins (`never_include`).
  /// 3. [includedChatIds] always matches (`always_include`).
  /// 4. State exclusions ([excludeArchived], [excludeRead], [excludeMuted]) apply
  ///    to type-matched chats.
  /// 5. Chat type must match [includedTypes].
  bool matchesChat(
    Chat chat, {
    bool? isMutedOverride,
    bool? isContactOverride,
  }) {
    if (id == 'all') return !chat.isArchived;

    if (excludedChatIds.contains(chat.id)) return false;
    if (includedChatIds.contains(chat.id)) return true;

    if (excludeArchived && chat.isArchived) return false;
    // unreadCount == -1 marks a chat explicitly flagged as unread.
    if (excludeRead && chat.unreadCount == 0) return false;
    if (excludeMuted) {
      final muted = isMutedOverride ??
          NotificationSettingsProvider.instance.isChatMuted(
            chat.id,
            chatType: chat.chatType,
          );
      if (muted) return false;
    }

    if (includedTypes.isEmpty) return false;

    return _matchesIncludedType(chat, isContactOverride: isContactOverride);
  }

  bool _matchesIncludedType(Chat chat, {bool? isContactOverride}) {
    if (chat.chatType == 'saved') {
      return includedTypes.contains('saved') ||
          includedTypes.contains(typeContacts) ||
          includedTypes.contains('private');
    }
    if (chat.isBot) {
      return includedTypes.contains(typeBot);
    }
    if (chat.chatType == 'private') {
      if (includedTypes.contains('private')) return true;
      final bool isContact =
          isContactOverride ?? ContactsService.isContactSync(chat.otherUserId);
      if (isContact && includedTypes.contains(typeContacts)) return true;
      if (!isContact && includedTypes.contains(typeNonContacts)) return true;
      return false;
    }
    if (chat.chatType == 'group') {
      return includedTypes.contains(typeGroup);
    }
    if (chat.chatType == 'channel') {
      return includedTypes.contains(typeChannel);
    }
    if (chat.chatType == 'community') {
      return includedTypes.contains(typeCommunity);
    }
    if (chat.chatType == 'system') {
      return includedTypes.contains('system');
    }
    return includedTypes.contains(chat.chatType);
  }

  /// Default baseline folders for any new user account.
  static List<ChatFolder> get defaults => [
        const ChatFolder(
          id: 'all',
          name: 'Все',
          iconName: 'chat',
          includedTypes: [
            typeContacts,
            typeNonContacts,
            typeGroup,
            typeChannel,
            typeCommunity,
            typeBot,
            'saved',
            'system',
          ],
          order: 0,
          isDefault: true,
        ),
        const ChatFolder(
          id: 'personal',
          name: 'Личные',
          iconName: 'user',
          includedTypes: [typeContacts, typeNonContacts, 'saved'],
          order: 1,
          isDefault: false,
        ),
        const ChatFolder(
          id: 'groups',
          name: 'Группы',
          iconName: 'group',
          includedTypes: [typeGroup],
          order: 2,
          isDefault: false,
        ),
        const ChatFolder(
          id: 'channels',
          name: 'Каналы',
          iconName: 'megaphone',
          includedTypes: [typeChannel],
          order: 3,
          isDefault: false,
        ),
        const ChatFolder(
          id: 'communities',
          name: 'Сообщества',
          iconName: 'community',
          includedTypes: [typeCommunity],
          order: 4,
          isDefault: false,
        ),
      ];

  /// Telegram-style 1-tap recommended folder templates shown when not already
  /// present in the user's folder list.
  static List<RecommendedFolderPreset> get recommendedPresets => const [
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'unread',
            name: 'Непрочитанные',
            iconName: 'unread',
            includedTypes: [
              typeContacts,
              typeNonContacts,
              typeGroup,
              typeChannel,
              typeCommunity,
              typeBot,
              'saved',
              'system',
            ],
            excludeRead: true,
            excludeArchived: true,
          ),
          titleKey: 'folders_preset_unread',
          fallbackTitle: 'Непрочитанные',
          descriptionKey: 'folders_preset_unread_desc',
          fallbackDescription: 'Только чаты с непрочитанными сообщениями',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'personal',
            name: 'Личные',
            iconName: 'user',
            includedTypes: [typeContacts, typeNonContacts, 'saved'],
          ),
          titleKey: 'folders_preset_personal',
          fallbackTitle: 'Личные',
          descriptionKey: 'folders_preset_personal_desc',
          fallbackDescription: 'Только личные диалоги',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'bots',
            name: 'Боты',
            iconName: 'bots',
            includedTypes: [typeBot],
          ),
          titleKey: 'folders_preset_bots',
          fallbackTitle: 'Боты',
          descriptionKey: 'folders_preset_bots_desc',
          fallbackDescription: 'Все диалоги с ботами',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'groups',
            name: 'Группы',
            iconName: 'group',
            includedTypes: [typeGroup],
          ),
          titleKey: 'folders_preset_groups',
          fallbackTitle: 'Группы',
          descriptionKey: 'folders_preset_groups_desc',
          fallbackDescription: 'Все групповые чаты',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'channels',
            name: 'Каналы',
            iconName: 'megaphone',
            includedTypes: [typeChannel],
          ),
          titleKey: 'folders_preset_channels',
          fallbackTitle: 'Каналы',
          descriptionKey: 'folders_preset_channels_desc',
          fallbackDescription: 'Все каналы и подписки',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [typeCommunity],
          ),
          titleKey: 'folders_preset_communities',
          fallbackTitle: 'Сообщества',
          descriptionKey: 'folders_preset_communities_desc',
          fallbackDescription: 'Все ваши сообщества',
        ),
        RecommendedFolderPreset(
          template: ChatFolder(
            id: 'unmuted',
            name: 'Со звуком',
            iconName: 'bell',
            includedTypes: [
              typeContacts,
              typeNonContacts,
              typeGroup,
              typeChannel,
              typeCommunity,
              typeBot,
              'saved',
            ],
            excludeMuted: true,
            excludeArchived: true,
          ),
          titleKey: 'folders_preset_unmuted',
          fallbackTitle: 'Со звуком',
          descriptionKey: 'folders_preset_unmuted_desc',
          fallbackDescription: 'Только чаты с включёнными уведомлениями',
        ),
      ];
}
