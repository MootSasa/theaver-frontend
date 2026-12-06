import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/chat_folder.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Picker mode matching Telegram's "Included Chats" vs "Excluded Chats".
enum FolderPickerMode { include, exclude }

/// Selection snapshot returned by [FolderChatPickerScreen].
class FolderChatPickerResult {
  final Set<String> includedTypes;
  final bool excludeMuted;
  final bool excludeRead;
  final bool excludeArchived;
  final Set<String> chatIds;

  const FolderChatPickerResult({
    required this.includedTypes,
    required this.excludeMuted,
    required this.excludeRead,
    required this.excludeArchived,
    required this.chatIds,
  });
}

/// Shared localized labels and pastel `iconoir` badges for folder chat types
/// and state exclusion filters (reused across `FolderChatPickerScreen`,
/// `FolderEditScreen`, and `FoldersScreen`).
class FolderFilterMeta {
  FolderFilterMeta._();

  static String includeTypeLabel(AppLocalizations l10n, String type) {
    switch (type) {
      case ChatFolder.typeContacts:
        return l10n.trOr('folders_type_contacts', 'Контакты');
      case ChatFolder.typeNonContacts:
        return l10n.trOr('folders_type_non_contacts', 'Не контакты');
      case ChatFolder.typeGroup:
        return l10n.trOr('folders_type_groups', 'Группы');
      case ChatFolder.typeChannel:
        return l10n.trOr('folders_type_channels', 'Каналы');
      case ChatFolder.typeCommunity:
        return l10n.trOr('folders_type_communities', 'Сообщества');
      case ChatFolder.typeBot:
        return l10n.trOr('folders_type_bots', 'Боты');
      default:
        return type;
    }
  }

  static Widget includeTypeBadge(String type) {
    switch (type) {
      case ChatFolder.typeContacts:
        return const PrivacyIconBadge(
          icon: iconoir.UserCircle(),
          tone: PrivacyTone.sky,
        );
      case ChatFolder.typeNonContacts:
        return const PrivacyIconBadge(
          icon: iconoir.User(),
          tone: PrivacyTone.lavender,
        );
      case ChatFolder.typeGroup:
        return const PrivacyIconBadge(
          icon: iconoir.Group(),
          tone: PrivacyTone.mint,
        );
      case ChatFolder.typeChannel:
        return const PrivacyIconBadge(
          icon: iconoir.Megaphone(),
          tone: PrivacyTone.peach,
        );
      case ChatFolder.typeCommunity:
        return const PrivacyIconBadge(
          icon: iconoir.Community(),
          tone: PrivacyTone.lilac,
        );
      case ChatFolder.typeBot:
        return const PrivacyIconBadge(
          icon: iconoir.Cpu(),
          tone: PrivacyTone.sage,
        );
      default:
        return const PrivacyIconBadge(
          icon: iconoir.Folder(),
          tone: PrivacyTone.primary,
        );
    }
  }

  static String excludeStateLabel(AppLocalizations l10n, String key) {
    switch (key) {
      case 'muted':
        return l10n.trOr('folders_exclude_muted', 'Без звука');
      case 'read':
        return l10n.trOr('folders_exclude_read', 'Прочитанные');
      case 'archived':
        return l10n.trOr('folders_exclude_archived', 'В архиве');
      default:
        return key;
    }
  }

  static Widget excludeStateBadge(String key) {
    switch (key) {
      case 'muted':
        return const PrivacyIconBadge(
          icon: iconoir.BellOff(),
          tone: PrivacyTone.peach,
        );
      case 'read':
        return const PrivacyIconBadge(
          icon: iconoir.CheckCircle(),
          tone: PrivacyTone.sky,
        );
      case 'archived':
        return const PrivacyIconBadge(
          icon: iconoir.Archive(),
          tone: PrivacyTone.lavender,
        );
      default:
        return const PrivacyIconBadge(
          icon: iconoir.Folder(),
          tone: PrivacyTone.rose,
        );
    }
  }

