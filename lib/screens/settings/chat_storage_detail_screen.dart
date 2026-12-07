import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../services/voice_playback_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/storage/storage_media_explorer.dart';
import '../../widgets/storage/storage_visual_tokens.dart';
import '../../widgets/user/avatar_with_status.dart';

/// Telegram-style per-chat storage explorer screen:
/// - Chat header with total cached footprint and live animated proportion bar
/// - Selective per-category checkboxes (animated [TheavCheckCircle]) + clear button
/// - "Keep Cache Forever" auto-cleanup protection switch
/// - Tabbed browser for Media (3xN real photo/video thumbnails + full-screen
///   [TheavMediaViewer]), Files (native open + extension badges), Audio/Voice
///   (inline playback + progress ring), and Other, with Size/Date sort and
///   multi-select deletion.
class ChatStorageDetailScreen extends StatefulWidget {
  final StorageSettingsProvider provider;
  final ChatCacheDetail initialChat;
  final String resolvedName;
  final String? resolvedAvatar;
  final String? peerUserId;
  final bool isPrivate;
  final bool isPrivateHuman;

  const ChatStorageDetailScreen({
    super.key,
    required this.provider,
    required this.initialChat,
    required this.resolvedName,
    this.resolvedAvatar,
    this.peerUserId,
    required this.isPrivate,
    required this.isPrivateHuman,
  });

  @override
  State<ChatStorageDetailScreen> createState() =>
      _ChatStorageDetailScreenState();
}

class _ChatStorageDetailScreenState extends State<ChatStorageDetailScreen> {
  late bool _clearPhotos;
  late bool _clearVideos;
  late bool _clearAudio;
  late bool _clearFiles;
  late bool _clearOther;

  // 'media' | 'files' | 'audio' | 'other'
  String _activeTab = 'media';
  StorageFileSort _fileSort = StorageFileSort.largest;
  final Set<String> _selectedPaths = <String>{};

  @override
  void initState() {
    super.initState();
    final c = widget.initialChat;
    _clearPhotos = c.photosBytes > 0;
    _clearVideos = c.videosBytes > 0;
    _clearAudio = c.audioBytes > 0;
    _clearFiles = c.filesBytes > 0;
    _clearOther = c.otherBytes > 0;

    // Auto-select first non-empty content tab so the user lands directly on cached items
    final visible = _resolveChatFiles(c);
    final hasMedia =
        visible.any((f) => f.category == 'photos' || f.category == 'videos');
    final hasFiles = visible.any((f) => f.category == 'files');
    final hasAudio = visible.any((f) => f.category == 'audio');
    if (hasMedia) {
      _activeTab = 'media';
    } else if (hasFiles) {
      _activeTab = 'files';
    } else if (hasAudio) {
      _activeTab = 'audio';
    } else if (visible.isNotEmpty) {
      _activeTab = 'other';
    }
  }

  ChatCacheDetail _currentChat() {
    for (final c in widget.provider.chatCacheDetails) {
      if (c.chatId == widget.initialChat.chatId) {
        return c;
      }
    }
    if (widget.provider.hasLoaded) {
      return ChatCacheDetail(
        chatId: widget.initialChat.chatId,
        chatName: widget.initialChat.chatName,
        chatType: widget.initialChat.chatType,
        totalBytes: 0,
        fileCount: 0,
      );
    }
    return widget.initialChat;
  }

  /// Resolves user-visible cached files belonging to this chat, falling back to
  /// `provider.localStats.userVisibleFiles` if `chat.files` was seeded without list.
  List<CachedFileEntry> _resolveChatFiles(ChatCacheDetail chat) {
    if (chat.files.isNotEmpty) {
      return chat.userVisibleFiles;
    }
    return widget.provider.localStats.userVisibleFiles
        .where((f) => f.chatId == chat.chatId)
        .toList(growable: false);
  }

  void _toggleFileSelection(CachedFileEntry entry) {
    setState(() {
      if (_selectedPaths.contains(entry.path)) {
        _selectedPaths.remove(entry.path);
      } else {
        _selectedPaths.add(entry.path);
      }
    });
  }

