import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/chat_folder.dart';
import '../../services/account_manager.dart';
import '../../services/chat_folder_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/folders/folder_icon_catalog.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'folder_chat_picker_screen.dart';

/// Telegram-style chat folder editor supporting:
/// - Name input with inline clickable `iconoir` icon picker & smart auto-icon
/// - Included Chats section (chat types + specific chats via full-screen picker)
/// - Excluded Chats section (Muted / Read / Archived + specific chats via picker)
/// - Delete folder action when editing an existing folder
class FolderEditScreen extends StatefulWidget {
  final ChatFolder? existingFolder;

  /// Optional pre-loaded chats for widget tests.
  final List<DbChat>? initialChats;

  /// Skips local DB chat query when `true` (used in tests).
  final bool skipChatsLoad;

  /// Optional custom save callback (for tests).
  final Future<void> Function(ChatFolder folder, {required bool isEditing})?
      onSaveOverride;

  /// Optional custom delete callback (for tests).
  final Future<void> Function(String folderId)? onDeleteOverride;

  const FolderEditScreen({
    super.key,
    this.existingFolder,
    this.initialChats,
    this.skipChatsLoad = false,
    this.onSaveOverride,
    this.onDeleteOverride,
  });

  @override
  State<FolderEditScreen> createState() => _FolderEditScreenState();
}

class _FolderEditScreenState extends State<FolderEditScreen> {
  static const int _kMaxFolderNameLength = 20;

  final GlobalKey _iconButtonKey = GlobalKey();
  final TextEditingController _nameController = TextEditingController();
  late String _iconName;
  late bool _iconManuallyPicked;
  late Set<String> _includedTypes;
  late List<String> _includedChatIds;
  late List<String> _excludedChatIds;
  late bool _excludeMuted;
  late bool _excludeRead;
  late bool _excludeArchived;

  List<DbChat> _allChats = [];
  bool _saving = false;

  bool get _isEditing => widget.existingFolder != null;

  bool get _hasIncludedSources =>
      _includedTypes.isNotEmpty || _includedChatIds.isNotEmpty;

  bool get _canSave =>
      _nameController.text.trim().isNotEmpty && _hasIncludedSources && !_saving;