  static String chatSubtitle(AppLocalizations l10n, DbChat chat) {
    if (chat.chatType == 'saved') {
      return l10n.trOr('chat_saved_messages', 'Избранное');
    }
    if (chat.isBot) {
      return l10n.trOr('folders_chat_kind_bot', 'Бот');
    }
    switch (chat.chatType) {
      case 'private':
        return ContactsService.isContactSync(chat.otherUserId)
            ? l10n.trOr('folders_chat_kind_contact', 'Контакт')
            : l10n.trOr('folders_chat_kind_private', 'Личный чат');
      case 'group':
        return l10n.trOr('folders_chat_kind_group', 'Группа');
      case 'channel':
        return l10n.trOr('folders_chat_kind_channel', 'Канал');
      case 'community':
        return l10n.trOr('folders_chat_kind_community', 'Сообщество');
      default:
        return chat.chatType;
    }
  }

  static String resolvedChatTitle(AppLocalizations l10n, DbChat chat) {
    if (chat.chatType == 'saved') {
      return l10n.translate('chat_saved_messages');
    }
    if (chat.chatType == 'private' && !chat.isBot) {
      return ContactsService.resolvePeerName(
        chat.otherUserId,
        chat.name,
        isBot: chat.isBot,
      );
    }
    return chat.name;
  }

  static String? resolvedChatAvatar(DbChat chat) {
    if (chat.chatType == 'private' && !chat.isBot) {
      return ContactsService.resolvePeerAvatarUrl(
        chat.otherUserId,
        chat.avatarUrl,
        isBot: chat.isBot,
      );
    }
    return chat.avatarUrl;
  }
}

/// Telegram-style full-screen picker for selecting both chat-type rules and
/// individual chats to include in or exclude from a folder.
class FolderChatPickerScreen extends StatefulWidget {
  final FolderPickerMode mode;
  final List<DbChat> allChats;
  final Set<String> initialIncludedTypes;
  final bool initialExcludeMuted;
  final bool initialExcludeRead;
  final bool initialExcludeArchived;
  final Set<String> initialChatIds;

  const FolderChatPickerScreen({
    super.key,
    required this.mode,
    required this.allChats,
    this.initialIncludedTypes = const {},
    this.initialExcludeMuted = false,
    this.initialExcludeRead = false,
    this.initialExcludeArchived = false,
    this.initialChatIds = const {},
  });

  @override
  State<FolderChatPickerScreen> createState() => _FolderChatPickerScreenState();
}

