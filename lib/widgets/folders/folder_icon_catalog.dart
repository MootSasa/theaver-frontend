import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/chat_folder.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';

/// Logical grouping of folder icons in the icon picker sheet.
enum FolderIconCategory {
  communication,
  workAndStudy,
  lifestyle,
}

/// Entry in [FolderIconCatalog] mapping a persisted `icon_name` string to its
/// `iconoir_flutter` vector icon builder.
class FolderIconEntry {
  final String name;
  final FolderIconCategory category;
  final Widget Function(Color color, double size) builder;

  const FolderIconEntry({
    required this.name,
    required this.category,
    required this.builder,
  });
}

/// Single source of truth for chat folder icons across the entire app
/// (`FoldersScreen`, `FolderEditScreen`, `MainScreen._FolderMorphMenu`, and
/// `ChatBatchDialogs.showAddToFolderSheet`).
class FolderIconCatalog {
  FolderIconCatalog._();

  static const Map<String, String> _legacyAliases = {
    'person': 'user',
    'campaign': 'megaphone',
  };

  /// 36 curated `iconoir_flutter` icons (12 per category = two clean 6-column
  /// rows per category in the picker).
  static final List<FolderIconEntry> entries = [
    // --- Communication (12) ---
    FolderIconEntry(
      name: 'folder',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Folder(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'chat',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.ChatBubble(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'chats',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.ChatLines(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'unread',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.MessageAlert(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'user',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.User(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'contacts',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.UserCircle(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'group',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Group(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'megaphone',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Megaphone(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'community',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Community(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'bots',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Cpu(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'bell',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Bell(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'archive',
      category: FolderIconCategory.communication,
      builder: (c, s) => iconoir.Archive(color: c, width: s, height: s),
    ),

    // --- Work & Study (12) ---
    FolderIconEntry(
      name: 'work',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Suitcase(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'school',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.GraduationCap(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'book',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Book(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'code',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Code(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'terminal',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Terminal(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'ideas',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.LightBulb(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'calendar',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Calendar(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'wallet',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Wallet(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'coins',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Coins(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'rocket',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Rocket(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'bookmark',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Bookmark(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'lock',
      category: FolderIconCategory.workAndStudy,
      builder: (c, s) => iconoir.Lock(color: c, width: s, height: s),
    ),

    // --- Lifestyle & Interests (12) ---
    FolderIconEntry(
      name: 'star',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Star(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'favorite',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Heart(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'home',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.HomeSimple(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'games',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Gamepad(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'music',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.MusicDoubleNote(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'video',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.VideoCamera(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'camera',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Camera(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'travel',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Airplane(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'sports',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.Trophy(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'shopping',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.ShoppingBag(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'coffee',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.CoffeeCup(color: c, width: s, height: s),
    ),
    FolderIconEntry(
      name: 'flame',
      category: FolderIconCategory.lifestyle,
      builder: (c, s) => iconoir.FireFlame(color: c, width: s, height: s),
    ),
  ];

  static final Map<String, FolderIconEntry> _byName = {
    for (final entry in entries) entry.name: entry,
  };

  /// Normalizes legacy icon names (`person` -> `user`, `campaign` -> `megaphone`)
  /// and resolves smart fallback for system folder IDs.
  static String normalizeName(String iconName, {String? folderId}) {
    final trimmed = iconName.trim().toLowerCase();
    final mapped = _legacyAliases[trimmed] ?? trimmed;
    if ((mapped.isEmpty || mapped == 'folder') && folderId != null) {
      switch (folderId) {
        case 'all':
          return 'chat';
        case 'personal':
          return 'user';
        case 'groups':
          return 'group';
        case 'channels':
          return 'megaphone';
        case 'communities':
          return 'community';
        case 'unread':
          return 'unread';
        case 'bots':
          return 'bots';
        case 'unmuted':
          return 'bell';
      }
    }
    return _byName.containsKey(mapped) ? mapped : 'folder';
  }

  /// Builds the `iconoir_flutter` vector widget for [iconName].
  static Widget buildIcon(
    String iconName, {
    String? folderId,
    required Color color,
    double size = 22.0,
  }) {
    final canonical = normalizeName(iconName, folderId: folderId);
    final entry = _byName[canonical] ?? entries.first;
    return entry.builder(color, size);
  }

  /// Suggests a fitting Telegram-style icon based on the selected folder filters
  /// (used automatically while the user has not manually chosen an icon).
  static String suggestIconName({
    required Set<String> includedTypes,
    required bool excludeRead,
    required bool excludeMuted,
    required bool excludeArchived,
  }) {
    if (excludeRead && includedTypes.length >= 3) {
      return 'unread';
    }
    if (excludeMuted && includedTypes.length >= 3) {
      return 'bell';
    }
    if (includedTypes.length == 1) {
      final only = includedTypes.first;
      switch (only) {
        case ChatFolder.typeContacts:
          return 'contacts';
        case ChatFolder.typeNonContacts:
          return 'user';
        case ChatFolder.typeGroup:
          return 'group';
        case ChatFolder.typeChannel:
          return 'megaphone';
        case ChatFolder.typeCommunity:
          return 'community';
        case ChatFolder.typeBot:
          return 'bots';
      }
    }
    if (includedTypes.length == 2 &&
        includedTypes.contains(ChatFolder.typeContacts) &&
        includedTypes.contains(ChatFolder.typeNonContacts)) {
      return 'user';
    }
    return 'folder';
  }

  static List<FolderIconEntry> entriesForCategory(FolderIconCategory cat) =>
      entries.where((e) => e.category == cat).toList(growable: false);
}

/// Opens a floating context menu popover anchored near [anchorPosition]
/// displaying all 36 curated `iconoir` folder icons grouped by category,
/// returning the chosen `iconName` or `null` on dismiss.
Future<String?> showFolderIconContextMenu(
  BuildContext context, {
  required Offset anchorPosition,
  required String selectedIconName,
}) {
  final l10n = context.l10n;
  final canonicalSelected = FolderIconCatalog.normalizeName(selectedIconName);

  return showTheavContextPopover<String>(
    context: context,
    anchorPosition: anchorPosition,
    headerTitle: l10n.trOr('folders_pick_icon_title', 'Иконка папки'),
    minWidth: 278,
    maxWidth: 306,
    maxHeight: 356,
    builder: (popoverCtx, close) {
      final palette = popoverCtx.theav;
      final isDark = Theme.of(popoverCtx).brightness == Brightness.dark;
      final menuL10n = popoverCtx.l10n;

      String categoryLabel(FolderIconCategory cat) {
        switch (cat) {
          case FolderIconCategory.communication:
            return menuL10n.trOr(
              'folders_icon_cat_communication',
              'Общение',
            );
          case FolderIconCategory.workAndStudy:
            return menuL10n.trOr(
              'folders_icon_cat_work',
              'Работа и учёба',
            );
          case FolderIconCategory.lifestyle:
            return menuL10n.trOr(
              'folders_icon_cat_lifestyle',
              'Интересы и разное',
            );
        }
      }

      return SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final category in FolderIconCategory.values) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 2, 6),
                child: Text(
                  categoryLabel(category),
                  style: TextStyle(
                    color: palette.subtext,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 6,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                children: FolderIconCatalog.entriesForCategory(category)
                    .map((entry) {
                  final selected = canonicalSelected == entry.name;
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey('folder_icon_option_${entry.name}'),
                      borderRadius: BorderRadius.circular(11),
                      onTap: () {
                        HapticUtils.selection();
                        close(entry.name);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        decoration: BoxDecoration(
                          color: selected
                              ? palette.primary.withValues(
                                  alpha: isDark ? 0.24 : 0.16,
                                )
                              : palette.onSurface.withValues(
                                  alpha: isDark ? 0.06 : 0.045,
                                ),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: selected
                                ? palette.primary
                                : Colors.transparent,
                            width: 1.4,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: entry.builder(
                          selected
                              ? palette.primary
                              : palette.onSurface.withValues(alpha: 0.84),
                          20,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 4),
            ],
          ],
        ),
      );
    },
  );
}