  Future<void> _clearSelectedCategories(ChatCacheDetail chat) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final freed = await widget.provider.clearChatCategories(
      chat.chatId,
      photos: _clearPhotos,
      videos: _clearVideos,
      audio: _clearAudio,
      files: _clearFiles,
      other: _clearOther,
    );
    if (!mounted) return;
    setState(() => _selectedPaths.clear());
    GlassToastService().show(
      context,
      '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  Future<bool> _deleteSingleFile(CachedFileEntry entry) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final voiceSvc = VoicePlaybackService();
    if (voiceSvc.activeMessageId == 'storage_audio_${entry.path}') {
      await voiceSvc.stopVoice();
    }
    final freed = await widget.provider.deleteFiles([entry.path]);
    if (!mounted) return true;
    setState(() => _selectedPaths.remove(entry.path));
    GlassToastService().show(
      context,
      '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
    return true;
  }

  Future<void> _deleteSelectedFiles(List<CachedFileEntry> allVisible) async {
    if (_selectedPaths.isEmpty) return;
    final l10n = context.l10n;
    HapticUtils.tap();
    final paths = _selectedPaths.toList();

    // Stop inline audio playback if currently playing a file about to be deleted
    final voiceSvc = VoicePlaybackService();
    for (final p in paths) {
      if (voiceSvc.activeMessageId == 'storage_audio_$p') {
        await voiceSvc.stopVoice();
        break;
      }
    }

    final freed = await widget.provider.deleteFiles(paths);
    if (!mounted) return;
    setState(() => _selectedPaths.clear());
    GlassToastService().show(
      context,
      '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: widget.resolvedName,
      body: ListenableBuilder(
        listenable: widget.provider,
        builder: (context, _) {
          final palette = context.theav;
          final chat = _currentChat();
          final allVisible = _resolveChatFiles(chat);

          // Prune any selected paths that no longer exist
          final validPaths = allVisible.map((e) => e.path).toSet();
          _selectedPaths.removeWhere((p) => !validPaths.contains(p));

          final keepForever =
              widget.provider.settings.keepExceptions[chat.chatId] == 'forever';

          var selectedCatBytes = 0;
          if (_clearPhotos) selectedCatBytes += chat.photosBytes;
          if (_clearVideos) selectedCatBytes += chat.videosBytes;
          if (_clearAudio) selectedCatBytes += chat.audioBytes;
          if (_clearFiles) selectedCatBytes += chat.filesBytes;
          if (_clearOther) selectedCatBytes += chat.otherBytes;

          final cats = <({
            String key,
            int bytes,
            int count,
            bool value,
            VoidCallback onToggle,
          })>[
            if (chat.photosBytes > 0)
              (
                key: 'photos',
                bytes: chat.photosBytes,
                count: chat.photosCount,
                value: _clearPhotos,
                onToggle: () => setState(() => _clearPhotos = !_clearPhotos),
              ),
            if (chat.videosBytes > 0)
              (
                key: 'videos',
                bytes: chat.videosBytes,
                count: chat.videosCount,
                value: _clearVideos,
                onToggle: () => setState(() => _clearVideos = !_clearVideos),
              ),
            if (chat.audioBytes > 0)
              (
                key: 'audio',
                bytes: chat.audioBytes,
                count: chat.audioCount,
                value: _clearAudio,
                onToggle: () => setState(() => _clearAudio = !_clearAudio),
              ),
            if (chat.filesBytes > 0)
              (
                key: 'files',
                bytes: chat.filesBytes,
                count: chat.filesCount,
                value: _clearFiles,
                onToggle: () => setState(() => _clearFiles = !_clearFiles),
              ),
            if (chat.otherBytes > 0)
              (
                key: 'other',
                bytes: chat.otherBytes,
                count: chat.otherCount,
                value: _clearOther,
                onToggle: () => setState(() => _clearOther = !_clearOther),
              ),
          ];

          final mediaFiles = StorageMediaActions.sortEntries(
            allVisible
                .where((f) => f.category == 'photos' || f.category == 'videos')
                .toList(),
            _fileSort,
          );
          final docFiles = StorageMediaActions.sortEntries(
            allVisible.where((f) => f.category == 'files').toList(),
            _fileSort,
          );
          final audioFiles = StorageMediaActions.sortEntries(
            allVisible.where((f) => f.category == 'audio').toList(),
            _fileSort,
          );
          final otherFiles = StorageMediaActions.sortEntries(
            allVisible.where((f) => f.category == 'other').toList(),
            _fileSort,
          );

          final tabOptions = <TheavSegmentOption<String>>[
            TheavSegmentOption(
              value: 'media',
              label: l10n.trOr('storage_tab_media', 'Медиа'),
            ),
            TheavSegmentOption(
              value: 'files',
              label: l10n.trOr('storage_tab_docs', 'Файлы'),
            ),
            TheavSegmentOption(
              value: 'audio',
              label: l10n.translate('storage_audio'),
            ),
            if (otherFiles.isNotEmpty)
              TheavSegmentOption(
                value: 'other',
                label: l10n.translate('storage_other'),
              ),
          ];

          final effectiveTab = tabOptions.any((o) => o.value == _activeTab)
              ? _activeTab
              : tabOptions.first.value;

          final List<CachedFileEntry> activeTabFiles = switch (effectiveTab) {
            'files' => docFiles,
            'audio' => audioFiles,
            'other' => otherFiles,
            _ => mediaFiles,
          };

          final tabTotalBytes = activeTabFiles.fold<int>(
            0,
            (acc, f) => acc + f.sizeBytes,
          );
          final allTabSelected = activeTabFiles.isNotEmpty &&
              activeTabFiles.every((f) => _selectedPaths.contains(f.path));

          final selectedFilesBytes = allVisible
              .where((f) => _selectedPaths.contains(f.path))
              .fold<int>(0, (acc, f) => acc + f.sizeBytes);

          final nonPrivateProvider =
              !widget.isPrivate ? avatarImageProvider(widget.resolvedAvatar) : null;

          return Stack(
            children: [
              ListView(
                physics: TheavScrollBehavior.settingsPhysicsOf(context),
                padding: EdgeInsets.only(
                  top: topClearance,
                  bottom: MediaQuery.paddingOf(context).bottom +
                      (_selectedPaths.isNotEmpty ? 104 : 36),
                ),
                children: [
                  // Chat summary card + proportion bar
                  TheavInsetGroup(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                if (widget.isPrivate)
                                  AvatarWithStatus(
                                    userId: widget.peerUserId,
                                    avatarUrl: widget.resolvedAvatar,
                                    name: widget.resolvedName,
                                    radius: 24,
                                    resolveContactOverride:
                                        widget.isPrivateHuman,
                                  )
                                else
                                  CircleAvatar(
                                    radius: 24,
                                    backgroundColor:
                                        palette.primary.withValues(alpha: 0.14),
                                    backgroundImage: nonPrivateProvider,
                                    onBackgroundImageError:
                                        nonPrivateProvider != null
                                            ? (_, __) {}
                                            : null,
                                    child: nonPrivateProvider == null
                                        ? iconoir.ChatBubble(
                                            width: 22,
                                            height: 22,
                                            color: palette.primary,
                                          )
                                        : null,
                                  ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.resolvedName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        chat.totalBytes > 0
                                            ? '${chat.sizeHuman} • ${chat.fileCount} ${l10n.translate('storage_files_count')}'
                                            : l10n.trOr(
                                                'storage_chat_cache_empty',
                                                'Кэш этого чата пуст',
                                              ),
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (chat.totalBytes > 0 && cats.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: SizedBox(
                                  height: 8,
                                  child: Row(
                                    children: [
                                      for (int i = 0; i < cats.length; i++) ...[
                                        if (i > 0) const SizedBox(width: 2),
                                        Expanded(
                                          flex: ((cats[i].bytes /
                                                      chat.totalBytes) *
                                                  1000)
                                              .round()
                                              .clamp(25, 1000),
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 220,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            color: cats[i].value
                                                ? StorageVisualTokens
                                                    .categoryColor(
                                                    context,
                                                    cats[i].key,
                                                  )
                                                : StorageVisualTokens
                                                    .categoryColor(
                                                    context,
                                                    cats[i].key,
                                                  ).withValues(alpha: 0.22),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Category checkboxes + clear button
                  if (cats.isNotEmpty) ...[
                    TheavInsetGroup(
                      dividerIndent: 44,
                      children: [
                        for (final c in cats)
                          TheavListRow(
                            leading: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: StorageVisualTokens.categoryColor(
                                  context,
                                  c.key,
                                ),
                                shape: BoxShape.circle,
                              ),
                            ),
                            title:
                                StorageVisualTokens.categoryLabel(l10n, c.key),
                            subtitle:
                                '${c.count} ${l10n.translate('storage_files_count')}',
                            valueText: CacheService.formatBytes(c.bytes),
                            trailing: TheavCheckCircle(
                              selected: c.value,
                              size: 22,
                            ),
                            onTap: () {
                              HapticUtils.selection();
                              c.onToggle();
                            },
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: PrivacyActionButton(
                        label: selectedCatBytes > 0
                            ? '${l10n.translate('storage_clear')} (${CacheService.formatBytes(selectedCatBytes)})'
                            : l10n.translate('storage_clear'),
                        isDestructive: true,
                        isLoading: widget.provider.isClearing,
                        onPressed: selectedCatBytes > 0
                            ? () => _clearSelectedCategories(chat)
                            : null,
                      ),
                    ),
                  ],

                  // Keep forever protection toggle
                  TheavInsetGroup(
                    children: [
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.ShieldCheck()),
                        title: l10n.trOr(
                          'storage_protect_chat_title',
                          'Хранить кэш всегда',
                        ),
                        subtitle: l10n.trOr(
                          'storage_protect_chat_desc',
                          'Исключить этот чат из автоочистки и Умной очистки',
                        ),
                        trailing: TheavSwitch(
                          value: keepForever,
                          onChanged: (v) async {
                            HapticUtils.selection();
                            await widget.provider.setKeepException(
                              chat.chatId,
                              v ? 'forever' : null,
                            );
                          },
                        ),
                      ),
                    ],
                  ),

                  // Telegram-style per-chat Media / Files / Audio / Other explorer
                  if (allVisible.isEmpty &&
                      (widget.provider.showChatsSkeleton ||
                          widget.provider.showLocalSummarySkeleton))
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TheavSkeleton(
                        loading: true,
                        showDelay: Duration.zero,
                        skeleton: effectiveTab == 'media'
                            ? const TheavStorageMediaGridSkeleton(itemCount: 6)
                            : const TheavStorageFilesListSkeleton(itemCount: 4),
                        child: const SizedBox.shrink(),
                      ),
                    )
                  else if (allVisible.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: TheavSegmentedControl<String>(
                        expand: true,
                        selected: effectiveTab,
                        options: tabOptions,
                        onChanged: (v) {
                          HapticUtils.selection();
                          setState(() {
                            _activeTab = v;
                            _selectedPaths.clear();
                          });
                        },
                      ),
                    ),
                    StorageExplorerToolbar(
                      itemCount: activeTabFiles.length,
                      totalBytes: tabTotalBytes,
                      sort: _fileSort,
                      onSortChanged: (s) => setState(() => _fileSort = s),
                      allSelected: allTabSelected,
                      onToggleSelectAll: activeTabFiles.isEmpty
                          ? null
                          : () {
                              setState(() {
                                if (allTabSelected) {
                                  for (final f in activeTabFiles) {
                                    _selectedPaths.remove(f.path);
                                  }
                                } else {
                                  for (final f in activeTabFiles) {
                                    _selectedPaths.add(f.path);
                                  }
                                }
                              });
                            },
                    ),
                    if (effectiveTab == 'media')
                      CachedMediaThumbnailGrid(
                        files: mediaFiles,
                        selectedPaths: _selectedPaths,
                        onToggleSelect: _toggleFileSelection,
                        onDeleteEntry: _deleteSingleFile,
                        dbChatsById: widget.provider.dbChatsById,
                        fallbackChatTitle: widget.resolvedName,
                        emptyMessage: l10n.trOr(
                          'storage_no_cached_media',
                          'Нет кэшированных фото и видео',
                        ),
                      )
                    else
                      CachedFilesListSection(
                        files: activeTabFiles,
                        selectedPaths: _selectedPaths,
                        onToggleSelect: _toggleFileSelection,
                        onDeleteEntry: _deleteSingleFile,
                        dbChatsById: widget.provider.dbChatsById,
                        showChatNameInSubtitle: false,
                        fallbackChatTitle: widget.resolvedName,
                        emptyMessage: effectiveTab == 'audio'
                            ? l10n.trOr(
                                'storage_no_cached_audio',
                                'Нет кэшированных аудио и голосовых',
                              )
                            : l10n.trOr(
                                'storage_no_cached_files',
                                'Нет файлов в этой категории',
                              ),
                      ),
                  ],
                ],
              ),

              // Floating multi-select delete bar
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: 16,
                right: 16,
                bottom: _selectedPaths.isNotEmpty
                    ? MediaQuery.of(context).padding.bottom + 14
                    : -96,
                child: IgnorePointer(
                  ignoring: _selectedPaths.isEmpty,
                  child: Row(
                    children: [
                      Expanded(
                        child: PrivacyActionButton(
                          label:
                              '${l10n.trOr('storage_delete_selected_files', 'Удалить выбранные ({count})').replaceAll('{count}', '${_selectedPaths.length}')} • ${CacheService.formatBytes(selectedFilesBytes)}',
                          isDestructive: true,
                          isLoading: widget.provider.isClearing,
                          onPressed: () => _deleteSelectedFiles(allVisible),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
