import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/chat_folder.dart';
import '../../services/chat_folder_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/folders/folder_icon_catalog.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'folder_chat_picker_screen.dart';
import 'folder_edit_screen.dart';

/// Telegram-style Chat Folders management screen built on Theav Design System:
/// - Compact hero header
/// - Reorderable folder list (including "All Chats") with `iconoir` icons,
///   long-press / right-click `TheavContextMenu`, and inline "Create new folder"
/// - One-tap Recommended Folders section for quick Telegram presets
class FoldersScreen extends StatefulWidget {
  /// Optional pre-seeded folders for widget tests.
  final List<ChatFolder>? initialFolders;

  /// Skips global [ChatFolderService] mutations when `true` (used in tests).
  final bool useLocalTestState;

  const FoldersScreen({
    super.key,
    this.initialFolders,
    this.useLocalTestState = false,
  });

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> {
  final ChatFolderService _folderService = ChatFolderService();
  List<ChatFolder>? _localTestFolders;

  List<ChatFolder> get _folders =>
      _localTestFolders ?? _folderService.folders;

  @override
  void initState() {
    super.initState();
    if (widget.initialFolders != null) {
      _localTestFolders = List<ChatFolder>.from(widget.initialFolders!);
    }
    if (!widget.useLocalTestState) {
      _folderService.addListener(_onServiceChanged);
    }
  }

  @override
  void dispose() {
    if (!widget.useLocalTestState) {
      _folderService.removeListener(_onServiceChanged);
    }
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  String _resolvedFolderName(AppLocalizations l10n, ChatFolder folder) {
    if (folder.id == 'all') {
      return l10n.trOr('filter_all', 'Все чаты');
    }
    return folder.name;
  }

  String _describeFolder(AppLocalizations l10n, ChatFolder folder) {
    if (folder.id == 'all') {
      return l10n.translate('folders_all_chats_desc');
    }

    final parts = <String>[];
    final canonical = folder.canonicalIncludedTypes;

    if (canonical.contains(ChatFolder.typeContacts) &&
        canonical.contains(ChatFolder.typeNonContacts) &&
        canonical.length == 2 &&
        !folder.hasAnyStateExclusion) {
      parts.add(l10n.translate('folders_type_private'));
    } else if (canonical.length >= ChatFolder.selectableTypes.length &&
        folder.excludeRead) {
      parts.add(l10n.trOr('folders_summary_unread_only', 'Только непрочитанные'));
    } else if (canonical.length >= ChatFolder.selectableTypes.length &&
        folder.excludeMuted) {
      parts.add(l10n.trOr('folders_summary_unmuted_only', 'Только со звуком'));
    } else {
      for (final type in ChatFolder.selectableTypes) {
        if (canonical.contains(type)) {
          parts.add(FolderFilterMeta.includeTypeLabel(l10n, type));
        }
      }
      if (folder.excludeRead) {
        parts.add(
          l10n.trOr('folders_summary_no_read', 'Без прочитанных'),
        );
      }
      if (folder.excludeMuted) {
        parts.add(
          l10n.trOr('folders_summary_no_muted', 'Без беззвучных'),
        );
      }
      if (folder.excludeArchived) {
        parts.add(
          l10n.trOr('folders_summary_no_archived', 'Без архива'),
        );
      }
    }

    if (folder.includedChatIds.isNotEmpty) {
      parts.add('+${folder.includedChatIds.length}');
    }
    if (folder.excludedChatIds.isNotEmpty) {
      parts.add('-${folder.excludedChatIds.length}');
    }

    if (parts.isEmpty) {
      return l10n.trOr('folders_no_filters', 'Без фильтров');
    }
    return parts.join(', ');
  }

  Future<void> _reorderFolders(int oldIndex, int newIndex) async {
    HapticUtils.selection();
    if (widget.useLocalTestState && _localTestFolders != null) {
      setState(() {
        var target = newIndex;
        if (oldIndex < target) target -= 1;
        if (oldIndex == target) return;
        final item = _localTestFolders!.removeAt(oldIndex);
        _localTestFolders!.insert(target, item);
      });
      return;
    }
    await _folderService.reorderFolders(oldIndex, newIndex);
  }

  Future<void> _openFolderEditor([ChatFolder? existing]) async {
    HapticUtils.tap();
    await Navigator.of(context).push<bool>(
      SwipeBackPageRoute(
        builder: (_) => FolderEditScreen(
          existingFolder: existing,
          skipChatsLoad: widget.useLocalTestState,
          onSaveOverride: widget.useLocalTestState
              ? (folder, {required isEditing}) async {
                  setState(() {
                    _localTestFolders ??= [];
                    if (isEditing) {
                      final idx = _localTestFolders!
                          .indexWhere((f) => f.id == folder.id);
                      if (idx != -1) _localTestFolders![idx] = folder;
                    } else {
                      _localTestFolders!.add(folder);
                    }
                  });
                }
              : null,
          onDeleteOverride: widget.useLocalTestState
              ? (id) async {
                  setState(() {
                    _localTestFolders?.removeWhere((f) => f.id == id);
                  });
                }
              : null,
        ),
      ),
    );
  }

  Future<void> _addRecommendedPreset(RecommendedFolderPreset preset) async {
    HapticUtils.impact();
    final l10n = context.l10n;
    final localizedName = l10n.trOr(preset.titleKey, preset.fallbackTitle);
    final toAdd = preset.template.copyWith(
      name: localizedName,
      order: _folders.length,
    );

    if (widget.useLocalTestState && _localTestFolders != null) {
      setState(() => _localTestFolders!.add(toAdd));
    } else {
      await _folderService.addFolder(toAdd);
    }

    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n
          .trOr('folders_added_toast', 'Папка «{folder}» добавлена')
          .replaceAll('{folder}', localizedName),
      icon: Icons.check_circle_outline_rounded,
    );
  }

  Future<void> _confirmDeleteFolder(ChatFolder folder) async {
    if (folder.id == 'all') return;
    final l10n = context.l10n;
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('folders_delete_folder'),
      message: l10n
          .translate('folders_delete_confirm')
          .replaceAll('{folder}', folder.name),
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
    if (widget.useLocalTestState && _localTestFolders != null) {
      setState(() {
        _localTestFolders!.removeWhere((f) => f.id == folder.id);
      });
    } else {
      await _folderService.removeFolder(folder.id);
    }
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n
          .trOr('folders_deleted_toast', 'Папка «{folder}» удалена')
          .replaceAll('{folder}', folder.name),
      icon: Icons.delete_outline_rounded,
    );
  }