  @override
  void initState() {
    super.initState();
    final f = widget.existingFolder;
    _nameController.text = f?.name ?? '';
    _iconName = FolderIconCatalog.normalizeName(
      f?.iconName ?? 'folder',
      folderId: f?.id,
    );
    _iconManuallyPicked = f != null;
    _includedTypes = f != null
        ? Set<String>.from(f.canonicalIncludedTypes)
        : <String>{};
    _includedChatIds = List<String>.from(f?.includedChatIds ?? const []);
    _excludedChatIds = List<String>.from(f?.excludedChatIds ?? const []);
    _excludeMuted = f?.excludeMuted ?? false;
    _excludeRead = f?.excludeRead ?? false;
    _excludeArchived = f?.excludeArchived ?? false;

    if (widget.initialChats != null) {
      _allChats = List<DbChat>.from(widget.initialChats!);
    }

    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    if (!widget.skipChatsLoad) {
      _loadChats();
    }
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadChats() async {
    try {
      final uid = AccountManager().currentAccount?.userId;
      final chats = await AppDatabase(uid).getChats();
      if (!mounted) return;
      setState(() {
        _allChats = chats;
      });
    } catch (_) {}
  }

  void _maybeAutoUpdateIcon() {
    if (_iconManuallyPicked) return;
    _iconName = FolderIconCatalog.suggestIconName(
      includedTypes: _includedTypes,
      excludeRead: _excludeRead,
      excludeMuted: _excludeMuted,
      excludeArchived: _excludeArchived,
    );
  }

  DbChat? _findChat(String chatId) {
    for (final c in _allChats) {
      if (c.chatId == chatId) return c;
    }
    return null;
  }

  Future<void> _openIconPicker() async {
    HapticUtils.tap();
    FocusScope.of(context).unfocus();
    final renderObj = _iconButtonKey.currentContext?.findRenderObject();
    Offset anchorPosition;
    if (renderObj is RenderBox && renderObj.hasSize) {
      anchorPosition = renderObj.localToGlobal(Offset(0, renderObj.size.height));
    } else {
      final size = MediaQuery.sizeOf(context);
      anchorPosition = Offset(24, size.height * 0.22);
    }

    final picked = await showFolderIconContextMenu(
      context,
      anchorPosition: anchorPosition,
      selectedIconName: _iconName,
    );
    if (picked != null && mounted) {
      setState(() {
        _iconName = picked;
        _iconManuallyPicked = true;
      });
    }
  }

  Future<void> _openChatPicker({required FolderPickerMode mode}) async {
    HapticUtils.tap();
    final result = await Navigator.of(context).push<FolderChatPickerResult>(
      SwipeBackPageRoute(
        builder: (_) => FolderChatPickerScreen(
          mode: mode,
          allChats: _allChats,
          initialIncludedTypes: _includedTypes,
          initialExcludeMuted: _excludeMuted,
          initialExcludeRead: _excludeRead,
          initialExcludeArchived: _excludeArchived,
          initialChatIds: Set<String>.from(
            mode == FolderPickerMode.include
                ? _includedChatIds
                : _excludedChatIds,
          ),
        ),
      ),
    );

    if (result == null || !mounted) return;
    setState(() {
      if (mode == FolderPickerMode.include) {
        _includedTypes = Set<String>.from(result.includedTypes);
        _includedChatIds = result.chatIds.toList();
        _excludedChatIds.removeWhere((id) => result.chatIds.contains(id));
      } else {
        _excludeMuted = result.excludeMuted;
        _excludeRead = result.excludeRead;
        _excludeArchived = result.excludeArchived;
        _excludedChatIds = result.chatIds.toList();
        _includedChatIds.removeWhere((id) => result.chatIds.contains(id));
      }
      _maybeAutoUpdateIcon();
    });
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      HapticUtils.selection();
      GlassToastService().showError(
        context,
        l10n.translate('folders_name_required'),
      );
      return;
    }

    if (!_hasIncludedSources) {
      HapticUtils.selection();
      GlassToastService().showError(
        context,
        l10n.translate('folders_select_source_hint'),
      );
      return;
    }

    final persistedTypes = <String>[
      for (final t in ChatFolder.selectableTypes)
        if (_includedTypes.contains(t)) t,
      if (_includedTypes.contains(ChatFolder.typeContacts)) 'saved',
    ];

    setState(() => _saving = true);
    try {
      final service = ChatFolderService();
      final ChatFolder folder;
      if (_isEditing) {
        folder = widget.existingFolder!.copyWith(
          name: name,
          iconName: _iconName,
          includedTypes: persistedTypes,
          includedChatIds: _includedChatIds,
          excludedChatIds: _excludedChatIds,
          excludeMuted: _excludeMuted,
          excludeRead: _excludeRead,
          excludeArchived: _excludeArchived,
        );
        if (widget.onSaveOverride != null) {
          await widget.onSaveOverride!(folder, isEditing: true);
        } else {
          await service.updateFolder(folder);
        }
      } else {
        folder = ChatFolder(
          id: 'folder_${DateTime.now().millisecondsSinceEpoch}',
          name: name,
          iconName: _iconName,
          includedTypes: persistedTypes,
          includedChatIds: _includedChatIds,
          excludedChatIds: _excludedChatIds,
          excludeMuted: _excludeMuted,
          excludeRead: _excludeRead,
          excludeArchived: _excludeArchived,
          order: service.folders.length,
        );
        if (widget.onSaveOverride != null) {
          await widget.onSaveOverride!(folder, isEditing: false);
        } else {
          await service.addFolder(folder);
        }
      }
      HapticUtils.impact();
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete() async {
    final existing = widget.existingFolder;
    if (existing == null || existing.id == 'all') return;
    final l10n = context.l10n;
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('folders_delete_folder'),
      message: l10n
          .translate('folders_delete_confirm')
          .replaceAll('{folder}', existing.name),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('folders_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('folders_delete'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    HapticUtils.heavy();
    if (widget.onDeleteOverride != null) {
      await widget.onDeleteOverride!(existing.id);
    } else {
      await ChatFolderService().removeFolder(existing.id);
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Widget _buildRemovableChatRow(
    BuildContext context, {
    required String chatId,
    required VoidCallback onRemove,
  }) {
    final l10n = context.l10n;
    final palette = context.theav;
    final chat = _findChat(chatId);
    final title = chat != null
        ? FolderFilterMeta.resolvedChatTitle(l10n, chat)
        : chatId;
    final subtitle =
        chat != null ? FolderFilterMeta.chatSubtitle(l10n, chat) : null;
    final avatarUrl =
        chat != null ? FolderFilterMeta.resolvedChatAvatar(chat) : null;
    final provider = avatarUrl != null && avatarUrl.isNotEmpty
        ? avatarImageProvider(avatarUrl)
        : null;
    final isSaved = chat?.chatType == 'saved';

    return TheavListRow(
      leading: isSaved
          ? const PrivacyIconBadge(
              icon: iconoir.Bookmark(),
              tone: PrivacyTone.sky,
            )
          : CircleAvatar(
              radius: 17,
              backgroundColor: palette.primary.withValues(alpha: 0.16),
              backgroundImage: provider,
              onBackgroundImageError: provider != null ? (_, __) {} : null,
              child: provider == null
                  ? Text(
                      title.isNotEmpty ? title[0].toUpperCase() : '?',
                      style: TextStyle(
                        color: palette.primary,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    )
                  : null,
            ),
      title: title,
      subtitle: subtitle,
      trailing: _RemovePillIconButton(
        tooltip: l10n.trOr('folders_remove_item', 'Убрать'),
        onTap: onRemove,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    final orderedIncludedTypes = ChatFolder.selectableTypes
        .where((t) => _includedTypes.contains(t))
        .toList();

    final activeExcludeStates = <String>[
      if (_excludeMuted) 'muted',
      if (_excludeRead) 'read',
      if (_excludeArchived) 'archived',
    ];

    return SettingsFloatingScaffold(
      title: _isEditing
          ? l10n.translate('folders_edit_title')
          : l10n.translate('folders_new_folder'),
      actions: [
        SettingsHeaderAction(
          icon: iconoir.Check(
            width: 22,
            height: 22,
            color: _canSave
                ? palette.primary
                : palette.subtext.withValues(alpha: 0.45),
          ),
          tooltip: l10n.translate('save'),
          enabled: _canSave,
          onTap: _save,
        ),
      ],
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: topClearance,
          bottom: MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: [
          // 1. Folder name + inline clickable Iconoir icon badge (Telegram style)
          TheavInsetGroup(
            header: l10n.translate('folders_folder_name'),
            footer: l10n.trOr(
              'folders_icon_tap_hint',
              'Нажмите на иконку слева, чтобы выбрать значок папки',
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
                child: Row(
                  children: [
                    Tooltip(
                      message: l10n.trOr(
                        'folders_pick_icon_title',
                        'Иконка папки',
                      ),
                      child: KeyedSubtree(
                        key: _iconButtonKey,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const ValueKey('folder_edit_icon_button'),
                            borderRadius: BorderRadius.circular(14),
                            onTap: _openIconPicker,
                            child: Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: palette.primary.withValues(
                                  alpha: isDark ? 0.18 : 0.12,
                                ),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: palette.primary.withValues(alpha: 0.32),
                                  width: 1.0,
                                ),
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  FolderIconCatalog.buildIcon(
                                    _iconName,
                                    folderId: widget.existingFolder?.id,
                                    color: palette.primary,
                                    size: 23,
                                  ),
                                  Positioned(
                                    right: 4,
                                    bottom: 4,
                                    child: Container(
                                      width: 12,
                                      height: 12,
                                      decoration: BoxDecoration(
                                        color: palette.primary,
                                        shape: BoxShape.circle,
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 10,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('folder_edit_name_field'),
                        controller: _nameController,
                        maxLength: _kMaxFolderNameLength,
                        autofocus: !_isEditing && !widget.skipChatsLoad,
                        textCapitalization: TextCapitalization.sentences,
                        cursorColor: palette.primary,
                        style: TextStyle(
                          color: palette.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                        decoration: InputDecoration(
                          hintText: l10n.translate('folders_new_folder_name'),
                          hintStyle: TextStyle(
                            color: palette.subtext.withValues(alpha: 0.72),
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                          ),
                          filled: false,
                          fillColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          focusColor: Colors.transparent,
                          counterText: '',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          isDense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (_nameController.text.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          '${_nameController.text.length}/$_kMaxFolderNameLength',
                          style: TextStyle(
                            color: palette.subtext.withValues(alpha: 0.75),
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),

          // 2. Included Chats (chat types + specific chats)
          TheavInsetGroup(
            header: l10n.translate('folders_included_chats'),
            footer: l10n.trOr(
              'folders_included_footer',
              'Выберите чаты или типы чатов, которые будут отображаться в этой папке.',
            ),
            children: [
              TheavListRow(
                key: const ValueKey('folder_edit_add_chats_row'),
                leading: const PrivacyIconBadge(
                  icon: iconoir.PlusCircle(),
                  tone: PrivacyTone.sky,
                ),
                title: l10n.translate('folders_add_chats'),
                showChevron: true,
                onTap: () => _openChatPicker(mode: FolderPickerMode.include),
              ),
              for (final type in orderedIncludedTypes)
                TheavListRow(
                  key: ValueKey('folder_edit_included_type_$type'),
                  leading: FolderFilterMeta.includeTypeBadge(type),
                  title: FolderFilterMeta.includeTypeLabel(l10n, type),
                  trailing: _RemovePillIconButton(
                    tooltip: l10n.trOr('folders_remove_item', 'Убрать'),
                    onTap: () {
                      HapticUtils.selection();
                      setState(() {
                        _includedTypes.remove(type);
                        _maybeAutoUpdateIcon();
                      });
                    },
                  ),
                ),
              for (final chatId in _includedChatIds)
                _buildRemovableChatRow(
                  context,
                  chatId: chatId,
                  onRemove: () {
                    HapticUtils.selection();
                    setState(() => _includedChatIds.remove(chatId));
                  },
                ),
            ],
          ),

          // 3. Excluded Chats (Muted / Read / Archived + specific chats)
          TheavInsetGroup(
            header: l10n.translate('folders_excluded_chats'),
            footer: l10n.trOr(
              'folders_excluded_footer',
              'Выберите чаты или категории, которые не будут показаны в этой папке.',
            ),
            children: [
              TheavListRow(
                key: const ValueKey('folder_edit_exclude_chats_row'),
                leading: const PrivacyIconBadge(
                  icon: iconoir.MinusCircle(),
                  isDestructive: true,
                ),
                title: l10n.translate('folders_exclude_chats'),
                showChevron: true,
                onTap: () => _openChatPicker(mode: FolderPickerMode.exclude),
              ),
              for (final stateKey in activeExcludeStates)
                TheavListRow(
                  key: ValueKey('folder_edit_excluded_state_$stateKey'),
                  leading: FolderFilterMeta.excludeStateBadge(stateKey),
                  title: FolderFilterMeta.excludeStateLabel(l10n, stateKey),
                  trailing: _RemovePillIconButton(
                    tooltip: l10n.trOr('folders_remove_item', 'Убрать'),
                    onTap: () {
                      HapticUtils.selection();
                      setState(() {
                        if (stateKey == 'muted') _excludeMuted = false;
                        if (stateKey == 'read') _excludeRead = false;
                        if (stateKey == 'archived') _excludeArchived = false;
                        _maybeAutoUpdateIcon();
                      });
                    },
                  ),
                ),
              for (final chatId in _excludedChatIds)
                _buildRemovableChatRow(
                  context,
                  chatId: chatId,
                  onRemove: () {
                    HapticUtils.selection();
                    setState(() => _excludedChatIds.remove(chatId));
                  },
                ),
            ],
          ),

          // 4. Delete action when editing an existing folder
          if (_isEditing && widget.existingFolder!.id != 'all')
            TheavInsetGroup(
              children: [
                TheavListRow(
                  key: const ValueKey('folder_edit_delete_row'),
                  leading: const PrivacyIconBadge(
                    icon: iconoir.Trash(),
                    isDestructive: true,
                  ),
                  title: l10n.translate('folders_delete_folder'),
                  isDestructive: true,
                  onTap: _confirmDelete,
                ),
              ],
            ),

          // Primary save action at bottom for easy reach on mobile & desktop
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PrivacyActionButton(
              key: const ValueKey('folder_edit_save_button'),
              label: l10n.translate('save'),
              isLoading: _saving,
              onPressed: _canSave ? _save : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _RemovePillIconButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback onTap;

  const _RemovePillIconButton({
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: iconoir.Xmark(
              width: 17,
              height: 17,
              color: palette.subtext.withValues(alpha: 0.78),
            ),
          ),
        ),
      ),
    );
  }
}