class _FolderChatPickerScreenState extends State<FolderChatPickerScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  late Set<String> _includedTypes;
  late bool _excludeMuted;
  late bool _excludeRead;
  late bool _excludeArchived;
  late Set<String> _selectedChatIds;
  String _query = '';

  bool get _isInclude => widget.mode == FolderPickerMode.include;

  @override
  void initState() {
    super.initState();
    _includedTypes = Set<String>.from(widget.initialIncludedTypes);
    _excludeMuted = widget.initialExcludeMuted;
    _excludeRead = widget.initialExcludeRead;
    _excludeArchived = widget.initialExcludeArchived;
    _selectedChatIds = Set<String>.from(widget.initialChatIds);
    ContactsService.revisionNotifier.addListener(_onContactsChanged);
  }

  void _onContactsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _confirm() {
    HapticUtils.tap();
    Navigator.of(context).pop(
      FolderChatPickerResult(
        includedTypes: _includedTypes,
        excludeMuted: _excludeMuted,
        excludeRead: _excludeRead,
        excludeArchived: _excludeArchived,
        chatIds: _selectedChatIds,
      ),
    );
  }

  DbChat? _findChatById(String id) {
    for (final c in widget.allChats) {
      if (c.chatId == id) return c;
    }
    return null;
  }

  List<Widget> _buildSelectedChips(AppLocalizations l10n, TheavPalette palette) {
    final chips = <Widget>[];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chipBg = palette.primary.withValues(alpha: isDark ? 0.18 : 0.12);

    Widget makeChip(String label, VoidCallback onRemove) {
      return Material(
        color: chipBg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () {
            HapticUtils.selection();
            onRemove();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: palette.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                iconoir.Xmark(
                  width: 14,
                  height: 14,
                  color: palette.primary,
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_isInclude) {
      for (final type in ChatFolder.selectableTypes) {
        if (_includedTypes.contains(type)) {
          chips.add(
            makeChip(
              FolderFilterMeta.includeTypeLabel(l10n, type),
              () => setState(() => _includedTypes.remove(type)),
            ),
          );
        }
      }
    } else {
      if (_excludeMuted) {
        chips.add(
          makeChip(
            FolderFilterMeta.excludeStateLabel(l10n, 'muted'),
            () => setState(() => _excludeMuted = false),
          ),
        );
      }
      if (_excludeRead) {
        chips.add(
          makeChip(
            FolderFilterMeta.excludeStateLabel(l10n, 'read'),
            () => setState(() => _excludeRead = false),
          ),
        );
      }
      if (_excludeArchived) {
        chips.add(
          makeChip(
            FolderFilterMeta.excludeStateLabel(l10n, 'archived'),
            () => setState(() => _excludeArchived = false),
          ),
        );
      }
    }

    for (final chatId in _selectedChatIds) {
      final chat = _findChatById(chatId);
      final title = chat != null
          ? FolderFilterMeta.resolvedChatTitle(l10n, chat)
          : chatId;
      chips.add(
        makeChip(
          title,
          () => setState(() => _selectedChatIds.remove(chatId)),
        ),
      );
    }
    return chips;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final q = _query.trim().toLowerCase();

    final visibleIncludeTypes = _isInclude
        ? ChatFolder.selectableTypes.where((t) {
            if (q.isEmpty) return true;
            return FolderFilterMeta.includeTypeLabel(l10n, t)
                .toLowerCase()
                .contains(q);
          }).toList()
        : const <String>[];

    const excludeStateKeys = ['muted', 'read', 'archived'];
    final visibleExcludeStates = !_isInclude
        ? excludeStateKeys.where((k) {
            if (q.isEmpty) return true;
            return FolderFilterMeta.excludeStateLabel(l10n, k)
                .toLowerCase()
                .contains(q);
          }).toList()
        : const <String>[];

    final filteredChats = widget.allChats.where((chat) {
      if (q.isEmpty) return true;
      final resolved = FolderFilterMeta.resolvedChatTitle(l10n, chat).toLowerCase();
      return resolved.contains(q) ||
          chat.name.toLowerCase().contains(q) ||
          (chat.username?.toLowerCase().contains(q) ?? false);
    }).toList();

    final selectedChips = _buildSelectedChips(l10n, palette);

    return SettingsFloatingScaffold(
      title: _isInclude
          ? l10n.trOr('folders_picker_include_title', 'Включённые чаты')
          : l10n.trOr('folders_picker_exclude_title', 'Исключённые чаты'),
      actions: [
        SettingsHeaderAction(
          icon: iconoir.Check(
            width: 22,
            height: 22,
            color: palette.primary,
          ),
          tooltip: l10n.translate('common_done'),
          onTap: _confirm,
        ),
      ],
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: topClearance,
          bottom: MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: [
          // Search field
          TheavInsetGroup(
            children: [
              TheavInlineTextField(
                key: const ValueKey('folder_chat_picker_search'),
                controller: _searchCtrl,
                placeholder: l10n.trOr('search_hint', 'Поиск'),
                prefix: iconoir.Search(
                  width: 18,
                  height: 18,
                  color: palette.subtext,
                ),
                suffix: _query.isNotEmpty
                    ? GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                        child: iconoir.Xmark(
                          width: 16,
                          height: 16,
                          color: palette.subtext,
                        ),
                      )
                    : null,
                onChanged: (v) => setState(() => _query = v),
              ),
            ],
          ),

          // Selected items quick-remove chip bar
          if (selectedChips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int i = 0; i < selectedChips.length; i++) ...[
                      selectedChips[i],
                      if (i != selectedChips.length - 1)
                        const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ),

          // Chat Types / State Exclusions group
          if (_isInclude && visibleIncludeTypes.isNotEmpty)
            TheavInsetGroup(
              header: l10n.trOr('folders_chat_types_header', 'Типы чатов'),
              children: visibleIncludeTypes.map((type) {
                final checked = _includedTypes.contains(type);
                return TheavListRow(
                  key: ValueKey('folder_picker_type_$type'),
                  leading: FolderFilterMeta.includeTypeBadge(type),
                  title: FolderFilterMeta.includeTypeLabel(l10n, type),
                  trailing: TheavCheckCircle(selected: checked, size: 22),
                  onTap: () {
                    HapticUtils.selection();
                    setState(() {
                      if (checked) {
                        _includedTypes.remove(type);
                      } else {
                        _includedTypes.add(type);
                      }
                    });
                  },
                );
              }).toList(),
            ),

          if (!_isInclude && visibleExcludeStates.isNotEmpty)
            TheavInsetGroup(
              header: l10n.trOr('folders_chat_types_header', 'Типы чатов'),
              children: visibleExcludeStates.map((key) {
                final bool checked = switch (key) {
                  'muted' => _excludeMuted,
                  'read' => _excludeRead,
                  'archived' => _excludeArchived,
                  _ => false,
                };
                return TheavListRow(
                  key: ValueKey('folder_picker_exclude_$key'),
                  leading: FolderFilterMeta.excludeStateBadge(key),
                  title: FolderFilterMeta.excludeStateLabel(l10n, key),
                  trailing: TheavCheckCircle(selected: checked, size: 22),
                  onTap: () {
                    HapticUtils.selection();
                    setState(() {
                      switch (key) {
                        case 'muted':
                          _excludeMuted = !_excludeMuted;
                          break;
                        case 'read':
                          _excludeRead = !_excludeRead;
                          break;
                        case 'archived':
                          _excludeArchived = !_excludeArchived;
                          break;
                      }
                    });
                  },
                );
              }).toList(),
            ),

          // Specific chats list
          TheavInsetGroup(
            header: l10n.trOr('folders_chats_section_header', 'Чаты'),
            children: filteredChats.isEmpty
                ? [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 22,
                      ),
                      child: Text(
                        l10n.translate('chat_no_chats'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ]
                : filteredChats.map((chat) {
                    final checked = _selectedChatIds.contains(chat.chatId);
                    final title = FolderFilterMeta.resolvedChatTitle(l10n, chat);
                    final avatarUrl = FolderFilterMeta.resolvedChatAvatar(chat);
                    final provider = avatarUrl != null && avatarUrl.isNotEmpty
                        ? avatarImageProvider(avatarUrl)
                        : null;
                    final isSaved = chat.chatType == 'saved';

                    return TheavListRow(
                      key: ValueKey('folder_picker_chat_${chat.chatId}'),
                      leading: isSaved
                          ? const PrivacyIconBadge(
                              icon: iconoir.Bookmark(),
                              tone: PrivacyTone.sky,
                            )
                          : CircleAvatar(
                              radius: 17,
                              backgroundColor:
                                  palette.primary.withValues(alpha: 0.16),
                              backgroundImage: provider,
                              onBackgroundImageError:
                                  provider != null ? (_, __) {} : null,
                              child: provider == null
                                  ? Text(
                                      title.isNotEmpty
                                          ? title[0].toUpperCase()
                                          : '?',
                                      style: TextStyle(
                                        color: palette.primary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    )
                                  : null,
                            ),
                      title: title,
                      subtitle: FolderFilterMeta.chatSubtitle(l10n, chat),
                      trailing: TheavCheckCircle(selected: checked, size: 22),
                      onTap: () {
                        HapticUtils.selection();
                        setState(() {
                          if (checked) {
                            _selectedChatIds.remove(chat.chatId);
                          } else {
                            _selectedChatIds.add(chat.chatId);
                          }
                        });
                      },
                    );
                  }).toList(),
          ),
        ],
      ),
    );
  }
}