  Future<void> _showFolderContextMenu(
    ChatFolder folder,
    Offset globalPosition,
  ) async {
    if (folder.id == 'all') return;
    HapticUtils.impact();
    final l10n = context.l10n;
    final selected = await showTheavContextMenu<String>(
      context: context,
      anchorPosition: globalPosition,
      headerTitle: folder.name,
      headerSubtitle: _describeFolder(l10n, folder),
      items: [
        TheavContextMenuItem<String>(
          value: 'edit',
          label: l10n.translate('folders_edit_title'),
          icon: const iconoir.EditPencil(width: 18, height: 18),
        ),
        TheavContextMenuItem<String>(
          value: 'delete',
          label: l10n.translate('folders_delete_folder'),
          icon: const iconoir.Trash(width: 18, height: 18),
          isDestructive: true,
          dividerBefore: true,
        ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'edit') {
      await _openFolderEditor(folder);
    } else if (selected == 'delete') {
      await _confirmDeleteFolder(folder);
    }
  }

  Widget _buildHeroHeader(BuildContext context, AppLocalizations l10n) {
    final palette = context.theav;
    final skyPalette = PrivacyPastelPalette.resolve(context, PrivacyTone.sky);

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 14),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: skyPalette.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            alignment: Alignment.center,
            child: iconoir.Folder(
              width: 28,
              height: 28,
              color: skyPalette.foreground,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.trOr(
              'folders_hero_description',
              'Создавайте папки для разных групп чатов и быстро переключайтесь между ними.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFolderRow({
    required BuildContext context,
    required AppLocalizations l10n,
    required ChatFolder folder,
    required int index,
    required bool showBottomDivider,
  }) {
    final palette = context.theav;
    final isSystemAll = folder.id == 'all';
    final displayName = _resolvedFolderName(l10n, folder);
    final subtitle = _describeFolder(l10n, folder);
    final dividerColor = palette.onSurface.withValues(alpha: 0.08);

    Widget content = InkWell(
      onTap: isSystemAll ? null : () => _openFolderEditor(folder),
      splashColor: palette.primary.withValues(alpha: 0.08),
      highlightColor: palette.onSurface.withValues(alpha: 0.04),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Center(
                    child: FolderIconCatalog.buildIcon(
                      folder.iconName,
                      folderId: folder.id,
                      color: isSystemAll
                          ? palette.subtext
                          : palette.primary,
                      size: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.onSurface,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ReorderableDragStartListener(
                  key: ValueKey('folder_drag_${folder.id}'),
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: iconoir.Menu(
                      width: 18,
                      height: 18,
                      color: palette.subtext.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (showBottomDivider)
            Padding(
              padding: const EdgeInsets.only(left: 56),
              child: Container(height: 0.5, color: dividerColor),
            ),
        ],
      ),
    );

    if (!isSystemAll) {
      content = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPressStart: (details) =>
            _showFolderContextMenu(folder, details.globalPosition),
        onSecondaryTapUp: (details) =>
            _showFolderContextMenu(folder, details.globalPosition),
        child: content,
      );
    }

    return KeyedSubtree(
      key: ValueKey('folder_row_${folder.id}'),
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final folders = _folders;

    final availablePresets = ChatFolder.recommendedPresets
        .where((p) => !ChatFolderService.isPresetPresentIn(folders, p.template))
        .toList();

    return SettingsFloatingScaffold(
      title: l10n.translate('folders_title'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: topClearance,
          bottom: MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: [
          _buildHeroHeader(context, l10n),

          // 1. User's Chat Folders (freely reorderable including All Chats + Create row)
          TheavInsetGroup(
            header: l10n.trOr('folders_my_folders_header', 'Папки чатов'),
            footer: l10n.trOr(
              'folders_reorder_hint',
              'Перетаскивайте папки за значок справа, чтобы изменить их порядок. Первая папка открывается по умолчанию.',
            ),
            showDividers: false,
            children: [
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: folders.length,
                // ignore: deprecated_member_use
                onReorder: _reorderFolders,
                proxyDecorator: (child, index, animation) {
                  return Material(
                    color: isDark
                        ? palette.surface.withValues(alpha: 0.96)
                        : palette.surface,
                    elevation: 6,
                    shadowColor: Colors.black.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(14),
                    child: child,
                  );
                },
                itemBuilder: (context, index) => _buildFolderRow(
                  context: context,
                  l10n: l10n,
                  folder: folders[index],
                  index: index,
                  showBottomDivider: true,
                ),
              ),
              InkWell(
                key: const ValueKey('folders_create_row'),
                onTap: () => _openFolderEditor(),
                splashColor: palette.primary.withValues(alpha: 0.08),
                highlightColor: palette.onSurface.withValues(alpha: 0.04),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: Center(
                          child: iconoir.PlusCircle(
                            width: 22,
                            height: 22,
                            color: palette.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          l10n.trOr(
                            'folders_create_new',
                            'Создать новую папку',
                          ),
                          style: TextStyle(
                            color: palette.primary,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // 2. Recommended Folders (Telegram 1-tap presets)
          if (availablePresets.isNotEmpty)
            TheavInsetGroup(
              header: l10n.trOr(
                'folders_recommended_header',
                'Рекомендуемые папки',
              ),
              children: availablePresets.map((preset) {
                final title = l10n.trOr(preset.titleKey, preset.fallbackTitle);
                final desc = l10n.trOr(
                  preset.descriptionKey,
                  preset.fallbackDescription,
                );
                return TheavListRow(
                  key: ValueKey('folders_preset_row_${preset.template.id}'),
                  leading: SizedBox(
                    width: 26,
                    child: Center(
                      child: FolderIconCatalog.buildIcon(
                        preset.template.iconName,
                        folderId: preset.template.id,
                        color: palette.primary,
                        size: 22,
                      ),
                    ),
                  ),
                  title: title,
                  subtitle: desc,
                  trailing: Material(
                    color: palette.primary.withValues(
                      alpha: isDark ? 0.18 : 0.12,
                    ),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      key: ValueKey('folders_add_preset_${preset.template.id}'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _addRecommendedPreset(preset),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 6,
                        ),
                        child: Text(
                          l10n.translate('folders_add'),
                          style: TextStyle(
                            color: palette.primary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  onTap: () => _addRecommendedPreset(preset),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}
